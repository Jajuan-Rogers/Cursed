-- Layer 1 widget constructors. They check their options, resolve color names, strip
-- control characters from text and return cursed.raw widgets for g.draw.
local BarChart = require("cursed.widgets.barchart")
local BigText = require("cursed.widgets.big_text")
local Block = require("cursed.widgets.block")
local Calendar = require("cursed.widgets.calendar")
local Canvas = require("cursed.widgets.canvas")
local Checkbox = require("cursed.widgets.checkbox")
local Common = require("cursed.widgets.common")
local Gauge = require("cursed.widgets.gauge")
local Keys = require("cursed.core.keys")
local List = require("cursed.widgets.list")
local Layer = require("cursed.widgets.layer")
local Marks = require("cursed.widgets.marks")
local Menu = require("cursed.widgets.menu")
local Modal = require("cursed.widgets.modal")
local Options = require("cursed.core.options")
local Paragraph = require("cursed.widgets.paragraph")
local Pie = require("cursed.widgets.pie")
local Progress = require("cursed.widgets.progress")
local Sanitize = require("cursed.core.sanitize")
local Repl = require("cursed.widgets.repl")
local ScrollArea = require("cursed.widgets.scroll_area")
local Scrollbar = require("cursed.widgets.scrollbar")
local Session = require("cursed.session")
local Sparkline = require("cursed.widgets.sparkline")
local Spinner = require("cursed.widgets.spinner")
local Table = require("cursed.widgets.table")
local Tabs = require("cursed.widgets.tabs")
local Terminal = require("cursed.widgets.terminal")
local Textbox = require("cursed.widgets.textbox")
local Tree = require("cursed.widgets.tree")
local palette = require("cursed.core.palette")

local MAX_LOG_LINES = 65536

local WidgetsApi = {}

-- Options shared by every widget with a border.
local BLOCK_KEYS = " title border border_style"
local BORDERS = Options.set_of("plain rounded double thick")
local ALIGNS = Options.set_of("left center right")
local SPARK_DIRECTIONS = Options.set_of("ltr rtl")
local BAR_DIRECTIONS = Options.set_of("vertical horizontal")
local PROGRESS_COLUMNS = Options.set_of("spinner description bar percentage count speed eta")

-- `border` is true, false or a border type. A title implies a border.
function WidgetsApi.block(where, opts)
  local title = Options.text(where, "title", opts.title)
  local border = opts.border
  if border == nil then border = title ~= nil end
  if border == true then border = "plain" end
  if border then Options.choice(where, "border", border, BORDERS) end
  local style = Options.style(where, "border_style", opts.border_style)
  if not border and title == nil then return nil end
  return Block.new({
    title = title,
    borders = border and "all" or "none",
    border_type = border or nil,
    border_style = style,
  })
end

local function array(where, name, value)
  if value == nil then return {} end
  if type(value) ~= "table" then error(where .. ": " .. name .. " must be an array", 0) end
  return value
end

-- Lets a constructor take either its options or just the array in options[name].
local function options_or_array(where, name, opts, keys)
  if type(opts) == "table" and opts[1] ~= nil then
    for key in pairs(opts) do
      if type(key) ~= "number" then
        error(where .. ": options must be named, so pass the array as " .. name, 0)
      end
    end
    return { [name] = opts }
  end
  return Options.table(where, opts == nil and {} or opts, keys)
end

local function integer(where, name, value, min)
  Options.number(where, name, value, min)
  if value ~= nil and value ~= math.floor(value) then
    error(where .. ": " .. name .. " must be an integer", 0)
  end
  return value
end

local ITEM_KEYS = Options.set_of("text style")

-- Text or { text = ..., style = ... }.
local function styled_text(where, name, value)
  if type(value) ~= "table" then
    if value == nil then value = "" end
    return Options.text(where, name, value)
  end
  Options.table(where .. ": " .. name, value, ITEM_KEYS)
  return {
    text = Options.text(where, name, value.text) or "",
    style = Options.style(where, name .. " style", value.style),
  }
end

local function styled_texts(where, name, values)
  local out = {}
  for i = 1, #values do out[i] = styled_text(where, name .. " " .. i, values[i]) end
  return out
end

-- Selection, shared by lists and tables ------------------------------------------------

-- The methods work on the widget's own state, which g.draw(widget, rect) and
-- tui.graphics.draw use.
local Selectable = {}

function Selectable:selected()
  local index = self._state.selected
  return index, index and self[self._rows_name][index]
end

function Selectable:select(index)
  if index ~= nil and (not Options.is_finite(index) or index < 1) then
    error("select expects a row number from 1, or nil", 2)
  end
  local count = #self[self._rows_name]
  index = index and math.floor(index)
  if index and index > count then index = count end
  self._state.selected = index ~= 0 and index or nil
  return self
end

function Selectable:_value() return self._state.selected end

