---@meta _
-- LuaCATS types for Cursed's public API. Editor tooling only: never required at
-- runtime. Methods live next to their implementations in cursed/, so that
-- Go to Definition lands on real code.

-- Enums -------------------------------------------------------------------------

---@alias Cursed.ColorName
---| "default" | "black" | "red" | "green" | "yellow" | "blue" | "magenta" | "cyan" | "white"
---| "bright_black" | "bright_red" | "bright_green" | "bright_yellow"
---| "bright_blue" | "bright_magenta" | "bright_cyan" | "bright_white"
---| "alice_blue" | "antique_white" | "aqua" | "aquamarine" | "azure" | "beige" | "bisque"
---| "blanched_almond" | "blue_violet" | "brown" | "burly_wood" | "cadet_blue" | "chartreuse"
---| "chocolate" | "coral" | "cornflower_blue" | "cornsilk" | "crimson" | "dark_blue"
---| "dark_cyan" | "dark_goldenrod" | "dark_gray" | "dark_green" | "dark_khaki" | "dark_magenta"
---| "dark_olive_green" | "dark_orange" | "dark_orchid" | "dark_red" | "dark_salmon"
---| "dark_sea_green" | "dark_slate_blue" | "dark_slate_gray" | "dark_turquoise" | "dark_violet"
---| "deep_pink" | "deep_sky_blue" | "dim_gray" | "dodger_blue" | "firebrick" | "floral_white"
---| "forest_green" | "fuchsia" | "gainsboro" | "ghost_white" | "gold" | "goldenrod" | "gray"
---| "green_yellow" | "honeydew" | "hot_pink" | "indian_red" | "indigo" | "ivory" | "khaki"
---| "lavender" | "lavender_blush" | "lawn_green" | "lemon_chiffon" | "light_blue"
---| "light_coral" | "light_cyan" | "light_goldenrod_yellow" | "light_gray" | "light_green"
---| "light_pink" | "light_salmon" | "light_sea_green" | "light_sky_blue" | "light_slate_gray"
---| "light_steel_blue" | "light_yellow" | "lime" | "lime_green" | "linen" | "maroon"
---| "medium_aquamarine" | "medium_blue" | "medium_orchid" | "medium_purple"
---| "medium_sea_green" | "medium_slate_blue" | "medium_spring_green" | "medium_turquoise"
---| "medium_violet_red" | "midnight_blue" | "mint_cream" | "misty_rose" | "moccasin"
---| "navajo_white" | "navy" | "old_lace" | "olive" | "olive_drab" | "orange" | "orange_red"
---| "orchid" | "pale_goldenrod" | "pale_green" | "pale_turquoise" | "pale_violet_red"
---| "papaya_whip" | "peach_puff" | "peru" | "pink" | "plum" | "powder_blue" | "purple"
---| "rebecca_purple" | "rosy_brown" | "royal_blue" | "saddle_brown" | "salmon" | "sandy_brown"
---| "sea_green" | "seashell" | "sienna" | "silver" | "sky_blue" | "slate_blue" | "slate_gray"
---| "snow" | "spring_green" | "steel_blue" | "tan" | "teal" | "thistle" | "tomato"
---| "turquoise" | "violet" | "wheat" | "white_smoke" | "yellow_green"
---| "grey" | "dark_grey" | "dim_grey" | "light_grey" | "slate_grey" | "light_slate_grey"
---| "dark_slate_grey"

--- A color name (case-insensitive, "-" equals "_") or a packed color integer.
---@alias Cursed.Color Cursed.ColorName|string|integer

