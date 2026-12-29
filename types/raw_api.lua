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
---@field type "key"|"mouse"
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
---@field Layout table Constraint-based layout solver.
---@field Constraint table Layout constraint constructors.
---@field Rect table `Rect.new(col, row, width, height)`.
---@field Color table Packed colors, e.g. `Color.rgb(red, green, blue)`.
---@field Ease table Easing functions.
---@field Tween table Value tweening.
---@field Spring table Spring animation.
---@field AnimGroup table Steps several animations together.
---@field Style table Attribute bit flags.
---@field Cell table Packed cell layout.
---@field Frame table Frame class.
---@field Block table Border and title widget.
---@field Paragraph table Text widget class.
---@field List table List widget class.
---@field ListState table `ListState.new()`: a `Cursed.SelectState` with methods.
---@field Table table Table widget class.
---@field TableState table `TableState.new()`: a `Cursed.SelectState` with methods.
---@field Gauge table Gauge widget class.
---@field Tabs table Tabs widget class.
---@field Sparkline table Sparkline widget class.
---@field BarChart table Bar chart widget class.
---@field Canvas table Canvas widget class.
---@field Image table Image widget class.
---@field Video table Video widget class.
---@field Palette table Named colors.
---@field Markup table `[bold red]text[/]` parser.
---@field OutBuf table Reusable byte buffer.
---@field Console table Console class.
---@field console Cursed.StdoutConsole Prints to stdout; call it for a log pane.
---@field Spinner table Spinner class.
---@field ProgressTask table Progress bookkeeping.
---@field ProgressBar table Progress bar widget class.
---@field IndeterminateBar table Progress bar without a total.
---@field MultiProgress table Several progress bars at once.
---@field Progress table The progress module.
---@field RasterCanvas table RGBA pixel canvas.
---@field Chart table Low-level chart class.
---@field Plot table Same as `Chart`.
---@field Checkbox table `new(options)`, as `tui.checkbox`.
---@field BigText table `new(options)`, as `tui.big_text`.
---@field Scrollbar table `new(options)`, as `tui.scrollbar`.
---@field ScrollArea table `new(options, block?)`.
---@field Tree table `new(options, block?)`.
---@field Menu table `new(options)`, as `tui.menu`.
---@field Modal table `new(options)`, as `tui.modal`.
---@field Pie table `new(options, block?)`; call `close` yourself.
---@field VtScreen table `new(options?)` with `Cursed.VtScreenOptions`.
---@field PtyTerminal table `new(options, block?)`; call `close` yourself.
---@field Repl table `new(options, block?)`.
---@field Terminal table The host terminal (not `PtyTerminal`).
---@field Renderer table Double-buffered cell renderer.
---@field Buffer table Cell buffer class.
---@field ImageManager table KGP image manager.
---@field Capabilities table Terminal capability detection.
---@field Blitter table Sextant, half block, braille and ASCII blitters.
---@field Media table Image and video helpers.
---@field VideoPlayer table Video playback.
---@field Decoder table FFmpeg-based media decoder.
---@field Parser table Input escape sequence parser.
---@field Posix table libc bindings.

---`require("cursed").raw`.
---@class Cursed.Raw: Cursed.RawExports
---@field version string Library version.
---
---Runs the low-level loop. Returns `true`, `false, "signal", number`, or
---`nil, err`.
---@field run fun(options?: Cursed.Raw.RunOptions|Cursed.Raw.App, app?: Cursed.Raw.App): boolean?, any, integer?
