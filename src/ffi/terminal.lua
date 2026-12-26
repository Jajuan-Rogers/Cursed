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
local C = posix.C
local SIGHUP = posix.SIGHUP or 1
local SIGQUIT = posix.SIGQUIT or 3

-- Longest a stalled terminal may hold up cleanup output after a signal.
local SIGNAL_DRAIN_SEC = 0.25
-- A kqueue also reports pending stdin, so polling its fd next to the output
-- would spin while the user types; signals are checked in short slices instead.
local KQUEUE_SLICE_MS = 25

local RAW_IFLAG_CLEAR = bor(
  posix.IGNBRK, posix.BRKINT, posix.PARMRK, posix.ISTRIP,
  posix.INLCR, posix.IGNCR, posix.ICRNL, posix.IXON
)
local RAW_LFLAG_CLEAR = bor(
  posix.ECHO, posix.ECHONL, posix.ICANON, posix.ISIG, posix.IEXTEN
)

local sigmask_refcount = 0
local sigmask_saved = nil

local function release_signalfd_holder(holder)
  if not holder then return end
  local fd = tonumber(holder[0])
  if not fd or fd < 0 then return end
  holder[0] = -1
  pcall(posix.close, fd)
  if sigmask_refcount > 0 then
    sigmask_refcount = sigmask_refcount - 1
    if sigmask_refcount == 0 and sigmask_saved ~= nil then
      local restore_mask = sigmask_saved
      sigmask_saved = nil
      pcall(posix.sigprocmask, posix.SIG_SETMASK, restore_mask, nil)
    end
  end
end

local function tcgetattr_retry(fd, termios_p)
  while true do
    local ok, err, e = posix.tcgetattr(fd, termios_p)
    if ok then return true end
    if e ~= posix.EINTR then return nil, err, e end
  end
end

local function tcsetattr_retry(fd, optional_actions, termios_p)
  while true do
    local ok, err, e = posix.tcsetattr(fd, optional_actions, termios_p)
    if ok then return true end
    if e ~= posix.EINTR then return nil, err, e end
  end
end