---@alias Cursed.Attr "bold"|"dim"|"faint"|"italic"|"underline"|"blink"|"reverse"|"inverse"|"strike"|"strikethrough"
---@alias Cursed.Border "plain"|"rounded"|"double"|"thick"
---@alias Cursed.Align "left"|"center"|"right"
---@alias Cursed.SparklineDirection "ltr"|"rtl"
---@alias Cursed.BarDirection "vertical"|"horizontal"
---@alias Cursed.ProgressColumn "spinner"|"description"|"bar"|"percentage"|"count"|"speed"|"eta"
---@alias Cursed.SpinnerPreset "dots"|"dots2"|"line"|"arc"|"bouncing_bar"|"pulse"|"moon"|"ascii"
---@alias Cursed.Fit "contain"|"stretch"
--- How pixels are drawn by `tui.run`. "auto" picks from the terminal's capabilities.
---@alias Cursed.Blitter "auto"|"kgp"|"sextant"|"halfblock"
--- Chart renderer. "kgp" and "pixel" are the same backend.
---@alias Cursed.ChartBackend "auto"|"kgp"|"pixel"|"sextant"|"halfblock"|"braille"|"ascii"
---@alias Cursed.ActiveChartBackend "pixel"|"sextant"|"halfblock"|"braille"|"ascii"
---@alias Cursed.Colormap "viridis"|"magma"|"plasma"|"inferno"|"grayscale"
---@alias Cursed.SeriesKind "line"|"step"|"area"|"scatter"|"histogram"|"heatmap"
---@alias Cursed.Marker "dot"|"cross"|"x"|"diamond"|"circle"|"square"
---@alias Cursed.MouseButton "left"|"middle"|"right"|"none"|string
---@alias Cursed.QuitReason "quit"|"interrupt"|"signal"|"error"|"closed"

--- A cell count, "*" (fill), "2*" (weighted fill) or "30%".
---@alias Cursed.Size integer|string

--- A value drawable by `g.text` and `g.print`.
---@alias Cursed.Value string|number|boolean

---@class Cursed.StyleSpec
---@field fg? Cursed.Color Foreground color.
---@field bg? Cursed.Color Background color.
---@field attrs? integer|Cursed.Attr|Cursed.Attr[] Attribute name, list of names, or bit mask.

--- A foreground color, or a table with `fg`, `bg` and `attrs`.
---@alias Cursed.Style Cursed.Color|Cursed.StyleSpec

---@class Cursed.StyledText
---@field text? string|number
---@field style? Cursed.Style

--- Plain text or `{ text = ..., style = ... }`.
---@alias Cursed.Text string|number|Cursed.StyledText

-- Rects -------------------------------------------------------------------------

--- Any table with these fields is accepted as a rect. 1-indexed: x=1, y=1 is top left.
---@class Cursed.RectLike
---@field x number
---@field y number
---@field width number
---@field height number

--- A rect returned by `g`. It is reused: only valid until the next frame.
---@class Cursed.Rect: Cursed.RectLike
---@field x integer
---@field y integer
---@field width integer
---@field height integer
---@field right fun(self: Cursed.Rect): integer `x + width`.
---@field bottom fun(self: Cursed.Rect): integer `y + height`.
---@field is_empty fun(self: Cursed.Rect): boolean
---@field contains fun(self: Cursed.Rect, x: number, y: number): boolean
---@field inner fun(self: Cursed.Rect, margin?: integer|table): Cursed.Rect New rect shrunk by a margin.
---@field intersection fun(self: Cursed.Rect, other: Cursed.RectLike): Cursed.Rect

-- App ---------------------------------------------------------------------------

--- Modifier keys. The table is reused between events: copy what you keep.
---@class Cursed.KeyMods
---@field ctrl boolean
---@field alt boolean
---@field shift boolean
---@field super boolean
---@field is_repeat boolean True for a key held down (needs the Kitty keyboard protocol).

