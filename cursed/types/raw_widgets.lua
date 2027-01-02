---@meta _
-- Layer 2: widget classes. They take looser options than `tui.list` and the like, and are drawn
-- with `frame:render_widget(widget, rect)`.

---What all widget classes have.
---@class Cursed.Raw.Widget
local Widget = {}

---Draws the widget.
---
---`tui.graphics.draw` and `frame:render_widget` call this.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@return boolean? drawn
function Widget:render(frame, rect) end

---A border with a title. Other widgets take one as `block`.
---@class Cursed.Raw.Block: Cursed.Raw.Widget
local Block = {}

---Makes a block.
---@param options? {title?: string, title_align?: Cursed.Align, border_type?: Cursed.Border, borders?: any, style?: table, border_style?: table, title_style?: table}
---@return Cursed.Raw.Block
function Block.new(options) end

---Returns the rect inside of the border.
---
---Pass `out` to avoid a new table.
---@param rect Cursed.RectLike
---@param out? Cursed.Rect
---@return Cursed.Rect
function Block:inner(rect, out) end

---Text with wrapping, alignment and scrolling.
---@class Cursed.Raw.Paragraph: Cursed.Raw.Widget
local Paragraph = {}

---Makes a paragraph.
---
---Options: `wrap`, `align`, `scroll_y`, `style`, `block`, `tab_width`.
---@param text string|table
---@param options? table
---@return Cursed.Raw.Paragraph
function Paragraph.new(text, options) end

---Replaces the text.
---@param text string|table
---@return Cursed.Raw.Paragraph self
function Paragraph:set_text(text) end

---The selected row and scroll position of a list.
---@class Cursed.Raw.ListState: Cursed.SelectState
local ListState = {}

---Makes a state.
---@param options? {selected?: integer, offset?: integer}
---@return Cursed.Raw.ListState
function ListState.new(options) end

---Selects the next row.
---
---Stays at the last one.
---@return integer? selected
function ListState:select_next() end

---Selects the row before.
---
---Stays at the first one.
---@return integer? selected
function ListState:select_prev() end

---Selects the row at screen row `y`.
---
---`rect` is where the list was drawn.
---@param rect Cursed.RectLike
---@param y integer
---@return integer? selected
function ListState:select_at_click(rect, y) end

---A list with a selected row.
---@class Cursed.Raw.List: Cursed.Raw.Widget
local List = {}

---Makes a list.
---
---Options: `items`, `style`, `highlight_style`, `highlight_symbol`, `block`, `state`.
---@param options? table
---@return Cursed.Raw.List
function List.new(options) end

---Same as `ListState.new`.
---@param options? {selected?: integer, offset?: integer}
---@return Cursed.Raw.ListState
function List.new_state(options) end

---Draws the list with this state.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@param state Cursed.Raw.ListState
---@return boolean drawn
function List:render_stateful(frame, rect, state) end

---The selected row and scroll position of a table.
---@class Cursed.Raw.TableState: Cursed.SelectState
---@field column? integer Selected column, for tables with `selection = "cell"` or `"column"`.
local TableState = {}

---Makes a state.
---@param options? {selected?: integer, column?: integer, offset?: integer}
---@return Cursed.Raw.TableState
function TableState.new(options) end

---Selects the next row.
---
---Stays at the last one.
---@return integer? selected
function TableState:select_next() end

---Selects the row before.
---
---Stays at the first one.
---@return integer? selected
function TableState:select_prev() end

---Selects the row at screen row `y`.
---
---`rect` is where the table was drawn.
---@param rect Cursed.RectLike
---@param y integer
---@return integer? selected
function TableState:select_at_click(rect, y) end

---Rows and columns with a header and a selected row.
---@class Cursed.Raw.Table: Cursed.Raw.Widget
local TableClass = {}

---Makes a table.
---
---Options: `header`, `rows`, `widths`, `column_spacing`, `style`, `header_style`, `highlight_style`, `block`, `state`,
---`selection` (`"row"`, `"column"` or `"cell"`), `row_highlight_style`, `column_highlight_style`.
---@param options? table
---@return Cursed.Raw.Table
function TableClass.new(options) end

---Same as `TableState.new`.
---@param options? {selected?: integer, column?: integer, offset?: integer}
---@return Cursed.Raw.TableState
function TableClass.new_state(options) end

---Draws the table with this state.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@param state Cursed.Raw.TableState
---@return boolean drawn
function TableClass:render_stateful(frame, rect, state) end

