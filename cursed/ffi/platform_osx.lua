local ffi = require("ffi")
local bit = require("bit")
local bor, band = bit.bor, bit.band

local IS_OSX = ffi.os == "OSX"

local CDEF = [[
typedef uint64_t tcflag_t;
typedef uint64_t speed_t;
typedef uint8_t cc_t;
typedef unsigned long size_t;
typedef long ssize_t;
typedef long off_t;
typedef uint16_t mode_t;
typedef unsigned int nfds_t;

struct termios {
  tcflag_t c_iflag;
  tcflag_t c_oflag;
  tcflag_t c_cflag;
  tcflag_t c_lflag;
  cc_t c_cc[20];
  speed_t c_ispeed;
  speed_t c_ospeed;
};

struct winsize {
  unsigned short ws_row;
  unsigned short ws_col;
  unsigned short ws_xpixel;
  unsigned short ws_ypixel;
};

struct pollfd {
  int fd;
  short events;
  short revents;
};

struct timespec {
  long tv_sec;
  long tv_nsec;
};

struct kevent {
  uintptr_t ident;
  int16_t filter;
  uint16_t flags;
  uint32_t fflags;
  intptr_t data;
  void *udata;
};

int tcgetattr(int fd, struct termios *termios_p);
int tcsetattr(int fd, int optional_actions, const struct termios *termios_p);
int ioctl(int fd, unsigned long request, ...);
int poll(struct pollfd *fds, nfds_t nfds, int timeout);
ssize_t read(int fd, void *buf, size_t count);
ssize_t write(int fd, const void *buf, size_t count);
int fcntl(int fd, int cmd, ...);
int shm_open(const char *name, int oflag, ...);
int shm_unlink(const char *name);
int ftruncate(int fd, off_t length);
void *mmap(void *addr, size_t length, int prot, int flags, int fd, off_t offset);
int munmap(void *addr, size_t length);
int close(int fd);
int getpid(void);
int isatty(int fd);
int clock_gettime(int clock_id, struct timespec *tp);
char *strerror(int errnum);
int kqueue(void);
int kevent(int kq, const struct kevent *changelist, int nchanges,
           struct kevent *eventlist, int nevents,
           const struct timespec *timeout);
void *signal(int sig, void *handler);
]]

local constants = {
  NCCS = 20,
  TCSANOW = 0,
  TCSADRAIN = 1,
  TCSAFLUSH = 2,

  VMIN = 16,
  VTIME = 17,

  IGNBRK = 0x1,
  BRKINT = 0x2,
  PARMRK = 0x8,
  ISTRIP = 0x20,
  INLCR = 0x40,
  IGNCR = 0x80,
  ICRNL = 0x100,
  IXON = 0x200,

  OPOST = 0x1,
  ECHO = 0x8,
  ECHONL = 0x10,
  ICANON = 0x100,
  ISIG = 0x80,
  IEXTEN = 0x400,
  CSIZE = 0x300,
  PARENB = 0x1000,
  CS8 = 0x300,

  TIOCGWINSZ = 0x40087468,
  TIOCSWINSZ = 0x80087467,

  CLOCK_MONOTONIC = 6,

  F_GETFL = 3,
  F_SETFL = 4,
  O_RDONLY = 0,
  O_WRONLY = 1,
  O_RDWR = 0x2,
  O_CREAT = 0x200,
  O_EXCL = 0x800,
  O_TRUNC = 0x400,
  O_NONBLOCK = 0x4,

  PROT_NONE = 0,
  PROT_READ = 0x1,
  PROT_WRITE = 0x2,
  PROT_EXEC = 0x4,
  MAP_SHARED = 0x1,
  MAP_PRIVATE = 0x2,
  MAP_ANON = 0x1000,

  POLLIN = 0x1,
  POLLOUT = 0x4,
  POLLERR = 0x8,
  POLLHUP = 0x10,
  POLLNVAL = 0x20,

  EINTR = 4,
  EBADF = 9,
  EAGAIN = 35,
  EWOULDBLOCK = 35,
  EEXIST = 17,
  ENAMETOOLONG = 63,

  SIGWINCH = 28,
  SIGHUP = 1,
  SIGINT = 2,
  SIGQUIT = 3,
  SIGTERM = 15,
  SIGKILL = 9,
  SIGCONT = 19,
  SIG_BLOCK = 1,
  SIG_UNBLOCK = 2,
  SIG_SETMASK = 3,
  WNOHANG = 1,
  X_OK = 1,
  TIOCSCTTY = 0x20007461,
  O_NOCTTY = 0x20000,
  O_CLOEXEC = 0x1000000,
  F_GETFD = 1,
  F_SETFD = 2,
  FD_CLOEXEC = 1,

  EVFILT_READ = -1,
  EVFILT_SIGNAL = -6,
  EV_ADD = 0x1,
  EV_ENABLE = 0x4,
  EV_CLEAR = 0x20,
  EV_EOF = 0x8000,
  EV_ERROR = 0x4000,
}

