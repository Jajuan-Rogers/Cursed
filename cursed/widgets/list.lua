local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")

local LIST = {}
LIST.__index = LIST

local ListState = {}
ListState.__index = ListState

function ListState.new(opts)
  if type(opts) ~= "table" then opts = {} end
  local count = opts.item_count
  if count == nil then count = opts.count end
  if count == nil then count = opts.items_count end
  return setmetatable({
    selected = opts.selected,
    offset = Common.non_negative(opts.offset),
    item_count = Common.non_negative(count),
    highlight_style = opts.highlight_style,
    highlight_symbol = opts.highlight_symbol,
  }, ListState)
end

function ListState:select_next()
  local count = Common.non_negative(self.item_count)
  if count <= 0 then
    self.selected = nil
    return nil
  end
  if not self.selected or self.selected < 1 then
    self.selected = 1
  elseif self.selected < count then
    self.selected = self.selected + 1
  end
  return self.selected
end

function ListState:select_prev()
  local count = Common.non_negative(self.item_count)
  if count <= 0 then
    self.selected = nil
    return nil
  end
  local selected = self.selected
  if not selected or selected <= 1 then
    self.selected = 1
  else
    self.selected = selected - 1
  end
  return self.selected
end

function ListState:select_at_click(rect, mouse_y)
  if type(rect) ~= "table" then return nil end
  local y = tonumber(mouse_y)
  if not y or y ~= y or y == math.huge or y == -math.huge then return nil end
  y = math.floor(y)
  local top = Common.to_int(rect.y, 1)
  local height = Common.non_negative(rect.height)
  if self._outer_y ~= nil and top == self._outer_y then
    -- rect is the outer rect passed to render; use the recorded inner geometry
    -- (already accounts for the block border).
    top = self._inner_y or top
    height = self._visible_rows or height
  end
  if height <= 0 or y < top or y >= top + height then return nil end
  local count = Common.non_negative(self.item_count)
  if count <= 0 then return nil end
  local offset = Common.non_negative(self.offset)
  local index = offset + (y - top) + 1
  if index < 1 or index > count then return nil end
  self.selected = index
  return index
end

local function as_block(value)
  if value == nil then return nil end
  if type(value) == "table" and type(value.render) == "function" then
    return value
  end
  if type(value) == "table" or type(value) == "string" then
    return Block.new(value)
  end
  return nil
end

