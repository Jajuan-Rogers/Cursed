---@meta _
-- Gauge, sparkline, bar chart and progress bar.

---@alias Cursed.SparklineDirection "ltr"|"rtl"
---@alias Cursed.BarDirection "vertical"|"horizontal"

---@class (exact) Cursed.GaugeOptions: Cursed.BlockOptions
---@field ratio? number Filled part, `0..1`. Default `0`.
---@field label? string|number Text centered on the bar. Default: none.
---@field style? Cursed.Style Background style.
---@field gauge_style? Cursed.Style Style of the filled part.
---@field label_style? Cursed.Style Style of the label.

---@class (exact) Cursed.SparklineOptions: Cursed.BlockOptions
---@field data? number[] Values, one column each. Not copied: read on every draw.
---@field max? number Full-height value, `0` or more. Default: largest value.
---@field direction? Cursed.SparklineDirection Drawing direction. Default `"ltr"`.
---@field style? Cursed.Style Bar style.

---One bar of a bar chart.
---@class (exact) Cursed.Bar
---@field label? string|number Caption of the bar.
---@field value number Height or length of the bar.
---@field style? Cursed.Style Style of this bar only.

---@class (exact) Cursed.BarChartOptions: Cursed.BlockOptions
---@field bars? (number|Cursed.Bar)[] Copied: change with `set_bars`.
---@field bar_width? integer Thickness in cells, at least `1`. Default `1`.
---@field bar_gap? integer Cells between bars, `0` or more. Default `1`.
---@field max? number Full-size value, `0` or more. Default: largest value.
---@field direction? Cursed.BarDirection Default `"vertical"`.
---@field style? Cursed.Style Bar style.
---@field value_style? Cursed.Style Style of the bars, on top of `style`.
---@field label_style? Cursed.Style Style of bar captions.

---@alias Cursed.ProgressColumn "spinner"|"description"|"bar"|"percentage"|"count"|"speed"|"eta"

---@alias Cursed.SpinnerPreset "dots"|"dots2"|"line"|"arc"|"bouncing_bar"|"pulse"|"moon"|"ascii"

---@class (exact) Cursed.ProgressOptions: Cursed.BlockOptions
---@field total? number Amount of work. Without it the bar is indeterminate.
---@field completed? number Work already done. Default `0`.
---@field label? string|number Description text.
---@field width? integer Width of the bar part in cells. Default `20`.
---@field unit? string Unit name for count and speed. Default `"items"`.
---@field ascii? boolean Use only ASCII characters. Default `false`.
---@field spinner? boolean|Cursed.SpinnerPreset `false` hides it. Default: `"dots"`.
---@field columns? Cursed.ProgressColumn[] Parts to show, in order. Default: all.
---@field style? Cursed.Style Base style.

---State for `draw_ctx.draw(progress, rect, state)`; a number is also accepted.
---@class (exact) Cursed.ProgressState
---@field now? number Current time in seconds, as from `tui.time()`.

---A horizontal fill bar. Created by `tui.gauge`.
---@class Cursed.Gauge: Cursed.WidgetBase
---@field ratio number Filled part; clamped to `0..1` when drawn.
---@field label? string Centered text.
local Gauge = {}

---Sets the filled part and returns `self`.
---
---```lua
---disk_gauge:set_ratio(used_bytes / total_bytes)
---```
---
---@param ratio number `0..1`; values outside are clamped when drawn.
---@return Cursed.Gauge gauge `self`, for chaining.
function Gauge:set_ratio(ratio) end

---A one-row-per-level mini chart. Created by `tui.sparkline`.
---@class Cursed.Sparkline: Cursed.WidgetBase
---@field data number[] The values being drawn (your table, not a copy).
---@field max? number Full-height value; `nil` scales to the largest value.
local Sparkline = {}

---Replaces the values table (not copied) and returns `self`.
---
---@param data number[] Values, one column each.
---@return Cursed.Sparkline sparkline `self`, for chaining.
function Sparkline:set_data(data) end

---Sets the full-height value and returns `self`.
---
---@param max_value? number Omit or `nil` to scale to the largest value.
---@return Cursed.Sparkline sparkline `self`, for chaining.
function Sparkline:set_max(max_value) end

---A bar chart. Created by `tui.barchart`.
---@class Cursed.BarChart: Cursed.WidgetBase
---@field bars Cursed.Bar[] The copied bars. `bars[index].value` may be assigned.
---
---Replaces all bars (copied) and returns `self`. Numbers become `{ value = ... }`.
---
---```lua
---load_chart:set_bars({ 3, { label = "cpu", value = 7 } })
---```
---@field set_bars fun(self: Cursed.BarChart, bars?: (number|Cursed.Bar)[]): Cursed.BarChart

---A progress bar with spinner, speed and ETA. Created by `tui.progress`.
---
---`now_seconds` arguments default to the monotonic clock (`tui.time()`).
---@class Cursed.Progress: Cursed.WidgetBase, Cursed.Raw.ProgressBar
local Progress = {}

---Adds `amount` to the completed work and returns `self`.
---
---```lua
---download_bar:update(chunk_size)
---```
---
---@param amount number Work done since the last call; negative counts as `0`.
---@param now_seconds? number Time of this sample. Default: now.
---@return Cursed.Progress progress `self`, for chaining.
function Progress:update(amount, now_seconds) end

---Sets the completed work to an absolute value and returns `self`.
---
---@param completed number Total work done so far; negative counts as `0`.
---@param now_seconds? number Time of this sample. Default: now.
---@return Cursed.Progress progress `self`, for chaining.
function Progress:set_completed(completed, now_seconds) end

---Changes the total amount of work and returns `self`.
---
---@param total? number Positive amount; `nil` or `<= 0` removes the total.
---@return Cursed.Progress progress `self`, for chaining.
function Progress:set_total(total) end

---Marks the work finished, filling up to `total`, and returns `self`.
---
---@param now_seconds? number Finish time. Default: now.
---@return Cursed.Progress progress `self`, for chaining.
function Progress:finish(now_seconds) end

---Restarts from `0`, clearing speed and ETA, and returns `self`.
---
---@param now_seconds? number New start time. Default: now.
---@return Cursed.Progress progress `self`, for chaining.
function Progress:reset(now_seconds) end

---@alias Cursed.GaugeOpts Cursed.GaugeOptions
---@alias Cursed.SparklineOpts Cursed.SparklineOptions
---@alias Cursed.BarChartOpts Cursed.BarChartOptions
---@alias Cursed.ProgressOpts Cursed.ProgressOptions
