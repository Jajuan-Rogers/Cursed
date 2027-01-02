# Cursed

Curses on steroids for serious LuaJIT TUIs.

Cursed is an immediate-mode terminal UI engine for LuaJIT 2.1 with a Ratatui-style
widget layer, direct cell-buffer rendering, Kitty Graphics Protocol (KGP) media,
Unicode fallback blitters, and Braille 2x4 subpixel plotting.

**[docs/index.html](docs/index.html) is the guide.** Open it in a browser: a first app in five
steps, lessons, every widget with an example to try, a cookbook and the whole reference. It is one
file and works offline.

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

Cursed works like [LÖVE](https://love2d.org): define callbacks, draw with plain calls,
then start. Save this in the repository root and run it with `luajit`.

```lua
local tui = require("cursed")

local x = 1
local files = tui.list({ "main.lua", "conf.lua", "README.md" })

function files.activated(self, row) tui.window.setTitle(self.items[row]) end

function tui.update(dt)
  if tui.keyboard.isDown("right") then x = x + 20 * dt end
end

function tui.draw()
  tui.setColor("#ff8800")
  tui.circle("fill", x, 6, 4)
  tui.setColor("white")
  tui.print("Hello from Cursed", 2, 1)
  tui.graphics.draw(files, 2, 12, 30, 5)
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

tui.run()
```

- **Callbacks:** `load(arg)`, `update(dt)`, `draw()`, `keypressed`, `keyreleased`,
  `textinput`, `pasted`, `mousepressed`, `mousereleased`, `mousemoved`, `wheelmoved`, `resize`, `focus`
  and `quit` (return `true` to stay). Keys have the names of LÖVE. Options go to `tui.run`,
  as in `tui.run({ target_fps = 30 })`.
- **Drawing:** `print`, `printf`, `rectangle`, `circle`, `ellipse`, `line`, `polygon`,
  `points`, `setColor`, `setBackgroundColor`, `setStyle`, `setScissor`, `push`, `pop`,
  `translate` and more. They are in `tui.graphics`, and all but `draw` also on `tui` itself.
- **Input:** `tui.keyboard.isDown`, `tui.mouse.getPosition`, `tui.mouse.isDown`.
- **Also:** `tui.timer`, `tui.window`, `tui.event`, `tui.gui`.
- **Widgets handle their own input:** draw one with `tui.graphics.draw` and clicks, the
  wheel, Tab and the arrow keys work. Set `widget.changed` or `widget.activated` to react.
- **Layout:** `tui.rows(1, "*", 1)`, `tui.columns(rect, "30%", "*")`, `tui.panel(rect, "Title")`.

### What differs from LÖVE

| | LÖVE | Cursed |
| --- | --- | --- |
| Unit | pixels, from `0, 0` | character cells, from `1, 1`. Shapes use 2 x 4 dots per cell |
| Circles | round | round too: the radius counts columns, rows are half as many |
| Fonts | `setFont` | `tui.setStyle("bold", "underline")` and `tui.big_text` |
| Colors | `setColor(r, g, b, a)` | the same, also `"red"` and `"#ff8800"`. Alpha mixes with the cells below |
| Canvases | `newCanvas` | `tui.layer`, see below |
| Colored text | `{ {1,0,0}, "red" }` | the same, also `{ "red", "text" }` |
| `isDown`, `keyreleased` | exact | exact with the Kitty keyboard protocol. Otherwise `isDown` is a guess from key repeat, and `keyreleased` is never called |
| Transforms | move, rotate, scale | `translate` only |
| Images | `love.graphics.newImage` | `tui.image(path)`, drawn with `tui.graphics.draw` |

### Text boxes and pasting

`tui.textbox` edits text: one line, or many with `multiline = true`. It knows words, selection,
undo, copy and paste, the mouse, and wide characters. Pasted text arrives in one piece, so its
line breaks never press Enter.

```lua
local name = tui.textbox({ placeholder = "Your name" })
function name.activated(self) save(self:text()) end

function tui.draw() tui.graphics.draw(name, 2, 2, 30, 3) end
function tui.pasted(text) end -- what no widget took
```

### Selecting: rows, cells and days

```lua
local files = tui.list({ items = names, multi_select = true })   -- Space, Shift and Ctrl+A mark rows
local sheet = tui.table({ rows = rows, selection = "cell" })     -- or "column", or "row"
local due = tui.calendar({ selected = tui.date.today() })

function files.marked_changed(self, rows) status = #rows .. " files" end
function sheet.changed(self, row, column) status = row .. ":" .. column end
function due.changed(self, date) status = tui.date.format(date, "%A, %e %B") end
```

### Lua helpers

Lua comes with few functions, so Cursed has the ones that are usually missing. They also work
in scripts without a screen.

| | |
| --- | --- |
| `tui.str` | `split`, `trim`, `wrap`, `padEnd`, `truncate`, `replace`, `fuzzyFilter`, `bytes`, `duration` and more |
| `tui.tbl` | `map`, `filter`, `sortBy`, `groupBy`, `copy`, `deepMerge`, `equals`, `inspect` and more |
| `tui.math` | `clamp`, `round`, `lerp`, `wrap`, `damp`, `mean` and more |
| `tui.date` | `today`, `add`, `diff`, `format` and more, on text such as `"2027-01-31"` |
| `tui.fs` | `read`, `write`, `list`, `walk`, `join`, `configDirectory` and more |
| `tui.json` | `encode` and `decode` |
| `tui.process` | `run({ "git", "status" })` without a shell, and `find` |
| `tui.class` | classes with `init` and inheritance |
| `tui.timer` | `after(2, fn)`, `every(5, fn)` and `cancel` |

```lua
local config = tui.json.decode(tui.fs.read(path) or "{}") or {}
local newest = tui.tbl.sortBy(files, "modified", true)
tui.timer.after(2, function() status = "" end)
```

### Layers and transparency

`setColor` and `setBackgroundColor` take an alpha, as `tui.setColor(1, 0, 0, 0.5)` or
`"#ff000080"`. A layer is drawn on its own and then laid over the rest: give it an `opacity`,
move it, and sort layers with `z`. Widgets in a layer get their input there.

```lua
local hud = tui.layer({ x = 4, y = 2, width = 30, height = 8, opacity = 0.9 })

function tui.draw()
  draw_world()
  tui.graphics.layer(hud, function()
    tui.clear("#101828c0")
    tui.print("Score " .. score, 2, 2)
  end)
end
```

Call `tui.graphics.layer(hud)` without the function to show what it has without drawing it again.

### Inline mode

`tui.run({ inline = 5 })` uses five rows below the prompt instead of the whole screen, for
progress displays, prompts and pickers. The output above stays and can be scrolled, and the last
frame is still there when the app has ended.

```lua
function tui.update()
  local file = next_file()
  if not file then return tui.event.quit() end
  print("compiled " .. file)                        -- a line above the app
  tui.window.printAbove({ "yellow", "warning: " }, "unused variable") -- in color
end

tui.run({ inline = 5 })
```

It survives resizing, and everything else works as usual: widgets, layers, charts and images. The
mouse is off unless you set `mouse = true`, so that the wheel scrolls the terminal.

### Images

Images, videos and charts use real pixels in terminals with the Kitty protocol or with sixel
(foot, xterm, Windows Terminal, WezTerm, Konsole, mlterm and more), and block characters
elsewhere. New versions of Kitty, foot, Ghostty and GNOME Terminal get octants, the sharpest block
characters. The best way is found out at startup, and `blitter` chooses one. Inside tmux, ask for
`blitter = "sixel"` if both tmux and the terminal around it support it.

### One table instead of globals

Apps that pass all callbacks in one table work as before. Their `draw` gets a drawing
context `g`, keys have the names of the terminal (`"enter"`, `"esc"`), and widgets drawn with
`g.draw` get no input by themselves.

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

- **Table callbacks:** `load`, `update(dt)`, `draw(g)`, `keypressed`, `keyreleased`,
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
  (a program on a PTY), and `tui.repl` (sandboxed Lua prompt). With `g.draw`, forward input
  to their `handle_*` methods and call `poll()` of a terminal in `update`. See
  `docs/index.html` for options and methods.
- **Charts:** `tui.chart` supports `set`, `set_backend` (`auto`, `pixel`,
  `sextant`, `halfblock`, `braille`, `ascii`), `active_backend`, and
  `hover(x, y)`; call `hover()` to hide the crosshair.
- **Media:** inside a running app, `tui.image(path)` or
  `tui.image.blank(width, height)` creates an image, and `tui.video(path)` a
  video with `play`, `pause`, `toggle`, `seek`, and `position`. Both are closed
  when the app ends. Decoding files needs the media shim. The media blitter is
  chosen at startup with the `blitter` option (`auto`, `kgp`, `sixel`,
  `octant`, `sextant`, `halfblock`) and cannot yet be changed while running.

## Editor support

Every public function has hover docs and types for
[lua-language-server](https://luals.github.io). In your project's `.luarc.json`:

```json
{ "runtime.version": "LuaJIT", "workspace.library": ["/path/to/the/folder/with/cursed"] }
```

Create widgets at the top of a file, as in `local files = tui.list()`, so that the editor
knows their type everywhere. The parameters of callbacks need no annotations.

## Examples

Run them directly from the repository root; no path setup is needed.

```sh
luajit examples/pong.lua              # shapes and held keys
luajit examples/todo.lua              # widgets that handle their own input
luajit examples/notes.lua             # text boxes, pasting, layers and transparency
luajit examples/planner.lua           # calendar, marked rows, selectable cells, JSON file
luajit examples/find_file.lua         # fuzzy file finder below the prompt
luajit examples/inline_build.lua      # inline mode with output above it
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
  `octant`, `sextant`, `halfblock`, `braille`, and `ascii` backends, plus `Canvas`,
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

## The guide

`make docs` writes `docs/index.html` from `docs/src`: the texts are in `content`, the examples in
`examples`, and the reference comes from the hover docs in the code. The pictures are recordings of
the examples, which it runs in a scripted terminal. Run it after changing one of them.

## Tests and benchmarks

```sh
luajit tests/run.lua
luajit tests/bench_audit.lua
```

`tests/run.lua` runs all Lua unit suites (including `tests/test_sec_*.lua`
when present) plus the PTY terminal/raw-mode test.
`tests/bench_audit.lua` runs workloads across the full stack, each in a process
of its own. It fails when a frame takes longer than the workload's limit, when
memory grows, or when LuaJIT cannot compile a hot path. At the end, it draws
all kinds of things in one process, and fails when one of them is more than
2.5 times slower than alone. `luajit tests/bench_audit.lua chart` runs only the
workloads with "chart" in their name.