--- The table passed to `tui.run`. Unknown keys are an error.
---@class Cursed.App
---@field draw fun(g: Cursed.DrawContext) Required. Draws one frame.
---@field load? fun() Called once, before the alternate screen is entered.
---@field update? fun(dt: number) Called every frame; `dt` is in seconds, at most 0.25.
---@field keypressed? fun(key: string, mods: Cursed.KeyMods) Keys like "a", "A", "up", "enter", "esc".
---@field keyreleased? fun(key: string, mods: Cursed.KeyMods) Needs the Kitty keyboard protocol.
---@field mousepressed? fun(x: integer, y: integer, button: Cursed.MouseButton, mods: Cursed.KeyMods)
---@field mousereleased? fun(x: integer, y: integer, button: Cursed.MouseButton, mods: Cursed.KeyMods)
---@field mousemoved? fun(x: integer, y: integer, dx: integer, dy: integer, mods: Cursed.KeyMods)
---@field wheelmoved? fun(dx: integer, dy: integer, mods: Cursed.KeyMods) Up and right are positive.
---@field resize? fun(cols: integer, rows: integer)
---@field quit? fun(reason: Cursed.QuitReason) Called once while the session closes.
---@field target_fps? number Default 60, clamped to 1..240.
---@field auto_redraw? boolean Default true. If false, draws after events or `tui.redraw()`.
---@field mouse? boolean Default true.
---@field alt_screen? boolean Default true.
---@field kitty_keyboard? boolean Default true; used when the terminal supports it.
---@field blitter? Cursed.Blitter Default "auto".
---@field ctrl_c_quits? boolean Default true.
---@field exit? boolean Default true: `tui.run` ends the process. If false it returns code, err.
---@field esc_timeout_ms? number Default 25.
---@field close_terminal? boolean Default true.
---@field terminal? table Terminal override (test hook).
---@field write_fn? function Output override (test hook).
---@field renderer? table Renderer override (test hook).
---@field caps? table Capabilities override (test hook).
---@field image_manager? table
---@field image_manager_opts? table
---@field detect_capabilities? any
---@field capabilities_opts? any
---@field capability_timeout_ms? any
---@field capability_write_fn? any
---@field capability_poll_fn? any
---@field poll_fn? any
---@field colorterm? any
---@field term? any
---@field tmux? any
---@field fd_in? integer Default 0.
---@field fd_out? integer Default 1.
---@field rows? integer
---@field cols? integer

-- Drawing -----------------------------------------------------------------------

--- The `g` passed to `draw`. Only usable inside `draw(g)`; its functions take no `self`.
---@class Cursed.DrawContext
---@field width integer Frame width in cells.
---@field height integer Frame height in cells.
---@field area Cursed.Rect The whole frame.

-- Charts ------------------------------------------------------------------------

---@class Cursed.AxisOpts
---@field label? string
---@field min? number Set both `min` and `max`, or neither.
---@field max? number

---@class Cursed.SeriesSpec
---@field name string Unique, not empty. Used by `chart:set`.
---@field kind? Cursed.SeriesKind Default "line".
---@field color? Cursed.Color Not for heatmap.
---@field alpha? number 0..255. Not for heatmap.
---@field marker? Cursed.Marker Scatter only. Default "circle".
---@field size? number Scatter only: point radius, 0..256.
---@field baseline? number Area and histogram only.
---@field bar_width? number Histogram only, not negative.
---@field colormap? Cursed.Colormap Heatmap only.
---@field min? number Heatmap only: set both `min` and `max`, or neither.
---@field max? number Heatmap only.

---@class Cursed.ChartOpts
---@field title? string
---@field x? Cursed.AxisOpts
---@field y? Cursed.AxisOpts
---@field series? Cursed.SeriesSpec[] At most 64, drawn in order.
---@field grid? boolean Default true.
---@field legend? boolean Default true.
---@field backend? Cursed.ChartBackend Default "auto".
---@field colormap? Cursed.Colormap Default "viridis".

-- Widgets -----------------------------------------------------------------------

---@class Cursed.BlockOpts
---@field title? string|number A title implies a border.
---@field border? boolean|Cursed.Border `true` means "plain".
---@field border_style? Cursed.Style

