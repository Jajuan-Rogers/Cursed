local ffi = require("ffi")
local function source_dir_of(path)
  local i = #path
  while i > 0 do
    local b = string.byte(path, i)
    if b == 47 or b == 92 then return string.sub(path, 1, i - 1) end
    i = i - 1
  end
  return nil
end

local bit = require("bit")
local band, bor = bit.band, bit.bor

local function load_core(short_name, relative_path)
  local full_name = "src.core." .. short_name
  local alt_name = "core." .. short_name
  local loaded = package.loaded[full_name]
  if loaded and loaded ~= true then return loaded end
  loaded = package.loaded[alt_name]
  if loaded and loaded ~= true then return loaded end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source_dir_of(source)
  if dir then
    local loader, err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded["src.core." .. short_name] = mod
      package.loaded["core." .. short_name] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.core." .. short_name)
end

local function load_relative(full_name, alt_name, relative_path)
  local loaded = package.loaded[full_name]
  if loaded and loaded ~= true then return loaded end
  loaded = package.loaded[alt_name]
  if loaded and loaded ~= true then return loaded end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source_dir_of(source)
  if dir then
    local loader, err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      package.loaded[alt_name] = mod
      return mod
    end
    error(err, 0)
  end
  return require(full_name)
end

local cell = load_core("cell", "cell.lua")
local palette = cell.palette or load_core("palette", "palette.lua")
local Markup = load_core("markup", "markup.lua")
local OutBuf = load_core("outbuf", "outbuf.lua")
local posix = load_relative("src.ffi.posix", "ffi.posix", "../ffi/posix.lua")
local Color = cell.Color
local Style = cell.Style
local byte = string.byte

local unpack = table.unpack or unpack

local function pack(...)
  return { n = select("#", ...), ... }
end

local function get_env(env, name)
  if type(env) == "table" then return env[name] end
  return os.getenv(name)
end

local function text_width(str)
  if type(str) ~= "string" or #str == 0 then return 0 end
  local width = 0
  local i = 1
  local len = #str
  while i <= len do
    local cp, next_i = cell.decode_utf8(str, i)
    if not cp then break end
    if not next_i or next_i <= i then next_i = i + 1 end
    width = width + cell.char_width(cp)
    i = next_i
  end
  return width
end

local function contains(haystack, needle)
  if type(haystack) ~= "string" or #haystack == 0 then return false end
  return string.find(haystack, needle, 1, true) ~= nil
end

local function resolve_color(value)
  if value == nil then return 0 end
  if type(value) == "number" then return value end
  if type(value) == "string" then
    if value == "default" or value == "none" then return 0 end
    local packed = palette.lookup(value)
    if packed ~= nil then return packed end
  end
  return 0
end

local function resolve_attrs(value)
  if value == nil then return 0 end
  if type(value) == "number" then return band(value, 0xFFFF) end
  if type(value) == "string" then
    return Style.attrs(value)
  end
  return 0
end

local function extract_style(style, fg, bg, attrs)
  if style == nil then return fg or 0, bg or 0, attrs or 0 end
  if type(style) == "number" then return style, bg or 0, attrs or 0 end
  if type(style) == "string" then return resolve_color(style), bg or 0, attrs or 0 end
  if type(style) == "table" then
    local sfg = style.fg
    if sfg == nil then sfg = style.foreground end
    local sbg = style.bg
    if sbg == nil then sbg = style.background end
    local sattrs = style.attrs
    if sattrs == nil then sattrs = style.attr end
    if sfg ~= nil then fg = resolve_color(sfg) end
    if sbg ~= nil then bg = resolve_color(sbg) end
    if sattrs ~= nil then attrs = resolve_attrs(sattrs) end
  end
  return fg or 0, bg or 0, attrs or 0
end

local function write_all_fd(fd, ptr, len)
  local written = 0
  while written < len do
    local n, err, e = posix.write(fd, ptr + written, len - written)
    if n then
      if n <= 0 then return nil, "write returned 0" end
      written = written + n
    elseif e == posix.EINTR then
      -- retry
    elseif e == posix.EAGAIN or e == posix.EWOULDBLOCK then
      return nil, "write would block"
    else
      return nil, err
    end
  end
  return true
end