---Returns the column at a screen column, as drawn last. The space after a column is part of it.
---
---```lua
---function tui.mousepressed(x) sort_by(processes:column_at(x)) end
---```
---@param x integer
---@return integer? column
function TableClass:column_at(x) end

---A bar that is filled by a ratio.
---@class Cursed.Raw.Gauge: Cursed.Raw.Widget
local Gauge = {}

---Makes a gauge.
---
---Options: `ratio`, `label`, `style`, `gauge_style`, `label_style`, `block`.
---@param ratio_or_options number|table
---@param options? table
---@return Cursed.Raw.Gauge
function Gauge.new(ratio_or_options, options) end

---Sets how full it is, from `0` to `1`.
---@param ratio number
---@return Cursed.Raw.Gauge self
function Gauge:set_ratio(ratio) end

---A row of titles, one of them selected.
---@class Cursed.Raw.Tabs: Cursed.Raw.Widget
---@field selected integer The selected tab.
local Tabs = {}

---Makes tabs.
---
---Options: `titles`, `selected`, `divider`, `padding`, `style`, `highlight_style`, `block`.
---@param titles_or_options table
---@param options? table
---@return Cursed.Raw.Tabs
function Tabs.new(titles_or_options, options) end

---Replaces the titles.
---@param titles (string|number)[]
---@return Cursed.Raw.Tabs self
function Tabs:set_titles(titles) end

---Selects and returns the tab at screen column `x`.
---
---`rect` is where the tabs were drawn.
---@param rect Cursed.RectLike
---@param x integer
---@return integer? index
function Tabs:tab_at_click(rect, x) end

---A tiny chart of one series.
---@class Cursed.Raw.Sparkline: Cursed.Raw.Widget
local Sparkline = {}

---Makes a sparkline.
---
---Options: `data`, `max`, `direction`, `style`, `block`.
---@param data_or_options table
---@param options? table
---@return Cursed.Raw.Sparkline
function Sparkline.new(data_or_options, options) end

---Replaces the values.
---@param data number[]
---@return Cursed.Raw.Sparkline self
function Sparkline:set_data(data) end

---Sets the value of a full column.
---
---`nil` takes the largest value.
---@param max? number
---@return Cursed.Raw.Sparkline self
function Sparkline:set_max(max) end

---Bars with labels.
---@class Cursed.Raw.BarChart: Cursed.Raw.Widget
local BarChart = {}

---Makes a bar chart.
---
---Options: `bars`, `max`, `direction`, `bar_width`, `bar_gap`, `style`, `label_style`, `value_style`, `block`.
---@param bars_or_options table
---@param options? table
---@return Cursed.Raw.BarChart
function BarChart.new(bars_or_options, options) end

---Free drawing with lines and points between cells.
---@class Cursed.Raw.Canvas: Cursed.Raw.Widget
local Canvas = {}

---Makes a canvas.
---
---Options: `paint`, `x_bounds`, `y_bounds`, `style`, `block`.
---@param paint_or_options table|fun(painter: Cursed.Painter)
---@param options? table
---@return Cursed.Raw.Canvas
function Canvas.new(paint_or_options, options) end

---Sets the function that draws.
---@param paint fun(painter: Cursed.Painter)
---@return Cursed.Raw.Canvas? self
---@return string? err
function Canvas:set_paint(paint) end

---Returns the function that draws, or sets it.
---@param paint? fun(painter: Cursed.Painter)
---@return any result
---@return string? err
function Canvas:paint(paint) end

---RGBA pixels on the screen. `tui.image` is easier.
---@class Cursed.Raw.Image: Cursed.Raw.Widget
local Image = {}

---Makes an image widget.
---
---Options: `image_id` or `rgba`, `width`, `height`, `fit`, `crop`, `blitter`, `z`, `block`.
---@param options table
---@return Cursed.Raw.Image
function Image.new(options) end

---Loads and uploads a file.
---@param path string
---@param image_manager Cursed.Raw.ImageManager
---@param options? table
---@return Cursed.Raw.Image? image
---@return string? err
function Image.from_file(path, image_manager, options) end

---Shows the frame of a `VideoPlayer`. `tui.video` is easier.
---@class Cursed.Raw.Video: Cursed.Raw.Widget
local Video = {}

---Makes a video widget.
---
---Options: `player`, `fit`, `blitter`, `z`, `block`.
---@param player_or_options table
---@param options? table
---@return Cursed.Raw.Video
function Video.new(player_or_options, options) end

