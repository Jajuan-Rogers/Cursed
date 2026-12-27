local function load_widget(file)
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/" .. file)
    if loader then return loader() end
    error(err, 0)
  end
  return require("src.widgets." .. file:gsub("%.lua$", ""))
end

local Common = load_widget("common.lua")
local Block = load_widget("block.lua")

local function load_layout()
  for _, name in ipairs({ "src.layout.layout", "layout.layout" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/../layout/layout.lua")
    if loader then
      local mod = loader()
      package.loaded["src.layout.layout"] = mod
      package.loaded["layout.layout"] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.layout.layout")
end

local Layout = load_layout()
local Constraint = Layout.Constraint

local TABLE = {}
TABLE.__index = TABLE

local TableState = {}
TableState.__index = TableState

function TableState.new(opts)
  if type(opts) ~= "table" then opts = {} end
  local count = opts.item_count
  if count == nil then count = opts.count end
  if count == nil then count = opts.items_count end
  return setmetatable({
    selected = opts.selected,
    offset = Common.non_negative(opts.offset),
    item_count = Common.non_negative(count),
    highlight_style = opts.highlight_style,
    _header_height = 0,
  }, TableState)
end

function TableState:select_next()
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

function TableState:select_prev()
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

function TableState:select_at_click(rect, mouse_y)
  if type(rect) ~= "table" then return nil end
  local y = tonumber(mouse_y)
  if not y or y ~= y or y == math.huge or y == -math.huge then return nil end
  y = math.floor(y)
  local header_height = Common.non_negative(self._header_height)
  local top = Common.to_int(rect.y, 1)
  local height = Common.non_negative(rect.height)
  if self._outer_y ~= nil and top == self._outer_y then
    -- rect is the outer rect passed to render; use the geometry recorded there
    -- (already accounts for the block border).
    top = Common.to_int(self._inner_y, top) + header_height
    height = Common.non_negative(self._visible_rows)
  else
    top = top + header_height
    height = height - header_height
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

local function cell_text(cell)
  if type(cell) == "string" then return cell end
  if type(cell) == "number" then return tostring(cell) end
  if type(cell) == "table" then
    local text = cell.text
    if text == nil then text = cell.content end
    if text == nil then text = cell.value end
    if type(text) == "string" then return text end
    if type(text) == "number" then return tostring(text) end
  end
  return ""
end

local function cell_style(cell)
  if type(cell) == "table" then
    if cell.style ~= nil then return cell.style end
    if cell.fg ~= nil or cell.bg ~= nil or cell.attrs ~= nil then return cell end
  end
  return nil
end

local function compute_col_count(header, rows)
  local count = 0
  if type(header) == "table" and #header > count then count = #header end
  if type(rows) == "table" then
    for i = 1, #rows do
      local row = rows[i]
      if type(row) == "table" and #row > count then count = #row end
    end
  end
  return count
end

function TABLE.new(opts)
  if type(opts) ~= "table" then opts = {} end
  local header = opts.header
  if type(header) ~= "table" then header = nil end
  local rows = opts.rows
  if type(rows) ~= "table" then rows = {} end

  local col_count = compute_col_count(header, rows)
  local widths = opts.widths
  if type(widths) ~= "table" then
    widths = {}
    for i = 1, col_count do
      widths[i] = Constraint.fill(1)
    end
  end

  local self = setmetatable({
    header = header,
    rows = rows,
    widths = widths,
    column_spacing = Common.non_negative(
      opts.column_spacing or opts.col_spacing or opts.spacing or 1
    ),
    block = as_block(opts.block),
    highlight_style = opts.highlight_style,
    header_style = opts.header_style,
    style = opts.style,
    _state = TableState.new(opts.state),
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
    _col_rects = {},
    _layout_opts = { spacing = 0 },
    _col_count = #widths,
    _col_cache_valid = false,
    _col_cache_x = nil,
    _col_cache_w = nil,
    _col_cache_spacing = nil,
    _col_cache_widths = nil,
    _col_cache_len = 0,
    _col_cache_refs = {},
    _col_cache_vals = {},
    _col_cache_dens = {},
  }, TABLE)
  self._state.item_count = #rows
  return self
end

TABLE.Table = TABLE
TABLE.TableState = TableState
TABLE.new_state = TableState.new

function TABLE:render(frame, rect)
  return self:render_stateful(frame, rect, self._state)
end

function TABLE:render_stateful(frame, rect, state)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  if type(state) ~= "table" then state = self._state end
  if not state then
    state = TableState.new()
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

  local widths = self.widths
  local wlen = #widths
  local spacing = self.column_spacing
  local cache_ok = self._col_cache_valid
    and self._col_cache_x == ix
    and self._col_cache_w == iw
    and self._col_cache_spacing == spacing
    and self._col_cache_widths == widths
    and self._col_cache_len == wlen
  if cache_ok then
    local refs = self._col_cache_refs
    local vals = self._col_cache_vals
    local dens = self._col_cache_dens
    for i = 1, wlen do
      local c = widths[i]
      if refs[i] ~= c then
        cache_ok = false
        break
      end
      if type(c) == "table" then
        local v = c.value or c.n or c.p or c.weight or c.num
        if vals[i] ~= v or dens[i] ~= c.den then
          cache_ok = false
          break
        end
      end
    end
  end
  local col_rects
  if cache_ok then
    col_rects = self._col_rects
  else
    local layout_opts = self._layout_opts
    layout_opts.spacing = spacing
    col_rects = Layout.split(
      inner, "horizontal", widths, layout_opts, self._col_rects
    )
    self._col_cache_valid = true
    self._col_cache_x = ix
    self._col_cache_w = iw
    self._col_cache_spacing = spacing
    self._col_cache_widths = widths
    self._col_cache_len = wlen
    local refs = self._col_cache_refs
    local vals = self._col_cache_vals
    local dens = self._col_cache_dens
    for i = 1, wlen do
      local c = widths[i]
      refs[i] = c
      if type(c) == "table" then
        vals[i] = c.value or c.n or c.p or c.weight or c.num
        dens[i] = c.den
      else
        vals[i] = nil
        dens[i] = nil
      end
    end
  end
  local col_count = #col_rects

  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local header_fg, header_bg, header_attrs = Common.style_parts(self.header_style)
  local header_style = self.header_style
  if header_style then
    header_fg, header_bg, header_attrs = Common.resolve_style(
      header_style, base_fg, base_bg, base_attrs
    )
  else
    header_fg, header_bg, header_attrs = base_fg, base_bg, base_attrs
  end

  local has_header = self.header ~= nil and #self.header > 0 and ih >= 1
  local header_height = has_header and 1 or 0
  state._header_height = header_height
  state._outer_y = Common.to_int(rect.y, 1)
  state._inner_y = iy

  if has_header and iy >= 1 and iy <= buffer.height then
    local header = self.header
    local count = #header
    for c = 1, col_count do
      if c > count then break end
      local col = col_rects[c]
      local cw = Common.non_negative(col.width)
      if cw > 0 then
        local cell = header[c]
        local text = cell_text(cell)
        local fg, bg, attrs = Common.resolve_style(
          cell_style(cell), header_fg, header_bg, header_attrs
        )
        buffer:set_string(col.x, iy, text, fg, bg, attrs, cw)
      end
    end
  end

  local visible_rows = ih - header_height
  if visible_rows < 0 then visible_rows = 0 end
  state._visible_rows = visible_rows

  local rows = self.rows
  local row_count = #rows
  state.item_count = row_count

  local selected = state.selected
  if row_count <= 0 then
    state.selected = nil
    state.offset = 0
    return true
  end
  if selected then
    if selected < 1 then selected = 1 end
    if selected > row_count then selected = row_count end
    state.selected = selected
  end

  local offset = Common.non_negative(state.offset)
  if visible_rows > 0 and selected then
    local selected_index = selected - 1
    if selected_index < offset then
      offset = selected_index
    elseif selected_index >= offset + visible_rows then
      offset = selected_index - visible_rows + 1
    end
  end
  local max_offset = row_count - visible_rows
  if max_offset < 0 then max_offset = 0 end
  if offset > max_offset then offset = max_offset end
  if offset < 0 then offset = 0 end
  state.offset = offset

  local highlight_style = state.highlight_style
  if highlight_style == nil then highlight_style = self.highlight_style end

  local data_y = iy + header_height
  for row_offset = 0, visible_rows - 1 do
    local y = data_y + row_offset
    if y >= 1 and y <= buffer.height then
      local row_index = offset + row_offset
      if row_index >= row_count then break end
      local row = rows[row_index + 1]
      local selected_row = selected ~= nil and (selected - 1) == row_index
      local row_fg, row_bg, row_attrs = base_fg, base_bg, base_attrs
      if selected_row then
        row_fg, row_bg, row_attrs = Common.resolve_style(
          highlight_style, row_fg, row_bg, row_attrs
        )
      end
      if type(row) == "table" then
        local cell_count = #row
        for c = 1, col_count do
          if c > cell_count then break end
          local col = col_rects[c]
          local cw = Common.non_negative(col.width)
          if cw > 0 then
            local cell = row[c]
            local text = cell_text(cell)
            local fg, bg, attrs = Common.resolve_style(
              cell_style(cell), row_fg, row_bg, row_attrs
            )
            buffer:set_string(col.x, y, text, fg, bg, attrs, cw)
          end
        end
      end
    end
  end

  return true
end

return TABLE
