local ffi = require("ffi")

local function load_platform(short_name, filename)
  local full_name = "src.ffi." .. short_name
  local alt_name = "ffi." .. short_name
  for _, name in ipairs({ full_name, alt_name }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, load_err = loadfile(dir .. "/" .. filename)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      package.loaded[alt_name] = mod
      return mod
    end
    error(load_err, 0)
  end
  return require(full_name)
end

local platform
local os_name = ffi.os
if os_name == "Linux" then
  platform = load_platform("platform_linux", "platform_linux.lua")
elseif os_name == "OSX" then
  platform = load_platform("platform_osx", "platform_osx.lua")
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

local function monotonic_sec()
  if C.clock_gettime(constants.CLOCK_MONOTONIC, monotonic_ts) == -1 then
    return fail_errno()
  end
  return tonumber(monotonic_ts[0].tv_sec)
    + tonumber(monotonic_ts[0].tv_nsec) / 1000000000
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

local M = {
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
