local function find_root()
  local script = (arg and arg[0]) or "tests/test_platform_parity.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/ffi/platform_osx.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local ffi = require("ffi")
local bit = require("bit")
local band = bit.band
local posix = require("cursed.ffi.posix")
local protocol = require("cursed.kgp.protocol")
local osx = require("cursed.ffi.platform_osx")
local Terminal = require("cursed.ffi.terminal")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function check_compact_shm_names()
  check(type(protocol.format_shm_name) == "function",
    "protocol.format_shm_name helper missing")

  local cases = {
    { 9999999, 1 },
    { 9999999, 999999999 },
    { 1234567, 999999999999 },
    { 9999999, 123456789012345678 },
  }
  for i = 1, #cases do
    local pid, seq = cases[i][1], cases[i][2]
    local name = protocol.format_shm_name(pid, seq)
    check(name:match("^/lt_%d+_%d+$") ~= nil,
      "bad compact shm name: " .. tostring(name))
    check(#name <= 24, "shm name exceeds 24 chars: " .. name)
    check(#name <= 31, "shm name exceeds Darwin PSHMNAMLEN: " .. name)
  end

  local original_getpid = posix.getpid
  posix.getpid = function() return 9999999 end
  local ok, sequence, name = pcall(function()
    local data = string.rep("\255", 16)
    return protocol.transmit_shm(data, 2, 2, { tmux_mode = false })
  end)
  posix.getpid = original_getpid
  check(ok, "transmit_shm failed: " .. tostring(sequence))
  check(type(sequence) == "string" and type(name) == "string",
    "transmit_shm did not return sequence and name")
  check(name:match("^/lt_9999999_%d+$") ~= nil,
    "generated shm name does not use compact prefix: " .. tostring(name))
  check(#name <= 24, "generated shm name exceeds 24 chars: " .. name)
  if name then posix.shm_unlink(name) end
end

local function check_osx_metadata()
  local loader, load_err = loadfile(root .. "/cursed/ffi/platform_osx.lua")
  check(loader ~= nil and load_err == nil,
    "platform_osx.lua syntax error: " .. tostring(load_err))

  check(type(osx.CDEF) == "string" and #osx.CDEF > 0, "platform_osx CDEF missing")
  local required_cdef = {
    "struct termios",
    "c_cc[20]",
    "struct winsize",
    "struct kevent",
    "int ioctl(int fd, unsigned long request, ...);",
    "int fcntl(int fd, int cmd, ...);",
    "int shm_open(const char *name, int oflag, ...);",
    "int kqueue(void);",
    "int kevent(int kq, const struct kevent *changelist, int nchanges,",
    "void *signal(int sig, void *handler);",
  }
  for i = 1, #required_cdef do
    check(osx.CDEF:find(required_cdef[i], 1, true) ~= nil,
      "platform_osx CDEF missing: " .. required_cdef[i])
  end

  local expected = {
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
    CLOCK_MONOTONIC = 6,
    F_GETFL = 3,
    F_SETFL = 4,
    O_NONBLOCK = 0x4,
    O_RDWR = 0x2,
    O_CREAT = 0x200,
    O_EXCL = 0x800,
    PROT_READ = 0x1,
    PROT_WRITE = 0x2,
    MAP_SHARED = 0x1,
    EVFILT_READ = -1,
    EVFILT_SIGNAL = -6,
    EV_ADD = 0x1,
    EV_ENABLE = 0x4,
    EV_CLEAR = 0x20,
    SIGWINCH = 28,
    SIGINT = 2,
    SIGTERM = 15,
  }
  for key, value in pairs(expected) do
    check(osx.constants[key] == value,
      string.format("platform_osx.%s = %s, expected %s",
        key, tostring(osx.constants[key]), tostring(value)))
    check(osx[key] == value, "platform_osx top-level constant missing: " .. key)
  end

  local expected_sizes = {
    ["struct termios"] = 72,
    ["struct winsize"] = 8,
    ["struct timespec"] = 16,
    ["struct kevent"] = 32,
    ["tcflag_t"] = 8,
    ["speed_t"] = 8,
    ["cc_t"] = 1,
  }
  local found_sizes = {}
  for i = 1, #osx.ABI_SIZES do
    found_sizes[osx.ABI_SIZES[i][1]] = osx.ABI_SIZES[i][2]
  end
  for name, size in pairs(expected_sizes) do
    check(found_sizes[name] == size,
      "platform_osx size metadata wrong for " .. name)
  end

  local expected_offsets = {
    ["struct termios.c_iflag"] = 0,
    ["struct termios.c_oflag"] = 8,
    ["struct termios.c_cflag"] = 16,
    ["struct termios.c_lflag"] = 24,
    ["struct termios.c_cc"] = 32,
    ["struct termios.c_ispeed"] = 56,
    ["struct termios.c_ospeed"] = 64,
    ["struct kevent.ident"] = 0,
    ["struct kevent.filter"] = 8,
    ["struct kevent.flags"] = 10,
    ["struct kevent.fflags"] = 12,
    ["struct kevent.data"] = 16,
    ["struct kevent.udata"] = 24,
  }
  local found_offsets = {}
  for i = 1, #osx.ABI_OFFSETS do
    local entry = osx.ABI_OFFSETS[i]
    found_offsets[entry[1] .. "." .. entry[2]] = entry[3]
  end
  for name, offset in pairs(expected_offsets) do
    check(found_offsets[name] == offset,
      "platform_osx offset metadata wrong for " .. name)
  end

  check(ffi.sizeof("struct kevent") == 32, "kevent struct size must be 32")
  check(ffi.offsetof("struct kevent", "ident") == 0, "kevent ident offset")
  check(ffi.offsetof("struct kevent", "filter") == 8, "kevent filter offset")
  check(ffi.offsetof("struct kevent", "flags") == 10, "kevent flags offset")
  check(ffi.offsetof("struct kevent", "fflags") == 12, "kevent fflags offset")
  check(ffi.offsetof("struct kevent", "data") == 16, "kevent data offset")
  check(ffi.offsetof("struct kevent", "udata") == 24, "kevent udata offset")

  if ffi.os == "OSX" then
    check(osx.assert_abi() == true, "platform_osx assert_abi should succeed on macOS")
    check(ffi.sizeof("struct termios") == 72, "macOS termios size")
    check(ffi.offsetof("struct termios", "c_cc") == 32, "macOS termios c_cc")
    check(ffi.offsetof("struct termios", "c_ispeed") == 56, "macOS termios c_ispeed")
    check(ffi.offsetof("struct termios", "c_ospeed") == 64, "macOS termios c_ospeed")
  else
    local ok, err = pcall(osx.assert_abi)
    check(not ok and tostring(err):find("require macOS", 1, true) ~= nil,
      "platform_osx.assert_abi should require macOS on non-Darwin hosts")
  end
end

local function check_kqueue_dispatch()
  local calls = {
    polls = {},
    ignored_signals = {},
    restored_signals = {},
  }
  local mock_kevent = {}

  function mock_kevent.kqueue()
    calls.kqueue = (calls.kqueue or 0) + 1
    return 77
  end

  function mock_kevent.ignore_signal(sig)
    calls.ignored_signals[#calls.ignored_signals + 1] = sig
    return "prev_" .. tostring(sig)
  end

  function mock_kevent.restore_signal(sig, handler)
    calls.restored_signals[#calls.restored_signals + 1] = { sig = sig, handler = handler }
  end

  function mock_kevent.close(fd)
    calls.close = (calls.close or 0) + 1
    calls.closed_fd = fd
    return 0
  end

  function mock_kevent.kevent(kq, changes, nchanges, events, nevents, timeout)
    calls.last_kq = kq
    if changes ~= nil then
      calls.reg_nchanges = nchanges
      calls.reg_nevents = nevents
      calls.reg = {}
      for i = 0, nchanges - 1 do
        local c = changes[i]
        calls.reg["ident" .. i] = tonumber(c.ident)
        calls.reg["filter" .. i] = tonumber(c.filter)
        calls.reg["flags" .. i] = tonumber(c.flags)
      end
      return 0
    end
    calls.polls[#calls.polls + 1] = {
      kq = kq,
      nevents = nevents,
      events_ptr = tostring(events),
      timeout_ptr = timeout ~= nil and tostring(timeout) or nil,
      timeout_sec = timeout ~= nil and tonumber(timeout[0].tv_sec) or nil,
      timeout_nsec = timeout ~= nil and tonumber(timeout[0].tv_nsec) or nil,
    }
    local index = #calls.polls
    if calls.inject_eintr and index == 1 then
      ffi.errno(osx.EINTR)
      return -1
    end
    local step = index - (calls.inject_eintr and 1 or 0)
    if step == 1 then
      events[0].ident = osx.SIGWINCH
      events[0].filter = osx.EVFILT_SIGNAL
      events[0].flags = 0
      events[0].fflags = 0
      events[0].data = 1
      return 1
    elseif step == 2 then
      events[0].ident = 0
      events[0].filter = osx.EVFILT_READ
      events[0].flags = 0
      events[0].fflags = 0
      events[0].data = 0
      return 1
    elseif step == 3 then
      events[0].ident = 0
      events[0].filter = osx.EVFILT_READ
      events[0].flags = osx.EV_ERROR
      events[0].fflags = 0
      events[0].data = osx.EBADF
      return 1
    elseif step == 4 then
      return 0
    elseif step == 5 then
      events[0].ident = osx.SIGTERM
      events[0].filter = osx.EVFILT_SIGNAL
      events[0].flags = 0
      events[0].fflags = 0
      events[0].data = 1
      return 1
    end
    return 0
  end

  local backend, err = osx.KqueueBackend.new(0, { kevent = mock_kevent })
  check(backend ~= nil, "mock kqueue backend failed: " .. tostring(err))
  check(calls.kqueue == 1 and calls.last_kq == 77, "kqueue() not called")
  check(#calls.ignored_signals == 5
    and calls.ignored_signals[1] == osx.SIGWINCH
    and calls.ignored_signals[2] == osx.SIGINT
    and calls.ignored_signals[3] == osx.SIGTERM
    and calls.ignored_signals[4] == osx.SIGHUP
    and calls.ignored_signals[5] == osx.SIGQUIT,
    "SIGWINCH, SIGINT, SIGTERM, SIGHUP, and SIGQUIT were not ignored")
  check(calls.reg_nchanges == 6 and calls.reg_nevents == 0,
    "six kevent changes should be registered")
  check(calls.reg.ident0 == 0 and calls.reg.filter0 == osx.EVFILT_READ,
    "fd_in EVFILT_READ registration wrong")
  check(calls.reg.flags0 == bit.bor(osx.EV_ADD, osx.EV_ENABLE),
    "fd_in registration flags wrong")
  local sig_flags = bit.bor(osx.EV_ADD, osx.EV_ENABLE, osx.EV_CLEAR)
  check(calls.reg.ident1 == osx.SIGWINCH
    and calls.reg.filter1 == osx.EVFILT_SIGNAL
    and band(calls.reg.flags1, sig_flags) == sig_flags,
    "SIGWINCH EVFILT_SIGNAL registration wrong")
  check(calls.reg.ident2 == osx.SIGINT
    and calls.reg.filter2 == osx.EVFILT_SIGNAL
    and band(calls.reg.flags2, sig_flags) == sig_flags,
    "SIGINT EVFILT_SIGNAL registration wrong")
  check(calls.reg.ident3 == osx.SIGTERM
    and calls.reg.filter3 == osx.EVFILT_SIGNAL
    and band(calls.reg.flags3, sig_flags) == sig_flags,
    "SIGTERM EVFILT_SIGNAL registration wrong")
  check(calls.reg.ident4 == osx.SIGHUP and calls.reg.ident5 == osx.SIGQUIT,
    "SIGHUP and SIGQUIT EVFILT_SIGNAL registration wrong")

  local saved_events = backend._events_buf
  local saved_timeout = backend._timeout_ts

  calls.inject_eintr = true
  local n, readable, winch, term_sig = backend:poll(1234)
  check(n == 1 and readable == false and winch == true and term_sig == nil,
    "SIGWINCH event dispatch wrong")
  check(#calls.polls == 2, "EINTR should trigger a kevent retry")
  check(calls.polls[1].events_ptr == calls.polls[2].events_ptr,
    "events buffer should be reused")
  check(calls.polls[2].nevents == 6, "kevent should poll six events")
  check(calls.polls[2].timeout_sec == 1
    and calls.polls[2].timeout_nsec == 234000000,
    "timeout timespec conversion wrong")
  check(backend._events_buf == saved_events and backend._timeout_ts == saved_timeout,
    "per-poll C array allocation detected")

  n, readable, winch, term_sig = backend:poll(0)
  check(n == 1 and readable == true and winch == false and term_sig == nil,
    "EVFILT_READ dispatch wrong")
  check(calls.polls[#calls.polls].timeout_sec == 0
    and calls.polls[#calls.polls].timeout_nsec == 0,
    "zero timeout conversion wrong")

  n, readable, winch = backend:poll(0)
  check(n == nil and readable ~= nil and winch == osx.EBADF,
    "EV_ERROR event should return an error")

  n, readable, winch, term_sig = backend:poll(-1)
  check(n == 0 and readable == false and winch == false and term_sig == nil,
    "timeout without events should return 0")
  check(calls.polls[#calls.polls].timeout_ptr == nil,
    "negative timeout should pass NULL timespec")

  n, readable, winch, term_sig = backend:poll(0)
  check(n == 1 and readable == false and winch == false and term_sig == osx.SIGTERM,
    "SIGTERM event dispatch wrong")

  check(backend:close() == true, "backend close")
  check(backend:close() == true, "backend second close")
  check(calls.close == 1 and calls.closed_fd == 77,
    "kqueue fd should be closed exactly once")
  check(#calls.restored_signals == 5,
    "signal handlers should be restored exactly once on close")

  -- Global injection path used by the parity test harness.
  calls.inject_eintr = false
  osx.set_backend_ops({ kevent = mock_kevent })
  local injected, injected_err = osx.new_kqueue_backend(0)
  check(injected ~= nil, "injected ops backend failed: " .. tostring(injected_err))
  injected:close()
  osx.set_backend_ops(nil)

  local failed_kq, failed_err = osx.KqueueBackend.new(0, {
    kqueue = function()
      ffi.errno(osx.EBADF)
      return -1
    end,
  })
  check(failed_kq == nil and failed_err ~= nil, "kqueue failure should return error")

  local reg_close = 0
  local reg_restored = {}
  local failed_reg, reg_err = osx.KqueueBackend.new(0, {
    kqueue = function() return 88 end,
    ignore_signal = function(sig) return "orig_" .. tostring(sig) end,
    restore_signal = function(sig, handler)
      reg_restored[#reg_restored + 1] = { sig = sig, handler = handler }
    end,
    kevent = function()
      ffi.errno(osx.EBADF)
      return -1
    end,
    close = function() reg_close = reg_close + 1 end,
  })
  check(failed_reg == nil and reg_err ~= nil, "kevent register failure should fail")
  check(reg_close == 1, "failed registration should close kqueue fd")
  check(#reg_restored == 5, "failed registration should restore signal handlers")

  -- Exercise Terminal's macOS poll_events path using the injected backend.
  local fake_backend = {
    events = { { 1, false, true, nil }, { 0, false, false, nil }, { 1, false, false, osx.SIGINT } },
    index = 0,
    closed = 0,
  }
  function fake_backend:poll(timeout_ms)
    self.index = self.index + 1
    local event = self.events[self.index] or { 0, false, false, nil }
    return event[1], event[2], event[3], event[4]
  end
  function fake_backend:close()
    self.closed = self.closed + 1
    return true
  end
  local term, term_err = Terminal.new(0, 1, { kqueue_backend = fake_backend })
  check(term ~= nil, "terminal with mock backend failed: " .. tostring(term_err))
  term.get_size = function() return 42, 132, 1320, 840 end
  local ev, rows, cols, xpix, ypix = term:poll_events(10)
  check(ev == "resize" and rows == 42 and cols == 132
    and xpix == 1320 and ypix == 840,
    "terminal kqueue resize dispatch wrong")
  ev = term:poll_events(10)
  check(ev == nil, "terminal kqueue timeout should return nil")
  local sig_ev, sig_num = term:poll_events(10)
  check(sig_ev == "signal" and sig_num == osx.SIGINT,
    "terminal kqueue SIGINT dispatch wrong")
  check(term._pending_term_signal == osx.SIGINT,
    "terminal kqueue should set _pending_term_signal")
  term:close()
  check(fake_backend.closed == 1, "terminal close should close kqueue backend")
end

local ok, err = xpcall(function()
  check_compact_shm_names()
  check_osx_metadata()
  check_kqueue_dispatch()
end, debug.traceback)

if not ok then error(err, 0) end

print("[PASS] test_platform_parity.lua")
return true
