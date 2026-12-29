local ffi = require("ffi")

local IS_LINUX = ffi.os == "Linux"

-- Every struct and constant below is identical on x86_64 and aarch64: both are
-- LP64 and share the asm-generic values. The O_* flags that do differ
-- (O_DIRECT, O_DIRECTORY, O_NOFOLLOW, O_LARGEFILE) are not used here.
-- `make check-abi` verifies this against the system headers.
local SUPPORTED_ARCH = { x64 = true, arm64 = true }

local CDEF = [[
typedef unsigned int tcflag_t;
typedef unsigned char cc_t;
typedef unsigned int speed_t;
typedef unsigned long size_t;
typedef long ssize_t;
typedef long off_t;
typedef unsigned int mode_t;
typedef unsigned long nfds_t;

struct termios {
  tcflag_t c_iflag;
  tcflag_t c_oflag;
  tcflag_t c_cflag;
  tcflag_t c_lflag;
  cc_t c_line;
  cc_t c_cc[32];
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

typedef struct { unsigned long __val[16]; } sigset_t;

struct timespec {
  long tv_sec;
  long tv_nsec;
};

struct signalfd_siginfo {
  unsigned int ssi_signo;
  int ssi_errno;
  int ssi_code;
  unsigned int ssi_pid;
  unsigned int ssi_uid;
  int ssi_fd;
  unsigned int ssi_tid;
  unsigned int ssi_band;
  unsigned int ssi_overrun;
  unsigned int ssi_trapno;
  int ssi_status;
  int ssi_int;
  unsigned long long ssi_ptr;
  unsigned long long ssi_utime;
  unsigned long long ssi_stime;
  unsigned long long ssi_addr;
  unsigned short ssi_addr_lsb;
  unsigned short __pad2;
  int ssi_syscall;
  unsigned long long ssi_call_addr;
  unsigned int ssi_arch;
  unsigned char __pad[28];
};

int tcgetattr(int fd, struct termios *termios_p);
int tcsetattr(int fd, int optional_actions, const struct termios *termios_p);
int ioctl(int fd, unsigned long request, ...);
int poll(struct pollfd *fds, nfds_t nfds, int timeout);
ssize_t read(int fd, void *buf, size_t count);
ssize_t write(int fd, const void *buf, size_t count);
int fcntl(int fd, int cmd, ...);
int shm_open(const char *name, int oflag, mode_t mode);
int shm_unlink(const char *name);
int ftruncate(int fd, off_t length);
void *mmap(void *addr, size_t length, int prot, int flags, int fd, off_t offset);
int munmap(void *addr, size_t length);
int close(int fd);
int getpid(void);
int isatty(int fd);
int clock_gettime(int clock_id, struct timespec *tp);
char *strerror(int errnum);
int sigemptyset(sigset_t *set);
int sigfillset(sigset_t *set);
int sigaddset(sigset_t *set, int signum);
int sigprocmask(int how, const sigset_t *set, sigset_t *oldset);
int signalfd(int fd, const sigset_t *mask, int flags);
]]

local constants = {
  NCCS = 32,
  TCGETS = 0x5401,
  TCSETS = 0x5402,
  TIOCGWINSZ = 0x5413,
  TIOCSWINSZ = 0x5414,

  TCSANOW = 0,
  TCSADRAIN = 1,
  TCSAFLUSH = 2,

  CLOCK_MONOTONIC = 1,

  SIGWINCH = 28,
  SIGINT = 2,
  SIGTERM = 15,
  SIGHUP = 1,
  SIGQUIT = 3,
  SIGKILL = 9,
  SIGCONT = 18,
  WNOHANG = 1,
  X_OK = 1,
  TIOCSCTTY = 0x540E,
  O_NOCTTY = 0x100,
  O_CLOEXEC = 0x80000,
  F_GETFD = 1,
  F_SETFD = 2,
  FD_CLOEXEC = 1,
  SIG_BLOCK = 0,
  SIG_UNBLOCK = 1,
  SIG_SETMASK = 2,
  SFD_NONBLOCK = 0x800,
  SFD_CLOEXEC = 0x80000,

  POLLIN = 0x1,
  POLLOUT = 0x4,
  POLLERR = 0x8,
  POLLHUP = 0x10,
  POLLNVAL = 0x20,

  O_RDONLY = 0,
  O_WRONLY = 1,
  O_RDWR = 2,
  O_CREAT = 0x40,
  O_EXCL = 0x80,
  O_TRUNC = 0x200,
  O_NONBLOCK = 0x800,
  F_GETFL = 3,
  F_SETFL = 4,

  PROT_NONE = 0,
  PROT_READ = 1,
  PROT_WRITE = 2,
  PROT_EXEC = 4,
  MAP_SHARED = 1,
  MAP_PRIVATE = 2,
  MAP_ANONYMOUS = 0x20,

  EINTR = 4,
  EBADF = 9,
  EAGAIN = 11,
  EWOULDBLOCK = 11,
  EEXIST = 17,
  ENAMETOOLONG = 36,

  VINTR = 0,
  VQUIT = 1,
  VERASE = 2,
  VKILL = 3,
  VEOF = 4,
  VTIME = 5,
  VMIN = 6,

  IGNBRK = 0x1,
  BRKINT = 0x2,
  PARMRK = 0x8,
  ISTRIP = 0x20,
  INLCR = 0x40,
  IGNCR = 0x80,
  ICRNL = 0x100,
  IXON = 0x400,
  IXANY = 0x800,
  IXOFF = 0x1000,
  OPOST = 0x1,
  ONLCR = 0x4,
  CSIZE = 0x30,
  CS8 = 0x30,
  PARENB = 0x100,
  CREAD = 0x80,
  CLOCAL = 0x800,
  ISIG = 0x1,
  ICANON = 0x2,
  ECHO = 0x8,
  ECHOE = 0x10,
  ECHOK = 0x20,
  ECHONL = 0x40,
  IEXTEN = 0x8000,
}

local ABI_SIZES = {
  { "struct termios", 60 },
  { "struct winsize", 8 },
  { "struct pollfd", 8 },
  { "sigset_t", 128 },
  { "struct timespec", 16 },
  { "struct signalfd_siginfo", 128 },
  { "void *", 8 },
  { "long", 8 },
  { "tcflag_t", 4 },
  { "cc_t", 1 },
  { "speed_t", 4 },
  { "nfds_t", 8 },
  { "off_t", 8 },
  { "size_t", 8 },
  { "ssize_t", 8 },
  { "mode_t", 4 },
}

local ABI_OFFSETS = {
  { "struct termios", "c_iflag", 0 },
  { "struct termios", "c_oflag", 4 },
  { "struct termios", "c_cflag", 8 },
  { "struct termios", "c_lflag", 12 },
  { "struct termios", "c_line", 16 },
  { "struct termios", "c_cc", 17 },
  { "struct termios", "c_ispeed", 52 },
  { "struct termios", "c_ospeed", 56 },
  { "struct winsize", "ws_row", 0 },
  { "struct winsize", "ws_col", 2 },
  { "struct winsize", "ws_xpixel", 4 },
  { "struct winsize", "ws_ypixel", 6 },
  { "struct pollfd", "fd", 0 },
  { "struct pollfd", "events", 4 },
  { "struct pollfd", "revents", 6 },
  { "struct timespec", "tv_sec", 0 },
  { "struct timespec", "tv_nsec", 8 },
  { "struct signalfd_siginfo", "ssi_signo", 0 },
  { "struct signalfd_siginfo", "ssi_errno", 4 },
  { "struct signalfd_siginfo", "ssi_code", 8 },
  { "struct signalfd_siginfo", "ssi_pid", 12 },
  { "struct signalfd_siginfo", "ssi_uid", 16 },
  { "struct signalfd_siginfo", "ssi_fd", 20 },
  { "struct signalfd_siginfo", "ssi_tid", 24 },
  { "struct signalfd_siginfo", "ssi_band", 28 },
  { "struct signalfd_siginfo", "ssi_overrun", 32 },
  { "struct signalfd_siginfo", "ssi_trapno", 36 },
  { "struct signalfd_siginfo", "ssi_status", 40 },
  { "struct signalfd_siginfo", "ssi_int", 44 },
  { "struct signalfd_siginfo", "ssi_ptr", 48 },
  { "struct signalfd_siginfo", "ssi_utime", 56 },
  { "struct signalfd_siginfo", "ssi_stime", 64 },
  { "struct signalfd_siginfo", "ssi_addr", 72 },
  { "struct signalfd_siginfo", "ssi_addr_lsb", 80 },
  { "struct signalfd_siginfo", "ssi_syscall", 84 },
  { "struct signalfd_siginfo", "ssi_call_addr", 88 },
  { "struct signalfd_siginfo", "ssi_arch", 96 },
}

local function assert_abi()
  assert(IS_LINUX, "platform_linux ABI assertions require Linux")
  assert(SUPPORTED_ARCH[ffi.arch], "unsupported Linux architecture: " .. tostring(ffi.arch))
  assert(ffi.abi("64bit"), "platform_linux requires a 64-bit ABI")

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

  assert(constants.CLOCK_MONOTONIC == 1, "ABI mismatch: CLOCK_MONOTONIC == 1 required")
  return true
end

if IS_LINUX then
  local ok, err = pcall(ffi.cdef, CDEF)
  if not ok and not tostring(err):match("redefine") then
    error(err, 0)
  end
  assert_abi()
end

local M = {
  name = "linux",
  platform = "linux",
  backend = "signalfd",
  available = IS_LINUX,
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
}

for name, value in pairs(constants) do
  if M[name] == nil then M[name] = value end
end

return M
