-- Layer 1: tui.run({ load, update, draw, keypressed, ... }).
local ffi = require("ffi")

local DrawContext = require("cursed.core.draw_context")
local DrawState = require("cursed.core.draw_state")
local Gui = require("cursed.gui")
local Keys = require("cursed.core.keys")
local Parser = require("cursed.input.parser")
local Renderer = require("cursed.core.renderer")
local Palette = require("cursed.core.palette")
local RunSupport = require("cursed.core.run_support")
local Schedule = require("cursed.core.schedule")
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
local SGR_RESET = "\x1b[0m"
local ERASE_LINE = "\x1b[K"
local SLEEP_SLICE_MS = 50
-- After this many seconds without input, a paste that has not ended is taken as it is.
local PASTE_TIMEOUT = 2
local SIGINT_EXIT = 130
-- Terminals that do not report key releases repeat a held key instead. It counts as down
-- until this long after the last report.
local HOLD_FIRST, HOLD_REPEAT = 0.5, 0.12
local FPS_WINDOW = 1
local MAX_CLIPBOARD = 100000
local INLINE_ROWS = 10

local function set_of(names)
  local set = {}
  for name in names:gmatch("%S+") do set[name] = true end
  return set
end

local CALLBACKS = set_of([[load update draw keypressed keyreleased textinput mousepressed
  mousereleased mousemoved wheelmoved resize focus pasted quit]])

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
  inline = true,
  inline_clear = "boolean",
}
for name in pairs(set_of([[terminal write_fn renderer caps image_manager
  image_manager_opts detect_capabilities capabilities_opts capability_timeout_ms
  capability_write_fn capability_poll_fn poll_fn colorterm term tmux fd_in fd_out
  rows cols esc_timeout_ms close_terminal]])) do
  OPTIONS[name] = true
end

local LAYER1_ONLY = { auto_redraw = true, ctrl_c_quits = true, exit = true, inline = true,
  inline_clear = true }
for name in pairs(CALLBACKS) do LAYER1_ONLY[name] = name ~= "draw" end

local BLITTERS = { auto = true, kgp = true, sixel = true, octant = true,
  sextant = true, halfblock = true }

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
  local inline = app.inline
  if inline ~= nil and type(inline) ~= "boolean" and not (is_finite(inline) and inline >= 1) then
    error("tui.run: inline must be true or a number of rows", 0)
  end
  if app.blitter ~= nil and not BLITTERS[app.blitter] then
    error("tui.run: blitter must be auto, kgp, sixel, octant, sextant or halfblock", 0)
  end
end

