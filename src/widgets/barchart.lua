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

local BARCHART = {}
BARCHART.__index = BARCHART

local VERTICAL_BLOCKS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local HORIZONTAL_BLOCKS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }
local FULL_BLOCK = "█"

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

local function normalize_direction(value)
  if value == "horizontal" or value == "h" or value == "Horizontal" then
    return "horizontal"
  end
  return "vertical"
end

local function bar_value(bar)
  local value
  if type(bar) ~= "table" then
    value = tonumber(bar)
  else
    value = tonumber(bar.value)
  end
  if not value or value ~= value or value == math.huge
    or value == -math.huge or value < 0 then
    return 0
  end
  return value
end

local function bar_label(bar)
  if type(bar) ~= "table" then return nil end
  local label = bar.label
  if type(label) ~= "string" or #label == 0 then return nil end
  return label
end

function BARCHART.new(a, b)
  local opts
  if type(a) == "table" and a.bars == nil and a[1] ~= nil
    and a.block == nil and a.style == nil and a.direction == nil
    and a.bar_width == nil and a.bar_gap == nil then
    opts = type(b) == "table" and b or {}
    opts.bars = a
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local bars = opts.bars
  if type(bars) ~= "table" then bars = {} end
  local bar_width = Common.to_int(opts.bar_width or opts.width, 1)
  if bar_width < 1 then bar_width = 1 end
  local bar_gap = Common.to_int(opts.bar_gap or opts.gap, 1)
  if bar_gap < 0 then bar_gap = 0 end
  local max_value = opts.max
  if max_value ~= nil then max_value = tonumber(max_value) end

  local self = setmetatable({
    bars = bars,
    bar_width = bar_width,
    bar_gap = bar_gap,
    max = max_value,
    direction = normalize_direction(opts.direction),
    style = opts.style,
    value_style = opts.value_style,
    label_style = opts.label_style,
    block = as_block(opts.block),
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, BARCHART)
  return self
end

BARCHART.BarChart = BARCHART

local function resolve_max(self, bars, count)
  if self.max ~= nil then
    local m = self.max
    if m ~= m or m == math.huge or m == -math.huge or m < 0 then m = 0 end
    return m
  end
  local m = 0
  for i = 1, count do
    local value = bar_value(bars[i])
    if value > m then m = value end
  end
  return m
end

local function horizontal_label_width(bars, count)
  local width = 0
  for i = 1, count do
    local label = bar_label(bars[i])
    if label then
      local lw = Common.text_width(label)
      if lw > width then width = lw end
    end
  end
  return width
end

local function render_vertical(self, buffer, ix, iy, iw, ih, bars, count, max_value)
  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local vfg, vbg, vattrs = Common.resolve_style(
    self.value_style, base_fg, base_bg, base_attrs
  )
  local lfg, lbg, lattrs = Common.resolve_style(
    self.label_style, base_fg, base_bg, base_attrs
  )

  local has_label = false
  for i = 1, count do
    if bar_label(bars[i]) then
      has_label = true
      break
    end
  end
  local bar_height = ih
  local label_y = nil
  if has_label and ih >= 2 then
    bar_height = ih - 1
    label_y = iy + ih - 1
  end
  if bar_height <= 0 then return end

  local bar_width = self.bar_width
  local step = bar_width + self.bar_gap
  local max_units = bar_height * 8
  local x_limit = ix + iw - 1
  local y_bottom = iy + bar_height - 1

  for i = 1, count do
    local bar = bars[i]
    local x0 = ix + (i - 1) * step
    if x0 > x_limit then break end
    local visible_width = bar_width
    if x0 + visible_width - 1 > x_limit then
      visible_width = x_limit - x0 + 1
    end
    if visible_width > 0 then
      local bfg, bbg, battrs = vfg, vbg, vattrs
      if type(bar) == "table" and bar.style ~= nil then
        bfg, bbg, battrs = Common.resolve_style(bar.style, vfg, vbg, vattrs)
      end

      local value = bar_value(bar)
      local units = 0
      if max_value > 0 and value > 0 then
        units = math.ceil((value / max_value) * max_units)
        if units > max_units then units = max_units end
      end

      if units > 0 then
        local row = 0
        while row < bar_height do
          local remaining = units - row * 8
          if remaining <= 0 then break end
          local glyph
          if remaining >= 8 then
            glyph = FULL_BLOCK
          else
            glyph = VERTICAL_BLOCKS[remaining]
          end
          local py = y_bottom - row
          for col = 0, visible_width - 1 do
            buffer:set_cell(x0 + col, py, glyph, bfg, bbg, battrs, 1)
          end
          row = row + 1
        end
      end

      if label_y then
        local label = bar_label(bar)
        if label then
          local lw = Common.text_width(label)
          local offset = math.floor((visible_width - lw) / 2)
          if offset < 0 then offset = 0 end
          local lx = x0 + offset
          local max_width = visible_width - offset
          if max_width > 0 then
            buffer:set_string(lx, label_y, label, lfg, lbg, lattrs, max_width)
          end
        end
      end
    end
  end
end

local function render_horizontal(self, buffer, ix, iy, iw, ih, bars, count, max_value)
  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local vfg, vbg, vattrs = Common.resolve_style(
    self.value_style, base_fg, base_bg, base_attrs
  )
  local lfg, lbg, lattrs = Common.resolve_style(
    self.label_style, base_fg, base_bg, base_attrs
  )

  local bar_width = self.bar_width
  local step = bar_width + self.bar_gap
  local label_cols = 0
  local label_width = horizontal_label_width(bars, count)
  if label_width > 0 and iw > label_width + 1 then
    label_cols = label_width
  end
  local bar_x = ix
  local bar_cols = iw
  if label_cols > 0 then
    bar_x = ix + label_cols + 1
    bar_cols = ix + iw - bar_x
  end
  if bar_cols <= 0 then return end

  local max_units = bar_cols * 8
  local x_limit = ix + iw - 1
  local y_limit = iy + ih - 1

  for i = 1, count do
    local bar = bars[i]
    local y0 = iy + (i - 1) * step
    if y0 > y_limit then break end
    local visible_height = bar_width
    if y0 + visible_height - 1 > y_limit then
      visible_height = y_limit - y0 + 1
    end
    if visible_height > 0 then
      if label_cols > 0 then
        local label = bar_label(bar)
        if label then
          buffer:set_string(ix, y0, label, lfg, lbg, lattrs, label_cols)
        end
      end

      local bfg, bbg, battrs = vfg, vbg, vattrs
      if type(bar) == "table" and bar.style ~= nil then
        bfg, bbg, battrs = Common.resolve_style(bar.style, vfg, vbg, vattrs)
      end

      local value = bar_value(bar)
      local units = 0
      if max_value > 0 and value > 0 then
        units = math.ceil((value / max_value) * max_units)
        if units > max_units then units = max_units end
      end

      if units > 0 then
        local cell_index = 0
        while cell_index < bar_cols do
          local remaining = units - cell_index * 8
          if remaining <= 0 then break end
          local glyph
          if remaining >= 8 then
            glyph = FULL_BLOCK
          else
            glyph = HORIZONTAL_BLOCKS[remaining]
          end
          local px = bar_x + cell_index
          if px > x_limit then break end
          for row = 0, visible_height - 1 do
            buffer:set_cell(px, y0 + row, glyph, bfg, bbg, battrs, 1)
          end
          cell_index = cell_index + 1
        end
      end
    end
  end
end

function BARCHART:render(frame, rect)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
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

  Common.fill_rect(buffer, inner, self.style)
  local bars = self.bars
  local count = #bars
  if count <= 0 then return true end

  local max_value = resolve_max(self, bars, count)
  if self.direction == "horizontal" then
    render_horizontal(self, buffer, ix, iy, iw, ih, bars, count, max_value)
  else
    render_vertical(self, buffer, ix, iy, iw, ih, bars, count, max_value)
  end
  return true
end

return BARCHART
