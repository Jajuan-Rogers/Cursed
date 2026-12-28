-- Layer 1: tui.run({ load, update, draw, keypressed, ... }).
local ffi = require("ffi")

local DrawContext = require("cursed.core.draw_context")
local ImageManager = require("cursed.kgp.manager")
local Parser = require("cursed.input.parser")
local Renderer = require("cursed.core.renderer")
local RunSupport = require("cursed.core.run_support")
local Sanitize = require("cursed.core.sanitize")
local Terminal = require("cursed.ffi.terminal")
local posix = require("cursed.ffi.posix")
local raw = require("cursed.raw")

local unpack = table.unpack or unpack

---@class Cursed.Session
local Session = {}
Session.__index = Session

local MAX_DT = 0.25
local ESC_TIMEOUT_MS = 25
local SLEEP_SLICE_MS = 50
local SIGINT_EXIT = 130

local function set_of(names)
  local set = {}
  for name in names:gmatch("%S+") do set[name] = true end
  return set
end

local CALLBACKS = set_of([[load update draw keypressed keyreleased mousepressed
  mousereleased mousemoved wheelmoved resize quit]])

local RAW_KEYS = set_of([[setup on_start on_event handle_event on_tick tick render
  cleanup on_cleanup next_timeout_ms animations video player]])

-- The type of each option, or true when anything goes (test injection hooks).
local OPTIONS = {
  target_fps = "number",
  auto_redraw = "boolean",
  mouse = "boolean",
  alt_screen = "boolean",
  kitty_keyboard = "boolean",
  blitter = "string",
  ctrl_c_quits = "boolean",
  exit = "boolean",
}
for name in pairs(set_of([[terminal write_fn renderer caps image_manager
  image_manager_opts detect_capabilities capabilities_opts capability_timeout_ms
  capability_write_fn capability_poll_fn poll_fn colorterm term tmux fd_in fd_out
  rows cols esc_timeout_ms close_terminal]])) do
  OPTIONS[name] = true
end

local LAYER1_ONLY = { auto_redraw = true, ctrl_c_quits = true, exit = true }
for name in pairs(CALLBACKS) do LAYER1_ONLY[name] = name ~= "draw" end

local BLITTERS = { auto = true, kgp = true, sextant = true, halfblock = true }

-- With Shift held, Kitty reports the unshifted key for repeats and releases but
-- plain text for the press.
local SHIFTED = {}
for byte = 97, 122 do SHIFTED[string.char(byte)] = string.char(byte - 32) end
local FIRST_PRIVATE_CODEPOINT = 0xE000

-- The running Session, or true while cursed.raw.run was started by dispatch.
local active = nil

local function is_finite(value)
  return type(value) == "number" and value - value == 0
end

---@return number seconds Monotonic time.
local function clock()
  return posix.monotonic_sec() or 0
end

local function traceback(err)
  if type(err) ~= "string" then
    local ok, text = pcall(tostring, err)
    err = ok and type(text) == "string" and text or "(error object: " .. type(err) .. ")"
  end
  return debug.traceback(err, 2)
end

local function validate(app)
  for name, value in pairs(app) do
    if CALLBACKS[name] then
      if type(value) ~= "function" then
        error("tui.run: " .. name .. " must be a function", 0)
      end
    elseif OPTIONS[name] == nil then
      error("tui.run: unknown key: " .. Sanitize.text(name), 0)
    elseif OPTIONS[name] ~= true and type(value) ~= OPTIONS[name] then
      error("tui.run: " .. name .. " must be a " .. OPTIONS[name], 0)
    end
  end
  if app.draw == nil then error("tui.run: draw is required", 0) end
  if app.target_fps ~= nil and not is_finite(app.target_fps) then
    error("tui.run: target_fps must be finite", 0)
  end
  if app.blitter ~= nil and not BLITTERS[app.blitter] then
    error("tui.run: blitter must be auto, kgp, sextant or halfblock", 0)
  end
end

