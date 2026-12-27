---
name: tui-testing
description: Headless TUI testing patterns for terminal raw mode, PTY/SIGWINCH, cell diffing, KGP output, and JIT benchmark hygiene. Load when writing or debugging tests under tests/.
---

# Headless TUI Testing Strategy

## 1. Renderer & KGP Unit Tests (In-Memory Sink)
- Inject a writable sink (`write_fn(bytes)`) instead of hardcoding `stdout` (`fd 1`).
- Assert exact ANSI/KGP sequences: unchanged frames emit 0 bytes, direct base64 chunks are `<= 4096` bytes ending in `m=0`, and `d=i`/`d=A` deletes fire on removal/resize.

## 2. PTY Integration Tests (`termios`, `TIOCGWINSZ`, `SIGWINCH`)
- `tcgetattr`/`TIOCGWINSZ` fail with `ENOTTY` on pipes; use Python's `pty.openpty()` + `fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, xpix, ypix))` to test resize handling and guaranteed cooked-mode restore on exit.

## 3. Input Parser Tests
- Feed raw byte streams split across arbitrary `read()` chunk boundaries (split UTF-8, CSI/SGR/X10 mouse, Kitty keypad PUA, and incomplete `ESC` / `ESC P`/`X`/`]`/`_`/`^` timeout disambiguation).

## 4. Execution & Token Hygiene
- Run targeted test files while iterating; run `luajit tests/run.lua` and `CI=true TERM=xterm-256color luajit tests/bench_audit.lua` sequentially (never parallel `&` / `xargs -P`).
- Redirect noisy test/trace logs to `mktemp`, preserve `$?`, inspect only failing lines, and clean up temp files and `/dev/shm/lt_*` segments.