-- `love` marks an app made of tui.load, tui.draw and so on. Its callbacks get the key and
-- button names of LÖVE, and its widgets handle input by themselves.
function Session.new(app, love)
  validate(app)
  local fps = app.target_fps or 60
  if fps < 1 then fps = 1 elseif fps > 240 then fps = 240 end

  local inline_rows = app.inline or nil
  if inline_rows == true then inline_rows = INLINE_ROWS end

  local self = setmetatable({
    app = app,
    -- The height in inline mode, else nil. `size` is smaller if the terminal is.
    inline_rows = inline_rows and math.floor(inline_rows),
    term_rows = 24,
    -- The row of the screen that row 1 of an inline app is in, once the terminal has told.
    inline_top = nil,
    -- Without the whole screen, the wheel should go on scrolling the terminal.
    wants_mouse = app.mouse == true or app.mouse == nil and not inline_rows,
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
    paste_since = nil,
    next_frame = nil,
    last_update = nil,
    mouse_x = nil,
    mouse_y = nil,
    love = love == true,
    gui = Gui.new(),
    -- When each key that is down stops counting as such. Only for tui.keyboard.isDown.
    keys_down = {},
    buttons_down = {},
    has_releases = false,
    -- A change of the mouse mode that waits for the next frame.
    wants_motion = false,
    dt = 0,
    fps = 0,
    fps_frames = 0,
    fps_since = nil,
  }, Session)

  self.draw_frame = function(frame)
    local g = self.context.begin_frame(frame)
    DrawState.gui = self.gui
    self.gui:begin_frame()
    self.app.draw(g)
    self.context.end_frame()
    if self.gui:end_frame() then self.focus_changed = true end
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
  if self.inline_rows and (rows or not self.sized) then
    local all = size.rows
    self.sized = true
    -- The place on the screen has changed, too.
    if all ~= self.term_rows and self.renderer then self.renderer:invalidate() end
    self.term_rows = all
    size.rows = math.min(self.inline_rows, all)
    if all > 0 then size.ypixel = math.floor(size.ypixel / all) * size.rows end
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

  local manager_opts = app.image_manager_opts or {}
  if self.inline_rows and manager_opts.start_image_id == nil then
    -- Images of apps that ran before may still be on the screen, and keep their ids.
    manager_opts.start_image_id = (posix.getpid() % 65536) * 16384 + 1
  end
  local manager = app.image_manager or RunSupport.new_image_manager(app, caps, manager_opts)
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

  if self.inline_rows then
    renderer.inline_clear = app.inline_clear == true
    -- What the app prints would end up between its rows.
    self.print = print
    self.inline_print = function(...) self:print_above(false, ...) end
    rawset(_G, "print", self.inline_print)
  end
  if app.load then app.load(rawget(_G, "arg")) end
  self.loaded = true
  if not self.running then return end

  if self.inline_rows then
    renderer:enter_inline(caps.cursor_col ~= nil and caps.cursor_col > 1)
  elseif app.alt_screen ~= false then
    renderer:enter_alt_screen()
  end
  if app.kitty_keyboard ~= false and caps.kitty_keyboard
    and not renderer.kitty_keyboard_enabled then
    renderer:enable_kitty_keyboard(3)
  end
  self.has_releases = renderer.kitty_keyboard_enabled == true
  if self.wants_mouse then
    self.parser.wants_position = self.inline_rows ~= nil
    renderer:enable_mouse(self.wants_motion or app.mousemoved ~= nil)
  end
  if self.love or app.focus then renderer:enable_focus() end
  renderer:enable_paste()
  renderer:hide_cursor()
end

-- Input -----------------------------------------------------------------------

-- What tui.keyboard.isDown looks up. Letters count without Shift, like in LÖVE.
function Session:_track_key(key, event_type, shift, now)
  local down = self.keys_down
  key = Keys.to_love(key)
  if event_type == "release" then
    down[key] = nil
    -- With Shift, the release of "!" is reported as that of "1", so that it is not clear
    -- which one ended.
    if shift then
      for name in pairs(down) do
        if #name == 1 and not name:find("%w") then down[name] = nil end
      end
    end
  elseif self.has_releases then
    down[key] = math.huge
  else
    down[key] = now + (down[key] and down[key] > now and HOLD_REPEAT or HOLD_FIRST)
  end
end

function Session:is_key_down(key)
  local mods = self.mods
  if key == "ctrl" or key == "shift" or key == "alt" or key == "super" then
    return mods[key] == true
  end
  local till = self.keys_down[key]
  return till ~= nil and till > self.now
end

-- Reports every movement of the mouse from now on, not only that while a button is down.
function Session:want_motion()
  if self.wants_motion then return end
  self.wants_motion = true
  local renderer = self.renderer
  if self.loaded and self.wants_mouse and renderer and not renderer.mouse_motion then
    self.motion_pending = true
  end
end

-- Longer text is not sent: terminals have limits, too.
function Session:set_clipboard(text)
  if self.loaded and not self.closed and #text <= MAX_CLIPBOARD and self.renderer.set_clipboard then
    self.renderer:set_clipboard(text)
  end
end

-- Inline mode ------------------------------------------------------------------

-- A name, a hex string or three numbers from 0 to 1. Returns nil for anything else.
local function to_color(color)
  if type(color) ~= "table" then return Palette.resolve(color) end
  local packed = 0
  for i = 1, 3 do
    local value = color[i]
    if not is_finite(value) then return nil end
    packed = packed * 256 + math.floor(math.max(0, math.min(1, value)) * 255 + 0.5)
  end
  return Palette.FLAG_RGB + packed