---Shows the frame of this player.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@param player Cursed.Raw.VideoPlayer
---@return boolean? drawn
---@return string? err
function Video:render_stateful(frame, rect, player) end

---A small animation that says that something is going on.
---@class Cursed.Raw.Spinner: Cursed.Raw.Widget
local Spinner = {}

---Makes a spinner.
---
---Options: `preset`, `frames`, `interval` in seconds, `style`.
---@param preset_or_options? string|table
---@param options? table
---@return Cursed.Raw.Spinner
function Spinner.new(preset_or_options, options) end

---Returns the frames of a preset.
---
---Do not change them.
---@param name? Cursed.SpinnerPreset
---@return string[] frames
function Spinner.preset_frames(name) end

---Returns the frame for a time in seconds.
---
---Default: now.
---@param now? number
---@return string text
function Spinner:get_frame(now) end

---Same as `get_frame`.
---@param now? number
---@return string text
function Spinner:frame(now) end

---Same as `get_frame`.
---@param now? number
---@return string text
function Spinner:next_frame(now) end

---Adds the frame to a buffer.
---@param out Cursed.Raw.OutBuf
---@param now? number
---@return integer pos
function Spinner:append_to(out, now) end

---Same as `render`.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@return boolean? drawn
function Spinner:render_stateful(frame, rect) end

---How far something is, and how fast it goes.
---@class Cursed.Raw.ProgressTask
---@field description string
---@field total number? `nil` if it is not known.
---@field completed number
---@field finished boolean
local ProgressTask = {}

---Makes a task.
---
---A number is the `total`.
---@param options? number|{total?: number, completed?: number, description?: string, unit?: string}
---@return Cursed.Raw.ProgressTask
function ProgressTask.new(options) end

---Adds to what is completed.
---@param delta number
---@param now? number
---@return Cursed.Raw.ProgressTask self
function ProgressTask:update(delta, now) end

---Sets what is completed.
---@param value number
---@param now? number
---@return Cursed.Raw.ProgressTask self
function ProgressTask:set_completed(value, now) end

---Sets the total.
---@param total? number
---@return Cursed.Raw.ProgressTask self
function ProgressTask:set_total(total) end

---Marks it as done.
---@param now? number
---@return Cursed.Raw.ProgressTask self
function ProgressTask:finish(now) end

---Starts over.
---@param now? number
---@return Cursed.Raw.ProgressTask self
function ProgressTask:reset(now) end

---One line that shows a `ProgressTask`.
---@class Cursed.Raw.ProgressBar: Cursed.Raw.Widget
---@field task Cursed.Raw.ProgressTask What it shows.
local ProgressBar = {}

---Makes a bar.
---
---Options: `columns`, `width`, `description`, `total`, `unit`, `block`.
---@param task_or_total? Cursed.Raw.ProgressTask|number|table
---@param options? table
---@return Cursed.Raw.ProgressBar
function ProgressBar.new(task_or_total, options) end

---Writes the line with its colors into a buffer.
---@param out Cursed.Raw.OutBuf
---@param now? number
---@return Cursed.Raw.OutBuf out
function ProgressBar:render_to(out, now) end

---Returns the line with its colors.
---@param now? number
---@return string line
function ProgressBar:render_text(now) end

---Same as `render_text`.
---@param now? number
---@return string line
function ProgressBar:format(now) end

---Same as `render_text`.
---@param now? number
---@return string line
function ProgressBar:line(now) end

---Same as `render_text`.
---@param now? number
---@return string line
function ProgressBar:text(now) end

---Same as `render_text`.
---@param now? number
---@return string line
function ProgressBar:to_string(now) end

---Adds to what is completed.
---@param delta number
---@param now? number
---@return Cursed.Raw.ProgressBar self
function ProgressBar:update(delta, now) end

---Sets what is completed.
---@param value number
---@param now? number
---@return Cursed.Raw.ProgressBar self
function ProgressBar:set_completed(value, now) end

---Sets the total.
---@param total? number
---@return Cursed.Raw.ProgressBar self
function ProgressBar:set_total(total) end

---Marks it as done.
---@param now? number
---@return Cursed.Raw.ProgressBar self
function ProgressBar:finish(now) end

---Starts over.
---@param now? number
---@return Cursed.Raw.ProgressBar self
function ProgressBar:reset(now) end

---Same as `render`.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@return boolean? drawn
function ProgressBar:render_stateful(frame, rect) end

