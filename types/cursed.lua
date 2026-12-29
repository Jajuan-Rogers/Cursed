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

-- Interactive widgets -----------------------------------------------------------

---@class Cursed.CheckboxOpts
---@field label? string|number Default "".
---@field checked? boolean Default false.
---@field indeterminate? boolean Default false.
---@field disabled? boolean Default false. Ignores keys, clicks and `toggle`.
---@field style? Cursed.Style
---@field focused_style? Cursed.Style Default reverse.
---@field disabled_style? Cursed.Style Default dim.
---@field check_glyph? string Default "[x]".
---@field unchecked_glyph? string Default "[ ]".
---@field indeterminate_glyph? string Default "[-]".

--- Created by `tui.checkbox`.
---@class Cursed.Checkbox
---@field checked boolean
---@field indeterminate boolean
---@field disabled boolean
---@field focused boolean
---@field label string
---@field is_checked fun(self: Cursed.Checkbox): boolean False while indeterminate.
---@field is_indeterminate fun(self: Cursed.Checkbox): boolean
---@field is_disabled fun(self: Cursed.Checkbox): boolean
---@field is_focused fun(self: Cursed.Checkbox): boolean
---@field set_checked fun(self: Cursed.Checkbox, value: boolean): Cursed.Checkbox Clears indeterminate.
---@field set_indeterminate fun(self: Cursed.Checkbox, value: boolean): Cursed.Checkbox
---@field set_disabled fun(self: Cursed.Checkbox, value: boolean): Cursed.Checkbox
---@field set_focused fun(self: Cursed.Checkbox, value: boolean): Cursed.Checkbox
---@field set_label fun(self: Cursed.Checkbox, label: string|number): Cursed.Checkbox
---@field toggle fun(self: Cursed.Checkbox): Cursed.Checkbox
---@field handle_key fun(self: Cursed.Checkbox, key: string, mods?: Cursed.KeyMods): boolean Space or Enter.
---@field handle_mouse fun(self: Cursed.Checkbox, x: number, y: number, button?: Cursed.MouseButton): boolean

---@alias Cursed.BigTextMode "halfblock"|"sextant"|"braille"|"block"|"ascii"

---@class Cursed.BigTextOpts
---@field text? string|number At most 4096 bytes; "\n" starts a new line.
---@field mode? Cursed.BigTextMode Default "halfblock".
---@field align? Cursed.Align Default "left".
---@field color? Cursed.Color
---@field bg? Cursed.Color
---@field spacing? integer Font pixels between glyphs, 0..16. Default 1.
---@field wrap? boolean Default false.

--- Created by `tui.big_text`.
---@class Cursed.BigText
---@field text string
---@field mode Cursed.BigTextMode
---@field align Cursed.Align
---@field set_text fun(self: Cursed.BigText, text: string|number): Cursed.BigText
---@field set_mode fun(self: Cursed.BigText, mode: Cursed.BigTextMode): Cursed.BigText
---@field set_align fun(self: Cursed.BigText, align: Cursed.Align): Cursed.BigText
---@field set_color fun(self: Cursed.BigText, color?: Cursed.Color, bg?: Cursed.Color): Cursed.BigText Omitted means terminal default.
---@field measure fun(self: Cursed.BigText): integer, integer Unwrapped size: cols, rows.

---@alias Cursed.Orientation "vertical"|"horizontal"

---@class Cursed.ScrollbarOpts
---@field orientation? Cursed.Orientation Default "vertical".
---@field content_size? integer Default 0.
---@field viewport_size? integer Default 0.
---@field offset? integer Default 0; clamped.
---@field track_style? Cursed.Style Default dim.
---@field thumb_style? Cursed.Style
---@field show_arrows? boolean Default false.

--- Created by `tui.scrollbar`.
---@class Cursed.Scrollbar
---@field offset fun(self: Cursed.Scrollbar): integer
---@field max_offset fun(self: Cursed.Scrollbar): integer
---@field set_metrics fun(self: Cursed.Scrollbar, content_size: integer, viewport_size: integer): Cursed.Scrollbar
---@field set_offset fun(self: Cursed.Scrollbar, offset: integer): Cursed.Scrollbar
---@field scroll_by fun(self: Cursed.Scrollbar, delta: integer): Cursed.Scrollbar
---@field scroll_to_ratio fun(self: Cursed.Scrollbar, ratio: number): Cursed.Scrollbar
---@field is_dragging fun(self: Cursed.Scrollbar): boolean
---@field handle_mouse fun(self: Cursed.Scrollbar, x: number, y: number, button?: Cursed.MouseButton): boolean
---@field handle_drag fun(self: Cursed.Scrollbar, x: number, y: number): boolean
---@field handle_release fun(self: Cursed.Scrollbar): boolean

