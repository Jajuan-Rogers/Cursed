# Project: LuaJIT Immediate-Mode TUI + Kitty Graphics Protocol

## Runtime & Language Constraints
- **Target:** LuaJIT 2.1 (strictly **Lua 5.1** syntax).
- **Forbidden syntax/stdlib:** Do NOT use Lua 5.3+ features (`//` integer division, `&`/`|`/`~`/`<<`/`>>` bitwise operators, `utf8` stdlib, `table.move`).
- **Bitwise ops:** Always use `local bit = require("bit")` (`bit.band`, `bit.bor`, `bit.bnot`, `bit.lshift`, `bit.rshift`).
- **No external LuaRocks** unless explicitly requested. Prefer LuaJIT FFI + `libc` or pure Lua.

## Architecture Conventions
- **Immediate-mode rendering:** Double-buffered cell grid (`prev` and `curr` buffers) backed by contiguous C structs (`ffi.new("Cell[?]", w * h)`). Only emit ANSI escape sequences for changed cells.
- **Indexing boundary:**
  - Public Lua APIs (widgets, rects, layout) are **1-indexed** (`x=1, y=1` is top-left).
  - Internal FFI C arrays (`Cell*`, byte buffers) are **0-indexed** (`(y - 1) * width + (x - 1)`).
  - Never mix indexing conventions inside the same function without an explicit conversion helper.
- **Zero-allocation hot paths:** Avoid creating temporary Lua tables or concatenating strings in a loop (`s = s .. x`) inside the per-frame diff/render loop. Write into a reusable `ffi.new("uint8_t[?]", cap)` output buffer or `table.concat`.

## Verification
- Run the test suite after every change: `luajit tests/run.lua`
- Never leave the terminal in raw mode on error: wrap interactive demos in `xpcall` with a guaranteed terminal restore in the cleanup path.

## Performance & LuaJIT Discipline (Non-Negotiable)
- **JIT-friendly hot paths:** Keep per-frame diffing, rendering, layout, and media loops free of LuaJIT NYI (Not Yet Implemented) trace aborts: avoid `pairs()`, `next()`, `string.format()`, `string.gsub()`, `table.concat()` with freshly allocated tables, and closures inside hot loops. Prefer numeric `for` loops, integer arithmetic, `ffi.C` / `ffi.copy` / `ffi.fill`, and pre-allocated C buffers (`uint8_t*`).
- **Zero per-frame heap allocations:** Reuse framebuffers, ANSI output buffers, RGBA pixel buffers, and layout result tables across frames. Grow buffers geometrically only when needed; never allocate per cell or per frame.
- **Zero-copy media:** Stream KGP frames via POSIX shared memory (`t=s`) directly from reusable C-backed RGBA buffers. Never copy raw pixel data through Lua strings on the video hot path.

## Extreme Robustness & Fault Tolerance
- **Terminal safety:** Every interactive path must guarantee full restoration (cooked `termios`, exit alt-screen, show cursor, disable mouse/Kitty keyboard modes, delete KGP images `d=A`) even on Lua errors, `SIGINT`, or `SIGTERM`.
- **Resource safety:** Every C resource (`fd`, `mmap`, `shm_open`, `MediaDecoder*`) must have deterministic `close()` AND an `ffi.gc()` finalizer fallback. Never leak shared memory segments or file descriptors on error paths.
- **Defensive boundaries:** Survive 0x0 or 1x1 terminal resizes, rapid `SIGWINCH` storms, truncated/malformed escape sequences, invalid UTF-8 bytes, and corrupted/missing media files without crashing.
- **Adversarial testing:** Every phase must include stress/edge-case tests (tiny/zero rects, fuzzing malformed bytes into parsers, rapid resize cycles, and frame-time / allocation micro-benchmarks where applicable).

## Architecture Vision: Notcurses Control + Ratatui Ergonomics
- **Low-level layer (Notcurses-class):** Full direct control over cell buffers, z-indexed layers/planes, pixel-accurate cell geometry (`TIOCGWINSZ`), KGP in-place video/image streaming (`a=f` / `t=s`), and automatic blitter fallbacks (KGP -> Unicode half-block/sextant).
- **High-level layer (Ratatui-class):** Ergonomic immediate-mode `Frame` API with deterministic constraint-based auto-layout (`Layout`, `Constraint`, `Rect`) and rich built-in widgets (`Block`, `Paragraph`, `List`, `Table`, `Tabs`, `Gauge`, `Sparkline`, `BarChart`, `Canvas`, `Image`, `Video`).