---A `ProgressBar` for work without a known end.
---@class Cursed.Raw.IndeterminateBar
local IndeterminateBar = {}

---Makes a bar without a total.
---@param options? table
---@return Cursed.Raw.ProgressBar
function IndeterminateBar.new(options) end

---Several progress bars below each other, in an app or right in the shell.
---@class Cursed.Raw.MultiProgress
local MultiProgress = {}

---Makes an empty group.
---@param options? {console?: Cursed.Raw.Console, max_hz?: number, max_lines?: integer, bar_opts?: table}
---@return Cursed.Raw.MultiProgress
function MultiProgress.new(options) end

---Adds a bar and returns its task.
---@param description string|Cursed.Raw.ProgressTask
---@param total? number|table
---@param completed? number|table
---@return Cursed.Raw.ProgressTask task
function MultiProgress:add(description, total, completed) end

---Same as `add`.
---@param description string|Cursed.Raw.ProgressTask
---@param total? number|table
---@param completed? number|table
---@return Cursed.Raw.ProgressTask task
function MultiProgress:add_task(description, total, completed) end

---Removes a bar.
---@param task Cursed.Raw.ProgressTask|integer
---@return boolean removed
function MultiProgress:remove_task(task) end

---Starts to show the bars in the shell.
---@return boolean? ok
---@return string? err
function MultiProgress:start() end

---Draws into a frame, or updates the shell if called without one.
---@param frame? Cursed.Raw.Frame
---@param rect? Cursed.RectLike
---@param state? any
---@return boolean? ok
---@return string? err
function MultiProgress:render(frame, rect, state) end

---Draws into a frame.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@param state? any
---@return boolean drawn
function MultiProgress:render_stateful(frame, rect, state) end

---Stops showing the bars.
---
---The last state stays in the shell.
---@return boolean ok
function MultiProgress:close() end

---Same as `close`.
---@return boolean ok
function MultiProgress:stop() end

---Starts, calls `body` and stops, even after an error.
---@param body fun(progress: Cursed.Raw.MultiProgress, ...)
---@param ... any
---@return any ...
function MultiProgress:run(body, ...) end

---Same as `run`.
---@param body fun(progress: Cursed.Raw.MultiProgress, ...)
---@param ... any
---@return any ...
function MultiProgress:with_progress(body, ...) end

---The chart behind `tui.chart`, which is easier.
---@class Cursed.Raw.Chart: Cursed.Raw.Widget
local Chart = {}

---Makes a chart.
---
---Options are those of `tui.chart`, and `block`, `cursor_x`, `cursor_y`.
---@param options? table
---@param series? table
---@return Cursed.Raw.Chart
function Chart.new(options, series) end

---Returns a round step that splits `range` into about `target` parts.
---@param range number
---@param target integer
---@return number step
function Chart.nice_step(range, target) end

---Returns round tick positions between two values.
---@param min number
---@param max number
---@param target? integer
---@param out? number[]
---@return number[] ticks
---@return number step
---@return integer count
function Chart.nice_ticks(min, max, target, out) end

---Like `nice_ticks`, but only writes into `out`.
---@param min number
---@param max number
---@param target? integer
---@param out number[]
---@return integer count
---@return number step
function Chart.compute_ticks(min, max, target, out) end

---Draws the pixels again on the next render.
---
---Changes of samples are noticed without this.
---@return Cursed.Raw.Chart self
function Chart:mark_dirty() end

---Adds a line.
---
---With one list, `x` counts from `1`.
---@param xs number[]|ffi.cdata*
---@param ys? number[]|ffi.cdata*
---@param options? table
---@return Cursed.Raw.Chart self
function Chart:line(xs, ys, options) end

---Adds a line that is filled down to `baseline`.
---@param xs number[]|ffi.cdata*
---@param ys? number[]|ffi.cdata*
---@param options? table
---@return Cursed.Raw.Chart self
function Chart:area(xs, ys, options) end

---Adds separate points.
---@param xs number[]|ffi.cdata*
---@param ys? number[]|ffi.cdata*
---@param options? table
---@return Cursed.Raw.Chart self
function Chart:scatter(xs, ys, options) end

---Adds a line of steps.
---@param xs number[]|ffi.cdata*
---@param ys? number[]|ffi.cdata*
---@param options? table
---@return Cursed.Raw.Chart self
function Chart:step(xs, ys, options) end