function Selectable:handle_key(key, mods)
  key = Keys.from_love(key)
  if type(mods) == "table" and (mods.ctrl or mods.alt or mods.super) then return false end
  local state = self._state
  local count = #self[self._rows_name]
  local index = state.selected
  if key == "enter" then return index ~= nil, index end
  if key == "up" then index = (index or count + 1) - 1
  elseif key == "down" then index = (index or 0) + 1
  elseif key == "home" then index = 1
  elseif key == "end" then index = count
  elseif key == "pageup" then index = (index or 1) - math.max(1, state._visible_rows or 1)
  elseif key == "pagedown" then index = (index or 1) + math.max(1, state._visible_rows or 1)
  else return false end
  if count < 1 then return true end
  state.selected = index < 1 and 1 or index > count and count or index
  return true
end

function Selectable:handle_mouse(x, y, button)
  button = Keys.button_name(button)
  local state = self._state
  if button ~= nil and button ~= "left" then return false end
  if not Options.is_finite(x) or not state._inner_x then return false end
  if x < state._inner_x or x >= state._inner_x + state._inner_width then return false end
  local before = state.selected
  state._hit.y = state._outer_y
  local index = state:select_at_click(state._hit, y)
  if index == nil then return false end
  return true, index == before and index
end

function Selectable:handle_wheel(_, dy)
  if not Options.is_finite(dy) or dy == 0 then return false end
  return self:handle_key(dy > 0 and "up" or "down")
end

local function make_selectable(self, rows_name)
  self._rows_name = rows_name
  self._state._hit = { x = 1, y = 1, width = 0, height = 0 }
  self.selected, self.select, self._value = Selectable.selected, Selectable.select, Selectable._value
  self.handle_key, self.handle_mouse = Selectable.handle_key, Selectable.handle_mouse
  self.handle_wheel = Selectable.handle_wheel
  return self
end

-- List --------------------------------------------------------------------------

local LIST_KEYS = Options.set_of(
  "items selected style highlight_style highlight_symbol multi_select marked marked_symbol "
  .. "unmarked_symbol marked_style" .. BLOCK_KEYS)

local MARK_OPTIONS = Options.set_of("marked marked_symbol unmarked_symbol marked_style")
local MARK_METHODS = {
  mark = Marks.mark, mark_all = Marks.mark_all, marked = Marks.marked,
  is_marked = Marks.is_marked, marked_count = Marks.marked_count, _notify = Marks._notify,
  _mark_count = 0,
}
local mark_key = Marks.with_keys(Selectable.handle_key)
local mark_mouse = Marks.with_mouse(Selectable.handle_mouse)

--- Replaces the items of a list.
---@param self Cursed.List
---@param items? Cursed.Text[]
---@return Cursed.List self
local set_items = Options.guard(function(self, items)
  self.items = styled_texts("list", "item", array("list", "items", items))
  Marks.reset(self)
  return self
end)

-- tui.list({ "a", "b" }) or tui.list({ items = ..., selected = 1, ... }). Items are
-- copied: use list:set_items to change them. g.draw(list, rect, state) keeps the
-- selection in state.selected.
---@param opts? Cursed.ListOpts|Cursed.Text[]
---@return Cursed.List
WidgetsApi.list = Options.guard(function(opts)
  local where = "tui.list"
  opts = options_or_array(where, "items", opts, LIST_KEYS)
  local symbol = opts.highlight_symbol
  ---@class Cursed.List
  local self = List.new({
    items = styled_texts(where, "item", array(where, "items", opts.items)),
    style = Options.style(where, "style", opts.style),
    highlight_style = Options.style(where, "highlight_style",
      opts.highlight_style or { attrs = "reverse" }),
    highlight_symbol = Options.text(where, "highlight_symbol", symbol),
    block = WidgetsApi.block(where, opts),
    state = { selected = integer(where, "selected", opts.selected, 1) },
  })
  self.set_items = set_items
  make_selectable(self, "items")
  for name, method in pairs(MARK_METHODS) do self[name] = method end
  if not Options.boolean(where, "multi_select", opts.multi_select, false) then
    for name in pairs(MARK_OPTIONS) do
      if opts[name] ~= nil then error(where .. ": " .. name .. " needs multi_select = true", 0) end
    end
    return self
  end
  Marks.attach(self)
  self.marked_symbol = Options.text(where, "marked_symbol", opts.marked_symbol) or "[x] "
  self.unmarked_symbol = Options.text(where, "unmarked_symbol", opts.unmarked_symbol) or "[ ] "
  self.marked_style = Options.style(where, "marked_style", opts.marked_style)
  self.handle_key, self.handle_mouse = mark_key, mark_mouse
  for _, row in ipairs(array(where, "marked", opts.marked)) do
    if type(row) ~= "number" or self.items[row] == nil then
      error(where .. ": marked: there is no row " .. Sanitize.text(row), 0)
    end
    self:mark(row)
  end
  return self
end)

