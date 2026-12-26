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

local GAUGE = {}
GAUGE.__index = GAUGE

local PARTIALS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉" }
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

function GAUGE.new(a, b)
  local opts
  if type(a) == "number" then
    opts = type(b) == "table" and b or {}
    opts.ratio = a
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local self = setmetatable({
    ratio = tonumber(opts.ratio) or 0,
    label = opts.label,
    block = as_block(opts.block),
    gauge_style = opts.gauge_style,
    style = opts.style,
    label_style = opts.label_style,
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, GAUGE)
  return self
end

GAUGE.Gauge = GAUGE

function GAUGE:set_ratio(ratio)
  self.ratio = tonumber(ratio) or 0
  return self
end

function GAUGE:render(frame, rect)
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

  local ratio = tonumber(self.ratio) or 0
  if ratio ~= ratio then
    ratio = 0
  elseif ratio < 0 then
    ratio = 0
  elseif ratio > 1 then
    ratio = 1
  end

  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local fg, bg, attrs = Common.resolve_style(
    self.gauge_style, base_fg, base_bg, base_attrs
  )

  local total_eighths = math.floor(ratio * iw * 8 + 0.5)
  local full_cells = math.floor(total_eighths / 8)
  local partial = total_eighths - full_cells * 8
  if full_cells > iw then
    full_cells = iw
    partial = 0
  end

  local x_start = ix
  if x_start < 1 then x_start = 1 end
  local x_end = ix + iw - 1
  if x_end > buffer.width then x_end = buffer.width end
  local y_start = iy
  if y_start < 1 then y_start = 1 end
  local y_end = iy + ih - 1
  if y_end > buffer.height then y_end = buffer.height end

  if x_end >= x_start and y_end >= y_start then
    for y = y_start, y_end do
      for x = x_start, x_end do
        local cell_index = x - ix
        local glyph = nil
        if cell_index < full_cells then
          glyph = FULL_BLOCK
        elseif cell_index == full_cells and partial > 0 then
          glyph = PARTIALS[partial]
        end
        if glyph then
          buffer:set_cell(x, y, glyph, fg, bg, attrs, 1)
        else
          buffer:set_cell(x, y, " ", base_fg, base_bg, base_attrs, 1)
        end
      end
    end
  end

  local label = self.label
  if type(label) == "string" and #label > 0 then
    local label_width = Common.text_width(label)
    local lx = ix + math.floor((iw - label_width) / 2)
    if lx < ix then lx = ix end
    local ly = iy + math.floor((ih - 1) / 2)
    local lfg, lbg, lattrs = Common.resolve_style(
      self.label_style, base_fg, base_bg, base_attrs
    )
    buffer:set_string(lx, ly, label, lfg, lbg, lattrs, iw)
  end

  return true
end

return GAUGE