---Adds bars.
---
---With `bins`, counts the values first.
---@param values number[]|ffi.cdata*
---@param options? {bins?: integer, name?: string, color?: Cursed.Color}
---@return Cursed.Raw.Chart self
function Chart:histogram(values, options) end

---Adds a grid of colored cells.
---
---A flat grid needs `rows` and `cols`.
---@param grid number[][]|number[]|ffi.cdata*
---@param options? {rows?: integer, cols?: integer}
---@return Cursed.Raw.Chart self
function Chart:heatmap(grid, options) end

---Removes all series.
---@return Cursed.Raw.Chart self
function Chart:clear_series() end

---Replaces the samples of a series.
---
---`false` if there is none.
---@param index integer
---@param xs? number[]|ffi.cdata*
---@param ys number[]|ffi.cdata*
---@param count? integer
---@return Cursed.Raw.Chart|false self
function Chart:update_series(index, xs, ys, count) end

---Moves the cursor to the nearest sample and returns it.
---@param x? number
---@param y? number
---@return number? x
---@return number? y
---@return integer? series
---@return integer? index
function Chart:snap_cursor(x, y) end

---Converts a screen cell to chart values.
---
---`nil` outside of the plot.
---@param x integer
---@param y integer
---@return number? x
---@return number? y
function Chart:mouse_to_data(x, y) end

---Sets the title.
---@param title? string
---@return Cursed.Raw.Chart self
function Chart:set_title(title) end

---Sets how it is drawn.
---@param backend Cursed.ChartBackend
---@return Cursed.Raw.Chart self
function Chart:set_backend(backend) end

---Sets the border.
---@param block? Cursed.Raw.Block
---@return Cursed.Raw.Chart self
function Chart:set_block(block) end

---Shows or hides the grid.
---@param enabled boolean
---@return Cursed.Raw.Chart self
function Chart:set_grid(enabled) end

---Same as `set_grid`.
---@param enabled boolean
---@return Cursed.Raw.Chart self
function Chart:grid(enabled) end

---Shows or hides the legend.
---@param enabled boolean
---@return Cursed.Raw.Chart self
function Chart:set_legend(enabled) end

---Same as `set_legend`.
---@param enabled boolean
---@return Cursed.Raw.Chart self
function Chart:legend(enabled) end

---Shows or hides the axes.
---@param enabled boolean
---@return Cursed.Raw.Chart self
function Chart:set_axes(enabled) end

---Same as `set_axes`.
---@param enabled boolean
---@return Cursed.Raw.Chart self
function Chart:axes(enabled) end

---Sets the colors of heatmaps.
---
---A pointer to RGBA also needs the number of entries.
---@param colormap Cursed.Colormap|table|ffi.cdata*
---@param steps? integer
---@return Cursed.Raw.Chart self
function Chart:set_colormap(colormap, steps) end

---Sets the colors of the text and background.
---@param style Cursed.Style
---@return Cursed.Raw.Chart self
function Chart:set_style(style) end

---Sets the text below the x axis.
---@param label? string
---@return Cursed.Raw.Chart self
function Chart:set_x_label(label) end

---Sets the text next to the y axis.
---@param label? string
---@return Cursed.Raw.Chart self
function Chart:set_y_label(label) end

---Sets the texts of both axes.
---@param x_label? string
---@param y_label? string
---@return Cursed.Raw.Chart self
function Chart:set_labels(x_label, y_label) end

---Sets the range of the x axis.
---
---`nil` fits the samples.
---@param min? number
---@param max? number
---@return Cursed.Raw.Chart self
function Chart:set_x_bounds(min, max) end

---Sets the range of the y axis.
---
---`nil` fits the samples.
---@param min? number
---@param max? number
---@return Cursed.Raw.Chart self
function Chart:set_y_bounds(min, max) end

---Sets the ranges of both axes, each as `{ min, max }`.
---@param x_bounds? table
---@param y_bounds? table
---@return Cursed.Raw.Chart self
function Chart:set_bounds(x_bounds, y_bounds) end

---Replaces all series.
---@param series table[]
---@return Cursed.Raw.Chart self
function Chart:set_series(series) end

---Shows a crosshair at these chart values.
---@param x? number
---@param y? number
---@return Cursed.Raw.Chart self
function Chart:set_cursor(x, y) end

---Hides the crosshair.
---@return Cursed.Raw.Chart self
function Chart:clear_cursor() end