-- Table -------------------------------------------------------------------------

local TABLE_KEYS = Options.set_of(
  "header rows widths spacing selected style header_style highlight_style selection "
  .. "selected_column row_highlight_style column_highlight_style" .. BLOCK_KEYS)
local SELECTIONS = Options.set_of("row column cell")

-- Selecting cells and columns. The row is in state.selected as in other tables.
local Cells = {}

function Cells:selected_cell()
  local state = self._state
  local row, column = state.selected, state.column
  if self.selection == "row" then column = nil end
  if self.selection == "column" then row = nil end
  return row, column, row and column and self.rows[row] and self.rows[row][column]
end

local function column_count(self)
  return math.max(#self.widths, self.header and #self.header or 0)
end

function Cells:select_cell(row, column)
  if self.selection == "row" then
    error('select_cell needs a table with selection = "cell" or "column"', 2)
  end
  if row ~= nil and (not Options.is_finite(row) or row < 1)
    or column ~= nil and (not Options.is_finite(column) or column < 1) then
    error("select_cell expects a row and a column from 1, or nil", 2)
  end
  local state = self._state
  row = row and math.min(math.floor(row), #self.rows)
  column = column and math.min(math.floor(column), column_count(self))
  state.selected = row ~= 0 and row or nil
  state.column = column ~= 0 and column or nil
  return self
end

-- One number for both, which costs nothing to compare.
function Cells:_value()
  local state = self._state
  return (state.selected or 0) * 4096 + (state.column or 0)
end

function Cells:_changed_value() return self._state.selected, self._state.column end

function Cells:handle_key(key, mods)
  key = Keys.from_love(key)
  local state, by_cell = self._state, self.selection == "cell"
  local ctrl = type(mods) == "table" and mods.ctrl
  if type(mods) == "table" and (mods.alt or mods.super) then return false end
  if ctrl and not (key == "home" or key == "end") then return false end
  local columns, column = column_count(self), state.column
  if key == "left" or key == "right" or (key == "home" or key == "end") and not ctrl then
    if columns < 1 then return true end
    if key == "left" then column = (column or 2) - 1
    elseif key == "right" then column = (column or 0) + 1
    elseif key == "home" then column = 1
    else column = columns end
    state.column = column < 1 and 1 or column > columns and columns or column
    if by_cell and state.selected == nil and #self.rows > 0 then
      state.selected = math.min((state.offset or 0) + 1, #self.rows)
    end
    return true
  end
  if key == "enter" then
    local row = by_cell and state.selected or nil
    return column ~= nil and (row ~= nil or not by_cell), row, column
  end
  if by_cell then
    local used = Selectable.handle_key(self, key)
    if used and column == nil and columns > 0 then state.column = 1 end
    return used
  end
  -- Without a selected row, the other keys scroll. Drawing limits the offset.
  local page = math.max(1, state._visible_rows or 1)
  local step = key == "up" and -1 or key == "down" and 1 or key == "pageup" and -page
    or key == "pagedown" and page or key == "home" and -math.huge or key == "end" and math.huge
  if not step then return false end
  local most = math.max(0, #self.rows - page)
  state.offset = math.max(0, math.min(most, (state.offset or 0) + step))
  return true
end

function Cells:handle_mouse(x, y, button)
  button = Keys.button_name(button)
  local state = self._state
  if button ~= nil and button ~= "left" then return false end
  if not Options.is_finite(x) or not Options.is_finite(y) or not state._inner_x then return false end
  if x < state._inner_x or x >= state._inner_x + state._inner_width then return false end
  local column = self:column_at(x)
  if column == nil then return false end
  local old_row, old_column = state.selected, state.column
  if self.selection == "column" then
    local top = state._inner_y
    if y < top or y >= top + state._header_height + state._visible_rows then return false end
    state.column = column
    return true, nil, column == old_column and column or nil
  end
  state._hit.y = state._outer_y
  local row = state:select_at_click(state._hit, y)
  if row == nil then return false end
  state.column = column
  if row == old_row and column == old_column then return true, row, column end
  return true
end

local function table_rows(where, rows)
  local out = {}
  for i = 1, #rows do
    out[i] = styled_texts(where, "row " .. i .. " cell", array(where, "row " .. i, rows[i]))
  end
  return out
end

--- Replaces the rows of a table.
---@param self Cursed.Table
---@param rows? Cursed.Text[][]
---@return Cursed.Table self
local set_rows = Options.guard(function(self, rows)
  self.rows = table_rows("table", array("table", "rows", rows))
  return self
end)

-- Widths use the sizes of g.split_h: a cell count, "*", "2*" or "30%". Rows are
-- copied: use table:set_rows to change them.
---@param opts? Cursed.TableOpts
---@return Cursed.Table
WidgetsApi.table = Options.guard(function(opts)
  local where = "tui.table"
  opts = Options.table(where, opts == nil and {} or opts, TABLE_KEYS)
  local selection = opts.selection or "row"
  Options.choice(where, "selection", selection, SELECTIONS)
  if selection == "row" and opts.selected_column ~= nil then
    error(where .. ': selected_column needs selection = "cell" or "column"', 0)
  end
  if selection ~= "cell"
    and (opts.row_highlight_style ~= nil or opts.column_highlight_style ~= nil) then
    error(where .. ': row_highlight_style and column_highlight_style need selection = "cell"', 0)
  end
  if selection == "column" and opts.selected ~= nil then
    error(where .. ': a table with selection = "column" has no selected row', 0)
  end
  local widths = nil
  if opts.widths ~= nil then
    widths = {}
    for i, size in ipairs(array(where, "widths", opts.widths)) do
      local width = nil
      if Options.is_finite(size) and size >= 0 then
        width = { kind = "length", value = math.floor(size) }
      elseif type(size) == "string" then
        width = Options.parse_size(size)
      end
      if width == nil then
        error(where .. ": invalid width: " .. Sanitize.text(size), 0)
      end
      widths[i] = width
    end
  end
  ---@class Cursed.Table
  local self = Table.new({
    header = opts.header ~= nil
      and styled_texts(where, "header", array(where, "header", opts.header)) or nil,
    rows = table_rows(where, array(where, "rows", opts.rows)),
    widths = widths,
    column_spacing = integer(where, "spacing", opts.spacing, 0),
    style = Options.style(where, "style", opts.style),
    header_style = Options.style(where, "header_style", opts.header_style or { attrs = "bold" }),
    highlight_style = Options.style(where, "highlight_style",
      opts.highlight_style or { attrs = "reverse" }),
    selection = selection,
    row_highlight_style = Options.style(where, "row_highlight_style", opts.row_highlight_style),
    column_highlight_style = Options.style(where, "column_highlight_style",
      opts.column_highlight_style),
    block = WidgetsApi.block(where, opts),
    state = {
      selected = selection ~= "column" and integer(where, "selected", opts.selected, 1) or nil,
      column = integer(where, "selected_column", opts.selected_column, 1),
    },
  })
  self.set_rows = set_rows
  make_selectable(self, "rows")
  self.selected_cell, self.select_cell = Cells.selected_cell, Cells.select_cell
  if selection ~= "row" then
    self._value, self._changed_value = Cells._value, Cells._changed_value
    self.handle_key, self.handle_mouse = Cells.handle_key, Cells.handle_mouse
  end
  return self
end)

-- Tabs --------------------------------------------------------------------------

local TABS_KEYS = Options.set_of(
  "titles selected divider padding style highlight_style" .. BLOCK_KEYS)

local function tab_titles(where, titles)
  local out = {}
  for i = 1, #titles do out[i] = Options.text(where, "title " .. i, titles[i]) end
  return out
end

--- Replaces the tab titles.
---@param self Cursed.Tabs
---@param titles? (string|number)[]
---@return Cursed.Tabs self
local set_titles = Options.guard(function(self, titles)
  return Tabs.set_titles(self, tab_titles("tabs", array("tabs", "titles", titles)))
end)

local function tabs_value(self) return self.selected end

local function tabs_key(self, key, mods)
  if type(mods) == "table" and (mods.ctrl or mods.alt or mods.super) then return false end
  local step = key == "left" and -1 or key == "right" and 1 or 0
  if step == 0 or #self.titles == 0 then return false end
  local index = (self.selected or 1) + step
  self.selected = index < 1 and 1 or index > #self.titles and #self.titles or index
  return true
end

local function tabs_mouse(self, x, y, button)
  button = Keys.button_name(button)
  local rect = self._drawn
  if rect == nil or (button ~= nil and button ~= "left") then return false end
  if not Options.is_finite(x) or not Options.is_finite(y) then return false end
  local inner = self.block and self.block:inner(rect, self._inner_rect) or rect
  if math.floor(y) ~= inner.y then return false end
  return self:tab_at_click(rect, x) ~= nil
end

-- tui.tabs({ "One", "Two" }) or with options. Assign tabs.selected to switch.
---@param opts? Cursed.TabsOpts|(string|number)[]
---@return Cursed.Tabs
WidgetsApi.tabs = Options.guard(function(opts)
  local where = "tui.tabs"
  opts = options_or_array(where, "titles", opts, TABS_KEYS)
  ---@class Cursed.Tabs
  local self = Tabs.new({
    titles = tab_titles(where, array(where, "titles", opts.titles)),
    selected = integer(where, "selected", opts.selected, 1),
    divider = Options.text(where, "divider", opts.divider),
    padding = integer(where, "padding", opts.padding, 0),
    style = Options.style(where, "style", opts.style),
    highlight_style = Options.style(where, "highlight_style",
      opts.highlight_style or { attrs = "reverse" }),
    block = WidgetsApi.block(where, opts),
  })
  self.set_titles = set_titles
  self._value, self.handle_key, self.handle_mouse = tabs_value, tabs_key, tabs_mouse
  return self
end)

-- Paragraph ---------------------------------------------------------------------

local PARAGRAPH_KEYS = Options.set_of("text wrap align scroll style" .. BLOCK_KEYS)

local function text_span(where, value)
  return styled_text(where, "text", type(value) == "table" and value or { text = value })
end

-- Text with "\n", or an array of lines. A line is text, { text = ..., style = ... } or
-- an array of those.
local function paragraph_lines(where, text)
  if text == nil then return {} end
  if type(text) ~= "table" then return Options.text(where, "text", text, true) end
  local lines = {}
  for i = 1, #text do
    local line = text[i]
    if type(line) == "table" and line.text == nil then
      local spans = {}
      for j = 1, #line do spans[j] = text_span(where, line[j]) end
      lines[i] = { spans = spans }
    else
      lines[i] = { spans = { text_span(where, line) } }
    end
  end
  return lines
end

--- Replaces the text of a paragraph.
---@param self Cursed.Paragraph
---@param text? string|number|Cursed.Line[]
---@return Cursed.Paragraph self
local set_text = Options.guard(function(self, text)
  return Paragraph.set_text(self, paragraph_lines("paragraph", text))
end)

-- tui.paragraph("text") or with options. Assign paragraph.scroll_y to scroll.
---@param opts? Cursed.ParagraphOpts|string|number
---@return Cursed.Paragraph
WidgetsApi.paragraph = Options.guard(function(opts)
  local where = "tui.paragraph"
  if type(opts) ~= "table" then opts = { text = opts } end
  Options.table(where, opts, PARAGRAPH_KEYS)
  local align = opts.align
  if align ~= nil then Options.choice(where, "align", align, ALIGNS) end
  ---@class Cursed.Paragraph
  local self = Paragraph.new({
    text = "",
    wrap = Options.boolean(where, "wrap", opts.wrap, false),
    align = align,
    scroll_y = integer(where, "scroll", opts.scroll, 0),
    style = Options.style(where, "style", opts.style),
    block = WidgetsApi.block(where, opts),
  })
  self.set_text = set_text
  return Paragraph.set_text(self, paragraph_lines(where, opts.text))
end)

-- Gauge, sparkline and bar chart --------------------------------------------------

local GAUGE_KEYS = Options.set_of("ratio label style gauge_style label_style" .. BLOCK_KEYS)

-- tui.gauge(0.5) or with options. Use gauge:set_ratio(0..1).
---@param opts? Cursed.GaugeOpts|number
---@return Cursed.Gauge
WidgetsApi.gauge = Options.guard(function(opts)
  local where = "tui.gauge"
  if type(opts) ~= "table" then opts = { ratio = opts } end
  Options.table(where, opts, GAUGE_KEYS)
  return Gauge.new({
    ratio = Options.number(where, "ratio", opts.ratio) or 0,
    label = Options.text(where, "label", opts.label),
    style = Options.style(where, "style", opts.style),
    gauge_style = Options.style(where, "gauge_style", opts.gauge_style),
    label_style = Options.style(where, "label_style", opts.label_style),
    block = WidgetsApi.block(where, opts),
  })
end)

local SPARKLINE_KEYS = Options.set_of("data max direction style" .. BLOCK_KEYS)

-- tui.sparkline({ 1, 2, 3 }) or with options. The data table is read on every draw.
---@param opts? Cursed.SparklineOpts|number[]
---@return Cursed.Sparkline
WidgetsApi.sparkline = Options.guard(function(opts)
  local where = "tui.sparkline"
  opts = options_or_array(where, "data", opts, SPARKLINE_KEYS)
  if opts.direction ~= nil then
    Options.choice(where, "direction", opts.direction, SPARK_DIRECTIONS)
  end
  return Sparkline.new({
    data = array(where, "data", opts.data),
    max = Options.number(where, "max", opts.max, 0),
    direction = opts.direction,
    style = Options.style(where, "style", opts.style),
    block = WidgetsApi.block(where, opts),
  })
end)

local BARCHART_KEYS = Options.set_of(
  "bars bar_width bar_gap max direction style value_style label_style" .. BLOCK_KEYS)
local BAR_KEYS = Options.set_of("label value style")

local function bar_list(where, bars)
  local out = {}
  for i = 1, #bars do
    local bar, name = bars[i], "bar " .. i
    if type(bar) ~= "table" then bar = { value = bar } end
    Options.table(where .. ": " .. name, bar, BAR_KEYS)
    if type(bar.value) ~= "number" then
      error(where .. ": " .. name .. " must have a number as its value", 0)
    end
    out[i] = {
      label = Options.text(where, name .. " label", bar.label),
      value = bar.value,
      style = Options.style(where, name .. " style", bar.style),
    }
  end
  return out
end

--- Replaces the bars of a bar chart.
---@param self Cursed.BarChart
---@param bars? (number|Cursed.Bar)[]
---@return Cursed.BarChart self
local set_bars = Options.guard(function(self, bars)
  self.bars = bar_list("barchart", array("barchart", "bars", bars))
  return self
end)

-- Bars are numbers or { label = ..., value = ..., style = ... }. They are copied:
-- assign barchart.bars[i].value or use barchart:set_bars to change them.
---@param opts? Cursed.BarChartOpts|(number|Cursed.Bar)[]
---@return Cursed.BarChart
WidgetsApi.barchart = Options.guard(function(opts)
  local where = "tui.barchart"
  opts = options_or_array(where, "bars", opts, BARCHART_KEYS)
  if opts.direction ~= nil then
    Options.choice(where, "direction", opts.direction, BAR_DIRECTIONS)
  end
  ---@class Cursed.BarChart
  local self = BarChart.new({
    bars = bar_list(where, array(where, "bars", opts.bars)),
    bar_width = integer(where, "bar_width", opts.bar_width, 1),
    bar_gap = integer(where, "bar_gap", opts.bar_gap, 0),
    max = Options.number(where, "max", opts.max, 0),
    direction = opts.direction,
    style = Options.style(where, "style", opts.style),
    value_style = Options.style(where, "value_style", opts.value_style),
    label_style = Options.style(where, "label_style", opts.label_style),
    block = WidgetsApi.block(where, opts),
  })
  self.set_bars = set_bars
  return self
end)

-- Canvas ------------------------------------------------------------------------

local CANVAS_KEYS = Options.set_of("x y draw style" .. BLOCK_KEYS)
local RANGE_KEYS = Options.set_of("min max")

---The `painter` passed to a canvas `draw` function.
---
---- Positions are canvas units (not cells), with `y` pointing up.
---- `color` defaults to the canvas `style` color.
---- Methods return `false` when nothing could be drawn.
---@class Cursed.Painter
local Painter = {}
Painter.__index = Painter

local function paint_color(color)
  if color == nil then return nil end
  local packed = palette.resolve(color)
  if packed == nil then error("unknown color: " .. tostring(color), 3) end
  return packed
end

---@param x number
---@param y number
---@param color? Cursed.Color
---@return boolean?
function Painter:point(x, y, color)
  return self.ctx:point(x, y, paint_color(color))
end

---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param color? Cursed.Color
---@return boolean?
function Painter:line(x1, y1, x2, y2, color)
  return self.ctx:line(x1, y1, x2, y2, paint_color(color))
end

---@param x number
---@param y number
---@param width number
---@param height number
---@param color? Cursed.Color
---@return boolean?
function Painter:rect(x, y, width, height, color)
  return self.ctx:rect(x, y, width, height, paint_color(color))
end

---@param x number
---@param y number
---@param radius number
---@param color? Cursed.Color
---@return boolean?
function Painter:circle(x, y, radius, color)
  return self.ctx:circle(x, y, radius, paint_color(color))
end

---@param xs number[]
---@param ys number[]
---@param count? integer
---@param color? Cursed.Color
---@return boolean?
function Painter:polyline(xs, ys, count, color)
  return self.ctx:polyline(xs, ys, count, paint_color(color))
end

---@param x number
---@param y number
---@param text string
---@param color? Cursed.Color
---@return boolean?
function Painter:label(x, y, text, color)
  return self.ctx:label(x, y, text, paint_color(color))
end

local function read_range(where, range)
  if range == nil then return nil end
  Options.table(where, range, RANGE_KEYS)
  local min, max = Options.bounds(where, range.min, range.max)
  return min and { min, max }
end

-- tui.canvas(function(c) ... end) or with options. Both axes default to 0..1.
---@param opts Cursed.CanvasOpts|fun(c: Cursed.Painter)
---@return Cursed.Canvas
WidgetsApi.canvas = Options.guard(function(opts)
  local where = "tui.canvas"
  if type(opts) == "function" then opts = { draw = opts } end
  Options.table(where, opts, CANVAS_KEYS)
  local draw = opts.draw
  if type(draw) ~= "function" then error(where .. ": draw must be a function", 0) end
  local painter = setmetatable({ ctx = nil }, Painter)
  return Canvas.new({
    x_bounds = read_range(where .. " x", opts.x),
    y_bounds = read_range(where .. " y", opts.y),
    style = Options.style(where, "style", opts.style),
    block = WidgetsApi.block(where, opts),
    paint = function(ctx)
      painter.ctx = ctx
      draw(painter)
    end,
  })
end)

-- Progress ----------------------------------------------------------------------

local PROGRESS_KEYS = Options.set_of(
  "total completed label width unit ascii spinner columns style" .. BLOCK_KEYS)

-- Without a total the bar is indeterminate. Use progress:update(delta),
-- progress:set_completed(value) and progress:finish().
---@param opts? Cursed.ProgressOpts
---@return Cursed.Progress
WidgetsApi.progress = Options.guard(function(opts)
  local where = "tui.progress"
  Options.table(where, opts == nil and {} or opts, PROGRESS_KEYS)
  opts = opts or {}
  local spinner = opts.spinner
  if spinner ~= nil and type(spinner) ~= "boolean" then
    Options.choice(where, "spinner", spinner, Spinner.presets)
  end
  local columns = nil
  if opts.columns ~= nil then
    columns = {}
    for i, name in ipairs(array(where, "columns", opts.columns)) do
      columns[i] = Options.choice(where, "column", name, PROGRESS_COLUMNS)
    end
  end
  return Progress.ProgressBar.new({
    total = Options.number(where, "total", opts.total, 0),
    completed = Options.number(where, "completed", opts.completed, 0),
    description = Options.text(where, "label", opts.label),
    bar_width = integer(where, "width", opts.width, 0),
    unit = Options.text(where, "unit", opts.unit),
    ascii = Options.boolean(where, "ascii", opts.ascii, false),
    show_spinner = spinner ~= false,
    spinner_preset = type(spinner) == "string" and spinner or nil,
    columns = columns,
    style = Options.style(where, "style", opts.style),
    block = WidgetsApi.block(where, opts),
  })
end)

-- Console -----------------------------------------------------------------------

local CONSOLE_KEYS = Options.set_of("max_lines style" .. BLOCK_KEYS)

-- A log pane that shows its newest lines.
---@class Cursed.LogPane
local LogPane = {}
LogPane.__index = LogPane

-- Joins its arguments with spaces, like print. "\n" starts a new line, and tabs become
-- single spaces.
---@param ... any
---@return Cursed.LogPane self
function LogPane:print(...)
  local parts = { ... }
  for i = 1, select("#", ...) do parts[i] = Sanitize.text(parts[i], true) end
  local text = table.concat(parts, " "):gsub("\t", " ")
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    self.last = self.last % self.max_lines + 1
    self.lines[self.last] = line
    if self.count < self.max_lines then self.count = self.count + 1 end
    if self._scroll > 0 then self._scroll = self._scroll + 1 end
  end
  return self
end

---@return Cursed.LogPane self
function LogPane:clear()
  self.lines, self.last, self.count, self._scroll = {}, 0, 0, 0
  return self
end

-- Scrolls through older lines. New ones do not move what is shown.
function LogPane:handle_wheel(_, dy)
  if not Options.is_finite(dy) or dy == 0 then return false end
  return self:scroll(dy > 0 and 3 or -3)
end

function LogPane:scroll(lines)
  local hidden = self.count - self._visible
  if hidden < 0 then hidden = 0 end
  local before = self._scroll
  local now = before + math.floor(Options.is_finite(lines) and lines or 0)
  self._scroll = now < 0 and 0 or now > hidden and hidden or now
  return self._scroll ~= before
end

-- g.draw(console, rect, { scroll = n }) shows the lines from n lines further up.
function LogPane:render(frame, rect, state)
  local buffer, inner = frame.buffer, rect
  if self.block then
    self.block:render(frame, rect)
    inner = self.block:inner(rect, self._inner_rect)
  end
  local width, height = inner.width, inner.height
  if width <= 0 or height <= 0 then return false end
  if self.style then Common.fill_rect(buffer, inner, self.style) end
  local fg, bg, attrs = Common.style_parts(self.style)

  local rows = height < self.count and height or self.count
  self._visible = height
  local scroll = self._scroll
  if type(state) == "table" then scroll = Common.non_negative(state.scroll) end
  if scroll > self.count - rows then scroll = self.count - rows end
  local max_lines = self.max_lines
  for row = 0, rows - 1 do
    local index = (self.last - scroll - rows + row + max_lines) % max_lines + 1
    buffer:set_string(inner.x, inner.y + row, self.lines[index], fg, bg, attrs, width)
  end
  return true
end

---@param opts? Cursed.ConsoleOpts
---@return Cursed.LogPane
WidgetsApi.console = Options.guard(function(opts)
  local where = "tui.console"
  if opts == nil then opts = {} end
  Options.table(where, opts, CONSOLE_KEYS)
  local max_lines = integer(where, "max_lines", opts.max_lines, 1) or 1000
  if max_lines > MAX_LOG_LINES then
    error(where .. ": max_lines must be at most " .. MAX_LOG_LINES, 0)
  end
  return setmetatable({
    lines = {},
    last = 0,
    count = 0,
    _scroll = 0,
    _visible = 0,
    max_lines = max_lines,
    style = Options.style(where, "style", opts.style),
    block = WidgetsApi.block(where, opts),
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, LogPane)
end)

-- Interactive widgets -------------------------------------------------------------

-- These check their own options and report errors at the caller of the function that
-- calls them, so the wrappers have to be tail calls.

-- tui.checkbox("Label") or with options.
---@type fun(opts?: Cursed.CheckboxOpts|string|number): Cursed.Checkbox
WidgetsApi.checkbox = Checkbox.new

-- tui.textbox("text") or with options.
---@param opts? Cursed.CalendarOptions|string
---@return Cursed.Calendar
WidgetsApi.calendar = Options.guard(function(opts) return Calendar.new(opts, WidgetsApi.block) end)

---@param opts? Cursed.TextboxOptions|string
---@return Cursed.Textbox
function WidgetsApi.textbox(opts)
  return Textbox.new(opts, WidgetsApi.block)
end

-- tui.big_text("12:34") or with options.
---@type fun(opts?: Cursed.BigTextOpts|string|number): Cursed.BigText
WidgetsApi.big_text = BigText.new

---@type fun(opts?: Cursed.ScrollbarOpts): Cursed.Scrollbar
WidgetsApi.scrollbar = Scrollbar.new
---@type fun(opts?: Cursed.MenuOpts): Cursed.Menu
WidgetsApi.menu = Menu.new

-- Drawn by tui.graphics.layer(layer, function(area) ... end).
---@type fun(opts?: Cursed.LayerOptions): Cursed.Layer
WidgetsApi.layer = Layer.new

-- Drawn by g.modal(modal, function(g, area) ... end).
---@type fun(opts?: Cursed.ModalOpts): Cursed.Modal
WidgetsApi.modal = Modal.new

-- Drawn by g.scroll_area(area, rect, function(g, content) ... end), or around a
-- single widget by g.draw(area, rect, widget).
---@param opts? Cursed.ScrollAreaOpts
---@return Cursed.ScrollArea
function WidgetsApi.scroll_area(opts)
  return ScrollArea.new(opts, WidgetsApi.block)
end

-- tui.tree({ nodes... }) or with options.
---@param opts? Cursed.TreeOpts|(string|number|Cursed.TreeNode)[]
---@return Cursed.Tree
function WidgetsApi.tree(opts)
  return Tree.new(opts, WidgetsApi.block)
end

-- A pie that the running session closes. Like a chart it is adopted when it is drawn.
local SessionPie = setmetatable({}, { __index = Pie })
SessionPie.__index = SessionPie

function SessionPie:handle_hover(x, y) self:hover(x, y) end

function SessionPie:render(frame, rect)
  local session = Session.current()
  if session ~= nil and session ~= self._session then
    session:register_resource(self)
    self._session = session
  end
  return Pie.render(self, frame, rect)
end

--- Frees the pie before the session ends.
function SessionPie:close(manager)
  if self._session then self._session:unregister_resource(self) end
  self._session = nil
  return Pie.close(self, manager)
end

---@param opts? Cursed.PieOpts
---@return Cursed.Pie
function WidgetsApi.pie(opts)
  return Pie.new(opts, WidgetsApi.block, SessionPie)
end

-- A terminal that the running session closes, whichever way it ends. One made before
-- tui.run is adopted when it is first polled or drawn.
local SessionTerminal = setmetatable({}, { __index = Terminal })
SessionTerminal.__index = SessionTerminal

local function adopt(self)
  local session = Session.current()
  if session ~= nil and session ~= self._session and not self._closed then
    session:register_resource(self)
    self._session = session
  end
end

function SessionTerminal:start()
  adopt(self)
  return Terminal.start(self)
end

function SessionTerminal:poll()
  if self._session == nil then adopt(self) end
  return Terminal.poll(self)
end

function SessionTerminal:render(frame, rect)
  if self._session == nil then adopt(self) end
  return Terminal.render(self, frame, rect)
end

--- Ends the program and frees the pseudoterminal before the session ends.
function SessionTerminal:close()
  if self._session then self._session:unregister_resource(self) end
  self._session = nil
  return Terminal.close(self)
end

-- tui.terminal({ cmd = "htop", args = {} }). Call terminal:poll() in update.
---@param opts? Cursed.TerminalOpts
---@return Cursed.Terminal
function WidgetsApi.terminal(opts)
  return Terminal.new(opts, WidgetsApi.block, SessionTerminal)
end

-- tui.repl() evaluates Lua in a sandbox, tui.repl({ mode = "custom", eval = fn }) calls fn.
---@param opts? Cursed.ReplOpts
---@return Cursed.Repl
function WidgetsApi.repl(opts)
  return Repl.new(opts, WidgetsApi.block)
end

return WidgetsApi
