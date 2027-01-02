local ffi = require("ffi")
local bit = require("bit")
local Guard = require("cursed.core.jit_guard")

local platform
local os_name = ffi.os
if os_name == "Linux" then
  platform = require("cursed.ffi.platform_linux")
elseif os_name == "OSX" then
  platform = require("cursed.ffi.platform_osx")
else
  error("posix: unsupported OS " .. tostring(os_name), 0)
end

local C = platform.C
local constants = platform.constants
local shm_lib = C

if platform.name == "linux" then
  local ok_libc = pcall(function() return C.shm_open, C.shm_unlink end)
  if not ok_libc then
    local ok_rt, rt = pcall(ffi.load, "rt")
    if ok_rt then shm_lib = rt end
  end
end

local function strerror(errnum)
  return ffi.string(C.strerror(errnum))
end

local function fail_errno()
  local e = ffi.errno()
  return nil, strerror(e), e
end

local function tcgetattr(fd, termios_p)
  if C.tcgetattr(fd, termios_p) == -1 then return fail_errno() end
  return true
end

local function tcsetattr(fd, optional_actions, termios_p)
  if optional_actions == nil then optional_actions = constants.TCSANOW end
  if C.tcsetattr(fd, optional_actions, termios_p) == -1 then return fail_errno() end
  return true
end

local function ioctl(fd, request, arg)
  local result
  if arg == nil then
    result = C.ioctl(fd, request)
  elseif type(arg) == "number" then
    result = C.ioctl(fd, request, ffi.cast("int", arg))
  else
    result = C.ioctl(fd, request, ffi.cast("void *", arg))
  end
  if result == -1 then return fail_errno() end
  return result
end

local function poll(fds, nfds, timeout)
  local result = C.poll(fds, nfds, timeout)
  if result == -1 then return fail_errno() end
  return result
end

local function read(fd, buf, count)
  local raw = C.read(fd, buf, count)
  local errnum = ffi.errno()
  local result = tonumber(raw)
  if result == -1 then return nil, strerror(errnum), errnum end
  return result
end

local function write(fd, buf, count)
  local raw = C.write(fd, buf, count)
  local errnum = ffi.errno()
  local result = tonumber(raw)
  if result == -1 then return nil, strerror(errnum), errnum end
  return result
end

local function fcntl(fd, cmd, arg)
  local result
  if arg == nil then
    result = C.fcntl(fd, cmd)
  elseif type(arg) == "number" then
    result = C.fcntl(fd, cmd, ffi.cast("int", arg))
  else
    result = C.fcntl(fd, cmd, ffi.cast("void *", arg))
  end
  if result == -1 then return fail_errno() end
  return result
end

local function shm_open(name, oflag, mode)
  local open_mode = mode
  if open_mode == nil then open_mode = 0x180 end
  local fd
  if platform.name == "osx" then
    fd = shm_lib.shm_open(name, oflag, ffi.cast("int", open_mode))
  else
    fd = shm_lib.shm_open(name, oflag, open_mode)
  end
  if fd == -1 then return fail_errno() end
  return fd
end

local function shm_unlink(name)
  if shm_lib.shm_unlink(name) == -1 then return fail_errno() end
  return true
end

local function ftruncate(fd, length)
  if C.ftruncate(fd, length) == -1 then return fail_errno() end
  return true
end

local posix_fallocate = nil
if platform.name == "linux" then
  pcall(ffi.cdef, "int posix_fallocate(int fd, off_t offset, off_t len);")
  local EINTR = constants.EINTR

  -- Unlike the other calls this returns the error number and leaves errno alone.
  posix_fallocate = function(fd, offset, length)
    local e
    repeat
      e = C.posix_fallocate(fd, offset, length)
    until e ~= EINTR
    if e ~= 0 then return nil, strerror(e), e end
    return true
  end
end

local MAP_FAILED = ffi.cast("void *", -1)

-- Live mappings, keyed by page number: mapped addresses are page aligned, so
-- the key is an exact double even for 57-bit addresses.
local mmap_len = {}
-- The pointer object each mapping was returned as. When an address is reused,
-- this tells the finalizer of a stale pointer that the mapping isn't its own.
local mmap_owner = setmetatable({}, { __mode = "v" })

local function mmap_key(ptr)
  return tonumber(ffi.cast("uintptr_t", ptr) / 4096)
end

local function finalize_mmap(ptr)
  local key = mmap_key(ptr)
  local len = mmap_len[key]
  if len == nil then return end
  local owner = mmap_owner[key]
  if owner ~= nil and not rawequal(owner, ptr) then return end
  mmap_len[key] = nil
  mmap_owner[key] = nil
  C.munmap(ptr, len)
