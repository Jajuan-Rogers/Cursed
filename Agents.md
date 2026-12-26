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

