---
name: luajit-ffi
description: LuaJIT FFI safety rules and C ABI parity guidelines for termios, ioctl, poll, signals, mmap, and POSIX shared memory across Linux (x64, arm64) and macOS (arm64). Load when editing platform FFI bindings or C structs.
---

# LuaJIT FFI Guidelines

## Mandatory ABI Verification
- Never guess C struct sizes, field offsets, or flag constants across OS/architectures.
- Assert `ffi.sizeof` and `ffi.offsetof` on module load, and verify full C ABI parity with `make check-abi` (`tools/dump_abi.c` + `tools/check_abi.lua`).

## OS & Architecture Branching
- Branch explicitly on `ffi.os` (`"Linux"`, `"OSX"`) and `jit.arch` (`"x64"`, `"arm64"`).
- `struct termios`, `struct stat`, `struct sigaction`, `TIOCGWINSZ`, `O_NONBLOCK`, `O_CREAT`, and signal numbers differ across Linux `x64`, Linux `arm64`, and macOS `arm64`—never share hardcoded constants without verifying per target.
- On Linux, fall back cleanly from `ffi.C` to `ffi.load("rt")` for `shm_open`/`shm_unlink` on older glibc.

## Safety & Performance Rules
- Always check `ffi.errno()` when a syscall returns `-1`.
- Never pass a Lua string to a C function that mutates its buffer; use reusable `ffi.new("uint8_t[?]", n)` buffers.
- Attach a **shared** `ffi.gc(ptr, cleanup_fn)` finalizer (not a per-call closure, which triggers `FNEW` NYI) plus an idempotent `close()` for every OS/C resource.

