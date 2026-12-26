---
name: tui-testing
description: How to test terminal raw mode, SIGWINCH, cell diffing, and KGP output inside a headless Linux container.
triggers:
  - test
  - pty
  - termios
  - render
  - sigwinch
---

# Headless TUI Testing Strategy (OpenHands Cloud)

This environment is a headless Linux container without a graphical terminal emulator. Follow these testing patterns:

## 1. Unit Testing Renderer & KGP (In-Memory Buffer)
- Inject a writable sink (`write_fn(bytes)`) into the renderer and KGP encoder instead of hardcoding `fd 1` (`stdout`).
- Assert exact ANSI and KGP escape sequences in memory:
  - Verify unchanged cells produce zero output on the second frame.
  - Verify KGP base64 chunks are strictly `<= 4096` bytes and terminate with `m=0`.
  - Verify `d=i` / `d=A` delete sequences are emitted when an image widget is removed or resized.

## 2. Testing `termios`, `ioctl(TIOCGWINSZ)`, and `SIGWINCH` (PTY Harness)
- `tcgetattr` and `TIOCGWINSZ` fail with `ENOTTY` on pipes/non-TTY stdin.
- Spawn `luajit` inside a real pseudo-terminal using Python's built-in `pty` module for integration tests:
  - Open master/slave with `pty.openpty()`.
  - Set a known window size on the slave via `fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, xpix, ypix))`.
  - Run the LuaJIT test script attached to the slave FD, send `SIGWINCH`, and verify the LuaJIT process detects the new dimensions and restores `termios` cleanly on exit.

## 3. Input Parser Testing
- Feed raw byte streams (split across arbitrary chunk boundaries) directly into the input parser to test:
  - UTF-8 multi-byte characters split across two `read()` calls.
  - CSI sequences (`\x1b[A`, SGR mouse `\x1b[<0;10;20M`), and standalone `ESC` timeout disambiguation.