---@alias Cursed.ScrollbarVisibility "auto"|"always"|"never"

---@class Cursed.ScrollAreaOpts: Cursed.BlockOpts
---@field content_width? integer nil or 0 follows the viewport.
---@field content_height? integer nil or 0 follows the viewport.
---@field show_v_bar? Cursed.ScrollbarVisibility Default "auto".
---@field show_h_bar? Cursed.ScrollbarVisibility Default "auto".
---@field wheel_step? integer 1..1000, default 3.
---@field style? Cursed.Style
---@field track_style? Cursed.Style Default dim.
---@field thumb_style? Cursed.Style

--- Created by `tui.scroll_area`. Drawn by `g.scroll_area`.
---@class Cursed.ScrollArea
---@field content_size fun(self: Cursed.ScrollArea): integer?, integer?
---@field offset fun(self: Cursed.ScrollArea): integer, integer
---@field max_offset fun(self: Cursed.ScrollArea): integer, integer
---@field viewport fun(self: Cursed.ScrollArea): integer, integer Size of the last draw.
---@field set_content_size fun(self: Cursed.ScrollArea, width?: integer, height?: integer): Cursed.ScrollArea
---@field scroll_to fun(self: Cursed.ScrollArea, x?: integer, y?: integer): Cursed.ScrollArea Offsets from 0; nil keeps.
---@field scroll_by fun(self: Cursed.ScrollArea, dx?: integer, dy?: integer): Cursed.ScrollArea
---@field ensure_visible fun(self: Cursed.ScrollArea, x: integer, y: integer, width?: integer, height?: integer): Cursed.ScrollArea
---@field to_content fun(self: Cursed.ScrollArea, x: number, y: number): integer?, integer? nil outside the viewport.
---@field handle_key fun(self: Cursed.ScrollArea, key: string, mods?: Cursed.KeyMods): boolean
---@field handle_wheel fun(self: Cursed.ScrollArea, dx: number, dy: number): boolean
---@field handle_mouse fun(self: Cursed.ScrollArea, x: number, y: number, button?: Cursed.MouseButton): boolean Its scrollbars only.
---@field handle_drag fun(self: Cursed.ScrollArea, x: number, y: number): boolean
---@field handle_release fun(self: Cursed.ScrollArea): boolean

--- A tree node; a string or number is a leaf.
---@class Cursed.TreeNode
---@field label? string|number
---@field children? (string|number|Cursed.TreeNode)[]
---@field expanded? boolean Default false.
---@field style? Cursed.Style
---@field data? any

---@class Cursed.TreeOpts: Cursed.BlockOpts
---@field nodes? (string|number|Cursed.TreeNode)[]
---@field show_guides? boolean Default true.
---@field indent? integer 1..8, default 2.
---@field style? Cursed.Style
---@field selected_style? Cursed.Style Default reverse.
---@field guide_style? Cursed.Style Default dim.

--- Created by `tui.tree`.
---@class Cursed.Tree
---@field set_nodes fun(self: Cursed.Tree, nodes?: (string|number|Cursed.TreeNode)[]): Cursed.Tree
---@field set_show_guides fun(self: Cursed.Tree, value?: boolean): Cursed.Tree
---@field set_indent fun(self: Cursed.Tree, indent?: integer): Cursed.Tree
---@field set_style fun(self: Cursed.Tree, style?: Cursed.Style): Cursed.Tree
---@field set_selected_style fun(self: Cursed.Tree, style?: Cursed.Style): Cursed.Tree
---@field set_guide_style fun(self: Cursed.Tree, style?: Cursed.Style): Cursed.Tree
---@field selected fun(self: Cursed.Tree): string?, (string|number|Cursed.TreeNode)?, integer? Label, your node, row.
---@field select fun(self: Cursed.Tree, row: number): Cursed.Tree
---@field toggle fun(self: Cursed.Tree): Cursed.Tree
---@field expand fun(self: Cursed.Tree): Cursed.Tree
---@field collapse fun(self: Cursed.Tree): Cursed.Tree
---@field expand_all fun(self: Cursed.Tree): Cursed.Tree
---@field collapse_all fun(self: Cursed.Tree): Cursed.Tree
---@field row_count fun(self: Cursed.Tree): integer
---@field handle_key fun(self: Cursed.Tree, key: string, mods?: Cursed.KeyMods): boolean
---@field handle_mouse fun(self: Cursed.Tree, x: number, y: number, button?: Cursed.MouseButton): boolean
---@field handle_wheel fun(self: Cursed.Tree, dx: number, dy: number): boolean