---@class Cursed.ListOpts: Cursed.BlockOpts
---@field items? Cursed.Text[] Copied: change with `list:set_items`.
---@field selected? integer 1-indexed.
---@field style? Cursed.Style
---@field highlight_style? Cursed.Style Default `{ attrs = "reverse" }`.
---@field highlight_symbol? string

---@class Cursed.TableOpts: Cursed.BlockOpts
---@field header? Cursed.Text[]
---@field rows? Cursed.Text[][] Copied: change with `table:set_rows`.
---@field widths? Cursed.Size[]
---@field spacing? integer Columns between cells.
---@field selected? integer 1-indexed.
---@field style? Cursed.Style
---@field header_style? Cursed.Style Default `{ attrs = "bold" }`.
---@field highlight_style? Cursed.Style Default `{ attrs = "reverse" }`.

---@class Cursed.TabsOpts: Cursed.BlockOpts
---@field titles? (string|number)[]
---@field selected? integer 1-indexed.
---@field divider? string
---@field padding? integer
---@field style? Cursed.Style
---@field highlight_style? Cursed.Style Default `{ attrs = "reverse" }`.

--- A line is one span or an array of spans.
---@alias Cursed.Line Cursed.Text|Cursed.Text[]

---@class Cursed.ParagraphOpts: Cursed.BlockOpts
---@field text? string|number|Cursed.Line[] A string may contain "\n".
---@field wrap? boolean Default false.
---@field align? Cursed.Align
---@field scroll? integer Lines scrolled down, not negative.
---@field style? Cursed.Style

---@class Cursed.GaugeOpts: Cursed.BlockOpts
---@field ratio? number 0..1, default 0.
---@field label? string|number
---@field style? Cursed.Style
---@field gauge_style? Cursed.Style
---@field label_style? Cursed.Style

---@class Cursed.SparklineOpts: Cursed.BlockOpts
---@field data? number[] Read on every draw.
---@field max? number Not negative.
---@field direction? Cursed.SparklineDirection Default "ltr".
---@field style? Cursed.Style

---@class Cursed.Bar
---@field label? string|number
---@field value number
---@field style? Cursed.Style

---@class Cursed.BarChartOpts: Cursed.BlockOpts
---@field bars? (number|Cursed.Bar)[] Copied: change with `barchart:set_bars`.
---@field bar_width? integer At least 1.
---@field bar_gap? integer Not negative.
---@field max? number Not negative.
---@field direction? Cursed.BarDirection Default "vertical".
---@field style? Cursed.Style
---@field value_style? Cursed.Style
---@field label_style? Cursed.Style

---@class Cursed.Range
---@field min? number Set both `min` and `max`, or neither.
---@field max? number

---@class Cursed.CanvasOpts: Cursed.BlockOpts
---@field draw fun(c: Cursed.Painter) Paints in canvas units, y pointing up.
---@field x? Cursed.Range Default 0..1.
---@field y? Cursed.Range Default 0..1.
---@field style? Cursed.Style

---@class Cursed.ProgressOpts: Cursed.BlockOpts
---@field total? number Without it the bar is indeterminate.
---@field completed? number
---@field label? string|number
---@field width? integer Bar width in cells.
---@field unit? string
---@field ascii? boolean Default false.
---@field spinner? boolean|Cursed.SpinnerPreset Default true.
---@field columns? Cursed.ProgressColumn[]
---@field style? Cursed.Style

---@class Cursed.ConsoleOpts: Cursed.BlockOpts
---@field max_lines? integer Default 1000, at most 65536.
---@field style? Cursed.Style

--- Selection state for `g.draw(list_or_table, rect, state)`.
---@class Cursed.SelectState
---@field selected? integer 1-indexed.
---@field offset? integer First visible row, 0-indexed.
---@field item_count? integer Updated by drawing.
---@field select_next? fun(self: Cursed.SelectState): integer?
---@field select_prev? fun(self: Cursed.SelectState): integer?
---@field select_at_click? fun(self: Cursed.SelectState, rect: Cursed.RectLike, mouse_y: integer): integer?

