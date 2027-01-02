local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")

local SPARKLINE = {}
SPARKLINE.__index = SPARKLINE

local EIGHTHS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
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
  if value == "rtl" or value == "right_to_left" or value == "right-to-left" then
    return "rtl"
  end
  return "ltr"
end

function SPARKLINE.new(a, b)
  local opts
  if type(a) == "table" and (a.data == nil and a[1] ~= nil)
    and a.block == nil and a.style == nil and a.direction == nil
    and a.max == nil then
    opts = type(b) == "table" and b or {}
    opts.data = a
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local data = opts.data
  if type(data) ~= "table" then data = {} end
  local max_value = opts.max
  if max_value ~= nil then max_value = tonumber(max_value) end

  local self = setmetatable({
    data = data,
    max = max_value,
    direction = normalize_direction(opts.direction),
    style = opts.style,
    block = as_block(opts.block),
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, SPARKLINE)
  return self
end

SPARKLINE.Sparkline = SPARKLINE

function SPARKLINE:set_data(data)
  if type(data) ~= "table" then data = {} end
  self.data = data
  return self
end

function SPARKLINE:set_max(max_value)
  if max_value == nil then
    self.max = nil
  else
    self.max = tonumber(max_value)
  end
  return self
end

function SPARKLINE:render(frame, rect)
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
  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)

  local data = self.data
  local count = #data
  if count <= 0 then return true end

  local max_value = self.max
  if max_value == nil then
    local computed = 0
    for i = 1, count do
      local value = tonumber(data[i]) or 0
      if value == value and value ~= math.huge and value ~= -math.huge
        and value > computed then
        computed = value
      end
    end
    max_value = computed
  else
    if max_value ~= max_value or max_value == math.huge
      or max_value == -math.huge or max_value < 0 then
      max_value = 0
    end
  end
  if max_value < 0 then max_value = 0 end

  local rtl = self.direction == "rtl"
  local max_units = ih * 8
  local visible_count = count
  if visible_count > iw then visible_count = iw end

  for i = 1, visible_count do
    local cell_x
    if rtl then
      cell_x = ix + iw - i
    else
      cell_x = ix + i - 1
    end
    if cell_x >= ix and cell_x < ix + iw then
      local value = tonumber(data[i]) or 0
      if value ~= value or value == math.huge or value == -math.huge
        or value < 0 then
        value = 0
      end
      local units = 0
      if max_value > 0 and value > 0 then
        units = math.ceil((value / max_value) * max_units)
        if units > max_units then units = max_units end
      end
      if units > 0 then
        local full = math.floor(units / 8)
        local bottom = iy + ih - 1
        -- One or two cells stay out of the loop, which LuaJIT would blacklist: see
        -- aa_line_loop in raster_canvas.lua.
        if full < 3 then
          if full > 0 then
            buffer:set_cell(cell_x, bottom, FULL_BLOCK, base_fg, base_bg, base_attrs, 1)
          end
          if full > 1 then
            buffer:set_cell(cell_x, bottom - 1, FULL_BLOCK, base_fg, base_bg, base_attrs, 1)
          end
        else
          for row = 0, full - 1 do
            buffer:set_cell(cell_x, bottom - row, FULL_BLOCK, base_fg, base_bg, base_attrs, 1)
          end
        end
        local rest = units - full * 8
        if rest > 0 then
          buffer:set_cell(cell_x, bottom - full, EIGHTHS[rest], base_fg, base_bg, base_attrs, 1)
        end
      end
    end
  end

  return true
end

return SPARKLINE