function Session.new(app)
  validate(app)
  local fps = app.target_fps or 60
  if fps < 1 then fps = 1 elseif fps > 240 then fps = 240 end

  local self = setmetatable({
    app = app,
    interval = 1 / fps,
    auto_redraw = app.auto_redraw ~= false,
    ctrl_c_quits = app.ctrl_c_quits ~= false,
    esc_timeout_ms = is_finite(app.esc_timeout_ms) and app.esc_timeout_ms or ESC_TIMEOUT_MS,
    running = true,
    dirty = true,
    loaded = false,
    closed = false,
    -- Passed to quit(reason): "quit", "interrupt", "signal", "error" or "closed".
    reason = "quit",
    code = 0,
    err = nil,
    size = { rows = 24, cols = 80, xpixel = 0, ypixel = 0 },
    parser = Parser.new(),
    events = {},
    mods = { ctrl = false, alt = false, shift = false, super = false, is_repeat = false },
    resources = {},
    registered = {},
    context = DrawContext.new(),
    esc_since = nil,
    next_frame = nil,
    last_update = nil,
    mouse_x = nil,
    mouse_y = nil,
  }, Session)

  self.draw_frame = function(frame)
    local g = self.context.begin_frame(frame)
    self.app.draw(g)
    self.context.end_frame()
  end
  return self
end

