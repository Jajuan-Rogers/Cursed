---@meta _
-- `tui.chart` and `tui.pie`.

---`"kgp"` and `"pixel"` are the same backend.
---@alias Cursed.ChartBackend "auto"|"kgp"|"pixel"|"octant"|"sextant"|"halfblock"|"braille"|"ascii"
---@alias Cursed.ActiveChartBackend "pixel"|"octant"|"sextant"|"halfblock"|"braille"|"ascii"
---@alias Cursed.Colormap "viridis"|"magma"|"plasma"|"inferno"|"grayscale"
---@alias Cursed.SeriesKind "line"|"step"|"area"|"scatter"|"histogram"|"heatmap"
---@alias Cursed.Marker "dot"|"cross"|"x"|"diamond"|"circle"|"square"

---@class (exact) Cursed.AxisOptions
---@field label? string Axis caption.
---@field min? number Fixed lower bound; set with `max`. Default: from the data.
---@field max? number Fixed upper bound.

---@class (exact) Cursed.SeriesSpec
---@field name string Unique, non-empty; used by `chart:set`.
---@field kind? Cursed.SeriesKind Default `"line"`.
---@field color? Cursed.Color Not for heatmaps.
---@field alpha? number Opacity `0..255`. Not for heatmaps.
---@field marker? Cursed.Marker Scatter only. Default `"circle"`.
---@field size? number Scatter only: point radius, `0..256`.
---@field baseline? number Area and histogram only.
---@field bar_width? number Histogram only, `0` or more.
---@field colormap? Cursed.Colormap Heatmap only.
---@field min? number Heatmap only: low end of the color scale; set with `max`.
---@field max? number Heatmap only: high end of the color scale.

---@class (exact) Cursed.ChartOptions
---@field title? string
---@field x? Cursed.AxisOptions Horizontal axis.
---@field y? Cursed.AxisOptions Vertical axis.
---@field series? Cursed.SeriesSpec[] At most 64, drawn in order.
---@field grid? boolean Default `true`.
---@field legend? boolean Default `true`.
---@field backend? Cursed.ChartBackend Default `"auto"`.
---@field colormap? Cursed.Colormap Default `"viridis"`.

---A chart of named series. Created by `tui.chart`, drawn by `draw_ctx.draw`.
---@class Cursed.Chart: Cursed.WidgetBase
---Replaces the samples of a series and returns `self`.
---
---- `set(name, y_values)`: `x` is the sample index (1, 2, ...).
---- `set(name, x_values, y_values, count?)`: reads the first `count` samples.
---- `NaN` and infinite samples leave a gap. Values are copied.
---
---```lua
---load_chart:set("cpu", cpu_history)
---```
---@field set fun(self: Cursed.Chart, name: string, y_values: number[]): Cursed.Chart
---@field set fun(self: Cursed.Chart, name: string, x_values: number[], y_values: number[], count?: integer): Cursed.Chart
---
---Replaces the cells of a heatmap series and returns `self`.
---`cell_rows` is an array of equally long rows, top row first.
---@field set_cells fun(self: Cursed.Chart, name: string, cell_rows: number[][]): Cursed.Chart
---
---Puts the crosshair at screen cell `col`, `row` (1-based); returns `self`.
---It is hidden with no arguments or outside the plot.
---@field hover fun(self: Cursed.Chart, col?: number, row?: number): Cursed.Chart
---
---The same as `hover`. `tui.graphics.draw` calls this for you.
---@field handle_hover fun(self: Cursed.Chart, col?: number, row?: number)
---
---Switches the renderer and returns `self`.
---@field set_backend fun(self: Cursed.Chart, backend: Cursed.ChartBackend): Cursed.Chart
---
---Sets the colormap of series without their own; returns `self`.
---@field set_colormap fun(self: Cursed.Chart, colormap: Cursed.Colormap): Cursed.Chart
---
---Returns the backend of the last draw, or `nil` before it.
---@field active_backend fun(self: Cursed.Chart): Cursed.ActiveChartBackend?
---
---Returns the underlying `cursed.raw` chart object.
---@field raw fun(self: Cursed.Chart): table<string, any>
---
---Frees the chart before the session ends.
---@field close fun(self: Cursed.Chart)

---`auto` picks from the terminal's capabilities.
---@alias Cursed.PieBackend "auto"|"pixel"|"octant"|"sextant"|"halfblock"|"braille"|"ascii"

---A slice: `{ name =, value =, color = }` or `{ name, value, color }`.
---@class (exact) Cursed.PieSlice
---@field name? string Unique, non-empty (required, or use `[1]`).
---@field value? number Finite, `0` or more (required, or use `[2]`).
---@field color? Cursed.Color Default: from a built-in palette.
---@field [1]? string Name, positional form.
---@field [2]? number Value, positional form.
---@field [3]? Cursed.Color Color, positional form.

---@class (exact) Cursed.PieOptions: Cursed.BlockOptions
---@field slices? Cursed.PieSlice[] At most 64.
---@field inner_radius? number `0..0.95`; above `0` draws a donut. Default `0`.
---@field backend? Cursed.PieBackend Default `"auto"`.
---@field show_legend? boolean Default `true`.
---@field show_labels? boolean Default `true`.
---@field show_percent? boolean Default `true`.
---@field style? Cursed.Style Background and text style.

---A pie or donut chart. Created by `tui.pie`, drawn by `draw_ctx.draw`.
---@class Cursed.Pie: Cursed.WidgetBase
local Pie = {}

---Replaces all slices and returns `self`.
---@param slices? Cursed.PieSlice[] `nil` removes all.
---@return Cursed.Pie pie
function Pie:set_slices(slices) end

---Changes the value of one slice and returns `self`. Unknown names are an error.
---
---```lua
---disk_pie:set_value("used", used_bytes)
---```
---
---@param name string
---@param value number Finite, `0` or more.
---@return Cursed.Pie pie
function Pie:set_value(name, value) end

---Changes the donut hole and returns `self`.
---@param inner_radius? number `0..0.95`; `nil` means `0`.
---@return Cursed.Pie pie
function Pie:set_inner_radius(inner_radius) end

---Switches the renderer and returns `self`.
---@param backend Cursed.PieBackend
---@return Cursed.Pie pie
function Pie:set_backend(backend) end

---Returns how it is drawn now, which `"auto"` decides.
---@return Cursed.ActiveChartBackend? backend Used by the last draw, else `nil`.
---@nodiscard
function Pie:active_backend() end

---Highlights and returns the slice under a screen cell.
---
---All results are `nil` when no slice is there or no position is given.
---
---@param col? number Screen column (1-based).
---@param row? number Screen row (1-based).
---@return string? name
---@return number? value
---@return number? percent `0..100`.
---@return integer? index Slice number, from `1`.
function Pie:hover(col, row) end

---Highlights the slice at a screen cell. `tui.graphics.draw` calls this for you.
---@param col? number Screen column (1-based).
---@param row? number Screen row (1-based).
function Pie:handle_hover(col, row) end

---Returns the highlighted slice, or `nil`.
---@return integer? index Highlighted slice, from `1`.
---@nodiscard
function Pie:hovered() end

---Frees the terminal image and returns `self`.
---@return Cursed.Pie pie
function Pie:close() end

---@alias Cursed.AxisOpts Cursed.AxisOptions
---@alias Cursed.ChartOpts Cursed.ChartOptions
---@alias Cursed.PieOpts Cursed.PieOptions
