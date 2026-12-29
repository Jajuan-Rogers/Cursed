# Cursed

Curses on steroids for serious LuaJIT TUIs.

Cursed is an immediate-mode terminal UI engine for LuaJIT 2.1 with a Ratatui-style
widget layer, direct cell-buffer rendering, Kitty Graphics Protocol (KGP) media,
Unicode fallback blitters, and Braille 2x4 subpixel plotting.

## Requirements

- LuaJIT 2.1 (`luajit`)
- A C compiler, `make`, and `pkg-config`
- FFmpeg development libraries (`libavformat`, `libavcodec`, `libavutil`, `libswscale`)

## Build

```sh
make shim
```

This builds `libmedia_shim.so` on Linux or `libmedia_shim.dylib` on macOS, the
FFmpeg decode/scale shim used by the media widgets. The Makefile detects
Homebrew FFmpeg/pkg-config paths for both Apple Silicon (`/opt/homebrew`) and
Intel (`/usr/local`).

Every module lives under `cursed.*`, so host applications can define their own
`buffer` or `core.buffer` modules without affecting Cursed. To install through
LuaRocks (LuaJIT 2.1), run `luarocks make` in a checkout.

To override shim discovery, set `CURSED_MEDIA_SHIM` to a non-empty library path.
When set, the loader attempts **only** that path and fails closed with its error
instead of falling back to default search paths.

### macOS (Apple Silicon and Intel)

```sh
brew install luajit ffmpeg pkg-config
make shim
luajit tests/run.lua
```

The FFI layer selects Darwin `termios`, `kqueue`/`kevent` resize handling, and
compact shared-memory names automatically on macOS. To verify local ABI
layouts on a Mac:

```sh
make check-abi
```

## Quickstart

Cursed apps follow the LÖVE2D shape: pass callbacks to `tui.run`. Save this in
the repository root and run it with `luajit`.

```lua
local tui = require("cursed")

local log, chart
local xs, ys, phase = {}, {}, 0

tui.run({
  load = function()
    log = tui.console({ title = "Log", border = "rounded" })
    chart = tui.chart({
      x = { min = 1, max = 64 },
      y = { min = -1, max = 1 },
      series = { { name = "wave", kind = "line", color = "cyan" } },
    })
  end,
  update = function(dt)
    phase = phase + dt
    for i = 1, 64 do xs[i], ys[i] = i, math.sin(i / 8 + phase) end
    chart:set("wave", xs, ys, 64)
  end,
  draw = function(g)
    local top, bottom = g.split_v("*", 6)
    local left, right = g.split_h(top, "70%", "*")
    g.draw(chart, g.box(left, "Wave"))
    g.text(g.box(right, "Info"), "size: ", g.width, "x", g.height,
      "\nbackend: ", chart:active_backend() or "-")
    g.draw(log, bottom)
  end,
  keypressed = function(key)
    if key == "q" then tui.quit() end
    if key == "b" then chart:set_backend("braille") end
    log:print("key", key)
  end,
  mousemoved = function(x, y) chart:hover(x, y) end,
})
```

- **Callbacks:** `load`, `update(dt)`, `draw(g)`, `keypressed`, `keyreleased`,
  `mousepressed`, `mousereleased`, `mousemoved`, `wheelmoved`, `resize`, and
  `quit`. Only `draw` is required. `Ctrl+C` quits unless `ctrl_c_quits = false`.
  The terminal is restored on quit, errors, `SIGINT`, and `SIGTERM`.
- **Drawing:** `g.split_v`/`g.split_h` take cell counts, `"*"`, `"2*"`, or
  `"30%"`. `g.text(rect, ...)` joins up to 16 values, `g.box(rect, title)`
  returns the inner rect, and `g.draw(widget, rect, state)` renders a widget.
  Rects are 1-indexed and only valid during the current `draw`.
- **Widgets** (create them once, usually in `load`): `tui.list`, `tui.table`,
  `tui.tabs`, `tui.paragraph`, `tui.gauge`, `tui.sparkline`, `tui.barchart`,
  `tui.canvas`, `tui.progress`, and `tui.console`.