-- `obj` is closed once when the session ends, by close_fn(obj) or obj:close().
-- Resources are closed in reverse order.
function Session:register_resource(obj, close_fn)
  if obj == nil then error("register_resource expects an object", 2) end
  close_fn = close_fn or obj.close
  if type(close_fn) ~= "function" then
    error("register_resource expects a close function", 2)
  end
  if self.registered[obj] then return obj end
  if self.closed then
    pcall(close_fn, obj)
    error("the session is already closed", 2)
  end
  self.registered[obj] = true
  self.resources[#self.resources + 1] = { obj = obj, close = close_fn }
  return obj
end

-- For objects that were closed early.
function Session:unregister_resource(obj)
  if not self.registered[obj] then return end
  self.registered[obj] = nil
  local resources = self.resources
  for i = #resources, 1, -1 do
    if resources[i].obj == obj then
      table.remove(resources, i)
      return
    end
  end
end

function Session:_stop(reason, code, err)
  self.running = false
  self.reason = reason
  self.code = code
  if self.err == nil then self.err = err end
end

function Session:_stop_on_signal(signo)
  self.signaled = true
  self:_stop("signal", 128 + (tonumber(signo) or 15))
end

function Session:_read_size()
  local size = self.size
  local term = self.term
  local rows, cols, xpixel, ypixel
  if type(term.get_size) == "function" then
    rows, cols, xpixel, ypixel = term:get_size()
  end
  if rows then
    size.cols, size.rows = Renderer.clamp_size(cols, rows)
    size.xpixel, size.ypixel = xpixel or 0, ypixel or 0
  end
end

function Session:start()
  local app = self.app
  local term = app.terminal
  if not term then
    local fd_in, fd_out = app.fd_in or 0, app.fd_out or 1
    if not posix.isatty(fd_in) or not posix.isatty(fd_out) then
      return self:_stop("error", 1, "stdin and stdout must be a terminal")
    end
    local term_err
    term, term_err = Terminal.new(fd_in, fd_out)
    if not term then
      return self:_stop("error", 1, "cannot open the terminal: " .. tostring(term_err))
    end
    self.owns_terminal = true
  end
  self.term = term

  local size = self.size
  if is_finite(app.rows) and is_finite(app.cols) then
    size.cols, size.rows = Renderer.clamp_size(math.floor(app.cols), math.floor(app.rows))
  end
  self:_read_size()

  if type(term.enter_raw_mode) == "function" then
    local ok, err = term:enter_raw_mode()
    if not ok then
      return self:_stop("error", 1, "cannot enter raw mode: " .. tostring(err))
    end
  end

  local caps = RunSupport.collect_caps(app, term)
  -- The probe drops signals, and the terminal would exit the process on the next poll.
  if term._pending_term_signal then
    local signo = term._pending_term_signal
    term._pending_term_signal = nil
    return self:_stop_on_signal(signo)
  end
  self.caps = caps

  local manager = app.image_manager or ImageManager.new(app.image_manager_opts or {})
  self.image_manager = manager
  local renderer = app.renderer
  if renderer then
    renderer:set_image_manager(manager)
    renderer:set_caps(caps, true)
  else
    renderer = Renderer.new({
      width = size.cols,
      height = size.rows,
      terminal = term,
      write_fn = app.write_fn,
      image_manager = manager,
      caps = caps,
      defer_kitty_keyboard = true,
    })
  end
  if renderer.alt_screen_active == nil then renderer.alt_screen_active = false end
  self.renderer = renderer
  if app.blitter and app.blitter ~= "auto" then renderer:set_blitter(app.blitter) end

  if app.load then app.load() end
  self.loaded = true
  if not self.running then return end

  if app.alt_screen ~= false then renderer:enter_alt_screen() end
  if app.kitty_keyboard ~= false and caps.kitty_keyboard
    and not renderer.kitty_keyboard_enabled then
    renderer:enable_kitty_keyboard(3)
  end
  if app.mouse ~= false then renderer:enable_mouse(app.mousemoved ~= nil) end
  renderer:hide_cursor()
end

-- Input -----------------------------------------------------------------------

function Session:_dispatch_key(event)
  local app, mods = self.app, self.mods
  local ctrl, alt, shift, super = event.ctrl, event.alt, event.shift, event.super
  local key = event.key

  if self.ctrl_c_quits and key == "c" and ctrl and not alt and not shift and not super
    and event.event_type ~= "release" then
    return self:_stop("interrupt", SIGINT_EXIT)
  end

  if shift and not ctrl and not alt and not super then
    local char = event.char
    local codepoint = event.codepoint
    if char ~= nil and char ~= key and codepoint ~= nil
      and codepoint < FIRST_PRIVATE_CODEPOINT then
      key = char
    else
      key = SHIFTED[key] or key
    end
  end

  mods.ctrl, mods.alt, mods.shift, mods.super = ctrl, alt, shift, super
  mods.is_repeat = event.event_type == "repeat"
  if event.event_type == "release" then
    if app.keyreleased then app.keyreleased(key, mods) end
  elseif app.keypressed then
    app.keypressed(key, mods)
  end
end

function Session:_dispatch_mouse(event)
  local app, mods = self.app, self.mods
  local kind, x, y = event.kind, event.x, event.y
  local dx, dy = x - (self.mouse_x or x), y - (self.mouse_y or y)
  self.mouse_x, self.mouse_y = x, y
  mods.ctrl, mods.alt, mods.shift, mods.super = event.ctrl, event.alt, event.shift, false
  mods.is_repeat = false

  if kind == "down" then
    if app.mousepressed then app.mousepressed(x, y, event.button, mods) end
  elseif kind == "up" then
    if app.mousereleased then app.mousereleased(x, y, event.button, mods) end
  elseif kind == "move" or kind == "drag" then
    if app.mousemoved then app.mousemoved(x, y, dx, dy, mods) end
  elseif app.wheelmoved then
    -- As in LÖVE, up and right are positive.
    if kind == "scroll_up" then app.wheelmoved(0, 1, mods)
    elseif kind == "scroll_down" then app.wheelmoved(0, -1, mods)
    elseif kind == "scroll_left" then app.wheelmoved(-1, 0, mods)
    elseif kind == "scroll_right" then app.wheelmoved(1, 0, mods) end
  end
end

function Session:_dispatch_events()
  local events = self.events
  local count = #events
  if count == 0 then return end
  self.dirty = true
  for i = 1, count do
    if not self.running then break end
    local event = events[i]
    if event.type == "key" then
      self:_dispatch_key(event)
    else
      self:_dispatch_mouse(event)
    end
  end
  for i = count, 1, -1 do events[i] = nil end
end

-- Frames ----------------------------------------------------------------------

function Session:_frame(now)
  local app, size = self.app, self.size
  local dt = 0
  if self.last_update ~= nil then
    dt = now - self.last_update
    if dt < 0 then dt = 0 elseif dt > MAX_DT then dt = MAX_DT end
  end
  self.last_update = now
  self.next_frame = self.next_frame + self.interval
  if self.next_frame <= now then self.next_frame = now + self.interval end

  local cols, rows = size.cols, size.rows
  self:_read_size()
  if size.cols ~= cols or size.rows ~= rows then
    self.dirty = true
    if app.resize then app.resize(size.cols, size.rows) end
  end
  if self.running and app.update then app.update(dt) end
  if not self.running or not (self.auto_redraw or self.dirty) then return end

  self.dirty = false
  local drawn, err, errno = self.renderer:draw(size, self.draw_frame)
  if not drawn and err ~= nil then
    if RunSupport.is_output_closed(err, errno) then
      return self:_stop("closed", 1, "output closed: " .. tostring(err))
    end
    self.dirty = true
  end
end

-- Milliseconds until something is due, or -1 to wait for input.
function Session:_timeout_ms(now)
  local timeout = nil
  if self.auto_redraw or self.dirty or self.app.update then
    timeout = (self.next_frame - now) * 1000
  end
  if self.esc_since then
    local esc = self.esc_timeout_ms - (now - self.esc_since) * 1000
    if timeout == nil or esc < timeout then timeout = esc end
  end
  if timeout == nil then return -1 end
  if timeout <= 0 then return 0 end
  return math.ceil(timeout)
end

-- One turn of the main loop. Tests pass `now` to replace the clock.
function Session:step(now)
  if self.next_frame == nil then
    now = now or clock()
    self.next_frame = now
    self:_frame(now)
    return self.running
  end

  local event, data = self.term:poll_events(self:_timeout_ms(now or clock()))
  now = now or clock()
  if event == "input" then
    self.parser:feed(data, nil, self.events)
    self.esc_since = self.parser:has_pending_esc() and now or nil
  elseif event == "resize" then
    self.dirty = true
  elseif event == "signal" then
    self:_stop_on_signal(data)
    return false
  elseif data ~= nil or event ~= nil then
    self:_stop("closed", 1, "input closed: " .. tostring(data or event))
    return false
  end
  if self.esc_since and (now - self.esc_since) * 1000 >= self.esc_timeout_ms then
    self.parser:flush_pending_esc(self.events)
    self.esc_since = nil
  end

  self:_dispatch_events()
  if self.running and now >= self.next_frame
    and (self.auto_redraw or self.dirty or self.app.update) then
    self:_frame(now)
  end
  return self.running
end

-- Teardown --------------------------------------------------------------------

function Session:_close_resources()
  local resources = self.resources
  while #resources > 0 do
    local entry = table.remove(resources)
    local ok, err = xpcall(entry.close, traceback, entry.obj)
    if not ok then self:_stop("error", 1, err) end
  end
end

-- Runs quit(reason), closes the resources and restores the terminal. Every part
-- runs even if an earlier one fails.
function Session:close()
  if self.closed then return end
  self.running = false
  self.context.end_frame()

  local app = self.app
  if self.loaded and app.quit then
    local ok, err = xpcall(app.quit, traceback, self.reason)
    if not ok then self:_stop("error", 1, err) end
  end
  self:_close_resources()
  self.closed = true

  local renderer, term, manager = self.renderer, self.term, self.image_manager
  if renderer then
    local ok, restored, err = pcall(renderer.teardown, renderer)
    if not ok then restored, err = nil, restored end
    -- After a signal the terminal may be gone, so a failed write is expected.
    if not restored and not self.signaled then
      self:_stop("error", 1, "cannot restore the terminal: " .. tostring(err))
    end
  end
  if manager and type(manager.unlink_shm) == "function" then
    pcall(manager.unlink_shm, manager)
  end
  if term then
    if type(term.exit_raw_mode) == "function" then
      local ok, restored, err = pcall(term.exit_raw_mode, term)
      if not ok then restored, err = nil, restored end
      if not restored and not self.signaled then
        self:_stop("error", 1, "cannot restore the terminal: " .. tostring(err))
      end
    end
    if (self.owns_terminal or app.close_terminal ~= false)
      and type(term.close) == "function" then
      pcall(term.close, term)
    end
  end
end

function Session:_main()
  self:start()
  while self.running do self:step() end
end

-- Returns the exit code and a sanitized error message.
function Session:run()
  active = self
  local ok, err = xpcall(self._main, traceback, self)
  if not ok then self:_stop("error", 1, err) end
  ok, err = xpcall(self.close, traceback, self)
  active = nil
  if not ok then self:_stop("error", 1, err) end
  return self.code, self.err and Sanitize.text(self.err, true) or nil
end

-- Public functions ------------------------------------------------------------

local function pack(...)
  return { n = select("#", ...), ... }
end

local function run_raw(...)
  active = true
  local results = pack(pcall(raw.run, ...))
  active = nil
  if not results[1] then error(results[2], 0) end
  return unpack(results, 2, results.n)
end

-- tui.run(opts, app) and a single table with cursed.raw callbacks go to
-- cursed.raw.run. Any other single table is a Layer 1 app.
--- Runs an app until it quits, then restores the terminal.
---@param opts Cursed.App
---@return integer? code Only returned with `exit = false`.
---@return string? err
---@overload fun(opts: Cursed.Raw.RunOptions, app: Cursed.Raw.App): boolean?, any, integer?
function Session.dispatch(opts, app)
  if active then error("tui.run: a session is already running", 2) end
  if app ~= nil then return run_raw(opts, app) end
  if type(opts) ~= "table" then error("tui.run expects a table", 2) end

  local raw_key, layer1_key = nil, nil
  for name in pairs(opts) do
    if RAW_KEYS[name] then raw_key = name end
    if LAYER1_ONLY[name] then layer1_key = name end
  end
  if raw_key and layer1_key then
    error("tui.run: cannot mix " .. layer1_key .. " with the cursed.raw key " .. raw_key, 2)
  end
  if raw_key then return run_raw(opts) end

  local ok, session = pcall(Session.new, opts)
  if not ok then error(session, 2) end
  local code, err = session:run()
  if opts.exit == false then return code, err end
  if err then io.stderr:write("cursed: ", err, "\n") end
  os.exit(code)
end

-- The running Layer 1 session, or nil.
function Session.current()
  return type(active) == "table" and active or nil
end

local function require_session(name)
  if type(active) ~= "table" then
    error(name .. " can only be used while a tui.run app is running", 3)
  end
  return active
end

-- Ends the app after the current callback.
---@param code? integer Exit code from 0 to 255, default 0.
function Session.quit(code)
  if code == nil then code = 0 end
  if not is_finite(code) or code < 0 or code > 255 or code ~= math.floor(code) then
    error("tui.quit expects an integer from 0 to 255", 2)
  end
  local session = require_session("tui.quit")
  -- quit(reason) may change the code of a normal exit, but not hide a failure.
  if session.running or session.reason == "quit" then session:_stop("quit", code) end
end

-- Requests a draw when auto_redraw is false.
function Session.redraw()
  require_session("tui.redraw").dirty = true
end

Session.time = clock

-- Returns early when a signal is about to end the session.
--- Blocks for a while.
---@param seconds number Finite and not negative.
function Session.sleep(seconds)
  if not is_finite(seconds) or seconds < 0 then
    error("tui.sleep expects a finite number of seconds that is not negative", 2)
  end
  local term = type(active) == "table" and active.term or nil
  local watch = term and type(term._latch_signals) == "function"
  local deadline = clock() + seconds
  while true do
    local left = math.ceil((deadline - clock()) * 1000)
    if left <= 0 then return end
    ffi.C.poll(nil, 0, left < SLEEP_SLICE_MS and left or SLEEP_SLICE_MS)
    if watch and (term._latched_term_signal or term:_latch_signals()) then return end
  end
end

return Session