--- State for `g.draw(console, rect, state)`.
---@class Cursed.LogState
---@field scroll? integer Lines scrolled up from the newest.

--- State for `g.draw(progress, rect, state)`; a number is also accepted as `now`.
---@class Cursed.ProgressState
---@field now? number Time in seconds, as from `tui.time()`.

--- Created by `tui.list`.
---@class Cursed.List
---@field items table

--- Created by `tui.table`.
---@class Cursed.Table
---@field rows table

--- Created by `tui.tabs`.
---@class Cursed.Tabs
---@field titles string[]
---@field selected integer Assign to switch tabs.
---@field tab_at_click fun(self: Cursed.Tabs, rect: Cursed.RectLike, mouse_x: integer): integer? Selects the clicked tab.

--- Created by `tui.paragraph`.
---@class Cursed.Paragraph
---@field scroll_y integer Assign to scroll.

--- Created by `tui.gauge`.
---@class Cursed.Gauge
---@field ratio number
---@field label? string
---@field set_ratio fun(self: Cursed.Gauge, ratio: number): Cursed.Gauge

--- Created by `tui.sparkline`.
---@class Cursed.Sparkline
---@field data number[]
---@field max? number
---@field set_data fun(self: Cursed.Sparkline, data: number[]): Cursed.Sparkline
---@field set_max fun(self: Cursed.Sparkline, max?: number): Cursed.Sparkline

--- Created by `tui.barchart`.
---@class Cursed.BarChart
---@field bars Cursed.Bar[] `bars[i].value` may be assigned.

--- Created by `tui.canvas`.
---@class Cursed.Canvas

--- Created by `tui.progress`.
---@class Cursed.Progress
---@field update fun(self: Cursed.Progress, delta: number, now_sec?: number): Cursed.Progress Adds to the completed amount.
---@field set_completed fun(self: Cursed.Progress, value: number, now_sec?: number): Cursed.Progress
---@field set_total fun(self: Cursed.Progress, total?: number): Cursed.Progress
---@field finish fun(self: Cursed.Progress, now_sec?: number): Cursed.Progress
---@field reset fun(self: Cursed.Progress, now_sec?: number): Cursed.Progress

-- Media -------------------------------------------------------------------------

---@class Cursed.DisplayOpts: Cursed.BlockOpts
---@field fit? Cursed.Fit Default "contain".
---@field z? integer Image z-index.

---@class Cursed.ImageOpts: Cursed.DisplayOpts
---@field path? string Used when the options are the only argument.
---@field width? integer Decode size; set both `width` and `height`, or neither.
---@field height? integer

---@class Cursed.ImageBlankOpts: Cursed.DisplayOpts

---@class Cursed.VideoOpts: Cursed.DisplayOpts
---@field path? string Used when the options are the only argument.
---@field loop? boolean Default true.
---@field playing? boolean Default true.

--- An RGBA image owned by the running session.
---@class Cursed.Image
---@field width integer Pixels.
---@field height integer Pixels.

--- `tui.image(path, opts)` decodes a file. Only usable while `tui.run` is running.
---@class Cursed.ImageConstructor
---@overload fun(path: string, opts?: Cursed.ImageOpts): Cursed.Image
---@overload fun(opts: Cursed.ImageOpts): Cursed.Image
---@field blank fun(width: integer, height: integer, opts?: Cursed.ImageBlankOpts): Cursed.Image Transparent pixels.

--- A video owned by the running session. Plays while it is being drawn.
---@class Cursed.Video
---@field width integer Source width in pixels.
---@field height integer Source height in pixels.
---@field duration number Seconds.
---@field fps number

-- Console -----------------------------------------------------------------------