end

local function mmap(addr, length, prot, flags, fd, offset)
  local ptr = C.mmap(addr, length, prot, flags, fd, offset or 0)
  if ptr == MAP_FAILED then return fail_errno() end
  local key = mmap_key(ptr)
  ffi.gc(ptr, finalize_mmap)
  mmap_len[key] = length
  mmap_owner[key] = ptr
  return ptr
end

local function munmap(addr, length)
  if addr == nil then
    local e = constants.EINVAL or 22
    return nil, strerror(e), e
  end
  local vptr = ffi.cast("void *", addr)
  if C.munmap(vptr, length) == -1 then return fail_errno() end
  local key = mmap_key(vptr)
  mmap_len[key] = nil
  mmap_owner[key] = nil
  pcall(ffi.gc, addr, nil)
  return true
end

local function close(fd)
  if C.close(fd) == -1 then return fail_errno() end
  return true
end

local function getpid()
  return tonumber(C.getpid())
end

local function isatty(fd)
  local result = C.isatty(fd)
  if result == -1 then return fail_errno() end
  return result ~= 0
end

local monotonic_ts = ffi.new("struct timespec[1]")

-- The low halves of tv_sec and tv_nsec, on the little-endian targets. Interpreted code
-- would allocate a 64-bit cdata for each field.
local monotonic_words = ffi.cast("int32_t *", monotonic_ts)
assert(ffi.offsetof("struct timespec", "tv_nsec") == 8 and ffi.abi("le"))

local function monotonic_sec()
  if C.clock_gettime(constants.CLOCK_MONOTONIC, monotonic_ts) == -1 then
    return fail_errno()
  end
  return monotonic_words[0] + monotonic_words[2] / 1000000000
end

local function sigemptyset(set)
  if C.sigemptyset(set) == -1 then return fail_errno() end
  return true
end

local function sigfillset(set)
  if C.sigfillset(set) == -1 then return fail_errno() end
  return true
end

local function sigaddset(set, signum)
  if C.sigaddset(set, signum) == -1 then return fail_errno() end
  return true
end

local function sigprocmask(how, set, oldset)
  if C.sigprocmask(how, set, oldset) == -1 then return fail_errno() end
  return true
end

local function signalfd(fd, mask, flags)
  local sfd = C.signalfd(fd, mask, flags)
  if sfd == -1 then return fail_errno() end
  return sfd
end

-- Pseudoterminals -------------------------------------------------------------

-- Own names, so that a host app's declarations of the same functions can't clash. What
-- the forked child calls returns an int, which unlike a pointer or ssize_t isn't boxed.
local function declare(cdef)
  local ok, err = pcall(ffi.cdef, cdef)
  if not ok and not tostring(err):match("redefine") then error(err, 0) end
end

declare([[
typedef struct CursedPty { int fd; int slave; int pid; } CursedPty;
int cursed_fork(void) __asm__("fork");
int cursed_setsid(void) __asm__("setsid");
int cursed_dup2(int oldfd, int newfd) __asm__("dup2");
int cursed_chdir(const char *path) __asm__("chdir");
int cursed_execve(const char *path, char *const *argv, char *const *envp) __asm__("execve");
void cursed_exit(int status) __asm__("_exit");
int cursed_signal(int sig, void *handler) __asm__("signal");
int cursed_sigfillset(void *set) __asm__("sigfillset");
int cursed_sigprocmask(int how, const void *set, void *oldset) __asm__("sigprocmask");
int cursed_waitpid(int pid, int *status, int options) __asm__("waitpid");
int cursed_kill(int pid, int sig) __asm__("kill");
int cursed_access(const char *path, int mode) __asm__("access");
int cursed_open(const char *path, int oflag, ...) __asm__("open");
int cursed_openpt(int oflag) __asm__("posix_openpt");
int cursed_grantpt(int fd) __asm__("grantpt");
int cursed_unlockpt(int fd) __asm__("unlockpt");
char *cursed_ptsname(int fd) __asm__("ptsname");
ssize_t cursed_read(int fd, void *buf, size_t count) __asm__("read");
ssize_t cursed_write(int fd, const void *buf, size_t count) __asm__("write");
int cursed_getdtablesize(void) __asm__("getdtablesize");
int cursed_close_range(unsigned int first, unsigned int last, int flags) __asm__("close_range");
]])
if platform.name == "osx" then
  declare('char ***cursed_environ(void) __asm__("_NSGetEnviron");')
