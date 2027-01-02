---@meta _
-- Layer 2: `require("cursed").raw`.

---A cell buffer of the renderer. Cells are addressed 1-based.
---@class Cursed.CellBuffer
---@field width integer Columns.
---@field height integer Rows.
---
---Writes `text` from cell `col`, `row`. Colors are packed integers (`0` = default).
---@field set_string fun(self: Cursed.CellBuffer, col: integer, row: integer, text: string, fg_color?: integer, bg_color?: integer, attrs?: integer, max_width?: integer)
---
---Writes one glyph at cell `col`, `row`.
---@field set_cell fun(self: Cursed.CellBuffer, col: integer, row: integer, glyph: string, fg_color?: integer, bg_color?: integer, attrs?: integer, glyph_width?: integer)
---
---Fills the cells from the first corner to the last one, both inclusive.
---@field fill fun(self: Cursed.CellBuffer, col: integer, row: integer, last_col: integer, last_row: integer, fg_color?: integer, bg_color?: integer, attrs?: integer)

---The frame given to raw `draw` callbacks and function widgets.
---@class Cursed.Raw.Frame
---@field buffer Cursed.CellBuffer Cells being drawn.
---@field area Cursed.Rect The whole frame.
---
---Draws a widget (or `render_fn(frame, rect)` function) into `rect`.
---@field render_widget fun(self: Cursed.Raw.Frame, widget: Cursed.Widget, rect?: Cursed.RectLike): boolean
---
---Like `render_widget`, passing `state` to the widget.
---@field render_stateful_widget fun(self: Cursed.Raw.Frame, widget: Cursed.Widget, rect?: Cursed.RectLike, state?: any): boolean

---A parsed input event. The table is pooled: copy what you keep.
---@class Cursed.Event
---@field type "key"|"mouse"|"focus"|"paste"
---@field text? string Pasted text (paste events only).
---@field key? Cursed.Key Key name (key events).
---@field char? string Typed text, if any (key events).
---@field codepoint? integer Unicode or Kitty key code (key events).
---@field event_type? "press"|"repeat"|"release" Key events only.
---@field ctrl boolean
---@field alt boolean
---@field shift boolean
---@field super? boolean Key events only.
---@field kind? "down"|"up"|"move"|"drag"|"scroll_up"|"scroll_down"|"scroll_left"|"scroll_right"
---@field button? Cursed.MouseButton Mouse events only.
---@field x? integer Mouse column (1-based).
---@field y? integer Mouse row (1-based).

---Passed to every raw callback. You may store your own fields on it.
---@class Cursed.Raw.Context
---@field width integer Frame width in cells.
---@field height integer Frame height in cells.
---@field frame_count integer Frames drawn so far.
---@field now number Monotonic time in seconds.
---@field running boolean `false` once the loop is ending.
---@field dirty boolean A redraw is pending.
---@field signal? integer Signal that ended the loop.
---@field blitter? Cursed.Blitter Active pixel backend.
---@field terminal table Host terminal.
---@field renderer table Renderer.
---@field buffer? Cursed.CellBuffer Current cell buffer.
---@field frame? Cursed.Raw.Frame Current frame.
---@field image_manager table KGP image manager.
---@field parser table Input parser.
---@field caps table Terminal capabilities.
---@field [string] any Your own fields.
local Context = {}

---Ends the loop after the current callback.
---@return boolean ok
function Context:quit() end

---Same as `quit`.
---@return boolean ok
function Context:stop() end

---Requests another draw.
---@return boolean ok
function Context:mark_dirty() end

---Same as `mark_dirty`.
---@return boolean ok
function Context:request_redraw() end

---Requests a full repaint of every cell.
---@return boolean ok
function Context:invalidate() end

---Changes the pixel backend.
---@param blitter Cursed.Blitter
---@return boolean? ok
---@return string? err
function Context:set_blitter(blitter) end

---Sets the video player the loop ticks.
---@param player table A `cursed.raw.VideoPlayer`.
---@return table player
function Context:set_video(player) end