---Shows the crosshair at a screen cell, or hides it.
---@param mouse? {x: integer, y: integer}
---@return Cursed.Raw.Chart self
function Chart:crosshair(mouse) end

---Frees the image that it uploaded.
---@param image_manager? Cursed.Raw.ImageManager
---@return boolean ok
function Chart:close(image_manager) end

---Same as `close`.
---@param image_manager? Cursed.Raw.ImageManager
---@return boolean ok
function Chart:release(image_manager) end

---Same as `render`.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@return boolean? drawn
function Chart:render_stateful(frame, rect) end

---Same as `render`.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@return boolean? drawn
function Chart:render_widget(frame, rect) end

---The class of `tui.checkbox`.
---@class Cursed.Raw.Checkbox: Cursed.Checkbox
local Checkbox = {}

---Same as `tui.checkbox`.
---@param options? Cursed.CheckboxOptions|string
---@return Cursed.Checkbox
function Checkbox.new(options) end

---The class of `tui.big_text`.
---@class Cursed.Raw.BigText: Cursed.BigText
local BigText = {}

---Same as `tui.big_text`.
---@param options? Cursed.BigTextOptions|string
---@return Cursed.BigText
function BigText.new(options) end

---The class of `tui.scrollbar`.
---@class Cursed.Raw.Scrollbar: Cursed.Scrollbar
local Scrollbar = {}

---Same as `tui.scrollbar`.
---@param options? Cursed.ScrollbarOptions
---@return Cursed.Scrollbar
function Scrollbar.new(options) end

---The class of `tui.scroll_area`.
---@class Cursed.Raw.ScrollArea: Cursed.ScrollArea
local ScrollArea = {}

---Like `tui.scroll_area`, with the border as a block.
---@param options? table
---@param block? Cursed.Raw.Block
---@return Cursed.ScrollArea
function ScrollArea.new(options, block) end

---The class of `tui.tree`.
---@class Cursed.Raw.Tree: Cursed.Tree
local Tree = {}

---Like `tui.tree`, with the border as a block.
---@param options? table
---@param block? Cursed.Raw.Block
---@return Cursed.Tree
function Tree.new(options, block) end

---The class of `tui.menu`.
---@class Cursed.Raw.Menu: Cursed.Menu
local Menu = {}

---Same as `tui.menu`.
---@param options? Cursed.MenuOptions
---@return Cursed.Menu
function Menu.new(options) end

---The class of `tui.modal`.
---@class Cursed.Raw.Modal: Cursed.Modal
local Modal = {}

---Same as `tui.modal`.
---@param options? Cursed.ModalOptions
---@return Cursed.Modal
function Modal.new(options) end

---The class of `tui.pie`.
---@class Cursed.Raw.Pie: Cursed.Pie
local Pie = {}

---Like `tui.pie`, with the border as a block.
---
---Call `close` when you are done with it.
---@param options? table
---@param block? Cursed.Raw.Block
---@return Cursed.Pie
function Pie.new(options, block) end

---The class of `tui.terminal`.
---@class Cursed.Raw.PtyTerminal: Cursed.Terminal
local PtyTerminal = {}

---Like `tui.terminal`, with the border as a block.
---
---Call `close` when you are done with it.
---@param options? table
---@param block? Cursed.Raw.Block
---@return Cursed.Terminal
function PtyTerminal.new(options, block) end

---The class of `tui.repl`.
---@class Cursed.Raw.Repl: Cursed.Repl
local Repl = {}

---Like `tui.repl`, with the border as a block.
---@param options? table
---@param block? Cursed.Raw.Block
---@return Cursed.Repl
function Repl.new(options, block) end

---Makes VT100 screens without a program.
---@class Cursed.Raw.VtScreenClass: Cursed.VtScreen
local VtScreenClass = {}

---Makes an empty screen.
---@param options? Cursed.VtScreenOptions
---@return Cursed.VtScreen
function VtScreenClass.new(options) end

---Holds the classes for progress bars, which are also on `tui` itself.
---@class Cursed.Raw.ProgressModule
---@field ProgressTask Cursed.Raw.ProgressTask
---@field Task Cursed.Raw.ProgressTask Same as `ProgressTask`.
---@field ProgressBar Cursed.Raw.ProgressBar
---@field Bar Cursed.Raw.ProgressBar Same as `ProgressBar`.
---@field IndeterminateBar Cursed.Raw.IndeterminateBar
---@field MultiProgress Cursed.Raw.MultiProgress
---@field Spinner Cursed.Raw.Spinner
