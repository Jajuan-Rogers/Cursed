local function find_root()
  local script = (arg and arg[0]) or "tests/test_ffi_abi.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/ffi/posix.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local bit = require("bit")
local posix = require("cursed.ffi.posix")
local ffi = posix.ffi

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

assert(posix.assert_abi() == true, "assert_abi() should succeed")

check(ffi.sizeof("struct winsize") == 8, "winsize size changed")
check(ffi.sizeof("struct pollfd") == 8, "pollfd size changed")
check(ffi.offsetof("struct winsize", "ws_col") == 2, "winsize ws_col offset changed")
check(ffi.offsetof("struct pollfd", "revents") == 6, "pollfd revents offset changed")

if ffi.os == "Linux" then
  check(ffi.sizeof("struct termios") == 60, "Linux termios size changed")
  check(ffi.offsetof("struct termios", "c_cc") == 17, "Linux termios c_cc offset changed")
  check(posix.platform == "linux", "platform should be linux")
elseif ffi.os == "OSX" then
  check(ffi.sizeof("struct termios") == 72, "macOS termios size changed")
  check(ffi.offsetof("struct termios", "c_iflag") == 0, "macOS termios c_iflag changed")
  check(ffi.offsetof("struct termios", "c_oflag") == 8, "macOS termios c_oflag changed")
  check(ffi.offsetof("struct termios", "c_cflag") == 16, "macOS termios c_cflag changed")
  check(ffi.offsetof("struct termios", "c_lflag") == 24, "macOS termios c_lflag changed")
  check(ffi.offsetof("struct termios", "c_cc") == 32, "macOS termios c_cc changed")
  check(ffi.offsetof("struct termios", "c_ispeed") == 56, "macOS termios c_ispeed changed")
  check(ffi.offsetof("struct termios", "c_ospeed") == 64, "macOS termios c_ospeed changed")
  check(ffi.sizeof("struct kevent") == 32, "macOS kevent size changed")
  check(ffi.offsetof("struct kevent", "ident") == 0, "macOS kevent ident changed")
  check(ffi.offsetof("struct kevent", "filter") == 8, "macOS kevent filter changed")
  check(ffi.offsetof("struct kevent", "flags") == 10, "macOS kevent flags changed")
  check(ffi.offsetof("struct kevent", "fflags") == 12, "macOS kevent fflags changed")
  check(ffi.offsetof("struct kevent", "data") == 16, "macOS kevent data changed")
  check(ffi.offsetof("struct kevent", "udata") == 24, "macOS kevent udata changed")
  check(posix.platform == "osx", "platform should be osx")
end

local bad_fd, bad_err = posix.close(-1)
check(bad_fd == nil, "close(-1) should fail")
check(type(bad_err) == "string" and #bad_err > 0, "close(-1) should return an error message")

local uniq = string.format("/lt_abi_%d_%d",
  posix.getpid(), math.random(1, 999999))
check(#uniq <= 24, "ABI shm name too long: " .. uniq)
local name = uniq
local created = false
local fd, ptr, mapped_len
local test_err

local ok = xpcall(function()
  local flags = bit.bor(posix.O_RDWR, posix.O_CREAT, posix.O_EXCL)
  local open_err
  fd, open_err = posix.shm_open(name, flags, 384)
  check(fd ~= nil, "shm_open failed: " .. tostring(open_err))
  created = true

  check(posix.ftruncate(fd, 4096) == true, "ftruncate failed")

  local map_err
  ptr, map_err = posix.mmap(nil, 4096, bit.bor(posix.PROT_READ, posix.PROT_WRITE),
    posix.MAP_SHARED, fd, 0)
  check(ptr ~= nil, "mmap failed: " .. tostring(map_err))
  mapped_len = 4096

  local payload = "cursed shm round-trip\x00\255 end"
  ffi.copy(ptr, payload, #payload)

  local bytes = ffi.cast("const unsigned char *", ptr)
  local out = ffi.string(bytes, #payload)
  check(out == payload, "shm memory content mismatch")

  ffi.cast("uint8_t *", ptr)[0] = string.byte("Z")
  check(ffi.string(ffi.cast("const char *", ptr), 1) == "Z", "shm write did not persist")
end, function(e)
  test_err = debug.traceback(e, 2)
  return e
end)

local cleanup_ok, cleanup_err = pcall(function()
  if ptr ~= nil then
    check(posix.munmap(ptr, mapped_len) == true, "munmap failed")
    ptr = nil
  end
  if fd ~= nil then
    check(posix.close(fd) == true, "close failed")
    fd = nil
  end
  if created then
    check(posix.shm_unlink(name) == true, "shm_unlink failed")
    created = false
  end
end)

if not ok then
  if fd ~= nil then pcall(posix.close, fd) end
  if created then pcall(posix.shm_unlink, name) end
  error(test_err, 0)
end
if not cleanup_ok then
  error(cleanup_err, 0)
end

local fd2, err2 = posix.shm_open(name, posix.O_RDWR, 384)
check(fd2 == nil, "shm_open should fail after shm_unlink")
check(type(err2) == "string" and #err2 > 0, "shm_open failure should return errno message")

print("[PASS] test_ffi_abi.lua")
return true