---@alias Cursed.MenuMode "menubar"|"popup"|"context"

--- A menu entry; "-" is a separator. An item with `items` cannot have an `action`.
---@class Cursed.MenuItem
---@field label? string|number
---@field shortcut? string Display only; bind the key yourself.
---@field disabled? boolean
---@field items? (string|number|Cursed.MenuItem)[] Submenu.
---@field action? fun(data: any)
---@field data? any
---@field separator? boolean

---@class Cursed.MenuOpts
---@field items? (string|number|Cursed.MenuItem)[]
---@field mode? Cursed.MenuMode Default "menubar".
---@field max_depth? integer 1..32, default 8.
---@field border? boolean|Cursed.Border Default "plain".
---@field style? Cursed.Style
---@field selected_style? Cursed.Style Default reverse.
---@field disabled_style? Cursed.Style Default dim.
---@field shortcut_style? Cursed.Style Default dim.

--- Created by `tui.menu`. Draw it last so that popups cover other content.
---@class Cursed.Menu
---@field set_items fun(self: Cursed.Menu, items: (string|number|Cursed.MenuItem)[]): Cursed.Menu
---@field set_mode fun(self: Cursed.Menu, mode?: Cursed.MenuMode): Cursed.Menu
---@field set_max_depth fun(self: Cursed.Menu, depth?: integer): Cursed.Menu
---@field set_border fun(self: Cursed.Menu, border?: boolean|Cursed.Border): Cursed.Menu
---@field set_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu
---@field set_selected_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu
---@field set_disabled_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu
---@field set_shortcut_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu
---@field open fun(self: Cursed.Menu, x?: number, y?: number): Cursed.Menu Menubar: `x` is the item index.
---@field close fun(self: Cursed.Menu): Cursed.Menu
---@field is_open fun(self: Cursed.Menu): boolean Whether a popup is open.
---@field depth fun(self: Cursed.Menu): integer
---@field handle_key fun(self: Cursed.Menu, key: string, mods?: Cursed.KeyMods): boolean, any Consumed, activated item.
---@field handle_mouse fun(self: Cursed.Menu, x: number, y: number, button?: Cursed.MouseButton): boolean, any
---@field handle_hover fun(self: Cursed.Menu, x: number, y: number): boolean

---@class Cursed.ModalOpts
---@field title? string|number
---@field width? integer|number|string Cells, a fraction below 1 or "N%". Default "60%".
---@field height? integer|number|string Default "50%".
---@field min_width? integer
---@field min_height? integer
---@field max_width? integer
---@field max_height? integer
---@field backdrop? boolean Default true.
---@field backdrop_dim? boolean Default true; false blanks the backdrop.
---@field border? boolean|Cursed.Border Default "rounded"; `true` means "plain".
---@field border_style? Cursed.Style Default: `style`.
---@field style? Cursed.Style
---@field close_on_esc? boolean Default true.
---@field close_on_backdrop? boolean Default false.
---@field open? boolean Default false.
---@field on_close? fun(modal: Cursed.Modal)

--- Created by `tui.modal`. Drawn by `g.modal`.
---@class Cursed.Modal
---@field open fun(self: Cursed.Modal): Cursed.Modal
---@field close fun(self: Cursed.Modal): Cursed.Modal
---@field is_open fun(self: Cursed.Modal): boolean
---@field set_title fun(self: Cursed.Modal, title?: string|number): Cursed.Modal
---@field set_size fun(self: Cursed.Modal, width?: integer|number|string, height?: integer|number|string): Cursed.Modal
---@field content_rect fun(self: Cursed.Modal): Cursed.RectLike
---@field outer_rect fun(self: Cursed.Modal): Cursed.RectLike
---@field handle_key fun(self: Cursed.Modal, key: string): boolean True for every key while open.
---@field handle_mouse fun(self: Cursed.Modal, x: number, y: number, button?: Cursed.MouseButton): boolean, boolean Consumed, inside content.