- **Interactive widgets:** `tui.checkbox`, `tui.big_text`, `tui.scrollbar`,
  `tui.scroll_area` (drawn with `g.scroll_area`), `tui.tree`, `tui.menu`,
  `tui.modal` (drawn with `g.modal`), `tui.pie` (pie/donut), `tui.terminal`
  (a program on a PTY; call `poll()` in `update`), and `tui.repl` (sandboxed
  Lua prompt). Forward input to their `handle_*` methods. See
  `docs/index.html` for options and methods.
- **Charts:** `tui.chart` supports `set`, `set_backend` (`auto`, `pixel`,
  `sextant`, `halfblock`, `braille`, `ascii`), `active_backend`, and
  `hover(x, y)`; call `hover()` to hide the crosshair.
- **Media:** inside a running app, `tui.image(path)` or
  `tui.image.blank(width, height)` creates an image, and `tui.video(path)` a
  video with `play`, `pause`, `toggle`, `seek`, and `position`. Both are closed
  when the app ends. Decoding files needs the media shim. The media blitter is
  chosen at startup with the `blitter` option (`auto`, `kgp`, `sextant`,
  `halfblock`) and cannot yet be changed while running.

## Examples

Run them directly from the repository root; no path setup is needed.

```sh
luajit examples/widgets_showcase_demo.lua  # interactive widgets; Ctrl+Q quits
luajit examples/studio_demo.lua       # media, charts and input tabs
luajit examples/dashboard_demo.lua    # widget dashboard
luajit examples/video_demo.lua        # procedural animation, or pass a video file
luajit examples/rich_charts_demo.lua  # multi-series charts and heatmap
luajit examples/chart_demo.lua
luajit examples/kgp_demo.lua
luajit examples/bouncing_box.lua
luajit examples/raw_echo.lua
```

The studio, dashboard, and video demos accept `--blitter=<mode>`.

## Low-level API (`cursed.raw`)

`require("cursed.raw")` (also `tui.raw`) exposes the low-level primitives:
`Buffer`, `Renderer`, `Terminal`, `Frame`, widget classes, and the
`run(opts, app)` loop with `setup`/`on_event`/`draw(frame, ctx)` callbacks. The
existing top-level aliases (`tui.Buffer`, `tui.Paragraph`, and so on) remain
supported until 1.0.

## Features & exports (`cursed`)

- **Charts & plotting:** `Chart` (aliased as `Plot`) with `pixel` (KGP),
  `sextant`, `halfblock`, `braille`, and `ascii` backends, plus `Canvas`,
  `Sparkline`, and `BarChart`.
- **Media, raster & KGP:** `RasterCanvas`, `ImageManager`, `Blitter`, `Media`,
  `VideoPlayer`, `Decoder`, `Image`, and `Video`.
- **Progress & indicators:** `Spinner`, `ProgressBar`, `IndeterminateBar`,
  `ProgressTask`, and `MultiProgress` (also grouped under `Progress`).
- **Animation:** `Tween`, `Spring`, `AnimGroup`, and `Ease`.
- **Console, markup & palette:** `Console` (plus default instance
  `tui.console`), `Markup` (Rich-style tag parser), `Palette` (named colors),
  `OutBuf`, `Color`, and `Style`.
- **Widgets & layout:** `Block`, `Paragraph`, `List`/`ListState`,
  `Table`/`TableState`, `Gauge`, `Tabs`, `Layout`, `Constraint`, and `Rect`.
- **Runtime & FFI:** `tui.run`, `Frame`, `Buffer`, `Renderer`, `Terminal`,
  `Capabilities`, `Parser`, and `Posix`.

## Tests and benchmarks

```sh
luajit tests/run.lua
luajit tests/bench_audit.lua
```

`tests/run.lua` runs all Lua unit suites (including `tests/test_sec_*.lua`
when present) plus the PTY terminal/raw-mode test.
`tests/bench_audit.lua` runs 5,000-frame workloads across the full stack,
reports steady-state frame times and GC deltas, and checks LuaJIT trace aborts
for NYI hot paths.

