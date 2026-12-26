---
name: luajit-ffi
description: Rules and ABI ground truth for writing safe LuaJIT FFI bindings for termios, ioctl, poll, signals, and POSIX shared memory.
paths:
  - "src/ffi/**"
---

# LuaJIT FFI Guidelines

## Mandatory ABI Assertions
Never guess C struct sizes, field offsets, or hex constants. Immediately after `ffi.cdef(...)`, assert the exact layout using `ffi.sizeof` and `ffi.offsetof` against the ground-truth values below. If an assertion fails, fail fast on module load.

## Platform Ground Truth
```text
=== PLATFORM ===
OS: Linux
sizeof(void *) = 8
sizeof(long) = 8

=== STRUCT TERMIOS ===
sizeof(struct termios) = 60
sizeof(tcflag_t) = 4
sizeof(cc_t) = 1
sizeof(speed_t) = 4
#define NCCS         32
offsetof(struct termios, c_iflag) = 0
offsetof(struct termios, c_oflag) = 4
offsetof(struct termios, c_cflag) = 8
offsetof(struct termios, c_lflag) = 12
offsetof(struct termios, c_line) = 16
offsetof(struct termios, c_cc) = 17
offsetof(struct termios, c_ispeed) = 52
offsetof(struct termios, c_ospeed) = 56

=== TERMIOS CONSTANTS (RAW MODE) ===
#define TCSANOW      0
#define TCSADRAIN    1
#define TCSAFLUSH    2
#define VMIN         6
#define VTIME        5
#define IGNBRK       0x1
#define BRKINT       0x2
#define PARMRK       0x8
#define ISTRIP       0x20
#define INLCR        0x40
#define IGNCR        0x80
#define ICRNL        0x100
#define IXON         0x400
#define OPOST        0x1
#define ECHO         0x8
#define ECHONL       0x40
#define ICANON       0x2
#define ISIG         0x1
#define IEXTEN       0x8000
#define CSIZE        0x30
#define PARENB       0x100
#define CS8          0x30

=== STRUCT WINSIZE & IOCTL ===
sizeof(struct winsize) = 8
offsetof(struct winsize, ws_row) = 0
offsetof(struct winsize, ws_col) = 2
offsetof(struct winsize, ws_xpixel) = 4
offsetof(struct winsize, ws_ypixel) = 6
#define TIOCGWINSZ   0x5413

=== STRUCT POLLFD ===
sizeof(struct pollfd) = 8
sizeof(nfds_t) = 8
offsetof(struct pollfd, fd) = 0
offsetof(struct pollfd, events) = 4
offsetof(struct pollfd, revents) = 6
#define POLLIN       0x1
#define POLLOUT      0x4
#define POLLERR      0x8
#define POLLHUP      0x10
#define POLLNVAL     0x20

=== SIGNALS, FCNTL & SHM (KGP) ===
#define SIGWINCH     28
#define SIGINT       2
#define SIGTERM      15
#define F_GETFL      3
#define F_SETFL      4
#define O_NONBLOCK   0x800
#define O_CREAT      0x40
#define O_RDWR       0x2
#define O_EXCL       0x80
#define PROT_READ    0x1
#define PROT_WRITE   0x2
#define MAP_SHARED   0x1
```
## OS Branching
- Always check `ffi.os` (`"Linux"`, `"OSX"`).
- `struct termios`, `TIOCGWINSZ`, and `O_NONBLOCK` differ between Linux and macOS. Do not hardcode Linux constants in shared code without an `if ffi.os == "Linux" then ... elseif ffi.os == "OSX" then ... end` branch.
- On Linux, `shm_open` and `shm_unlink` may require loading `librt` (`ffi.load("rt")`) on older glibc versions; fall back cleanly from `ffi.C` to `ffi.load("rt")`.

## Safety Rules
- Always check `ffi.errno()` when a syscall returns `-1`.
- Never pass a Lua string directly to a C function that mutates the buffer; allocate with `ffi.new("uint8_t[?]", n)`.
- Use `ffi.gc(ptr, cleanup_fn)` for any heap-allocated C resources (`mmap`, `shm_open` descriptors) so they cannot leak on Lua errors.