---@alias Cursed.PieBackend "auto"|"pixel"|"sextant"|"halfblock"|"braille"|"ascii"

--- `{ name = , value = , color = }` or `{ name, value, color }`.
---@class Cursed.PieSlice
---@field name? string Unique, not empty.
---@field value? number Finite, not negative.
---@field color? Cursed.Color
---@field [1]? string
---@field [2]? number
---@field [3]? Cursed.Color

---@class Cursed.PieOpts: Cursed.BlockOpts
---@field slices? Cursed.PieSlice[] At most 64.
---@field inner_radius? number 0..0.95, default 0; above 0 draws a donut.
---@field backend? Cursed.PieBackend Default "auto".
---@field show_legend? boolean Default true.
---@field show_labels? boolean Default true.
---@field show_percent? boolean Default true.
---@field style? Cursed.Style

--- Created by `tui.pie`.
---@class Cursed.Pie
---@field set_slices fun(self: Cursed.Pie, slices?: Cursed.PieSlice[]): Cursed.Pie
---@field set_value fun(self: Cursed.Pie, name: string, value: number): Cursed.Pie
---@field set_inner_radius fun(self: Cursed.Pie, radius?: number): Cursed.Pie
---@field set_backend fun(self: Cursed.Pie, backend: Cursed.PieBackend): Cursed.Pie
---@field active_backend fun(self: Cursed.Pie): Cursed.ActiveChartBackend? nil before the first draw.
---@field hover fun(self: Cursed.Pie, x?: number, y?: number): string?, number?, number?, integer? Name, value, percent, index.
---@field hovered fun(self: Cursed.Pie): integer? Index of the hovered slice.
---@field close fun(self: Cursed.Pie): Cursed.Pie Frees the terminal image.

---@class Cursed.TerminalOpts: Cursed.BlockOpts
---@field cmd? string Default `$SHELL`, else "/bin/sh".
---@field args? (string|number)[]
---@field env? table<string, string|number|false> Overrides; `false` removes a variable.
---@field cwd? string
---@field scrollback? integer 0..100000, default 1000.
---@field max_read_bytes? integer Per `poll`, default 65536.
---@field auto_start? boolean Default true; a failed start raises an error.
---@field show_scrollbar? boolean Default true.
---@field style? Cursed.Style

--- Created by `tui.terminal`. Call `poll` in `update`.
---@class Cursed.Terminal
---@field start fun(self: Cursed.Terminal): boolean?, string? Starts or restarts the command.
---@field is_alive fun(self: Cursed.Terminal): boolean
---@field exit_code fun(self: Cursed.Terminal): integer? nil while running.
---@field close fun(self: Cursed.Terminal)
---@field poll fun(self: Cursed.Terminal): integer Bytes read; never blocks on the program.
---@field write fun(self: Cursed.Terminal, text: string): boolean
---@field send_key fun(self: Cursed.Terminal, key: string, mods?: Cursed.KeyMods): boolean
---@field handle_key fun(self: Cursed.Terminal, key: string, mods?: Cursed.KeyMods): boolean Shift+PageUp/Down scroll.
---@field handle_wheel fun(self: Cursed.Terminal, dx: number, dy: number): boolean
---@field handle_mouse fun(self: Cursed.Terminal, x: number, y: number, button?: Cursed.MouseButton): boolean Scrollbar only.
---@field set_focused fun(self: Cursed.Terminal, focused: boolean): Cursed.Terminal
---@field is_focused fun(self: Cursed.Terminal): boolean
---@field feed fun(self: Cursed.Terminal, data: string, len?: integer): Cursed.Terminal
---@field resize fun(self: Cursed.Terminal, cols: integer, rows: integer): Cursed.Terminal
---@field size fun(self: Cursed.Terminal): integer, integer cols, rows.
---@field scroll fun(self: Cursed.Terminal, delta: number): boolean Positive is older.
---@field scroll_to_bottom fun(self: Cursed.Terminal): boolean
---@field screen fun(self: Cursed.Terminal): Cursed.VtScreen