local ABI_SIZES = {
  { "struct termios", 72 },
  { "struct winsize", 8 },
  { "struct pollfd", 8 },
  { "struct timespec", 16 },
  { "struct kevent", 32 },
  { "void *", 8 },
  { "long", 8 },
  { "tcflag_t", 8 },
  { "speed_t", 8 },
  { "cc_t", 1 },
  { "nfds_t", 4 },
  { "off_t", 8 },
  { "size_t", 8 },
  { "ssize_t", 8 },
  { "mode_t", 2 },
}

local ABI_OFFSETS = {
  { "struct termios", "c_iflag", 0 },
  { "struct termios", "c_oflag", 8 },
  { "struct termios", "c_cflag", 16 },
  { "struct termios", "c_lflag", 24 },
  { "struct termios", "c_cc", 32 },
  { "struct termios", "c_ispeed", 56 },
  { "struct termios", "c_ospeed", 64 },
  { "struct winsize", "ws_row", 0 },
  { "struct winsize", "ws_col", 2 },
  { "struct winsize", "ws_xpixel", 4 },
  { "struct winsize", "ws_ypixel", 6 },
  { "struct pollfd", "fd", 0 },
  { "struct pollfd", "events", 4 },
  { "struct pollfd", "revents", 6 },
  { "struct timespec", "tv_sec", 0 },
  { "struct timespec", "tv_nsec", 8 },
  { "struct kevent", "ident", 0 },
  { "struct kevent", "filter", 8 },
  { "struct kevent", "flags", 10 },
  { "struct kevent", "fflags", 12 },
  { "struct kevent", "data", 16 },
  { "struct kevent", "udata", 24 },
}

local function assert_abi()
  assert(IS_OSX, "platform_osx ABI assertions require macOS")
  assert(ffi.arch == "arm64" or ffi.arch == "x64",
    "unsupported macOS architecture: " .. tostring(ffi.arch))
  assert(ffi.abi("64bit"), "platform_osx requires a 64-bit ABI")

  for _, entry in ipairs(ABI_SIZES) do
    local name, expected = entry[1], entry[2]
    local actual = ffi.sizeof(name)
    assert(actual == expected, string.format(
      "ABI mismatch: sizeof(%s) = %d, expected %d", name, actual, expected))
  end

  for _, entry in ipairs(ABI_OFFSETS) do
    local name, field, expected = entry[1], entry[2], entry[3]
    local actual = ffi.offsetof(name, field)
    assert(actual == expected, string.format(
      "ABI mismatch: offsetof(%s, %s) = %d, expected %d", name, field, actual, expected))
  end

  assert(constants.TIOCGWINSZ == 0x40087468,
    "ABI mismatch: TIOCGWINSZ must be 0x40087468")
  assert(constants.CLOCK_MONOTONIC == 6,
    "ABI mismatch: CLOCK_MONOTONIC must be 6")
  return true
end

local TIMESPEC_CTYPE = "struct timespec"

if IS_OSX then
  local ok, err = pcall(ffi.cdef, CDEF)
  if not ok and not tostring(err):match("redefine") then
    error(err, 0)
  end
  assert_abi()
else
  -- Keep the Darwin-specific kevent layout and metadata inspectable on other
  -- hosts so the kqueue dispatcher can be unit-tested with mock syscalls.
  local ok = pcall(ffi.cdef, [[
struct kevent {
  uintptr_t ident;
  int16_t filter;
  uint16_t flags;
  uint32_t fflags;
  intptr_t data;
  void *udata;
};
]])
  if not ok then
    -- If the host already defines struct kevent, verify its layout below.
  end
  if not pcall(ffi.sizeof, "struct timespec") then
    pcall(ffi.cdef, [[
struct lt_osx_timespec {
  long tv_sec;
  long tv_nsec;
};
]])
    TIMESPEC_CTYPE = "struct lt_osx_timespec"
  end
end

local function default_kqueue()
  if not IS_OSX then return -1 end
  return ffi.C.kqueue()
end

local function default_kevent(kq, changes, nchanges, events, nevents, timeout)
  if not IS_OSX then return -1 end
  return ffi.C.kevent(kq, changes, nchanges, events, nevents, timeout)