---@class (exact) Cursed.Raw.RunOptions
---@field terminal? table Terminal object to use.
---@field fd_in? integer Default `0`.
---@field fd_out? integer Default `1`.
---@field rows? integer Height if the terminal reports none. Default `24`.
---@field cols? integer Width if the terminal reports none. Default `80`.
---@field width? integer Alias of `cols`.
---@field height? integer Alias of `rows`.
---@field target_fps? number Tick rate. Default `60`; `0` disables ticks.
---@field alt_screen? boolean Default `true`.
---@field mouse? boolean Default `true`.
---@field paste? boolean Get pasted text as one event, not as keys. Default `false`.
---@field kitty_keyboard? boolean Default `true`.
---@field blitter? Cursed.Blitter Default `"auto"`.
---@field renderer? table
---@field image_manager? table
---@field image_manager_opts? table
---@field write_fn? function Replaces terminal output.
---@field esc_timeout_ms? number Default `25`.
---@field poll_timeout_ms? number Idle wait. Default `-1` (until input).
---@field animations? table An animation group to step.
---@field video? table Video player to tick.
---@field player? table Alias of `video`.
---@field logger? any
---@field close_video? boolean Close the player on exit. Default `true`.
---@field close_terminal? boolean Default `true`.

---Callbacks of `cursed.raw.run`. All are optional.
---@class (exact) Cursed.Raw.App
---@field setup? fun(run_ctx: Cursed.Raw.Context) Runs once before the loop.
---@field on_start? fun(run_ctx: Cursed.Raw.Context) Used if `setup` is absent.
---@field on_event? fun(event: Cursed.Event, run_ctx: Cursed.Raw.Context)
---@field handle_event? fun(event: Cursed.Event, run_ctx: Cursed.Raw.Context)
---
---Timer callback at `target_fps`; return `true` to redraw.
---@field on_tick? fun(now_seconds: number, run_ctx: Cursed.Raw.Context): boolean?
---@field tick? fun(now_seconds: number, run_ctx: Cursed.Raw.Context): boolean?
---@field draw? fun(frame: Cursed.Raw.Frame, run_ctx: Cursed.Raw.Context)
---@field render? fun(frame: Cursed.Raw.Frame, run_ctx: Cursed.Raw.Context)
---@field cleanup? fun(run_ctx: Cursed.Raw.Context) Runs once on exit.
---@field on_cleanup? fun(run_ctx: Cursed.Raw.Context)
---
---Longest wait in milliseconds before the loop wakes.
---@field next_timeout_ms? fun(target_fps: number, run_ctx: Cursed.Raw.Context): number?
---@field animations? table
---@field video? table
---@field player? table

