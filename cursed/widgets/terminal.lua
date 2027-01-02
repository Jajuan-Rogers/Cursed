-- A program on a pseudoterminal. Its output only ever reaches a VtScreen, and from
-- there the frame buffer: nothing it writes is passed on to the host terminal.
local ffi = require("ffi")

local Common = require("cursed.widgets.common")
local Options = require("cursed.core.options")
local Sanitize = require("cursed.core.sanitize")
local Scrollbar = require("cursed.widgets.scrollbar")
local VtScreen = require("cursed.widgets.vt_screen")
local cell = require("cursed.core.cell")
local posix = require("cursed.ffi.posix")
local Keys = require("cursed.core.keys")

local from_love = Keys.from_love
local button_name = Keys.button_name

local pty = posix.pty
local monotonic_sec = posix.monotonic_sec

local WHERE = "tui.terminal"
local KEYS = Options.set_of("cmd args env cwd scrollback max_read_bytes auto_start "
  .. "show_scrollbar style title border border_style")
local DEFAULT_PATH = "/usr/local/bin:/usr/bin:/bin"
local READ_CHUNK = 4096
-- A few bytes such as "\27[J" can change thousands of cells, so that a poll is also
-- limited in time. The rest stays in the kernel, which makes the child wait.
local POLL_BUDGET_SEC = 0.008
local MAX_OUTPUT = 1048576
local CLOSE_GRACE_MS = 100
local WHEEL_LINES = 3

local Terminal = {}
Terminal.__index = Terminal

-- Options ---------------------------------------------------------------------

local function integer(name, value, min, max)
  Options.number(WHERE, name, value, min, max)
  if value ~= nil and value ~= math.floor(value) then
    error(WHERE .. ": " .. name .. " must be an integer", 0)
  end
  return value
end

-- Passed to the child unchanged, except that C strings can't contain NUL.
local function c_text(name, value)
  if type(value) == "number" then value = tostring(value) end
  if type(value) ~= "string" or value:find("%z") then
    error(WHERE .. ": " .. name .. " must be a string without NUL bytes", 0)
  end
  return value
end

