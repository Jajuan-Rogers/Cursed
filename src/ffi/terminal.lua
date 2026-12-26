local bit = require("bit")
local band, bor, bnot = bit.band, bit.bor, bit.bnot
local unpack = table.unpack or unpack

local function pack(...)
  return { n = select("#", ...), ... }
end

local function load_posix()
  for _, name in ipairs({ "src.ffi.posix", "ffi.posix" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end

  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local parent = dir:match("^(.*)[/\\][^/\\]+$")
    if parent then
      local loader, load_err = loadfile(parent .. "/ffi/posix.lua")
      if loader then
        local mod = loader()
        package.loaded["src.ffi.posix"] = mod
        package.loaded["ffi.posix"] = mod
        return mod
      end
      error(load_err, 0)
    end
  end

  return require("src.ffi.posix")
end

local posix = load_posix()
local ffi = posix.ffi

local Terminal = {}
Terminal.__index = Terminal

local TERMIOS_SIZE = ffi.sizeof("struct termios")
local SIGINFO_SIZE = nil
if posix.backend == "signalfd" then
  SIGINFO_SIZE = ffi.sizeof("struct signalfd_siginfo")
end
local READ_BUFFER_SIZE = 4096

local RAW_IFLAG_CLEAR = bor(
  posix.IGNBRK, posix.BRKINT, posix.PARMRK, posix.ISTRIP,
  posix.INLCR, posix.IGNCR, posix.ICRNL, posix.IXON
)
local RAW_LFLAG_CLEAR = bor(
  posix.ECHO, posix.ECHONL, posix.ICANON, posix.ISIG, posix.IEXTEN
)

function Terminal.new(fd_in, fd_out, opts)
  local self = setmetatable({
    fd_in = fd_in or 0,
    fd_out = fd_out or 1,
    saved_termios = nil,
    is_raw = false,
    signalfd = nil,
    _sigmask = nil,
    _old_sigmask = nil,
    _kqueue = nil,
    _inbuf = ffi.new("uint8_t[?]", READ_BUFFER_SIZE),
    _wait_pfd = ffi.new("struct pollfd[1]"),
    _pending_term_signal = nil,
    _renderer_cleanup = nil,
  }, Terminal)

  if opts and opts.kqueue_backend then
    self._kqueue = opts.kqueue_backend
    return self
  end

  if posix.backend == "kqueue" then
    local ok, err = self:_setup_kqueue(opts and opts.kqueue_opts)
    if not ok then return nil, err end
    return self
  end

  self._siginfo = ffi.new("struct signalfd_siginfo[1]")
  self._pfds = ffi.new("struct pollfd[2]")
  local ok, err = self:_setup_signalfd()
  if not ok then return nil, err end
  return self
end

function Terminal:_setup_kqueue(kqueue_opts)
  if self._kqueue then return true end
  local backend, err = posix.new_kqueue_backend(self.fd_in, kqueue_opts)
  if not backend then return nil, err end
  self._kqueue = backend
  return true
end

function Terminal:_setup_signalfd()
  if self.signalfd then return true end

  local mask = ffi.new("sigset_t[1]")
  local oldmask = ffi.new("sigset_t[1]")

  local ok, err = posix.sigemptyset(mask)
  if not ok then return nil, err end

  ok, err = posix.sigaddset(mask, posix.SIGWINCH)
  if not ok then return nil, err end
  ok, err = posix.sigaddset(mask, posix.SIGINT)
  if not ok then return nil, err end
  ok, err = posix.sigaddset(mask, posix.SIGTERM)
  if not ok then return nil, err end

  ok, err = posix.sigprocmask(posix.SIG_BLOCK, mask, oldmask)
  if not ok then return nil, err end

  local sfd, sfd_err = posix.signalfd(
    -1, mask, bor(posix.SFD_NONBLOCK, posix.SFD_CLOEXEC))
  if not sfd then
    posix.sigprocmask(posix.SIG_SETMASK, oldmask, nil)
    return nil, sfd_err
  end

  self._sigmask = mask
  self._old_sigmask = oldmask
  self.signalfd = sfd
  return true
end

function Terminal:enter_raw_mode()
  if self.saved_termios then return true end

  local original = ffi.new("struct termios[1]")
  local ok, err = posix.tcgetattr(self.fd_in, original)
  if not ok then return nil, err end

  local raw = ffi.new("struct termios[1]")
  ffi.copy(raw, original, TERMIOS_SIZE)
  local t = raw[0]

  -- Darwin tcflag_t is 64-bit; bit.* operates on 32-bit integers, so the
  -- low flag words are converted explicitly before masking.
  local iflag = tonumber(t.c_iflag) or 0
  local oflag = tonumber(t.c_oflag) or 0
  local lflag = tonumber(t.c_lflag) or 0
  local cflag = tonumber(t.c_cflag) or 0
  t.c_iflag = band(iflag, bnot(RAW_IFLAG_CLEAR))
  t.c_oflag = band(oflag, bnot(posix.OPOST))
  t.c_lflag = band(lflag, bnot(RAW_LFLAG_CLEAR))
  t.c_cflag = band(cflag, bnot(bor(posix.CSIZE, posix.PARENB)))
  t.c_cflag = bor(tonumber(t.c_cflag) or 0, posix.CS8)
  t.c_cc[posix.VMIN] = 1
  t.c_cc[posix.VTIME] = 0

  ok, err = posix.tcsetattr(self.fd_in, posix.TCSAFLUSH, raw)
  if not ok then return nil, err end

  self.saved_termios = original
  self.is_raw = true
  return true
end

function Terminal:exit_raw_mode()
  if not self.saved_termios then
    self.is_raw = false
    return true
  end

  local ok, err = posix.tcsetattr(self.fd_in, posix.TCSANOW, self.saved_termios)
  if not ok then return nil, err end

  self.saved_termios = nil
  self.is_raw = false
  return true
end

function Terminal:with_raw_mode(fn)
  local ok, err = self:enter_raw_mode()
  if not ok then return nil, err end

  local results = pack(xpcall(fn, debug.traceback))
  local exited, exit_err = self:exit_raw_mode()

  if not results[1] then
    error(results[2], 0)
  end
  if not exited then return nil, exit_err end
  if results.n == 1 then return true end
  return unpack(results, 2, results.n)
end

function Terminal:get_size()
  local ws = ffi.new("struct winsize[1]")
  local ok, err = posix.ioctl(self.fd_out, posix.TIOCGWINSZ, ffi.cast("void *", ws))
  if not ok and self.fd_in ~= self.fd_out then
    ok, err = posix.ioctl(self.fd_in, posix.TIOCGWINSZ, ffi.cast("void *", ws))
  end
  if not ok then return nil, err end

  local w = ws[0]
  return tonumber(w.ws_row), tonumber(w.ws_col),
         tonumber(w.ws_xpixel), tonumber(w.ws_ypixel)
end

function Terminal:_read_signalfd_once()
  local n, err, e = posix.read(self.signalfd, self._siginfo, SIGINFO_SIZE)
  if not n then
    if e == posix.EAGAIN or e == posix.EWOULDBLOCK or e == posix.EINTR then
      return 0
    end
    return nil, err
  end
  if n == 0 then return 0 end
  return tonumber(self._siginfo[0].ssi_signo) or 0
end

function Terminal:_read_signals()
  local count = 0
  local term_signal = nil
  local saw_winch = false
  while true do
    local signo, err = self:_read_signalfd_once()
    if signo == nil then return nil, nil, nil, err end
    if signo == 0 then break end
    count = count + 1
    if signo == posix.SIGINT or signo == posix.SIGTERM then
      if term_signal == nil then term_signal = signo end
    elseif signo == posix.SIGWINCH then
      saw_winch = true
    end
  end
  return count, term_signal, saw_winch, nil
end

function Terminal:_drain_signalfd()
  local count, term_signal, saw_winch, err = self:_read_signals()
  if count == nil then return nil, err end
  self._pending_term_signal = term_signal
  self._pending_winch = saw_winch
  return count
end

function Terminal:poll_events(timeout_ms)
  timeout_ms = timeout_ms or 0

  if self._pending_term_signal then
    local sig = self._pending_term_signal
    self._pending_term_signal = nil
    local cleanup = self._renderer_cleanup
    if type(cleanup) == "function" then
      pcall(cleanup)
    end
    self:exit_raw_mode()
    self:close()
    os.exit(128 + sig)
  end

  if self._kqueue then
    return self:_poll_events_kqueue(timeout_ms)
  end

  local fds = self._pfds
  fds[0].fd = self.fd_in
  fds[0].events = posix.POLLIN
  fds[0].revents = 0
  fds[1].fd = self.signalfd
  fds[1].events = posix.POLLIN
  fds[1].revents = 0

  local ready
  while true do
    local result, err, e = posix.poll(fds, 2, timeout_ms)
    if result then
      ready = result
      break
    end
    if e ~= posix.EINTR then
      return nil, "poll: " .. tostring(err)
    end
  end

  if ready == 0 then return nil end

  local sig_revents = tonumber(fds[1].revents)
  if band(sig_revents, posix.POLLIN) ~= 0 then
    local count, term_signal, saw_winch, sig_err = self:_read_signals()
    if count == nil then
      return nil, "signalfd read: " .. tostring(sig_err)
    end
    if term_signal then
      self._pending_term_signal = term_signal
      return "signal", term_signal
    end
    if saw_winch then
      local rows, cols, xpixel, ypixel = self:get_size()
      if not rows then
        return nil, "get_size: " .. tostring(cols)
      end
      return "resize", rows, cols, xpixel, ypixel
    end
  end

  local in_revents = tonumber(fds[0].revents)
  if band(in_revents, posix.POLLIN) ~= 0 then
    local n, err, e = posix.read(self.fd_in, self._inbuf, READ_BUFFER_SIZE)
    if n then
      if n > 0 then
        return ffi.string(self._inbuf, n)
      end
      return nil, "eof"
    end
    if e == posix.EINTR or e == posix.EAGAIN or e == posix.EWOULDBLOCK then
      return nil
    end
    return nil, "read: " .. tostring(err)
  end

  if band(in_revents, posix.POLLHUP) ~= 0 then
    return nil, "eof"
  end
  if band(in_revents, posix.POLLERR) ~= 0 or band(in_revents, posix.POLLNVAL) ~= 0 then
    return nil, "stdin poll error"
  end
  if band(sig_revents, posix.POLLERR) ~= 0 or band(sig_revents, posix.POLLNVAL) ~= 0 then
    return nil, "signalfd poll error"
  end

  return nil
end

function Terminal:_poll_events_kqueue(timeout_ms)
  local count, readable, winch, poll_err = self._kqueue:poll(timeout_ms)
  if count == nil then
    return nil, "kevent: " .. tostring(readable)
  end
  if winch then
    local rows, cols, xpixel, ypixel = self:get_size()
    if not rows then
      return nil, "get_size: " .. tostring(cols)
    end
    return "resize", rows, cols, xpixel, ypixel
  end
  if readable then
    local n, err, e = posix.read(self.fd_in, self._inbuf, READ_BUFFER_SIZE)
    if n then
      if n > 0 then
        return ffi.string(self._inbuf, n)
      end
      return nil, "eof"
    end
    if e == posix.EINTR or e == posix.EAGAIN or e == posix.EWOULDBLOCK then
      return nil
    end
    return nil, "read: " .. tostring(err)
  end
  return nil
end

function Terminal:_wait_writable()
  local pfd = self._wait_pfd
  pfd[0].fd = self.fd_out
  pfd[0].events = posix.POLLOUT
  pfd[0].revents = 0

  while true do
    local ready, err, e = posix.poll(pfd, 1, -1)
    if ready then
      local revents = tonumber(pfd[0].revents)
      if band(revents, posix.POLLOUT) ~= 0 then return true end
      if band(revents, posix.POLLERR) ~= 0 or band(revents, posix.POLLHUP) ~= 0 then
        return nil, "output closed"
      end
      return nil, "poll error waiting for writable fd"
    end
    if e ~= posix.EINTR then
      return nil, "poll: " .. tostring(err)
    end
  end
end

function Terminal:_write_ptr(ptr, len)
  if len == 0 then return 0 end

  local written = 0
  while written < len do
    local n, err, e = posix.write(self.fd_out, ptr + written, len - written)
    if n then
      if n == 0 then return nil, "write returned 0" end
      written = written + n
    elseif e == posix.EINTR then
      -- retry
    elseif e == posix.EAGAIN or e == posix.EWOULDBLOCK then
      local ok, poll_err = self:_wait_writable()
      if not ok then return nil, poll_err end
    else
      return nil, "write: " .. tostring(err)
    end
  end
  return written
end

function Terminal:write_all(buf, len)
  if type(buf) == "string" then
    len = len or #buf
    if len > #buf then
      return nil, "write_all length exceeds buffer size"
    end
    if len == 0 then return 0 end
    local cbuf = ffi.new("uint8_t[?]", len)
    ffi.copy(cbuf, buf, len)
    return self:_write_ptr(ffi.cast("const uint8_t *", cbuf), len)
  elseif type(buf) == "cdata" then
    if len == nil then return nil, "write_all requires len for cdata buffers" end
    if len == 0 then return 0 end
    return self:_write_ptr(ffi.cast("const uint8_t *", buf), len)
  end
  return nil, "unsupported buffer type: " .. type(buf)
end

function Terminal:close()
  self._pending_term_signal = nil
  self._renderer_cleanup = nil
  if self.saved_termios then
    self:exit_raw_mode()
  end
  if self._kqueue then
    local backend = self._kqueue
    self._kqueue = nil
    pcall(backend.close, backend)
  end
  if self.signalfd then
    posix.close(self.signalfd)
    self.signalfd = nil
  end
  if self._old_sigmask then
    posix.sigprocmask(posix.SIG_SETMASK, self._old_sigmask, nil)
    self._old_sigmask = nil
  end
  return true
end

return Terminal