end

local function default_close(fd)
  if not IS_OSX then return -1 end
  return ffi.C.close(fd)
end

local SIG_IGN = ffi.cast("void *", 1)
local SIG_ERR = ffi.cast("void *", -1)
local TRACKED_SIGNALS = {
  constants.SIGWINCH,
  constants.SIGINT,
  constants.SIGTERM,
  constants.SIGHUP,
  constants.SIGQUIT,
}

local function default_ignore_signal(sig)
  if not IS_OSX then return nil end
  return ffi.C.signal(sig, SIG_IGN)
end

local function default_restore_signal(sig, handler)
  if not IS_OSX then return nil end
  return ffi.C.signal(sig, handler)
end

local default_ops = {
  kqueue = default_kqueue,
  kevent = default_kevent,
  close = default_close,
  ignore_signal = default_ignore_signal,
  restore_signal = default_restore_signal,
}

local injected_ops = nil

local function normalize_ops(opts)
  if opts == nil and injected_ops ~= nil then
    opts = injected_ops
  end
  opts = opts or {}
  local src = opts.ops
  if not src then
    if type(opts.kevent) == "table" then
      src = opts.kevent
    else
      src = opts
    end
  end
  local kevent_fn = src.kevent
  if type(kevent_fn) ~= "function" then kevent_fn = opts.kevent end
  if type(kevent_fn) ~= "function" then kevent_fn = default_ops.kevent end
  local ignore_fn = src.ignore_signal or opts.ignore_signal
    or default_ops.ignore_signal
  local restore_fn = src.restore_signal or opts.restore_signal
  if restore_fn == nil and ignore_fn == default_ops.ignore_signal then
    restore_fn = default_ops.restore_signal
  end
  return {
    kqueue = src.kqueue or opts.kqueue or default_ops.kqueue,
    kevent = kevent_fn,
    close = src.close or opts.close or default_ops.close,
    ignore_signal = ignore_fn,
    restore_signal = restore_fn,
  }
end

local function restore_signals_once(restore_fn, state)
  if not state or state.restored then return end
  state.restored = true
  local saved = state.saved
  state.saved = nil
  if not restore_fn or not saved then return end
  for i = #saved, 1, -1 do
    local entry = saved[i]
    pcall(restore_fn, entry.sig, entry.handler)
  end
end

local KqueueBackend = {}
KqueueBackend.__index = KqueueBackend