function LIST.new(opts)
  if type(opts) ~= "table" then opts = {} end
  if opts.items == nil and opts[1] ~= nil then
    opts = { items = opts }
  end
  local items = opts.items
  if type(items) ~= "table" then items = {} end
  local self = setmetatable({
    items = items,
    block = as_block(opts.block),
    highlight_style = opts.highlight_style,
    highlight_symbol = opts.highlight_symbol,
    style = opts.style,
    marked_symbol = opts.marked_symbol,
    unmarked_symbol = opts.unmarked_symbol,
    marked_style = opts.marked_style,
    -- Which rows are marked, for lists with multi_select. See cursed/widgets/marks.lua.
    _marks = nil,
    _state = ListState.new(opts.state),
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, LIST)
  self._state.item_count = #self.items
  return self
end

LIST.List = LIST
LIST.ListState = ListState
LIST.new_state = ListState.new

function LIST:render(frame, rect)
  return self:render_stateful(frame, rect, self._state)
end

function LIST:render_stateful(frame, rect, state)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  if type(state) ~= "table" then state = self._state end
  if not state then
    state = ListState.new()
    self._state = state
  end

  local buffer = frame.buffer
  local inner = rect
  if self.block then
    self.block:render(frame, rect)
    inner = self.block:inner(rect, self._inner_rect)
  end

  local ix = Common.to_int(inner.x, 1)
  local iy = Common.to_int(inner.y, 1)
  local iw = Common.non_negative(inner.width)
  local ih = Common.non_negative(inner.height)
  if iw <= 0 or ih <= 0 then return false end

  if self.style then
    Common.fill_rect(buffer, inner, self.style)
  end

  local items = self.items
  local count = #items
  state.item_count = count
  state._outer_y = Common.to_int(rect.y, 1)
  state._inner_y = iy
  state._inner_x, state._inner_width = ix, iw
  state._visible_rows = ih

  local selected = state.selected
  if count <= 0 then
    selected = nil
    state.selected = nil
    state.offset = 0
    return true
  end
  if selected then
    if selected < 1 then selected = 1 end
    if selected > count then selected = count end
    state.selected = selected
  end

  local offset = Common.non_negative(state.offset)
  if selected then
    local selected_index = selected - 1
    if selected_index < offset then
      offset = selected_index
    elseif selected_index >= offset + ih then
      offset = selected_index - ih + 1
    end
  end
  local max_offset = count - ih
  if max_offset < 0 then max_offset = 0 end
  if offset > max_offset then offset = max_offset end
  if offset < 0 then offset = 0 end
  state.offset = offset

  local symbol = state.highlight_symbol
  if symbol == nil then symbol = self.highlight_symbol end
  if type(symbol) ~= "string" then symbol = "" end
  local symbol_width = Common.text_width(symbol)

  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local highlight_style = state.highlight_style
  if highlight_style == nil then highlight_style = self.highlight_style end

  local marks, mark_width = self._marks, 0
  local marked_symbol, unmarked_symbol = self.marked_symbol, self.unmarked_symbol
  local marked_style = self.marked_style
  if marks ~= nil then
    mark_width = Common.text_width(marked_symbol)
    local other_width = Common.text_width(unmarked_symbol)
    if other_width > mark_width then mark_width = other_width end
    state._mark_x, state._mark_width = ix + symbol_width, mark_width
  end
  local text_offset = symbol_width + mark_width

  local max_x = ix + iw - 1
  local max_y = iy + ih - 1
  if max_y > buffer.height then max_y = buffer.height end
  local y_start = iy
  if y_start < 1 then y_start = 1 end

  for y = y_start, max_y do
    local row = y - iy
    local item_index = offset + row
    if item_index >= count then break end
    local item = items[item_index + 1]
    local text = nil
    local item_style = nil
    if type(item) == "string" then
      text = item
    elseif type(item) == "number" then
      text = tostring(item)
    elseif type(item) == "table" then
      text = item.text
      if text == nil then text = item.content end
      if text == nil then text = item.value end
      item_style = item.style
      if item_style == nil and (item.fg ~= nil or item.bg ~= nil or item.attrs ~= nil) then
        item_style = item
      end
    end
    if type(text) == "number" then text = tostring(text) end
    if type(text) ~= "string" then text = "" end

    local is_selected = selected ~= nil and (selected - 1) == item_index
    local fg, bg, attrs = Common.resolve_style(
      item_style, base_fg, base_bg, base_attrs
    )
    local is_marked = marks ~= nil and marks[item_index + 1] == true
    if is_marked and marked_style ~= nil then
      fg, bg, attrs = Common.resolve_style(marked_style, fg, bg, attrs)
    end
    if is_selected then
      fg, bg, attrs = Common.resolve_style(highlight_style, fg, bg, attrs)
    end

    if is_selected and symbol_width > 0 then
      buffer:set_string(ix, y, symbol, fg, bg, attrs, iw)
    end

    if mark_width > 0 and symbol_width < iw then
      buffer:set_string(ix + symbol_width, y, is_marked and marked_symbol or unmarked_symbol,
        fg, bg, attrs, iw - symbol_width)
    end

    local item_x = ix + text_offset
    local item_width = iw - text_offset
    if item_x <= max_x and item_width > 0 then
      buffer:set_string(item_x, y, text, fg, bg, attrs, item_width)
    end
  end

  return true
end

return LIST
