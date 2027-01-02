# Cursed — Engineering & Agent Rules

Minimize total token cost per verified change **without** compromising LuaJIT 2.1 performance, architectural integrity, fault tolerance, or security.

## 1. Branch & Workflow Discipline
- Work strictly on `devel`; **NEVER touch `main`**.
- Execute in small, atomic, in-scope patches. Avoid unrelated rewrites, speculative abstractions, or unrequested dependencies. Review `git diff --stat` before committing.

## 2. Runtime, Language & Platform Targets
- **Target:** LuaJIT 2.1 (strictly **Lua 5.1** syntax) on Linux (`x86_64`, `arm64`), macOS (`arm64`), and Windows via **WSL2**.
- **Forbidden syntax/stdlib:** Do NOT use Lua 5.3+ features (`//`, `&`/`|`/`~`/`<<`/`>>`, `utf8`, `table.move`). Always use `local bit = require("bit")` (`band`, `bor`, `bnot`, `lshift`, `rshift`).
- **Dependencies:** No external LuaRocks unless explicitly requested; prefer LuaJIT FFI + `libc` or pure Lua.

## 3. Architecture & Public API Vision
- **Immediate-mode rendering:** Double-buffered cell grid (`prev` and `curr` buffers) backed by contiguous C structs (`ffi.new("Cell[?]", w * h)`). Emit ANSI escape sequences **only for changed cells**.
- **Indexing boundary:** Public Lua APIs (widgets, rects, layout) are **1-indexed** (`x=1, y=1` is top-left); internal FFI C arrays (`Cell*`, byte buffers) are **0-indexed** (`(y - 1) * width + (x - 1)`). Never mix conventions inside the same function without an explicit conversion helper.
- **Notcurses control + LÖVE2D/Ratatui ergonomics:**
  - *Low-level:* Direct control over cell buffers, z-indexed layers/planes, pixel-accurate cell geometry (`TIOCGWINSZ`), KGP in-place streaming (`a=f` / `t=s` with `t=d` fallback), and pure-LuaJIT blitters (`octant`, `sextant`, `halfblock`, `braille`, `ascii`).
  - *High-level:* Zero setup boilerplate, progressive disclosure, plain Lua tables/strings on the public surface (keep all FFI, scratch buffers, and zero-alloc plumbing hidden), immediate-mode `Frame` API, deterministic constraint-based auto-layout (`Layout`, `Constraint`, `Rect`), and built-in widgets (`Block`, `Paragraph`, `List`, `Table`, `Tabs`, `Gauge`, `Sparkline`, `BarChart`, `Canvas`, `Chart`, `Progress`, `Image`, `Video`, `Console`).

## 4. Performance & LuaJIT 2.1 Discipline (Non-Negotiable)
- **Zero-allocation, JIT-clean hot paths:** Per-frame, per-cell, per-pixel, and per-byte loops (diffing, rendering, UTF-8/width, layout, blitters, media) must have **0 NYI trace aborts** and **0 per-frame heap allocations**.
- **Forbidden inside hot loops:** `pairs()`, `next()`, `string.format()`, `string.gsub()`, string concatenation in loops (`s = s .. x`), `table.concat()` on freshly allocated tables, `pcall()`, closures (`FNEW`), and `ffi.new()`. Prefer numeric `for` loops, integer arithmetic, `ffi.C` / `ffi.copy` / `ffi.fill`, and pre-allocated reusable C/Lua buffers (`uint8_t*`).
- **Buffer reuse:** Reuse framebuffers, ANSI output buffers, RGBA pixel buffers, and layout result tables across frames; grow geometrically only when needed.
- **Zero-copy media:** Stream KGP frames directly from reusable C-backed RGBA buffers (`t=s` when probed readable, `t=d` fallback). Never copy raw pixel data through Lua strings on the video hot path.
- **Benchmark gate:** `CI=true TERM=xterm-256color luajit tests/bench_audit.lua` must exit `0` with **0 NYI aborts**, **≤ 128 KB GC delta**, every workload within its `MAX_US` frame time, and no drawing more than 2.5x slower after other drawing than alone (`mixed`). Never loosen thresholds.
- **Short loops:** A loop called from another loop must not usually run only once or twice. LuaJIT blacklists it for the rest of the process, with every loop around it (10x slower). Draw one or two items without the loop, like `aa_line_loop` in `raster_canvas.lua`. Gate: `tests/test_short_loops.lua`.
- **Switching the JIT off:** Inside `cursed/`, use `Guard.off` (`cursed/core/jit_guard.lua`), never `jit.off`. The guard lifts blacklisting every 500 frames and would otherwise switch the function on again.