--- `tui.console`: prints to stdout. Calling it creates a log pane for `g.draw`.
---@class Cursed.StdoutConsole
---@overload fun(opts?: Cursed.ConsoleOpts): Cursed.LogPane
---@field print fun(self: Cursed.StdoutConsole, ...: any): any
---@field write fun(self: Cursed.StdoutConsole, text: string): any
---@field rule fun(self: Cursed.StdoutConsole, title?: string, style?: any): any
---@field get_size fun(self: Cursed.StdoutConsole): integer, integer Returns rows, cols.
---@field get_width fun(self: Cursed.StdoutConsole): integer
---@field inline_region fun(self: Cursed.StdoutConsole, opts?: table|function, fn?: function): any

-- Layer 2 -----------------------------------------------------------------------

---@class Cursed.Raw.RunOptions
---@field terminal? table
---@field fd_in? integer
---@field fd_out? integer
---@field rows? integer
---@field cols? integer
---@field width? integer
---@field height? integer
---@field target_fps? number Default 60; 0 disables ticks.
---@field alt_screen? boolean
---@field mouse? boolean
---@field kitty_keyboard? boolean
---@field blitter? Cursed.Blitter
---@field renderer? table
---@field image_manager? table
---@field image_manager_opts? table
---@field write_fn? function
---@field esc_timeout_ms? number
---@field poll_timeout_ms? number
---@field animations? table
---@field video? table
---@field player? table
---@field logger? any
---@field close_video? boolean
---@field close_terminal? boolean

---@class Cursed.Raw.App
---@field setup? fun(ctx: table)
---@field on_start? fun(ctx: table)
---@field on_event? fun(event: table, ctx: table)
---@field handle_event? fun(event: table, ctx: table)
---@field on_tick? fun(now: number, ctx: table): boolean?
---@field tick? fun(now: number, ctx: table): boolean?
---@field draw? fun(frame: table, ctx: table)
---@field render? fun(frame: table, ctx: table)
---@field cleanup? fun(ctx: table)
---@field on_cleanup? fun(ctx: table)
---@field next_timeout_ms? fun(target_fps: number, ctx: table): number?
---@field animations? table
---@field video? table
---@field player? table

--- Layer 2 modules, also available directly on `require("cursed")`.
---@class Cursed.RawExports
---@field Layout table Constraint-based layout solver.
---@field Constraint table
---@field Rect table
---@field Color table
---@field Ease table
---@field Tween table
---@field Spring table
---@field AnimGroup table
---@field Style table
---@field Cell table
---@field Frame table
---@field Block table
---@field Paragraph table
---@field List table
---@field ListState table
---@field Table table
---@field TableState table
---@field Gauge table
---@field Tabs table
---@field Sparkline table
---@field BarChart table
---@field Canvas table
---@field Image table
---@field Video table
---@field Palette table
---@field Markup table
---@field OutBuf table
---@field Console table
---@field console Cursed.StdoutConsole
---@field Spinner table
---@field ProgressTask table
---@field ProgressBar table
---@field IndeterminateBar table
---@field MultiProgress table
---@field Progress table
---@field RasterCanvas table
---@field Chart table
---@field Plot table Same as `Chart`.
---@field Terminal table
---@field Renderer table
---@field Buffer table
---@field ImageManager table
---@field Capabilities table
---@field Blitter table
---@field Media table
---@field VideoPlayer table
---@field Decoder table
---@field Parser table
---@field Posix table

--- `require("cursed").raw`.
---@class Cursed.Raw: Cursed.RawExports
---@field version string
---@field run fun(opts?: Cursed.Raw.RunOptions|Cursed.Raw.App, app?: Cursed.Raw.App): boolean?, any, integer?

-- Module ------------------------------------------------------------------------

--- `local tui = require("cursed")`
---@class Cursed: Cursed.RawExports
---@field raw Cursed.Raw
---@field version string