local function append_sgr_color(out, is_fg, color, system)
  if color == 0 then return end
  if system == "truecolor" then
    if band(color, Color.FLAG_RGB) ~= 0 then
      out:append_literal(is_fg and ";38;2;" or ";48;2;")
      out:append_uint(band(bit.rshift(color, 16), 0xFF))
      out:append_byte(59)
      out:append_uint(band(bit.rshift(color, 8), 0xFF))
      out:append_byte(59)
      out:append_uint(band(color, 0xFF))
    elseif band(color, Color.FLAG_256) ~= 0 then
      out:append_literal(is_fg and ";38;5;" or ";48;5;")
      out:append_uint(band(color, 0xFF))
    end
  elseif system == "256" then
    local idx
    if band(color, Color.FLAG_RGB) ~= 0 then
      idx = Color.to_ansi256(color)
    elseif band(color, Color.FLAG_256) ~= 0 then
      idx = band(color, 0xFF)
    end
    if idx ~= nil then
      out:append_literal(is_fg and ";38;5;" or ";48;5;")
      out:append_uint(idx)
    end
  elseif system == "16" then
    local idx
    if band(color, Color.FLAG_RGB) ~= 0 then
      idx = Color.to_ansi16(color)
    elseif band(color, Color.FLAG_256) ~= 0 then
      local raw = band(color, 0xFF)
      if raw < 16 then idx = raw else idx = Color.to_ansi16(color) end
    end
    if idx ~= nil then
      if is_fg then
        if idx < 8 then
          out:append_byte(59)
          out:append_uint(30 + idx)
        else
          out:append_byte(59)
          out:append_uint(90 + idx - 8)
        end
      else
        if idx < 8 then
          out:append_byte(59)
          out:append_uint(40 + idx)
        else
          out:append_byte(59)
          out:append_uint(100 + idx - 8)
        end
      end
    end
  end
end

local function append_style(out, fg, bg, attrs, system)
  if system == "none" then return false end
  if fg == 0 and bg == 0 and attrs == 0 then return false end
  out:append_literal("\x1b[0")
  if band(attrs, Style.BOLD) ~= 0 then out:append_literal(";1") end
  if band(attrs, Style.DIM) ~= 0 then out:append_literal(";2") end
  if band(attrs, Style.ITALIC) ~= 0 then out:append_literal(";3") end
  if band(attrs, Style.UNDERLINE) ~= 0 then out:append_literal(";4") end
  if band(attrs, Style.BLINK) ~= 0 then out:append_literal(";5") end
  if band(attrs, Style.REVERSE) ~= 0 then out:append_literal(";7") end
  if band(attrs, Style.STRIKETHROUGH) ~= 0 then out:append_literal(";9") end
  append_sgr_color(out, true, fg, system)
  append_sgr_color(out, false, bg, system)
  out:append_byte(109)
  return true
end

local signal_watcher_factory = nil

local function create_linux_watcher()
  local mask = ffi.new("sigset_t[1]")
  local old = ffi.new("sigset_t[1]")
  local ok = posix.sigemptyset(mask)
  if not ok then return nil end
  -- SIGINT keeps its default action: a blocked Ctrl+C would only be noticed at
  -- the next update, however long the caller's work takes.
  posix.sigaddset(mask, posix.SIGWINCH)
  posix.sigaddset(mask, posix.SIGTERM)
  local blocked, block_err = posix.sigprocmask(posix.SIG_BLOCK, mask, old)
  if not blocked then return nil, block_err end
  local sfd, sfd_err = posix.signalfd(
    -1, mask, bor(posix.SFD_NONBLOCK, posix.SFD_CLOEXEC)
  )
  if not sfd then
    posix.sigprocmask(posix.SIG_SETMASK, old, nil)
    return nil, sfd_err
  end
  local watcher = {
    fd = sfd,
    old_mask = old,
    info = ffi.new("struct signalfd_siginfo[1]"),
    info_size = ffi.sizeof("struct signalfd_siginfo"),
    pfd = ffi.new("struct pollfd[1]"),
    closed = false,
  }
  function watcher:poll(timeout_ms)
    if self.closed then return nil end
    local pfd = self.pfd
    pfd[0].fd = self.fd
    pfd[0].events = posix.POLLIN
    pfd[0].revents = 0
    local result, err, e = posix.poll(pfd, 1, timeout_ms or 0)
    if not result then
      if e == posix.EINTR then return nil end
      return nil
    end
    if result == 0 then return nil end
    if band(tonumber(pfd[0].revents) or 0, posix.POLLIN) == 0 then
      return nil
    end
    local term_signal = nil
    local saw_winch = nil
    while true do
      local n, read_err, read_e = posix.read(self.fd, self.info, self.info_size)
      if not n then break end
      if n <= 0 then break end
      local signo = tonumber(self.info[0].ssi_signo) or 0
      if signo == posix.SIGINT or signo == posix.SIGTERM then
        term_signal = signo
      elseif signo == posix.SIGWINCH then
        saw_winch = signo
      end
    end
    return term_signal or saw_winch
  end
  function watcher:close()
    if self.closed then return true end
    self.closed = true
    if self.fd then
      posix.close(self.fd)
      self.fd = nil
    end
    if self.old_mask then
      posix.sigprocmask(posix.SIG_SETMASK, self.old_mask, nil)
      self.old_mask = nil
    end
    return true
  end
  return watcher