---@class Cursed.VtScreenOpts
---@field cols? integer Default 80.
---@field rows? integer Default 24.
---@field scrollback? integer Default 1000, at most 100000.
---@field max_string_bytes? integer Default 1048576.

--- VT100/ANSI screen model used by `tui.terminal` (`cursed.raw.VtScreen.new`).
---@class Cursed.VtScreen
---@field cols integer
---@field rows integer
---@field cursor_x integer
---@field cursor_y integer
---@field cursor_visible boolean
---@field app_cursor boolean
---@field bracketed_paste boolean
---@field alt_active boolean
---@field feed fun(self: Cursed.VtScreen, data: string|ffi.cdata*, len?: integer): Cursed.VtScreen
---@field reset fun(self: Cursed.VtScreen)
---@field resize fun(self: Cursed.VtScreen, cols: integer, rows: integer)
---@field clear_scrollback fun(self: Cursed.VtScreen)
---@field scrollback_count fun(self: Cursed.VtScreen): integer
---@field scroll_offset fun(self: Cursed.VtScreen): integer
---@field scroll fun(self: Cursed.VtScreen, delta: number): boolean
---@field scroll_to_bottom fun(self: Cursed.VtScreen): boolean
---@field render fun(self: Cursed.VtScreen, buffer: table, rect: Cursed.RectLike, opts?: table)
---@field line_text fun(self: Cursed.VtScreen, y: integer): string
---@field reply_length fun(self: Cursed.VtScreen): integer
---@field clear_reply fun(self: Cursed.VtScreen)
---@field is_dirty fun(self: Cursed.VtScreen, y: integer): boolean
---@field clear_dirty fun(self: Cursed.VtScreen)

---@alias Cursed.ReplMode "lua"|"custom"

---@class Cursed.ReplOpts: Cursed.BlockOpts
---@field prompt? string Default "> ".
---@field mode? Cursed.ReplMode Default "lua".
---@field eval? fun(line: string, repl: Cursed.Repl): any Required by, and only for, mode "custom".
---@field sandbox? boolean Default true.
---@field env? table Extra globals.
---@field max_instructions? integer Default 200000.
---@field max_history? integer Default 200.
---@field max_lines? integer Scrollback, default 1000.
---@field max_output_bytes? integer Per evaluation, default 16384.
---@field show_scrollbar? boolean Default true.
---@field style? Cursed.Style
---@field prompt_style? Cursed.Style
---@field error_style? Cursed.Style Default "red".

--- Created by `tui.repl`.
---@class Cursed.Repl
---@field submit fun(self: Cursed.Repl, line: string): boolean False while already evaluating.
---@field handle_key fun(self: Cursed.Repl, key: string, mods?: Cursed.KeyMods): boolean
---@field handle_wheel fun(self: Cursed.Repl, dx: number, dy: number): boolean
---@field handle_mouse fun(self: Cursed.Repl, x: number, y: number, button?: Cursed.MouseButton): boolean Scrollbar only.
---@field append fun(self: Cursed.Repl, text: any, style?: Cursed.Style): Cursed.Repl
---@field clear fun(self: Cursed.Repl): Cursed.Repl
---@field set_prompt fun(self: Cursed.Repl, prompt?: string): Cursed.Repl
---@field history fun(self: Cursed.Repl): string[]
---@field lines_count fun(self: Cursed.Repl): integer
---@field input fun(self: Cursed.Repl): string
---@field set_input fun(self: Cursed.Repl, text: string): Cursed.Repl
---@field set_focused fun(self: Cursed.Repl, focused: boolean): Cursed.Repl
---@field is_focused fun(self: Cursed.Repl): boolean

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
---@field Checkbox table `new(opts)`, as `tui.checkbox`.
---@field BigText table `new(opts)`, as `tui.big_text`.
---@field Scrollbar table `new(opts)`, as `tui.scrollbar`.
---@field ScrollArea table `new(opts, block?)`.
---@field Tree table `new(opts, block?)`.
---@field Menu table `new(opts)`, as `tui.menu`.
---@field Modal table `new(opts)`, as `tui.modal`.
---@field Pie table `new(opts, block?)`; call `close` yourself.
---@field VtScreen table `new(opts?: Cursed.VtScreenOpts)`.
---@field PtyTerminal table `new(opts, block?)`; call `close` yourself.
---@field Repl table `new(opts, block?)`.
---@field Terminal table The host terminal (not `PtyTerminal`).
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