## 5. Robustness, Resource Safety & Adversarial Testing
- **Terminal safety:** Every interactive path/demo must wrap execution in `xpcall` and guarantee full restoration (cooked `termios`, exit alt-screen, show cursor, disable mouse/Kitty keyboard modes, delete KGP images `d=A`) even on Lua errors, `SIGINT`, or `SIGTERM`.
- **Resource safety:** Every C/OS resource (`fd`, `mmap`, `shm_open`, `MediaDecoder*`) must have deterministic, idempotent `close()` AND a shared `ffi.gc()` finalizer fallback. Zero leaked `/dev/shm/lt_*` segments after any test or failure path.
- **C shim & ABI parity:** `csrc/media_shim.c` must compile with zero warnings under `-Wall -Wextra -Werror` and pass **ASan + UBSan** with 0 errors and 0 leaks. Maintain exact Linux (`x64`/`arm64`) and macOS (`arm64`) C ABI parity verified via `tools/dump_abi.c` / `make check-abi`.
- **Defensive boundaries:** Survive `0x0`/`1x1` and oversized terminal resizes, rapid `SIGWINCH` storms, `NaN`/`±Inf`/extreme finite coordinates, full `/dev/shm` (`SIGBUS`), transient write failures, truncated/malformed escape sequences, invalid UTF-8 bytes, and corrupt/missing media packets without crashing.
- **Adversarial testing:** Every feature/fix must include edge-case and stress tests (tiny/zero rects, malformed byte fuzzing into parsers, rapid resize cycles, and frame-time/allocation benchmarks where applicable).

## 6. Security & CI Hygiene
- **FFmpeg:** Restrict to `protocol_whitelist = "file"` by default (explicit opt-in via `media_open_ex`).
- **Shared library loading:** `CURSED_MEDIA_SHIM` must fail closed if explicitly set to an invalid path.
- **Text sanitization:** Strict RFC 3629 UTF-8 validation (reject overlongs, UTF-16 surrogates, `> U+10FFFF`) and C1 control stripping (`U+0080`–`U+009F`).
- **Namespace isolation:** `cursed.*` module paths only—no generic `require` fallbacks that host apps can shadow.
- **GitHub Actions:** Top-level `permissions: contents: read`, 40-char SHA-pinned actions, and zero `${{ }}` interpolations inside `run:` blocks.

## 7. Repo Map (Investigate Once)
- Core: `cursed/core/{buffer,cell,renderer,console}.lua`; see-through colors in `cursed/core/blend.lua`
- Inline mode: `enter_inline`, `print_above` and `leave_inline` in `cursed/core/renderer.lua`, set up by `cursed/session.lua`. Gate: `tests/test_inline.lua`.
- Images: `cursed/kgp/` (Kitty), `cursed/sixel/{manager,encoder,scale}.lua`. `tests/sixel_screen.lua` is a small sixel terminal that `tests/test_sixel.lua` compares pixels with.
- Input / Layout: `cursed/input/parser.lua`, `cursed/layout/layout.lua`
- Widgets: `cursed/widgets/{canvas,chart,table,list,paragraph,progress,video,textbox,layer,calendar}.lua`; marked rows of lists in `marks.lua`. Gate: `tests/test_cells_and_calendar.lua`.
- Lua helpers (`tui.str`, `tbl`, `math`, `date`, `fs`, `json`, `process`, `class`): `cursed/lib/`; timers in `cursed/core/schedule.lua`. Gate: `tests/test_lib.lua`.
- Characters for pixels: `cursed/media/blitter.lua`. Octants are chosen by terminal version in `cursed/core/capabilities.lua`. Gate: `tests/test_octant.lua`.
- Charts: `cursed/widgets/chart.lua` (API, render order), `cursed/widgets/chart/{raster,braille,ascii}.lua` (renderers), one file per chart type in `cursed/widgets/chart/kinds/`. To add a type, follow the top of `cursed/widgets/chart/kinds.lua`. Gate: `tests/test_chart_kinds.lua`.
- C Shim: `csrc/media_shim.c`
- LÖVE-style API: `cursed/{graphics,gui,keyboard,mouse,timer,window,event}.lua`, state in `cursed/core/draw_state.lua`
- LuaLS types: `cursed/types/`. Every public function needs hover docs (`tests/test_hover_docs.lua`).
- Guide: `docs/index.html` is made by `make docs` from `docs/src` (texts, examples, recorder). Run it after changing hover docs or `docs/src`; never edit the HTML. Gate: `tests/test_docs.lua`.
- Gates: `luajit tests/run.lua` | `CI=true TERM=xterm-256color luajit tests/bench_audit.lua`

## 8. Token & Compute Discipline
- **Targeted reading:** Use built-in search or `rg`/`fd` (never recursive `grep -r` or `find`). Locate symbols/callers first and read focused line ranges before opening whole files. Skip generated artifacts and logs unless relevant.
- **Sequential compute only:** Never fan out parallel `luajit` / `bench_audit.lua` jobs (`&` or `xargs -P`).
- **Control noisy tool output:** Capture verbose build/test/trace logs to a temp file, preserve `$?`, and return only exit status, summary, and failing lines—inspect more of the saved log before rerunning, then delete temp logs:
  `log=$(mktemp); cmd >"$log" 2>&1; st=$?; tail -n 50 "$log"; echo "log:$log exit:$st"; exit "$st"`
- **Verify proportionally:** Run focused tests while iterating; run the full suite (`luajit tests/run.lua`), a single `bench_audit.lua` pass, and `/dev/shm/lt_*` leak check once before committing.
- **3-strike cap:** If 3 hypothesis-driven attempts fail on the same bug/flake, STOP and report the exact failure, trace, and root cause instead of looping.
- **Brief replies:** Skip greetings, recaps, and repeated plans. Finish with changed paths, exact verification results, and unresolved risks.