local function environment(overrides)
  local values, order = {}, {}
  local function set(name, value)
    if values[name] == nil then order[#order + 1] = name end
    values[name] = value
  end
  for _, entry in ipairs(pty.environment()) do
    local name, value = entry:match("^([^=]+)=(.*)$")
    if name then set(name, value) end
  end
  set("TERM", "xterm-256color")
  set("COLORTERM", "truecolor")
  -- They describe the host terminal.
  set("LINES", false)
  set("COLUMNS", false)
  if overrides ~= nil then
    if type(overrides) ~= "table" then error(WHERE .. ": env must be a table", 0) end
    for name, value in pairs(overrides) do
      if type(name) ~= "string" or name == "" or name:find("[=%z]") then
        error(WHERE .. ": env has an invalid variable name", 0)
      end
      set(name, value ~= false and c_text("env." .. Sanitize.text(name), value))
    end
  end
  local list = {}
  for _, name in ipairs(order) do
    local value = values[name]
    if value ~= nil and value ~= false then list[#list + 1] = name .. "=" .. value end
  end
  return list, values.PATH or DEFAULT_PATH
end

-- Looked up like execvp does, but relative PATH entries are skipped.
local function resolve(cmd, path, cwd)
  if cmd:find("/", 1, true) then
    local from_here = cmd
    if cwd and cmd:sub(1, 1) ~= "/" then from_here = cwd .. "/" .. cmd end
    return pty.is_executable(from_here) and cmd or nil
  end
  if cmd == "" then return nil end
  for dir in path:gmatch("[^:]+") do
    if dir:sub(1, 1) == "/" and pty.is_executable(dir .. "/" .. cmd) then
      return dir .. "/" .. cmd
    end
  end
  return nil
end

-- `block` is a Block, or a function(where, opts) that makes one from the options.
-- `class` is the metatable, for subclasses.
Terminal.new = Options.guard(function(opts, block, class)
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  if type(block) == "function" then block = block(WHERE, opts) end
  local cmd = c_text("cmd", opts.cmd or os.getenv("SHELL") or "/bin/sh")
  local argv = { cmd }
  if opts.args ~= nil then
    if type(opts.args) ~= "table" then error(WHERE .. ": args must be a list", 0) end
    for i = 1, #opts.args do argv[i + 1] = c_text("args[" .. i .. "]", opts.args[i]) end
  end
  local env, path = environment(opts.env)

  local self = setmetatable({
    _cmd = cmd,
    _argv = argv,
    _env = env,
    _path = path,
    _cwd = opts.cwd ~= nil and c_text("cwd", opts.cwd) or nil,
    _max_read = integer("max_read_bytes", opts.max_read_bytes, 1, 16777216) or 65536,
    _show_scrollbar = Options.boolean(WHERE, "show_scrollbar", opts.show_scrollbar, true),
    _style = Options.style(WHERE, "style", opts.style),
    _block = block,
    _screen = VtScreen.new({
      cols = 80,
      rows = 24,
      scrollback = integer("scrollback", opts.scrollback, 0, 100000) or 1000,
    }),
    _bar = Scrollbar.new({ orientation = "vertical" }),
    _pty = nil,
    _exit_code = nil,
    _closed = false,
    _focused = true,
    _in = ffi.new("uint8_t[?]", READ_CHUNK),
    _out = ffi.new("uint8_t[?]", READ_CHUNK),
    _out_cap = READ_CHUNK,
    _out_pos = 0,
    _out_len = 0,
    _inner = { x = 1, y = 1, width = 0, height = 0 },
    _bar_rect = { x = 1, y = 1, width = 1, height = 0 },
    _view = { focused = true, fg = 0, bg = 0 },
  }, class or Terminal)
  self._view.fg, self._view.bg = Common.style_parts(self._style)
  if Options.boolean(WHERE, "auto_start", opts.auto_start, true) then
    local ok, err = self:start()
    if not ok then error(err, 0) end
  end
  return self
end)

-- Process -----------------------------------------------------------------------

-- Runs the command, again if it has exited. Returns true, or nil and an error.
function Terminal:start()
  if self._closed then return nil, WHERE .. ": the terminal is closed" end
  if self:is_alive() then return true end
  if self._cwd and not pty.is_directory(self._cwd) then
    return nil, WHERE .. ": cwd is not an accessible directory: " .. Sanitize.text(self._cwd)
  end
  local path = resolve(self._cmd, self._path, self._cwd)
  if path == nil then
    return nil, WHERE .. ": command not found: " .. Sanitize.text(self._cmd)
  end
  if self._pty then
    pty.close(self._pty, 0)
    self._pty = nil
    self._screen:reset()
    self._screen:clear_scrollback()
  end
  self._out_pos, self._out_len = 0, 0
  self._exit_code = nil
  local handle, err = pty.spawn(path, self._argv, self._env, self._cwd,
    self._screen.cols, self._screen.rows)
  if not handle then return nil, WHERE .. ": cannot start the command: " .. tostring(err) end
  self._pty = handle
  return true
end

-- Output written before the end may still have to be polled.
function Terminal:is_alive()
  local handle = self._pty
  if handle == nil or handle.pid <= 0 then return false end
  local state, code = pty.reap(handle)
  if state == 0 then return true end
  self._exit_code = code
  return false
end

-- nil while the program runs, 128 + n if signal n ended it.
function Terminal:exit_code()
  return self._exit_code
end

-- Ends the program (SIGHUP and SIGTERM, then SIGKILL) and frees everything but the
-- screen, which can still be drawn. Does nothing the second time.
function Terminal:close()
  if self._closed then return end
  self._closed = true
  local handle = self._pty
  self._pty = nil
  self._out_pos, self._out_len = 0, 0
  if handle then
    local code = pty.close(handle, CLOSE_GRACE_MS)
    if code then self._exit_code = code end
  end
end

-- Input -------------------------------------------------------------------------

local function flush(self)
  local handle = self._pty
  if handle == nil or handle.fd < 0 then
    self._out_pos, self._out_len = 0, 0
    return
  end
  while self._out_pos < self._out_len do
    local n = pty.write(handle.fd, self._out, self._out_pos, self._out_len - self._out_pos)
    if n == 0 then return end
    if n < 0 then break end
    self._out_pos = self._out_pos + n
  end
  self._out_pos, self._out_len = 0, 0
end

-- Room for `count` more bytes that wait for the child, or false.
local function reserve(self, count)
  local needed = self._out_len + count
  if needed <= self._out_cap then return true end
  if needed > MAX_OUTPUT then return false end
  local cap = self._out_cap
  while cap < needed do cap = cap * 2 end
  local grown = ffi.new("uint8_t[?]", cap)
  ffi.copy(grown, self._out, self._out_len)
  self._out, self._out_cap = grown, cap
  return true
end

-- Sends bytes to the program as if they were typed. Returns false if it has ended or
-- doesn't read its input.
function Terminal:write(str)
  if type(str) ~= "string" then error(WHERE .. ": write expects a string", 2) end
  if not self:is_alive() then return false end
  if #str == 0 then return true end
  flush(self)
  if not reserve(self, #str) then return false end
  ffi.copy(self._out + self._out_len, str, #str)
  self._out_len = self._out_len + #str
  flush(self)
  return true
end

local CSI_LETTERS = {
  up = "A", down = "B", right = "C", left = "D", home = "H", ["end"] = "F",
  f1 = "P", f2 = "Q", f3 = "R", f4 = "S",
}
local CSI_NUMBERS = {
  insert = 2, delete = 3, pageup = 5, pagedown = 6, f5 = 15, f6 = 17, f7 = 18, f8 = 19,
  f9 = 20, f10 = 21, f11 = 23, f12 = 24,
}
local PLAIN = { enter = "\r", tab = "\t", backspace = "\127", esc = "\27" }
local ALIASES = {
  ["return"] = "enter", escape = "esc", space = " ", page_up = "pageup", page_down = "pagedown",
  kp_0 = "0", kp_1 = "1", kp_2 = "2", kp_3 = "3", kp_4 = "4", kp_5 = "5", kp_6 = "6",
  kp_7 = "7", kp_8 = "8", kp_9 = "9", kp_decimal = ".", kp_divide = "/", kp_multiply = "*",
  kp_subtract = "-", kp_add = "+", kp_equal = "=", kp_separator = ",", kp_enter = "enter",
  kp_left = "left", kp_right = "right", kp_up = "up", kp_down = "down", kp_home = "home",
  kp_end = "end", kp_pageup = "pageup", kp_pagedown = "pagedown", kp_insert = "insert",
  kp_delete = "delete",
}
local CONTROLS = {
  [" "] = "\0", ["@"] = "\0", ["2"] = "\0", ["["] = "\27", ["3"] = "\27", ["\\"] = "\28",
  ["4"] = "\28", ["]"] = "\29", ["5"] = "\29", ["^"] = "\30", ["6"] = "\30", ["_"] = "\31",
  ["/"] = "\31", ["7"] = "\31", ["?"] = "\127", ["8"] = "\127",
}

local function printable(key)
  local cp, next_i = cell.decode_utf8(key, 1)
  return cp ~= nil and next_i == #key + 1 and cp >= 32 and (cp < 127 or cp >= 160)
    and (cp ~= 0xFFFD or #key == 3)
end

-- The bytes xterm sends for a key, or nil.
local function encode_key(key, mods, app_cursor)
  if type(key) ~= "string" then return nil end
  key = ALIASES[key] or key
  local ctrl, alt, shift = false, false, false
  if type(mods) == "table" then
    if mods.super then return nil end
    ctrl, alt, shift = mods.ctrl, mods.alt, mods.shift
  end
  local modifier = 1 + (shift and 1 or 0) + (alt and 2 or 0) + (ctrl and 4 or 0)

  local letter = CSI_LETTERS[key]
  if letter then
    if modifier > 1 then return "\27[1;" .. modifier .. letter end
    local ss3 = letter >= "P" or app_cursor
    return (ss3 and "\27O" or "\27[") .. letter
  end
  local number = CSI_NUMBERS[key]
  if number then
    return "\27[" .. number .. (modifier > 1 and ";" .. modifier or "") .. "~"
  end
  if key == "backtab" or (key == "tab" and shift) then return "\27[Z" end

  local bytes = PLAIN[key]
  if bytes then
    if key == "backspace" and ctrl then bytes = "\8" end
  elseif not printable(key) then
    return nil
  elseif ctrl then
    local b = key:lower():byte()
    if #key == 1 and b >= 97 and b <= 122 then
      bytes = string.char(b - 96)
    else
      bytes = CONTROLS[key]
      if bytes == nil then return nil end
    end
  else
    bytes = key
  end
  if alt then return "\27" .. bytes end
  return bytes
end

-- Takes the arguments of keypressed. Returns false for a key that has no encoding or
-- when the program has ended.
function Terminal:send_key(key, mods)
  local bytes = encode_key(key, mods, self._screen.app_cursor)
  if bytes == nil then return false end
  return self:write(bytes)
end

-- Like send_key, but Shift+PageUp and Shift+PageDown scroll, and any other key returns
-- to the newest output.
function Terminal:handle_key(key, mods)
  key = from_love(key)
  if type(mods) == "table" and mods.shift and not (mods.ctrl or mods.alt or mods.super) then
    local page = self._screen.rows - 1
    if page < 1 then page = 1 end
    if key == "pageup" then
      self._screen:scroll(page)
      return true
    elseif key == "pagedown" then
      self._screen:scroll(-page)
      return true
    end
  end
  if not self:send_key(key, mods) then return false end
  self._screen:scroll_to_bottom()
  return true
end

-- Passes a paste on to the program, marked as one if it asked for that.
function Terminal:handle_paste(text)
  if type(text) ~= "string" then return false end
  text = Sanitize.text(text, true):gsub("\n", "\r")
  if self._screen.bracketed_paste then text = "\27[200~" .. text .. "\27[201~" end
  if not self:write(text) then return false end
  self._screen:scroll_to_bottom()
  return true
end

-- Full-screen programs have no scrollback and get arrow keys instead, as in xterm.
function Terminal:handle_wheel(_, dy)
  if not Options.is_finite(dy) or dy == 0 then return false end
  if not self._screen.alt_active then return self._screen:scroll(dy * WHEEL_LINES) end
  local key = dy > 0 and "up" or "down"
  local sent = false
  for _ = 1, WHEEL_LINES do sent = self:send_key(key) or sent end
  return sent
end

function Terminal:handle_mouse(x, y, button)
  button = button_name(button)
  local screen, bar = self._screen, self._bar
  if self._bar_rect.height <= 0 or not bar:handle_mouse(x, y, button) then return false end
  screen:scroll(bar:max_offset() - bar:offset() - screen:scroll_offset())
  bar:handle_release()
  return true
end

function Terminal:set_focused(focused)
  self._focused = focused and true or false
  return self
end

function Terminal:is_focused()
  return self._focused
end

-- Output ------------------------------------------------------------------------

-- Puts bytes on the screen as if the program had written them.
function Terminal:feed(data, len)
  self._screen:feed(data, len)
  return self
end

-- Reads what the program has written, without waiting. Call it in update. Returns the
-- number of bytes, at most max_read_bytes.
function Terminal:poll()
  pty.drain()
  local handle = self._pty
  if handle == nil or handle.fd < 0 then return 0 end
  -- Checked before reading, so that everything written before the exit is read below.
  self:is_alive()
  if self._out_len > 0 then flush(self) end

  local screen, buf, fd = self._screen, self._in, handle.fd
  local total, max = 0, self._max_read
  local deadline = monotonic_sec() + POLL_BUDGET_SEC
  while total < max do
    local want = max - total
    if want > READ_CHUNK then want = READ_CHUNK end
    local n = pty.read(fd, buf, want)
    if n <= 0 then
      if n < 0 and handle.pid <= 0 then pty.close_fd(handle) end
      break
    end
    screen:_feed_bytes(buf, n)
    total = total + n
    if monotonic_sec() >= deadline then break end
  end

  local count = screen:reply_length()
  if count > 0 then
    if handle.pid > 0 and reserve(self, count) then
      local out, at, reply = self._out, self._out_len, screen._reply
      for i = 0, count - 1 do out[at + i] = reply[i] end
      self._out_len = at + count
      flush(self)
    end
    screen:clear_reply()
  end
  return total
end

-- Sets the size of the screen and tells the program. Drawing does this as well.
function Terminal:resize(cols, rows)
  local screen = self._screen
  screen:resize(cols, rows)
  local handle = self._pty
  if handle ~= nil and handle.fd >= 0 then pty.resize(handle.fd, screen.cols, screen.rows) end
  return self
end

function Terminal:size()
  return self._screen.cols, self._screen.rows
end

-- Towards older lines if delta is positive.
function Terminal:scroll(delta)
  return self._screen:scroll(delta)
end

function Terminal:scroll_to_bottom()
  return self._screen:scroll_to_bottom()
end

function Terminal:screen()
  return self._screen
end

function Terminal:render(frame, rect)
  self._bar_rect.height = 0
  if type(rect) ~= "table" then return false end
  local buffer, inner = frame.buffer, self._inner
  if self._block then
    self._block:render(frame, rect)
    self._block:inner(rect, inner)
  else
    inner.x, inner.y = Common.to_int(rect.x, 1), Common.to_int(rect.y, 1)
    inner.width = Common.non_negative(rect.width)
    inner.height = Common.non_negative(rect.height)
  end
  if inner.width <= 0 or inner.height <= 0 then return false end

  -- The column of the scrollbar is always reserved, as the program would have to redraw
  -- everything if the bar came and went.
  local has_bar = self._show_scrollbar and inner.width >= 2
  local bar_x = inner.x + inner.width - 1
  if has_bar then inner.width = inner.width - 1 end

  local screen = self._screen
  if screen.cols ~= inner.width or screen.rows ~= inner.height then
    -- The screen has a maximum size.
    local cols, rows = screen.cols, screen.rows
    screen:resize(inner.width, inner.height)
    if screen.cols ~= cols or screen.rows ~= rows then
      self:resize(screen.cols, screen.rows)
    end
  end
  self._view.focused = self._focused and self:is_alive()
  screen:render(buffer, inner, self._view)

  if has_bar then
    local fg, bg, attrs = Common.style_parts(self._style)
    buffer:fill(bar_x, inner.y, bar_x, inner.y + inner.height - 1, fg, bg, attrs)
    local history = screen:scrollback_count()
    if history > 0 then
      local bar_rect = self._bar_rect
      bar_rect.x, bar_rect.y, bar_rect.height = bar_x, inner.y, inner.height
      self._bar:_update(history + screen.rows, screen.rows, history - screen:scroll_offset())
      self._bar:render(frame, bar_rect)
    end
  end
  return true
end

Terminal.Terminal = Terminal
return Terminal
