local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")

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

-- The styles are resolved for every bar rather than once per chart. Nine more
-- numbers that stay alive across all bars are too many for x64 registers, and
-- traces through the bar loop then fail to compile.
local function bar_style(self, bar)
  local fg, bg, attrs = Common.style_parts(self.style)
  fg, bg, attrs = Common.resolve_style(self.value_style, fg, bg, attrs)
  if type(bar) == "table" and bar.style ~= nil then
    return Common.resolve_style(bar.style, fg, bg, attrs)
  end
  return fg, bg, attrs
end

local function draw_label(self, buffer, x, y, label, max_width)
  local fg, bg, attrs = Common.style_parts(self.style)
  fg, bg, attrs = Common.resolve_style(self.label_style, fg, bg, attrs)
  buffer:set_string(x, y, label, fg, bg, attrs, max_width)
end

-- The length of a bar in eighths of a cell.
local function bar_units(bar, max_value, max_units)
  local value = bar_value(bar)
  if not (max_value > 0 and value > 0) then return 0 end
  local units = math.ceil((value / max_value) * max_units)
  if units > max_units then return max_units end
  return units
end

local function draw_vertical_bar(self, buffer, bar, x1, x2, y_bottom, units)
  local fg, bg, attrs = bar_style(self, bar)
  local full = math.floor(units / 8)
  local top = y_bottom - full
  local partial = units - full * 8
  if full > 0 then
    buffer:fill(x1, top + 1, x2, y_bottom, fg, bg, attrs, FULL_BLOCK)
  end
  if partial > 0 then
    buffer:fill(x1, top, x2, top, fg, bg, attrs, VERTICAL_BLOCKS[partial])
  end
end

local function draw_horizontal_bar(self, buffer, bar, x, y1, y2, units)
  local fg, bg, attrs = bar_style(self, bar)
  local full = math.floor(units / 8)
  local tip = x + full
  local partial = units - full * 8
  if full > 0 then
    buffer:fill(x, y1, tip - 1, y2, fg, bg, attrs, FULL_BLOCK)
  end
  if partial > 0 then
    buffer:fill(tip, y1, tip, y2, fg, bg, attrs, HORIZONTAL_BLOCKS[partial])
  end
end

local function render_vertical(self, buffer, ix, iy, iw, ih, bars, count, max_value)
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
      local units = bar_units(bar, max_value, max_units)
      if units > 0 then
        draw_vertical_bar(self, buffer, bar, x0, x0 + visible_width - 1, y_bottom, units)
      end

      if label_y then
        local label = bar_label(bar)
        if label then
          local lw = Common.text_width(label)
          local offset = math.floor((visible_width - lw) / 2)
          if offset < 0 then offset = 0 end
          local max_width = visible_width - offset
          if max_width > 0 then
            draw_label(self, buffer, x0 + offset, label_y, label, max_width)
          end
        end
      end
    end
  end
end

local function render_horizontal(self, buffer, ix, iy, iw, ih, bars, count, max_value)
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
        if label then draw_label(self, buffer, ix, y0, label, label_cols) end
      end

      local units = bar_units(bar, max_value, max_units)
      if units > 0 then
        draw_horizontal_bar(self, buffer, bar, bar_x, y0, y0 + visible_height - 1, units)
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