else
  declare('extern char **cursed_environ __asm__("environ");')
end

-- Bound before any fork: resolving a symbol allocates.
local c_fork, c_setsid, c_dup2, c_chdir = C.cursed_fork, C.cursed_setsid, C.cursed_dup2, C.cursed_chdir
local c_execve, c_exit, c_signal = C.cursed_execve, C.cursed_exit, C.cursed_signal
local c_sigprocmask, c_ioctl, c_close = C.cursed_sigprocmask, C.ioctl, C.close
local c_read, c_write = C.cursed_read, C.cursed_write
local TIOCSCTTY, SIG_SETMASK = constants.TIOCSCTTY, constants.SIG_SETMASK
local EAGAIN, EINTR = constants.EAGAIN, constants.EINTR
local MAX_CLOSED_FD = 65535
-- A variadic argument, for which a Lua number would be passed as a double.
local INT_ZERO = ffi.cast("int", 0)
-- Linux 5.9 with glibc 2.34. Only for descriptors above MAX_CLOSED_FD.
local has_close_range, c_close_range = pcall(function() return C.cursed_close_range end)

-- At least as large as any sigset_t.
local full_mask, old_mask = ffi.new("uint64_t[16]"), ffi.new("uint64_t[16]")
local empty_mask = ffi.new("uint64_t[16]")
local wait_status = ffi.new("int[1]")

-- The child only runs interpreted bytecode and async-signal-safe C calls that neither
-- allocate nor return: the collector is stopped, since a finalizer could unlink the
-- parent's shared memory, and all signals are blocked until their handlers are reset.
local function fork_exec(slave, path, argv, envp, has_cwd, cwd, max_fd)
  local pid = c_fork()
  if pid ~= 0 then return pid end
  if c_setsid() == -1 or c_ioctl(slave, TIOCSCTTY, INT_ZERO) == -1
    or c_dup2(slave, 0) == -1 or c_dup2(slave, 1) == -1 or c_dup2(slave, 2) == -1 then
    c_exit(126)
  end
  -- Including what the host opened without close-on-exec, which may be its terminal.
  c_close(slave)
  for fd = 3, max_fd do c_close(fd) end
  if has_close_range then c_close_range(max_fd + 1, 0x7FFFFFFF, 0) end
  for sig = 1, 31 do c_signal(sig, nil) end
  c_sigprocmask(SIG_SETMASK, empty_mask, nil)
  if has_cwd and c_chdir(cwd) == -1 then c_exit(126) end
  c_execve(path, argv, envp)
  c_exit(127)
end
Guard.off(fork_exec)

local function set_flag(fd, get, set, flag)
  local flags = fcntl(fd, get)
  if not flags then return nil end
  return fcntl(fd, set, bit.bor(flags, flag))
end

local winsize = ffi.new("struct winsize")

local function set_winsize(fd, cols, rows)
  winsize.ws_col, winsize.ws_row = cols, rows
  if C.ioctl(fd, constants.TIOCSWINSZ, ffi.cast("void *", winsize)) == -1 then
    return fail_errno()
  end
  return true
end