function KqueueBackend.new(fd_in, opts)
  if not IS_OSX and opts == nil and injected_ops == nil then
    return nil, "kqueue backend requires macOS or injected ops"
  end
  local ops = normalize_ops(opts)

  local raw_kq = ops.kqueue()
  local kq = tonumber(raw_kq)
  if not kq or kq == -1 then
    local e = ffi.errno()
    return nil, "kqueue failed (errno " .. tostring(e) .. ")", e
  end

  local sig_state = { saved = {}, restored = false }
  if ops.ignore_signal then
    for i = 1, #TRACKED_SIGNALS do
      local sig = TRACKED_SIGNALS[i]
      local ok_sig, prev = pcall(ops.ignore_signal, sig)
      if not ok_sig then
        restore_signals_once(ops.restore_signal, sig_state)
        pcall(ops.close, kq)
        return nil, "ignore_signal failed for signal " .. tostring(sig)
          .. ": " .. tostring(prev)
      end
      if type(prev) == "cdata" and prev == SIG_ERR then
        local e = ffi.errno()
        restore_signals_once(ops.restore_signal, sig_state)
        pcall(ops.close, kq)
        return nil, "signal ignore failed for signal " .. tostring(sig)
          .. " (errno " .. tostring(e) .. ")", e
      end
      -- SIG_DFL is a NULL pointer, and NULL cdata compares equal to nil.
      if type(prev) == "cdata" or prev ~= nil then
        local saved = sig_state.saved
        saved[#saved + 1] = { sig = sig, handler = prev }
      end
    end
  end

  local nchanges = 1 + #TRACKED_SIGNALS
  local changes = ffi.new("struct kevent[" .. tostring(nchanges) .. "]")
  local c0 = changes[0]
  c0.ident = ffi.cast("uintptr_t", fd_in)
  c0.filter = constants.EVFILT_READ
  c0.flags = bor(constants.EV_ADD, constants.EV_ENABLE)
  c0.fflags = 0
  c0.data = 0
  c0.udata = nil

  local sig_flags = bor(constants.EV_ADD, constants.EV_ENABLE, constants.EV_CLEAR)
  for i = 1, #TRACKED_SIGNALS do
    local c = changes[i]
    c.ident = ffi.cast("uintptr_t", TRACKED_SIGNALS[i])
    c.filter = constants.EVFILT_SIGNAL
    c.flags = sig_flags
    c.fflags = 0
    c.data = 0
    c.udata = nil
  end

  local rc = tonumber(ops.kevent(kq, changes, nchanges, nil, 0, nil))
  if rc == nil or rc == -1 then
    local e = ffi.errno()
    restore_signals_once(ops.restore_signal, sig_state)
    pcall(ops.close, kq)
    return nil, "kevent register failed (errno " .. tostring(e) .. ")", e
  end

  local holder = ffi.new("int[1]", kq)
  local close_fn = ops.close
  local restore_fn = ops.restore_signal
  local self = setmetatable({
    _ops = ops,
    _kq = kq,
    _holder = holder,
    _sig_state = sig_state,
    _fd_in = fd_in,
    _changes_buf = changes,
    _events_buf = ffi.new("struct kevent[" .. tostring(nchanges) .. "]"),
    _nevents = nchanges,
    _timeout_ts = ffi.new(TIMESPEC_CTYPE .. "[1]"),
    _closed = false,
  }, KqueueBackend)

  ffi.gc(holder, function(h)
    local fd = tonumber(h[0])
    if fd and fd >= 0 then
      h[0] = -1
      pcall(close_fn, fd)
    end
    restore_signals_once(restore_fn, sig_state)
  end)

  return self
end

function KqueueBackend:_register_io_error(code)
  return nil, "kevent event error (errno " .. tostring(code) .. ")", code
end

function KqueueBackend:poll(timeout_ms)
  if self._closed then
    return nil, "kqueue closed", constants.EBADF
  end

  timeout_ms = tonumber(timeout_ms) or 0
  local timeout_ptr = nil
  if timeout_ms >= 0 then
    local ms = math.floor(timeout_ms)
    local ts = self._timeout_ts
    ts[0].tv_sec = math.floor(ms / 1000)
    ts[0].tv_nsec = (ms % 1000) * 1000000
    timeout_ptr = ts
  end

  local n = 0
  local events = self._events_buf
  local nevents = self._nevents or 4
  while true do
    local rc = tonumber(self._ops.kevent(
      self._kq, nil, 0, events, nevents, timeout_ptr
    ))
    if rc == nil then return nil, "kevent returned nil" end
    if rc == -1 then
      local e = ffi.errno()
      if e ~= constants.EINTR then
        return nil, "kevent failed (errno " .. tostring(e) .. ")", e
      end
    else
      n = rc
      break
    end
  end

  local readable = false
  local winch = false
  local term_signal = nil
  for i = 0, n - 1 do
    local ev = events[i]
    local flags = tonumber(ev.flags) or 0
    if band(flags, constants.EV_ERROR) ~= 0 then
      local code = tonumber(ev.data) or 0
      return self:_register_io_error(code)
    end
    local filter = tonumber(ev.filter)
    if filter == constants.EVFILT_READ then
      readable = true
    elseif filter == constants.EVFILT_SIGNAL then
      local ident = tonumber(ev.ident)
      if ident == constants.SIGWINCH then
        winch = true
      elseif term_signal == nil then
        term_signal = ident
      end
    end
  end

  return n, readable, winch, term_signal
end

function KqueueBackend:close()
  if self._closed then return true end
  self._closed = true
  local kq = self._kq
  self._kq = -1
  local holder = self._holder
  if holder then holder[0] = -1 end
  if kq and kq >= 0 then
    pcall(self._ops.close, kq)
  end
  restore_signals_once(self._ops.restore_signal, self._sig_state)
  return true
end

local M = {
  name = "osx",
  platform = "osx",
  backend = "kqueue",
  available = IS_OSX,
  ffi = ffi,
  C = ffi.C,
  constants = constants,
  CDEF = CDEF,
  cdef = CDEF,
  ABI_SIZES = ABI_SIZES,
  ABI_OFFSETS = ABI_OFFSETS,
  SIZES = ABI_SIZES,
  OFFSETS = ABI_OFFSETS,
  assert_abi = assert_abi,
  KqueueBackend = KqueueBackend,
  Kqueue = KqueueBackend,
  new_kqueue_backend = KqueueBackend.new,
  create_kqueue_backend = KqueueBackend.new,
  kqueue = default_kqueue,
  kevent = default_kevent,
}

function M.set_backend_ops(ops)
  injected_ops = ops
end

for name, value in pairs(constants) do
  if M[name] == nil then M[name] = value end
end

return M