---Layer 2 classes and modules, also available directly on `require("cursed")`.
---@class Cursed.RawExports
---@field Layout Cursed.Raw.Layout Splits a rect into parts.
---@field Constraint Cursed.Raw.Constraint Makes sizes for `Layout.split`.
---@field Rect Cursed.Raw.Rect Makes rects.
---@field Color Cursed.Raw.Color Packed colors. Every function that takes a color also takes one of these integers.
---@field Ease Cursed.Raw.Ease Easing curves. They take and return a number from `0` to `1`.
---@field Tween Cursed.Raw.Tween Moves a number to another one in a fixed time.
---@field Spring Cursed.Raw.Spring Pulls a number to a target like a spring. The target can change at any time.
---@field AnimGroup Cursed.Raw.AnimGroup Steps several tweens and springs at once.
---@field Style Cursed.Raw.Style Attributes of text, as bits: `Style.BOLD`, `Style.ITALIC` and so on.
---@field Cell Cursed.Raw.Cell How characters are measured and decoded.
---@field Frame Cursed.Raw.FrameClass Makes frames for drawing outside of a loop, such as in tests.
---@field Block Cursed.Raw.Block A border with a title. Other widgets take one as `block`.
---@field Paragraph Cursed.Raw.Paragraph Text with wrapping, alignment and scrolling.
---@field List Cursed.Raw.List A list with a selected row.
---@field ListState Cursed.Raw.ListState The selected row and scroll position of a list.
---@field Table Cursed.Raw.Table Rows and columns with a header and a selected row.
---@field TableState Cursed.Raw.TableState The selected row and scroll position of a table.
---@field Gauge Cursed.Raw.Gauge A bar that is filled by a ratio.
---@field Tabs Cursed.Raw.Tabs A row of titles, one of them selected.
---@field Sparkline Cursed.Raw.Sparkline A tiny chart of one series.
---@field BarChart Cursed.Raw.BarChart Bars with labels.
---@field Canvas Cursed.Raw.Canvas Free drawing with lines and points between cells.
---@field Image Cursed.Raw.Image RGBA pixels on the screen. `tui.image` is easier.
---@field Video Cursed.Raw.Video Shows the frame of a `VideoPlayer`. `tui.video` is easier.
---@field Palette Cursed.Raw.Palette Color names.
---@field Markup Cursed.Raw.Markup Parses `[bold red]text[/]`.
---@field OutBuf Cursed.Raw.OutBuf A byte buffer that grows and is used again. Every `append` returns the new length.
---@field Console Cursed.Raw.Console Prints with colors and markup, without an app. `tui.console` is one for stdout.
---@field console Cursed.StdoutConsole Prints to stdout; call it for a log pane.
---@field Spinner Cursed.Raw.Spinner A small animation that says that something is going on.
---@field ProgressTask Cursed.Raw.ProgressTask How far something is, and how fast it goes.
---@field ProgressBar Cursed.Raw.ProgressBar One line that shows a `ProgressTask`.
---@field IndeterminateBar Cursed.Raw.IndeterminateBar A `ProgressBar` for work without a known end.
---@field MultiProgress Cursed.Raw.MultiProgress Several progress bars below each other, in an app or right in the shell.
---@field Progress Cursed.Raw.ProgressModule Holds the classes for progress bars, which are also on `tui` itself.
---@field RasterCanvas Cursed.Raw.RasterCanvas RGBA pixels to draw on. `0, 0` is the top-left one, channels go from `0` to `255`.
---@field Chart Cursed.Raw.Chart The chart behind `tui.chart`, which is easier.
---@field Plot Cursed.Raw.Chart The chart behind `tui.chart`, which is easier.
---@field Checkbox Cursed.Raw.Checkbox The class of `tui.checkbox`.
---@field BigText Cursed.Raw.BigText The class of `tui.big_text`.
---@field Scrollbar Cursed.Raw.Scrollbar The class of `tui.scrollbar`.
---@field ScrollArea Cursed.Raw.ScrollArea The class of `tui.scroll_area`.
---@field Tree Cursed.Raw.Tree The class of `tui.tree`.
---@field Menu Cursed.Raw.Menu The class of `tui.menu`.
---@field Modal Cursed.Raw.Modal The class of `tui.modal`.
---@field Pie Cursed.Raw.Pie The class of `tui.pie`.
---@field VtScreen Cursed.Raw.VtScreenClass Makes VT100 screens without a program.
---@field PtyTerminal Cursed.Raw.PtyTerminal The class of `tui.terminal`.
---@field Repl Cursed.Raw.Repl The class of `tui.repl`.
---@field Terminal Cursed.Raw.Terminal The terminal that the app runs in.
---@field Renderer Cursed.Raw.Renderer Draws into one buffer, compares it to the last one and writes what changed. Functions that write return the number of bytes, or `nil, err`.
---@field Buffer Cursed.Raw.Buffer A grid of cells, `1, 1` at the top left. Colors are packed integers, `0` is the default.
---@field ImageManager Cursed.Raw.ImageManager Sends images with the Kitty graphics protocol, and only what changed.
---@field Capabilities Cursed.Raw.Capabilities Finds out what the terminal can do.
---@field Blitter Cursed.Raw.Blitter Draws RGBA pixels with characters.
---@field Media Cursed.Raw.Media Shortcuts to load files. `tui.image` and `tui.video` are easier.
---@field VideoPlayer Cursed.Raw.VideoPlayer Plays a video in step with the clock. `tui.video` is easier.
---@field Decoder Cursed.Raw.Decoder Decodes images and videos with FFmpeg.
---@field Parser Cursed.Raw.Parser Turns terminal input into events.
---@field Posix Cursed.Raw.Posix libc functions. They return `nil, err, errno` after a failure.

---`require("cursed").raw`.
---@class Cursed.Raw: Cursed.RawExports
---@field version string Library version.
---
---Runs the low-level loop. Returns `true`, `false, "signal", number`, or
---`nil, err`.
---@field run fun(options?: Cursed.Raw.RunOptions|Cursed.Raw.App, app?: Cursed.Raw.App): boolean?, any, integer?