end

-- Returns what is wrong with a table for print_above.
function Session.check_colored(pieces)
  if type(pieces) ~= "table" then return nil end
  for i = 1, #pieces, 2 do
    if to_color(pieces[i]) == nil then return "unknown color: " .. tostring(pieces[i]) end
    if pieces[i + 1] == nil then return "expected { color, text, ... }" end
  end
  return nil
end

-- { color, text, color, text, ... }, as for love.graphics.print.
local function append_colored(parts, pieces)
  for i = 1, #pieces, 2 do
    local color, text = pieces[i], pieces[i + 1]
    parts[#parts + 1] = { to_color(color), tostring(text) }
  end
end

-- Prints values above an inline app, separated by tabs. `colored` takes a table as pieces of
-- colored text.
function Session:print_above(colored, ...)
  local parts = {}
  for i = 1, select("#", ...) do
    local value = select(i, ...)
    if i > 1 then parts[#parts + 1] = { 0, "\t" } end
    if colored and type(value) == "table" then
      append_colored(parts, value)
    else
      parts[#parts + 1] = { 0, tostring(value) }
    end
  end
  local renderer, width = self.renderer, self.size.cols
  local out, length, long = { ERASE_LINE }, 0, false
  for i = 1, #parts do
    local color = parts[i][1]
    local text = Sanitize.text(parts[i][2], true)
    if color ~= 0 then out[#out + 1] = renderer:color_sequence(color) end
    for line, ending in text:gmatch("([^\n]*)(\n?)") do
      -- At most this many columns. Every tab is at most 8.
      length = length + #line + (line:find("\t", 1, true) and 8 * #line or 0)
      if length >= width then long = true end
      out[#out + 1] = line
      if ending ~= "" then
        out[#out + 1] = "\r\n" .. ERASE_LINE
        length = 0
      end
    end
    if color ~= 0 then out[#out + 1] = SGR_RESET end
  end
  out[#out + 1] = "\r\n"
  renderer:print_above(table.concat(out), long)
  self.dirty = true
end

-- Returns false for a mouse event that is not for the app.
function Session:_to_inline(event)
  local top = self.inline_top
  if top == nil then return false end
  local row, rows = event.y - top + 1, self.size.rows
  if row < 1 or row > rows then
    -- A drag that began inside goes on outside.
    if event.kind ~= "up" and event.kind ~= "drag" or not self.buttons_down[event.button] then
      return false
    end
    row = math.max(1, math.min(rows, row))
  end
  event.y = row
  return true
end

function Session:_dispatch_focus(focused)
  -- Releases are not reported while another window has the focus.
  if not focused then
    for key in pairs(self.keys_down) do self.keys_down[key] = nil end
    for button in pairs(self.buttons_down) do self.buttons_down[button] = nil end
  end
  self.has_focus = focused
  if self.app.focus then self.app.focus(focused) end
end

local function is_text(key, event)
  if event.ctrl or event.alt or event.super then return false end
  local byte = key:byte(1)
  return event.char ~= nil or #key == 1 or byte >= 0xC2
end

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
  self:_track_key(key, event.event_type, shift, self.now)
  local name = key
  if self.love then name = Keys.to_love(key) end
  if event.event_type == "release" then
    if app.keyreleased then app.keyreleased(name, mods) end
    return
  end
  if self.gui:key(key, mods) then return end
  if app.keypressed then app.keypressed(name, mods) end
  if app.textinput and self.running and is_text(key, event) then
    app.textinput(event.char or key)
  end
end

local TYPED_KEYS = { ["\n"] = "enter", ["\t"] = "tab" }

-- A paste goes to the widget with the focus, else to the app. An app that only knows keys
-- gets it as if it was typed.
function Session:_dispatch_paste(text)
  local app = self.app
  if self.gui:paste(text) then return end
  if app.pasted then return app.pasted(text) end
  if not (app.keypressed or app.textinput) then return end
  local mods = self.mods
  mods.ctrl, mods.alt, mods.shift, mods.super, mods.is_repeat = false, false, false, false, false
  for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if not self.running then return end
    local key = TYPED_KEYS[char] or char
    if app.keypressed then app.keypressed(self.love and Keys.to_love(key) or key, mods) end
    if app.textinput and self.running and key == char then app.textinput(char) end
  end
end

function Session:_dispatch_mouse(event)
  local app, mods = self.app, self.mods
  local kind, x, y = event.kind, event.x, event.y
  local dx, dy = x - (self.mouse_x or x), y - (self.mouse_y or y)
  self.mouse_x, self.mouse_y = x, y
  mods.ctrl, mods.alt, mods.shift, mods.super = event.ctrl, event.alt, event.shift, false
  mods.is_repeat = false
  local gui, button = self.gui, event.button
  if self.love and button then button = Keys.button_number(button) end

  if kind == "down" then
    self.buttons_down[event.button] = true
    if gui:pressed(x, y, event.button) then return end
    if app.mousepressed then app.mousepressed(x, y, button, mods) end
  elseif kind == "up" then
    self.buttons_down[event.button] = nil
    gui:released()
    if app.mousereleased then app.mousereleased(x, y, button, mods) end
  elseif kind == "move" or kind == "drag" then
    gui:moved(x, y)
    if app.mousemoved then app.mousemoved(x, y, dx, dy, mods) end
  else
    -- As in LÖVE, up and right are positive.
    local wheel_x = kind == "scroll_left" and -1 or kind == "scroll_right" and 1 or 0
    local wheel_y = kind == "scroll_up" and 1 or kind == "scroll_down" and -1 or 0
    if wheel_x == 0 and wheel_y == 0 or gui:wheel(x, y, wheel_x, wheel_y) then return end
    if app.wheelmoved then app.wheelmoved(wheel_x, wheel_y, mods) end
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
    elseif event.type == "focus" then
      self:_dispatch_focus(event.focused)
    elseif event.type == "paste" then
      self:_dispatch_paste(event.text)
      -- The pool of events would keep it.
      event.text = nil
    elseif event.type == "position" then
      self.inline_top = event.y
    elseif not self.inline_rows or self:_to_inline(event) then
      self:_dispatch_mouse(event)
    end
  end
  for i = count, 1, -1 do events[i] = nil end
end

-- Frames ----------------------------------------------------------------------

function Session:_count_frame(now)
  local since = self.fps_since
  if since == nil then
    self.fps_since = now
    return
  end
  self.fps_frames = self.fps_frames + 1
  if now - since >= FPS_WINDOW then
    self.fps = math.floor(self.fps_frames / (now - since) + 0.5)
    self.fps_frames, self.fps_since = 0, now
  end
end

function Session:_frame(now)
  local app, size = self.app, self.size
  local dt = 0
  if self.last_update ~= nil then
    dt = now - self.last_update
    if dt < 0 then dt = 0 elseif dt > MAX_DT then dt = MAX_DT end
  end
  self.last_update = now
  self.dt = dt
  self:_count_frame(now)
  self.next_frame = self.next_frame + self.interval
  if self.next_frame <= now then self.next_frame = now + self.interval end

  local cols, rows = size.cols, size.rows
  self:_read_size()
  if size.cols ~= cols or size.rows ~= rows then
    self.dirty = true
    if app.resize then app.resize(size.cols, size.rows) end
  end
  if self.running and Schedule.count > 0 and Schedule:run(now) then self.dirty = true end
  if self.running and app.update then app.update(dt) end
  if not self.running or not (self.auto_redraw or self.dirty) then return end

  self.dirty, self.focus_changed = false, false
  if self.motion_pending then
    self.motion_pending = false
    self.renderer:enable_mouse(true)
  end
  local drawn, err, errno = self.renderer:draw(size, self.draw_frame)
  if not drawn and err ~= nil then
    if RunSupport.is_output_closed(err, errno) then
      return self:_stop("closed", 1, "output closed: " .. tostring(err))
    end
    self.dirty = true
  end
  if self.focus_changed then self.dirty = true end
  if self.gui.hovers then self:want_motion() end
end

-- Milliseconds until something is due, or -1 to wait for input.
function Session:_timeout_ms(now)
  local timeout = nil
  if self.auto_redraw or self.dirty or self.app.update then
    timeout = (self.next_frame - now) * 1000
  end
  if Schedule.count > 0 and timeout == nil then
    timeout = (math.max(Schedule.next_due, self.next_frame) - now) * 1000
  end
  if self.esc_since then
    local esc = self.esc_timeout_ms - (now - self.esc_since) * 1000
    if timeout == nil or esc < timeout then timeout = esc end
  end
  if self.paste_since then
    local paste = (PASTE_TIMEOUT - (now - self.paste_since)) * 1000
    if timeout == nil or paste < timeout then timeout = paste end
  end
  if timeout == nil then return -1 end
  if timeout <= 0 then return 0 end
  return math.ceil(timeout)
end

-- One turn of the main loop. Tests pass `now` to replace the clock.
function Session:step(now)
  if self.next_frame == nil then
    now = now or clock()
    self.now = now
    self.next_frame = now
    self:_frame(now)
    return self.running
  end

  local event, data = self.term:poll_events(self:_timeout_ms(now or clock()))
  now = now or clock()
  self.now = now
  if event == "input" then
    self.parser:feed(data, nil, self.events)
    self.esc_since = self.parser:has_pending_esc() and now or nil
    self.paste_since = self.parser:has_pending_paste() and now or nil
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
  if self.paste_since and now - self.paste_since >= PASTE_TIMEOUT then
    self.parser:flush_paste(self.events)
    self.paste_since = nil
  end

  self:_dispatch_events()
  if self.running and now >= self.next_frame
    and (self.auto_redraw or self.dirty or self.app.update or now >= Schedule.next_due) then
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
  if self.loaded and app.quit and not self.quit_asked then
    local ok, err = xpcall(app.quit, traceback, self.reason)
    if not ok then self:_stop("error", 1, err) end
  end
  -- What an inline app shows last stays on the screen, so it has to be up to date.
  if self.inline_rows and self.renderer and self.renderer.inline
    and (self.reason == "quit" or self.reason == "interrupt") then
    local ok, err = xpcall(self.renderer.draw, traceback, self.renderer, self.size, self.draw_frame)
    self.context.end_frame()
    if not ok then self:_stop("error", 1, err) end
  end
  self:_close_resources()
  Schedule:clear()
  self.closed = true
  if self.print and rawget(_G, "print") == self.inline_print then rawset(_G, "print", self.print) end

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

-- Like love.quit, tui.quit can return true to go on. Not after a signal or an error.
function Session:_keeps_running()
  if not (self.love and self.loaded and self.app.quit) then return false end
  if self.reason ~= "quit" and self.reason ~= "interrupt" then return false end
  self.quit_asked = true
  if self.app.quit(self.reason) ~= true then return false end
  self.quit_asked = false
  self.running, self.reason, self.code = true, "quit", 0
  return true
end

function Session:_main()
  self:start()
  repeat
    while self.running do self:step() end
  until not self:_keeps_running()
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

-- The table that holds tui.load, tui.draw and so on.
local library = nil
function Session.set_library(tui) library = tui end

local function only_options(opts)
  for name in pairs(opts) do
    if CALLBACKS[name] or OPTIONS[name] == nil or RAW_KEYS[name] then return false end
  end
  return true
end

-- Callbacks are looked up each time, so that an app can replace tui.draw while it runs.
local function find_callback(_, name)
  if not CALLBACKS[name] then return nil end
  local callback = library[name]
  -- tui.quit() is also a function of the library.
  if name == "quit" and callback == Session.quit then return nil end
  return callback
end

local function love_app(opts)
  local app = {}
  for name, value in pairs(opts) do app[name] = value end
  setmetatable(app, { __index = find_callback })
  if app.draw == nil then
    error("tui.run: define tui.draw first, or pass a table with a draw function", 3)
  end
  return app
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
  local love = false
  if opts == nil or (type(opts) == "table" and only_options(opts)) then
    opts, love = love_app(opts or {}), true
  end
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

  local ok, session = pcall(Session.new, opts, love)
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
