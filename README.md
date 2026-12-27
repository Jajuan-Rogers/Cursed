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

## Run the showcase

```sh
luajit examples/studio_demo.lua
```

Tabs: Media playback/blitter cycling, animated Charts/Canvas, and live
CSI-u keyboard + SGR mouse Input inspection.

## Minimal `tui.run` example

```lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local tui = require("cursed")

local ok = tui.run({ alt_screen = true, mouse = true, target_fps = 30 }, {
  setup = function(ctx)
    ctx.hello = tui.Paragraph.new({
      text = "Hello from Cursed! Press q to quit.",
      block = tui.Block.new({ title = "Cursed" }),
    })
  end,
  on_event = function(event, ctx)
    if event.type == "key" and event.key == "q" then ctx:quit() end
  end,
  draw = function(frame, ctx)
    frame:render_widget(ctx.hello, frame.area)
  end,
})

if not ok then os.exit(1) end
```