end

local function append_sanitized_ptr(out, ptr, len, allow_nl_tab)
  if len == nil or len <= 0 then return out.pos end
  out:ensure(len)
  local buf = out.buf
  local pos = out.pos
  local i = 0
  while i < len do
    local b = ptr[i]
    if b < 0x80 then
      if (b >= 0x20 and b ~= 0x7F) or (allow_nl_tab and (b == 10 or b == 9)) then
        buf[pos] = b
        pos = pos + 1
      end
      i = i + 1
    elseif b == 0xC2 and i + 1 < len then
      local b2 = ptr[i + 1]
      if b2 >= 0x80 and b2 <= 0x9F then
        i = i + 2
      elseif b2 >= 0xA0 and b2 <= 0xBF then
        buf[pos] = b
        buf[pos + 1] = b2
        pos = pos + 2
        i = i + 2
      else
        i = i + 1
      end
    elseif b >= 0xC3 and b <= 0xDF and i + 1 < len then
      local b2 = ptr[i + 1]
      if b2 >= 0x80 and b2 <= 0xBF then
        buf[pos] = b
        buf[pos + 1] = b2
        pos = pos + 2
        i = i + 2
      else
        i = i + 1
      end
    elseif b >= 0xE0 and b <= 0xEF and i + 2 < len then
      local b2 = ptr[i + 1]
      local b3 = ptr[i + 2]
      if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
        buf[pos] = b
        buf[pos + 1] = b2
        buf[pos + 2] = b3
        pos = pos + 3
        i = i + 3
      else
        i = i + 1
      end
    elseif b >= 0xF0 and b <= 0xF4 and i + 3 < len then
      local b2 = ptr[i + 1]
      local b3 = ptr[i + 2]
      local b4 = ptr[i + 3]
      if b2 >= 0x80 and b2 <= 0xBF
        and b3 >= 0x80 and b3 <= 0xBF
        and b4 >= 0x80 and b4 <= 0xBF then
        buf[pos] = b
        buf[pos + 1] = b2
        buf[pos + 2] = b3
        buf[pos + 3] = b4
        pos = pos + 4
        i = i + 4
      else
        i = i + 1
      end
    else
      i = i + 1
    end
  end
  out.pos = pos
  out.len = pos
  return pos
end