-- A NULL-terminated `char *` array. The returned storage has to be kept alive.
local function string_array(list)
  local size = 0
  for i = 1, #list do size = size + #list[i] + 1 end
  local storage = ffi.new("char[?]", size + 1)
  local array = ffi.new("char *[?]", #list + 1)
  local pos = 0
  for i = 1, #list do
    ffi.copy(storage + pos, list[i])
    array[i - 1] = storage + pos
    pos = pos + #list[i] + 1
  end
  return array, storage
end

local function environment()
  local env = C.cursed_environ
  if platform.name == "osx" then env = env()[0] end
  local list = {}
  if env == nil then return list end
  local i = 0
  while env[i] ~= nil do
    i = i + 1
    list[i] = ffi.string(env[i - 1])
  end
  return list
end

local function is_directory(path)
  return C.cursed_access(path .. "/.", constants.X_OK) == 0
end

local function is_executable(path)
  return C.cursed_access(path, constants.X_OK) == 0 and not is_directory(path)
end

-- 0 while the child runs, 1 once it is reaped (its exit code is the second result,
-- 128 + n after signal n), -1 if its status is lost, as when SIGCHLD is ignored.
local function pty_reap(pty)
  if pty.pid <= 0 then return -1 end
  local result = C.cursed_waitpid(pty.pid, wait_status, constants.WNOHANG)
  if result == 0 then return 0 end
  if result == -1 then
    if ffi.errno() == EINTR then return 0 end
    pty.pid = 0
    return -1
  end
  pty.pid = 0
  local status = wait_status[0]
  local signo = bit.band(status, 0x7F)
  if signo ~= 0 then return 1, 128 + signo end
  return 1, bit.band(bit.rshift(status, 8), 0xFF)
end

-- Children that were killed but had not ended when their CursedPty was given up.
local orphans, orphan_count = {}, 0

local function pty_abandon(pty)
  if pty.pid <= 0 then return end
  orphan_count = orphan_count + 1
  orphans[orphan_count] = pty.pid
  pty.pid = 0
end

-- Reaps the ones that have ended since, without waiting.
local function pty_drain()
  for i = orphan_count, 1, -1 do
    if C.cursed_waitpid(orphans[i], wait_status, constants.WNOHANG) ~= 0 then
      orphans[i] = orphans[orphan_count]
      orphans[orphan_count] = nil
      orphan_count = orphan_count - 1
    end
  end
end

-- Returns the result of pty_reap and only signals if that is 0: a child that hasn't been
-- reaped keeps its pid, so that no other process can be hit. The child leads its own
-- process group, but there is none until its setsid has run.
local function pty_signal(pty, signo)
  if pty.fd < 0 then return pty_reap(pty) end
  local state, code = pty_reap(pty)
  if state == 0 and C.cursed_kill(-pty.pid, signo) == -1 then
    C.cursed_kill(pty.pid, signo)
  end
  return state, code
end

local function pty_close_fd(pty)
  if pty.slave >= 0 then
    C.close(pty.slave)
    pty.slave = -1
  end
  if pty.fd >= 0 then
    C.close(pty.fd)
    pty.fd = -1
  end
end

local discarded = ffi.new("uint8_t[4096]")

-- Output is thrown away meanwhile, as Darwin can't finish an exit while it is unread.
local function wait_exit(pty, timeout_ms)
  local state, code = pty_reap(pty)
  local waited = 0
  while state == 0 and waited < timeout_ms do
    if pty.fd >= 0 then c_read(pty.fd, discarded, 4096) end
    C.poll(nil, 0, 1)
    waited = waited + 1
    state, code = pty_reap(pty)
  end
  return state, code
end

-- Hangs up, escalates to SIGKILL after grace_ms, reaps the child and closes the
-- master. Idempotent. Returns the exit code if this call reaped the child.
local function pty_close(pty, grace_ms)
  pty_drain()
  local state, code = pty_signal(pty, constants.SIGHUP)
  if state == 0 then state, code = pty_signal(pty, constants.SIGTERM) end
  if state == 0 then state, code = pty_signal(pty, constants.SIGCONT) end
  if state == 0 then state, code = wait_exit(pty, grace_ms) end
  if state == 0 then state, code = pty_signal(pty, constants.SIGKILL) end
  pty_close_fd(pty)
  if state == 0 then state, code = wait_exit(pty, 1000) end
  pty_abandon(pty)
  return state == 1 and code or nil
end

-- May run in the middle of a frame, so that it never waits.
local function finalize_pty(pty)
  if pty_signal(pty, constants.SIGHUP) == 0 then pty_signal(pty, constants.SIGKILL) end
  pty_close_fd(pty)
  pty_reap(pty)
  pty_abandon(pty)
end

-- Runs `path` (not looked up in PATH) with the argv and envp lists of strings as the
-- leader of a new session on a new pseudoterminal. Returns a CursedPty whose master is
-- nonblocking and close-on-exec.
local function pty_spawn(path, argv, envp, cwd, cols, rows)
  pty_drain()
  -- Before anything is opened, because running out of memory raises an error.
  local c_argv, argv_storage = string_array(argv)
  local c_envp, envp_storage = string_array(envp)
  local paths, paths_storage = string_array({ path, cwd or "." })
  local c_path, c_cwd = paths[0], paths[1]
  local max_fd = math.min(C.cursed_getdtablesize() - 1, MAX_CLOSED_FD)

  local oflag = bit.bor(constants.O_RDWR, constants.O_NOCTTY)
  local cloexec = bit.bor(oflag, constants.O_CLOEXEC)
  -- Darwin's posix_openpt rejects other flags.
  local master = C.cursed_openpt(platform.name == "osx" and oflag or cloexec)
  if master == -1 then return fail_errno() end
  local pty = ffi.gc(ffi.new("CursedPty", master, -1, 0), finalize_pty)
  local function fail(err, errnum)
    if err == nil then
      errnum = ffi.errno()
      err = strerror(errnum)
    end
    pty_close_fd(pty)
    return nil, err, errnum
  end

  if C.cursed_grantpt(master) == -1 or C.cursed_unlockpt(master) == -1 then return fail() end
  local name = C.cursed_ptsname(master)
  if name == nil then return fail() end
  local slave = C.cursed_open(name, cloexec)
  if slave == -1 then return fail() end
  pty.slave = slave
  -- The child replaces 0 to 2.
  if master <= 2 or slave <= 2 then return fail("standard input or output is closed") end
  if not set_flag(master, constants.F_GETFD, constants.F_SETFD, constants.FD_CLOEXEC)
    or not set_flag(slave, constants.F_GETFD, constants.F_SETFD, constants.FD_CLOEXEC)
    or not set_flag(master, constants.F_GETFL, constants.F_SETFL, constants.O_NONBLOCK)
    or not set_winsize(slave, cols, rows) then
    return fail()
  end

  -- A hook of the host would also run in the child.
  local hook, hook_mask, hook_count = debug.gethook()
  if type(hook) == "function" then debug.sethook() end
  collectgarbage("stop")
  C.cursed_sigfillset(full_mask)
  c_sigprocmask(SIG_SETMASK, full_mask, old_mask)
  local pid = fork_exec(slave, c_path, c_argv, c_envp, cwd ~= nil, c_cwd, max_fd)
  local errnum = ffi.errno()
  if type(hook) == "function" then debug.sethook(hook, hook_mask, hook_count) end
  c_sigprocmask(SIG_SETMASK, old_mask, nil)
  collectgarbage("restart")
  if pid == -1 then return fail(strerror(errnum), errnum) end
  pty.pid = pid
  C.close(slave)
  pty.slave = -1
  -- Keeps the strings alive until here.
  return pty, argv_storage and envp_storage and paths_storage and nil
end
Guard.off(pty_spawn)

-- Bytes read, 0 when none are available, or -1 when the other side is closed.
local function pty_read(fd, buf, count)
  local n = tonumber(c_read(fd, buf, count))
  if n > 0 then return n end
  if n == 0 then return -1 end
  local e = ffi.errno()
  if e == EAGAIN or e == EINTR then return 0 end
  return -1
end

-- Bytes written, 0 when the buffer of the terminal is full, or -1 on errors.
local function pty_write(fd, buf, offset, count)
  local n = tonumber(c_write(fd, ffi.cast("const uint8_t *", buf) + offset, count))
  if n >= 0 then return n end
  local e = ffi.errno()
  if e == EAGAIN or e == EINTR then return 0 end
  return -1
end

local pty = {
  spawn = pty_spawn,
  read = pty_read,
  write = pty_write,
  resize = set_winsize,
  reap = pty_reap,
  drain = pty_drain,
  close = pty_close,
  close_fd = pty_close_fd,
  environment = environment,
  is_directory = is_directory,
  is_executable = is_executable,
}

local M = {
  pty = pty,
  ffi = ffi,
  C = C,
  os = os_name,
  platform = platform.name,
  PLATFORM = platform.name,
  backend = platform.backend,
  is_linux = platform.name == "linux",
  is_osx = platform.name == "osx",
  constants = constants,
  CDEF = platform.CDEF,
  assert_abi = platform.assert_abi,
  strerror = strerror,
  tcgetattr = tcgetattr,
  tcsetattr = tcsetattr,
  ioctl = ioctl,
  poll = poll,
  read = read,
  write = write,
  fcntl = fcntl,
  shm_open = shm_open,
  shm_unlink = shm_unlink,
  ftruncate = ftruncate,
  posix_fallocate = posix_fallocate,
  mmap = mmap,
  munmap = munmap,
  close = close,
  getpid = getpid,
  isatty = isatty,
  monotonic_sec = monotonic_sec,
}

if platform.name == "linux" then
  M.sigemptyset = sigemptyset
  M.sigfillset = sigfillset
  M.sigaddset = sigaddset
  M.sigprocmask = sigprocmask
  M.signalfd = signalfd
else
  M.KqueueBackend = platform.KqueueBackend
  M.Kqueue = platform.Kqueue
  M.new_kqueue_backend = platform.new_kqueue_backend
  M.create_kqueue_backend = platform.create_kqueue_backend
  M.kqueue = platform.kqueue
  M.kevent = platform.kevent
  M.set_backend_ops = platform.set_backend_ops
end

for name, value in pairs(constants) do
  if M[name] == nil then M[name] = value end
end

return M