function Terminal.new(fd_in, fd_out, opts)
  local self = setmetatable({
    fd_in = fd_in or 0,
    fd_out = fd_out or 1,
    saved_termios = nil,
    is_raw = false,
    signalfd = nil,
    _signalfd_holder = nil,
    _sigmask = nil,
    _old_sigmask = nil,
    _kqueue = nil,
    _inbuf = ffi.new("uint8_t[?]", READ_BUFFER_SIZE),
    _wait_pfd = ffi.new("struct pollfd[2]"),
    _out_flags = nil,
    _out_flags_block = nil,
    _out_flags_nonblock = nil,
    _latched_term_signal = nil,
    _latched_winch = false,
    _term_signal_seen = false,
    _drain_deadline = nil,
    _winsize = ffi.new("struct winsize[1]"),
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
  local ok, err = posix.sigemptyset(mask)
  if not ok then return nil, err end

  ok, err = posix.sigaddset(mask, posix.SIGWINCH)
  if not ok then return nil, err end
  ok, err = posix.sigaddset(mask, posix.SIGINT)
  if not ok then return nil, err end
  ok, err = posix.sigaddset(mask, posix.SIGTERM)
  if not ok then return nil, err end
  ok, err = posix.sigaddset(mask, SIGHUP)
  if not ok then return nil, err end
  ok, err = posix.sigaddset(mask, SIGQUIT)
  if not ok then return nil, err end

  local oldmask = nil
  local is_first = (sigmask_refcount == 0)
  if is_first then
    oldmask = ffi.new("sigset_t[1]")
    ok, err = posix.sigprocmask(posix.SIG_BLOCK, mask, oldmask)
    if not ok then return nil, err end
  else
    ok, err = posix.sigprocmask(posix.SIG_BLOCK, mask, nil)
    if not ok then return nil, err end
  end

  local sfd, sfd_err = posix.signalfd(
    -1, mask, bor(posix.SFD_NONBLOCK, posix.SFD_CLOEXEC))
  if not sfd then
    if is_first then
      posix.sigprocmask(posix.SIG_SETMASK, oldmask, nil)
    end
    return nil, sfd_err
  end

  if is_first then
    sigmask_saved = oldmask
  end
  sigmask_refcount = sigmask_refcount + 1

  local holder = ffi.new("int[1]", sfd)
  ffi.gc(holder, release_signalfd_holder)

  self._sigmask = mask
  self._old_sigmask = sigmask_saved
  self._signalfd_holder = holder
  self.signalfd = sfd
  return true
end

function Terminal:enter_raw_mode()
  if self.saved_termios then return true end

  local original = ffi.new("struct termios[1]")
  local ok, err = tcgetattr_retry(self.fd_in, original)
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

  ok, err = tcsetattr_retry(self.fd_in, posix.TCSAFLUSH, raw)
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

  local ok, err = tcsetattr_retry(self.fd_in, posix.TCSANOW, self.saved_termios)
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
  local ws = self._winsize
  if not ws then
    ws = ffi.new("struct winsize[1]")
    self._winsize = ws
  end
  ws[0].ws_row = 0
  ws[0].ws_col = 0
  ws[0].ws_xpixel = 0
  ws[0].ws_ypixel = 0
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
    if signo == posix.SIGWINCH then
      saw_winch = true
    elseif term_signal == nil then
      term_signal = signo
    end
  end
  return count, term_signal, saw_winch, nil
end

function Terminal:_signal_event(term_signal)
  self._term_signal_seen = true
  self._pending_term_signal = term_signal
  return "signal", term_signal
end

function Terminal:_resize_event()
  local rows, cols, xpixel, ypixel = self:get_size()
  if not rows then
    return nil, "get_size: " .. tostring(cols)
  end
  return "resize", rows, cols, xpixel, ypixel
end

function Terminal:_read_input()
  local n, err, e = posix.read(self.fd_in, self._inbuf, READ_BUFFER_SIZE)
  if n then
    if n > 0 then
      return "input", ffi.string(self._inbuf, n)
    end
    return nil, "eof"
  end
  if e == posix.EINTR or e == posix.EAGAIN or e == posix.EWOULDBLOCK then
    return nil
  end
  return nil, "read: " .. tostring(err)
end

-- Returns one of:
--   "input", bytes
--   "resize", rows, cols, xpixel, ypixel
--   "signal", signo
--   nil (timeout) or nil, err
-- A negative timeout blocks until something happens.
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

  -- Signals consumed while a write was stalled.
  if self._latched_term_signal then
    local sig = self._latched_term_signal
    self._latched_term_signal = nil
    return self:_signal_event(sig)
  end
  if self._latched_winch then
    self._latched_winch = false
    return self:_resize_event()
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
    if term_signal then return self:_signal_event(term_signal) end
    if saw_winch then return self:_resize_event() end
  end

  local in_revents = tonumber(fds[0].revents)
  if band(in_revents, posix.POLLIN) ~= 0 then return self:_read_input() end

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
  local count, readable, winch, term_signal = self._kqueue:poll(timeout_ms)
  if count == nil then
    return nil, "kevent: " .. tostring(readable)
  end
  if term_signal then return self:_signal_event(term_signal) end
  if winch then return self:_resize_event() end
  if readable then return self:_read_input() end
  return nil
end

-- Reads signals that arrived during a stalled write and keeps them for the next
-- poll_events call. Returns true when a terminating signal was seen.
function Terminal:_latch_signals()
  local count, term_signal, winch
  if self._kqueue then
    local readable
    count, readable, winch, term_signal = self._kqueue:poll(0)
  elseif self.signalfd then
    count, term_signal, winch = self:_read_signals()
  end
  if count == nil then return false end
  if winch then self._latched_winch = true end
  if term_signal then
    self._latched_term_signal = term_signal
    self._term_signal_seen = true
    return true
  end
  return false
end

function Terminal:_wait_writable()
  local pfd = self._wait_pfd
  pfd[0].fd = self.fd_out
  pfd[0].events = posix.POLLOUT
  pfd[1].events = posix.POLLIN

  while true do
    local timeout = -1
    pfd[1].fd = -1
    if self._term_signal_seen then
      local now = posix.monotonic_sec() or 0
      if self._drain_deadline == nil then
        self._drain_deadline = now + SIGNAL_DRAIN_SEC
      end
      timeout = math.ceil((self._drain_deadline - now) * 1000)
      if timeout <= 0 then return nil, "output stalled" end
    elseif self._kqueue then
      timeout = KQUEUE_SLICE_MS
    else
      pfd[1].fd = self.signalfd or -1
    end

    pfd[0].revents = 0
    pfd[1].revents = 0
    local ready, err, e = posix.poll(pfd, 2, timeout)
    if ready then
      local revents = tonumber(pfd[0].revents)
      if band(revents, posix.POLLOUT) ~= 0 then return true end
      if band(revents, posix.POLLERR) ~= 0 or band(revents, posix.POLLHUP) ~= 0 then
        return nil, "output closed"
      end
      if revents ~= 0 then
        return nil, "poll error waiting for writable fd"
      end
      if not self._term_signal_seen
        and (self._kqueue or band(tonumber(pfd[1].revents), posix.POLLIN) ~= 0)
        and self:_latch_signals() then
        return nil, "interrupted by signal"
      end
    elseif e ~= posix.EINTR then
      return nil, "poll: " .. tostring(err)
    end
  end
end

-- A blocking write to a stalled tty can't be interrupted because the handled
-- signals are masked. O_NONBLOCK belongs to the open file description, which is
-- shared with stdin and the parent shell, so it is only set around the call.
function Terminal:_write_nonblocking(ptr, len)
  local fd = self.fd_out
  local flags = C.fcntl(fd, posix.F_GETFL)
  if flags == -1 or band(flags, posix.O_NONBLOCK) ~= 0 then
    return posix.write(fd, ptr, len)
  end
  if flags ~= self._out_flags then
    self._out_flags = flags
    self._out_flags_block = ffi.new("int", flags)
    self._out_flags_nonblock = ffi.new("int", bor(flags, posix.O_NONBLOCK))
  end
  C.fcntl(fd, posix.F_SETFL, self._out_flags_nonblock)
  local n, err, e = posix.write(fd, ptr, len)
  C.fcntl(fd, posix.F_SETFL, self._out_flags_block)
  return n, err, e
end

function Terminal:_write_ptr(ptr, len)
  if len == 0 then return 0 end

  local written = 0
  while written < len do
    local n, err, e = self:_write_nonblocking(ptr + written, len - written)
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
  self._drain_deadline = nil
  return written
end

local function is_valid_write_len(len)
  return type(len) == "number" and len == len and len >= 0 and len < math.huge
end

function Terminal:write_all(buf, len)
  local btype = type(buf)
  if btype == "string" then
    len = len or #buf
    if not is_valid_write_len(len) then
      return nil, "write_all length must be a non-negative finite number"
    end
    if len > #buf then
      return nil, "write_all length exceeds buffer size"
    end
  elseif btype == "cdata" then
    if len == nil then return nil, "write_all requires len for cdata buffers" end
    if not is_valid_write_len(len) then
      return nil, "write_all length must be a non-negative finite number"
    end
  else
    return nil, "unsupported buffer type: " .. btype
  end
  if len == 0 then return 0 end
  local written, write_err = self:_write_ptr(ffi.cast("const uint8_t *", buf), len)
  -- Keep `buf` live across `_write_ptr` (no tail call) so GC cannot reclaim
  -- string or cdata backing memory while writing through the cast pointer.
  if buf ~= nil then return written, write_err end
  return written, write_err
end

function Terminal:close()
  self._pending_term_signal = nil
  self._latched_term_signal = nil
  self._latched_winch = false
  self._renderer_cleanup = nil
  local exit_ok, exit_err = true, nil
  if self.saved_termios then
    local call_ok, res_ok, res_err = pcall(self.exit_raw_mode, self)
    if not call_ok then
      exit_ok, exit_err = false, res_ok
    elseif not res_ok then
      exit_ok, exit_err = false, res_err
    end
  end
  if self._kqueue then
    local backend = self._kqueue
    self._kqueue = nil
    pcall(backend.close, backend)
  end
  if self._signalfd_holder then
    release_signalfd_holder(self._signalfd_holder)
    self._signalfd_holder = nil
    self.signalfd = nil
    self._old_sigmask = nil
  elseif self.signalfd then
    local fd = self.signalfd
    self.signalfd = nil
    pcall(posix.close, fd)
    if self._old_sigmask then
      local oldmask = self._old_sigmask
      self._old_sigmask = nil
      pcall(posix.sigprocmask, posix.SIG_SETMASK, oldmask, nil)
    end
  elseif self._old_sigmask then
    local oldmask = self._old_sigmask
    self._old_sigmask = nil
    pcall(posix.sigprocmask, posix.SIG_SETMASK, oldmask, nil)
  end
  if not exit_ok then
    return nil, exit_err
  end
  return true
end

return Terminal