local function append_sanitized_str(out, text, allow_nl_tab, allow_ansi)
  if type(text) ~= "string" or #text == 0 then return out.pos end
  if allow_ansi then return out:append_literal(text) end
  return append_sanitized_ptr(out, ffi.cast("const uint8_t *", text), #text, allow_nl_tab)
end

local function append_sanitized_slice(out, text, start_i, end_i, allow_nl_tab, allow_ansi)
  if type(text) ~= "string" or #text == 0 then return out.pos end
  if allow_ansi then return out:append_string_slice(text, start_i, end_i) end
  local len = #text
  if start_i == nil then start_i = 1 end
  if end_i == nil then end_i = len end
  if start_i < 1 then start_i = 1 end
  if end_i > len then end_i = len end
  local slice_len = end_i - start_i + 1
  if slice_len <= 0 then return out.pos end
  local ptr = ffi.cast("const uint8_t *", text) + (start_i - 1)
  return append_sanitized_ptr(out, ptr, slice_len, allow_nl_tab)
end

local function sanitized_text_width(str, allow_ansi)
  if allow_ansi then return text_width(str) end
  if type(str) ~= "string" or #str == 0 then return 0 end
  local width = 0
  local i = 1
  local len = #str
  while i <= len do
    local b = byte(str, i)
    if b < 0x20 or b == 0x7F then
      i = i + 1
    elseif b < 0x80 then
      width = width + 1
      i = i + 1
    else
      local cp, next_i = cell.decode_utf8(str, i)
      if not cp then break end
      if not next_i or next_i <= i then next_i = i + 1 end
      if cp == 0xFFFD then
        -- Raw C1 or invalid UTF-8 bytes are skipped during sanitization.
      elseif cp >= 0x20 and not (cp >= 0x7F and cp < 0xA0) then
        width = width + cell.char_width(cp)
      end
      i = next_i
    end
  end
  return width
end

local function create_osx_watcher()
  local C = posix.C
  local raw = C.kqueue()
  local kq = tonumber(raw)
  if not kq or kq == -1 then return nil end
  local signals = { posix.SIGTERM, posix.SIGWINCH }
  local previous = {}
  local changes = ffi.new("struct kevent[1]")
  for i = 1, #signals do
    local sig = signals[i]
    previous[i] = C.signal(sig, ffi.cast("void *", 1))
    local change = changes[0]
    change.ident = ffi.cast("uintptr_t", sig)
    change.filter = posix.EVFILT_SIGNAL
    change.flags = bor(posix.EV_ADD, posix.EV_ENABLE, posix.EV_CLEAR)
    change.fflags = 0
    change.data = 0
    change.udata = nil
    local rc = tonumber(C.kevent(kq, changes, 1, nil, 0, nil))
    if rc == -1 then
      for j = 1, i do
        local prev = previous[j]
        if prev ~= nil then
          C.signal(signals[j], prev)
        else
          C.signal(signals[j], nil)
        end
      end
      C.close(kq)
      return nil
    end
  end
  local watcher = {
    kq = kq,
    signals = signals,
    previous = previous,
    events = ffi.new("struct kevent[2]"),
    ts = ffi.new("struct timespec[1]"),
    closed = false,
  }
  function watcher:poll(timeout_ms)
    if self.closed then return nil end
    local ms = tonumber(timeout_ms) or 0
    if ms < 0 then ms = 0 end
    local ts = self.ts
    ts[0].tv_sec = math.floor(ms / 1000)
    ts[0].tv_nsec = (ms % 1000) * 1000000
    local n = tonumber(C.kevent(self.kq, nil, 0, self.events, 2, ts))
    if not n or n <= 0 then return nil end
    local term_signal = nil
    local saw_winch = nil
    for i = 0, n - 1 do
      local ev = self.events[i]
      if tonumber(ev.filter) == posix.EVFILT_SIGNAL then
        local signo = tonumber(ev.ident) or 0
        if signo == posix.SIGINT or signo == posix.SIGTERM then
          term_signal = signo
        elseif signo == posix.SIGWINCH then
          saw_winch = signo
        end
      end
    end
    return term_signal or saw_winch
  end
  function watcher:close()
    if self.closed then return true end
    self.closed = true
    if self.kq and self.kq >= 0 then
      C.close(self.kq)
      self.kq = -1
    end
    for i = 1, #self.signals do
      local prev = self.previous[i]
      if prev ~= nil then
        C.signal(self.signals[i], prev)
      else
        C.signal(self.signals[i], nil)
      end
    end
    return true
  end
  return watcher
end

local function create_signal_watcher()
  if posix.platform == "linux" then
    return create_linux_watcher()
  elseif posix.platform == "osx" then
    return create_osx_watcher()
  end
  return nil
end

local Console = {}
Console.__index = Console

local COLOR_ALIASES = {
  truecolor = "truecolor",
  ["24bit"] = "truecolor",
  rgb = "truecolor",
  ["256"] = "256",
  ansi256 = "256",
  ["16"] = "16",
  ansi16 = "16",
  standard = "16",
  none = "none",
  plain = "none",
  auto = "auto",
}

local function resolve_color_system(opts, fd, env)
  local requested = opts.color_system or opts.colors or "auto"
  if type(requested) == "string" then
    local mapped = COLOR_ALIASES[requested]
    if mapped then requested = mapped end
  end
  local term = opts.term
  if term == nil then term = get_env(env, "TERM") or "" end
  local colorterm = opts.colorterm
  if colorterm == nil then colorterm = get_env(env, "COLORTERM") or "" end
  local no_color = opts.no_color
  if no_color == nil then
    no_color = get_env(env, "NO_COLOR") ~= nil
  end
  local real_tty = opts.write_fn == nil and posix.isatty(fd) == true
  local is_tty
  if opts.is_tty ~= nil then
    is_tty = opts.is_tty ~= false
  else
    is_tty = real_tty
  end
  local explicit = requested ~= nil and requested ~= "auto"
  if explicit and requested ~= "none" and term ~= "dumb" then
    if opts.is_tty == nil then is_tty = true end
  end
  if requested == "auto" then
    if no_color or term == "dumb" or not is_tty then
      requested = "none"
    elseif contains(colorterm, "truecolor") or contains(colorterm, "24bit") then
      requested = "truecolor"
    elseif contains(term, "256color") or contains(term, "direct") then
      requested = "256"
    else
      requested = "16"
    end
  elseif requested ~= "truecolor" and requested ~= "256"
    and requested ~= "16" and requested ~= "none" then
    requested = "none"
  end
  return requested, real_tty, is_tty, term, colorterm, no_color
end

function Console.new(opts)
  opts = opts or {}
  local fd = tonumber(opts.fd or opts.fd_out or 1) or 1
  local env = opts.env
  local system, real_tty, is_tty, term, colorterm, no_color =
    resolve_color_system(opts, fd, env)
  local escapes_ok = is_tty and term ~= "dumb"
  local sync_output
  if opts.sync_output ~= nil then
    sync_output = opts.sync_output ~= false
  else
    sync_output = escapes_ok and system ~= "none"
  end
  local self = setmetatable({
    fd = fd,
    write_fn = opts.write_fn,
    color_system = system,
    colors = system,
    real_tty = real_tty,
    is_tty = is_tty,
    escapes_ok = escapes_ok,
    sync_output = sync_output,
    allow_ansi = opts.allow_ansi == true,
    term = term,
    colorterm = colorterm,
    no_color = no_color,
    output_width = tonumber(opts.width or opts.cols),
    output_height = tonumber(opts.height or opts.rows),
    out = OutBuf.new(opts.buffer_size or 1024),
    _spans = {},
    _winsize = ffi.new("struct winsize[1]"),
    _inline_opts = opts.inline or {},
  }, Console)
  return self
end

function Console:get_size()
  local rows = self.output_height
  local cols = self.output_width
  if rows ~= nil and cols ~= nil then return rows, cols end
  local ws = self._winsize
  local ok = false
  if self.is_tty then
    ok = posix.ioctl(self.fd, posix.TIOCGWINSZ, ffi.cast("void *", ws))
  end
  if ok then
    local r = tonumber(ws[0].ws_row) or 0
    local c = tonumber(ws[0].ws_col) or 0
    if rows == nil and r > 0 then rows = r end
    if cols == nil and c > 0 then cols = c end
  end
  if rows == nil then rows = 24 end
  if cols == nil then cols = 80 end
  return rows, cols
end

function Console:get_width()
  local _, cols = self:get_size()
  return cols
end

function Console:_flush_out(out)
  local len = out.pos
  if len <= 0 then return true end
  if type(self.write_fn) == "function" then
    local result, err = self.write_fn(out.buf, len)
    if result == nil and err ~= nil then return nil, err end
    return true
  end
  return write_all_fd(self.fd, out.buf, len)
end

function Console:_write_styled_literal(text, fg, bg, attrs)
  local out = self.out
  out:reset()
  local styled = append_style(out, fg, bg, attrs, self.color_system)
  append_sanitized_str(out, text, true, self.allow_ansi)
  if styled then out:append_literal("\x1b[0m") end
  out:append_byte(10)
  return self:_flush_out(out)
end

function Console:_write_spans(source, spans, count)
  local out = self.out
  out:reset()
  local system = self.color_system
  local allow_ansi = self.allow_ansi
  local prev_fg, prev_bg, prev_attrs = 0, 0, 0
  local any_style = false

  for i = 1, count do
    local span = spans[i]
    if type(span) == "table" then
      local fg = span.fg or 0
      local bg = span.bg or 0
      local attrs = span.attrs or 0
      if type(fg) == "string" then fg = resolve_color(fg) end
      if type(bg) == "string" then bg = resolve_color(bg) end
      if type(attrs) == "string" then attrs = resolve_attrs(attrs) end
      if span.style then fg, bg, attrs = extract_style(span.style, fg, bg, attrs) end
      if system ~= "none" and (fg ~= prev_fg or bg ~= prev_bg or attrs ~= prev_attrs) then
        if fg ~= 0 or bg ~= 0 or attrs ~= 0 then
          append_style(out, fg, bg, attrs, system)
          any_style = true
        elseif any_style then
          out:append_literal("\x1b[0m")
        end
        prev_fg, prev_bg, prev_attrs = fg, bg, attrs
      end
      local text = span.text
      if type(text) == "string" then
        append_sanitized_str(out, text, true, allow_ansi)
      elseif type(source) == "string" and span.start_byte and span.end_byte then
        append_sanitized_slice(out, source, span.start_byte, span.end_byte, true, allow_ansi)
      end
    end
  end
  if any_style then out:append_literal("\x1b[0m") end
  out:append_byte(10)
  return self:_flush_out(out)
end

function Console:print(...)
  local nargs = select("#", ...)
  if nargs == 0 then
    self.out:reset()
    self.out:append_byte(10)
    return self:_flush_out(self.out)
  end
  local a = select(1, ...)
  if type(a) == "string" then
    local b = select(2, ...)
    if nargs >= 2 and type(b) == "table"
      and (b.spans ~= nil or (b[1] ~= nil and b.fg == nil and b.bg == nil
        and b.attrs == nil and b.style == nil and b.text == nil)) then
      local source = b.source
      local spans = b
      local count = b.count
      if b.spans ~= nil then
        spans = b.spans
        source = b.source or a
        count = b.count or spans.count or #spans
      else
        if source == nil then source = a end
        count = count or #spans
      end
      return self:_write_spans(source, spans, count)
    end
    if nargs >= 2 then
      local fg, bg, attrs = 0, 0, 0
      if type(b) == "table" then
        fg, bg, attrs = extract_style(b)
      else
        fg = resolve_color(b)
        bg = resolve_color(select(3, ...))
        attrs = resolve_attrs(select(4, ...))
      end
      return self:_write_styled_literal(a, fg, bg, attrs)
    end
    local count = Markup.parse(a, self._spans)
    return self:_write_spans(a, self._spans, count)
  end

  if type(a) == "table" then
    local source = select(2, ...)
    if type(source) ~= "string" then source = nil end
    if a.spans ~= nil then
      local spans = a.spans
      if source == nil then source = a.source end
      if source == nil then source = a.text end
      return self:_write_spans(source, spans, a.count or spans.count or #spans)
    end
    if a.text ~= nil and type(a.text) == "string" then
      local fg, bg, attrs = extract_style(a)
      return self:_write_styled_literal(a.text, fg, bg, attrs)
    end
    if a[1] ~= nil or a.source ~= nil then
      if source == nil then source = a.source end
      return self:_write_spans(source, a, a.count or #a)
    end
    local fg, bg, attrs = extract_style(a)
    self.out:reset()
    if append_style(self.out, fg, bg, attrs, self.color_system) then
      self.out:append_literal("\x1b[0m")
    end
    self.out:append_byte(10)
    return self:_flush_out(self.out)
  end

  if type(a) == "number" then
    self.out:reset()
    self.out:append_uint(a)
    self.out:append_byte(10)
    return self:_flush_out(self.out)
  end
  return true
end

function Console:write(...)
  local nargs = select("#", ...)
  if nargs == 0 then return true end
  local text = select(1, ...)
  if type(text) ~= "string" then text = "" end
  self.out:reset()
  append_sanitized_str(self.out, text, true, self.allow_ansi)
  return self:_flush_out(self.out)
end

function Console:rule(title, style)
  local _, cols = self:get_size()
  if cols == nil or cols < 1 then cols = 80 end
  cols = math.floor(cols)
  local out = self.out
  out:reset()
  local fg, bg, attrs = extract_style(style)
  local styled = append_style(out, fg, bg, attrs, self.color_system)
  local dash = (self.color_system == "none" or not self.escapes_ok) and "-" or "─"
  local allow_ansi = self.allow_ansi
  if type(title) ~= "string" or #title == 0 then
    for _ = 1, cols do out:append_literal(dash) end
  else
    local tw = sanitized_text_width(title, allow_ansi)
    if cols >= tw + 2 then
      local left = math.floor((cols - tw - 2) / 2)
      if left < 0 then left = 0 end
      local right = cols - left - tw - 2
      if right < 0 then right = 0 end
      for _ = 1, left do out:append_literal(dash) end
      out:append_byte(32)
      append_sanitized_str(out, title, false, allow_ansi)
      out:append_byte(32)
      for _ = 1, right do out:append_literal(dash) end
    else
      append_sanitized_str(out, title, false, allow_ansi)
    end
  end
  if styled then out:append_literal("\x1b[0m") end
  out:append_byte(10)
  return self:_flush_out(out)
end

local InlineRegion = {}
InlineRegion.__index = InlineRegion

local function is_outbuf_like(value)
  return type(value) == "table" and value.buf ~= nil and value.pos ~= nil
end

local function normalize_lines(lines, out_lines)
  local count = 0
  if lines == nil then return 0 end
  if type(lines) == "string" then
    if #lines > 0 then
      out_lines[1] = lines
      count = 1
    end
    return count
  end
  if is_outbuf_like(lines) then
    out_lines[1] = lines
    return 1
  end
  if type(lines) == "table" then
    if lines.text ~= nil and lines[1] == nil then
      out_lines[1] = lines
      return 1
    end
    local n = tonumber(lines.count) or #lines
    for i = 1, n do
      local item = lines[i]
      if item ~= nil then
        count = count + 1
        out_lines[count] = item
      end
    end
    return count
  end
  return 0
end

local function write_inline_item(out, item, allow_ansi)
  if type(item) == "string" then
    append_sanitized_str(out, item, false, allow_ansi)
  elseif is_outbuf_like(item) then
    if allow_ansi then
      out:append_bytes(item.buf, item.pos)
    else
      append_sanitized_ptr(out, item.buf, item.pos, false)
    end
  elseif type(item) == "table" then
    if is_outbuf_like(item) then
      if allow_ansi then
        out:append_bytes(item.buf, item.pos)
      else
        append_sanitized_ptr(out, item.buf, item.pos, false)
      end
    elseif type(item.text) == "string" then
      append_sanitized_str(out, item.text, false, allow_ansi)
    elseif type(item.buf) == "cdata" and type(item.len) == "number" then
      if allow_ansi then
        out:append_bytes(item.buf, item.len)
      else
        append_sanitized_ptr(out, item.buf, item.len, false)
      end
    end
  elseif type(item) == "number" then
    out:append_uint(item)
  end
end

-- Write a single inline item, wrapping long plain text at `cols` display
-- columns (Unicode width) so it never bleeds past the right edge, and emitting
-- a single row for raw buffers/ANSI text. Returns the number of physical rows
-- written (each row already framed with \r, \x1b[K and a trailing newline).
local function write_item_rows(out, item, allow_ansi, cols)
  if cols <= 0 then cols = 1 end
  if type(item) == "number" then
    out:append_byte(13)
    out:append_uint(item)
    out:append_literal("\x1b[K")
    out:append_byte(10)
    return 1
  end

  local text = nil
  local buf, buf_len = nil, 0
  if type(item) == "string" then
    text = item
  elseif is_outbuf_like(item) then
    buf, buf_len = item.buf, item.pos
  elseif type(item) == "table" then
    if is_outbuf_like(item) then
      buf, buf_len = item.buf, item.pos
    elseif type(item.text) == "string" then
      text = item.text
    elseif type(item.buf) == "cdata" and type(item.len) == "number" then
      buf, buf_len = item.buf, item.len
    end
  end

  if buf then
    out:append_byte(13)
    if allow_ansi then
      out:append_bytes(buf, buf_len)
    else
      append_sanitized_ptr(out, buf, buf_len, false)
    end
    out:append_literal("\x1b[K")
    out:append_byte(10)
    return 1
  end

  if not text then
    out:append_byte(13)
    out:append_literal("\x1b[K")
    out:append_byte(10)
    return 1
  end

  if allow_ansi then
    -- ANSI-aware text is written raw; wrapping would split escape sequences.
    out:append_byte(13)
    append_sanitized_str(out, text, false, true)
    out:append_literal("\x1b[K")
    out:append_byte(10)
    return 1
  end

  local rows = 0
  local col = 0
  local i = 1
  local len = #text
  local ptr = ffi.cast("const uint8_t *", text)
  out:append_byte(13)
  while i <= len do
    local cp, next_i = cell.decode_utf8(text, i)
    if not cp or next_i <= i then next_i = i + 1 end
    local cw = cell.char_width(cp)
    if cw > 0 and col > 0 and col + cw > cols then
      out:append_literal("\x1b[K")
      out:append_byte(10)
      out:append_byte(13)
      col = 0
      rows = rows + 1
    end
    local span = next_i - i
    if span < 1 then span = 1 end
    append_sanitized_ptr(out, ptr + (i - 1), span, false)
    if cw > 0 then col = col + cw end
    i = next_i
  end
  out:append_literal("\x1b[K")
  out:append_byte(10)
  rows = rows + 1
  return rows
end

function InlineRegion.new(console, opts)
  opts = opts or {}
  if type(opts) == "number" then opts = { max_lines = opts } end
  local max_lines = tonumber(opts.max_lines or opts.lines)
  local sync_output
  if opts.sync_output ~= nil then
    sync_output = opts.sync_output ~= false
  else
    sync_output = console.sync_output
  end
  local allow_ansi
  if opts.allow_ansi ~= nil then
    allow_ansi = opts.allow_ansi == true
  else
    allow_ansi = console.allow_ansi == true
  end
  local self = setmetatable({
    console = console,
    out = OutBuf.new(opts.buffer_size or 2048),
    max_lines = max_lines,
    active = false,
    stopped = false,
    cursor_hidden = false,
    hide_during_update = false,
    drawn_count = 0,
    lines = {},
    line_count = 0,
    watcher = nil,
    watch_signals = opts.signals ~= false and opts.watch_signals ~= false,
    sync_output = sync_output,
    allow_ansi = allow_ansi,
    plain = opts.plain ~= nil and opts.plain == true or not console.escapes_ok,
  }, InlineRegion)
  return self
end

function InlineRegion:_poll_signals()
  if not self.watcher then return true end
  local signo = self.watcher:poll(0)
  if signo == posix.SIGINT or signo == posix.SIGTERM then
    self:stop()
    os.exit(128 + signo)
  end
  return true
end

function InlineRegion:_ensure_watcher()
  if self.watcher then return true end
  if self.plain then return true end
  if not self.watch_signals then return true end
  if not self.console.real_tty then return true end
  local watcher = create_signal_watcher()
  if watcher then self.watcher = watcher end
  return true
end

function InlineRegion:start()
  if self.active then return true end
  if self.stopped then return nil, "inline region already stopped" end
  self.active = true
  self:_ensure_watcher()
  if self.plain then return true end
  if self.watcher then
    -- Ctrl+C can end the process between updates without any cleanup running,
    -- so the cursor is only hidden while an update is being drawn.
    self.hide_during_update = true
    return true
  end
  local out = self.out
  out:reset()
  if self.sync_output then out:append_literal("\x1b[?2026h") end
  out:append_literal("\x1b[?25l")
  if self.sync_output then out:append_literal("\x1b[?2026l") end
  local ok, err = self.console:_flush_out(out)
  if not ok then
    self.active = false
    if self.watcher then
      self.watcher:close()
      self.watcher = nil
    end
    return nil, err
  end
  self.cursor_hidden = true
  return true
end

function InlineRegion:_clamp_count(rows, raw_count)
  local limit = self.max_lines
  if limit == nil then limit = rows end
  if limit ~= nil then limit = math.floor(tonumber(limit) or rows) end
  if limit == nil or limit < 1 then limit = 1 end
  if rows ~= nil and rows >= 1 then
    if limit > rows then limit = rows end
  end
  local count = raw_count
  if count > limit then count = limit end
  if count < 0 then count = 0 end
  return count
end

function InlineRegion:update(lines, count_arg)
  if self.stopped then return nil, "inline region already stopped" end
  if type(lines) == "function" then
    lines = lines()
  end
  local raw_count = normalize_lines(lines, self.lines)
  if count_arg ~= nil and type(count_arg) == "number" then
    raw_count = math.floor(count_arg)
    if raw_count < 0 then raw_count = 0 end
  end
  local j = raw_count + 1
  while self.lines[j] ~= nil do
    self.lines[j] = nil
    j = j + 1
  end
  local rows, cols = self.console:get_size()
  local visible_count = self:_clamp_count(rows, raw_count)
  self.line_count = visible_count
  if raw_count > visible_count then
    local k = visible_count + 1
    while self.lines[k] ~= nil do self.lines[k] = nil; k = k + 1 end
  end

  if not self.active then
    local ok, err = self:start()
    if not ok then return nil, err end
  end
  if not self.plain then
    self:_poll_signals()
  end
  if self.plain then
    return true
  end

  local out = self.out
  out:reset()
  if self.sync_output then out:append_literal("\x1b[?2026h") end
  if self.hide_during_update then out:append_literal("\x1b[?25l") end
  if rows ~= nil and rows >= 1 and self.drawn_count > rows then
    self.drawn_count = rows
  end
  local drawn = self.drawn_count
  if drawn > 0 then
    out:append_literal("\x1b[")
    out:append_uint(drawn)
    out:append_byte(65)
  end
  local max_cols = cols or 80
  if max_cols < 1 then max_cols = 1 end
  local written = 0
  for i = 1, visible_count do
    if rows ~= nil and rows >= 1 and written >= rows then break end
    written = written + write_item_rows(out, self.lines[i], self.allow_ansi, max_cols)
  end
  local total = written
  -- Erase rows left over from a previously taller display.
  if drawn > total then
    for _ = total + 1, drawn do
      out:append_byte(13)
      out:append_literal("\x1b[K")
      out:append_byte(10)
    end
    total = drawn
  end
  if rows ~= nil and rows >= 1 and total > rows then total = rows end
  if self.hide_during_update then out:append_literal("\x1b[?25h") end
  if self.sync_output then out:append_literal("\x1b[?2026l") end
  local ok, err = self.console:_flush_out(out)
  if not ok then return nil, err end
  self.drawn_count = total
  return true
end

InlineRegion.render = InlineRegion.update

function InlineRegion:stop()
  if self.stopped then return true end
  self.stopped = true
  local out = self.out
  out:reset()
  if self.plain then
    local count = self.line_count
    for i = 1, count do
      write_inline_item(out, self.lines[i], self.allow_ansi)
      out:append_byte(10)
    end
    if count == 0 and out.pos == 0 then out:append_byte(10) end
  else
    if self.cursor_hidden then
      if self.sync_output then out:append_literal("\x1b[?2026h") end
      out:append_literal("\x1b[?25h")
      if self.sync_output then out:append_literal("\x1b[?2026l") end
      out:append_byte(10)
    elseif out.pos == 0 then
      out:append_byte(10)
    end
  end
  local ok, err = self.console:_flush_out(out)
  if self.watcher then
    self.watcher:close()
    self.watcher = nil
  end
  self.active = false
  self.cursor_hidden = false
  if not ok then return nil, err end
  return true
end

InlineRegion.close = InlineRegion.stop

function InlineRegion:run(fn)
  if type(fn) ~= "function" then return nil, "callback must be a function" end
  local started, start_err = self:start()
  if not started then return nil, start_err end
  local results = pack(xpcall(function() return fn(self) end, debug.traceback))
  local stopped, stop_err = self:stop()
  if not results[1] then
    error(results[2], 0)
  end
  if not stopped then return nil, stop_err end
  if results.n == 1 then return true end
  return unpack(results, 2, results.n)
end

InlineRegion.with = InlineRegion.run

function Console:inline_region(opts, fn)
  if type(opts) == "function" and fn == nil then
    fn = opts
    opts = nil
  end
  local region = InlineRegion.new(self, opts)
  if type(fn) == "function" then
    return region:run(fn)
  end
  return region
end

Console.InlineRegion = InlineRegion

return Console
