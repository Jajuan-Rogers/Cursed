-- Colors of a chart: its fixed ones, and those of its series.
local bit = require("bit")
local band, rshift = bit.band, bit.rshift

local cell = require("cursed.core.cell")
local Markup = require("cursed.core.markup")

local Color = cell.Color
local byte = string.byte

local Colors = {
  GRID = Color.rgb(56, 62, 74),
  AXIS = Color.rgb(110, 120, 136),
  CROSSHAIR = Color.rgb(255, 255, 255),
  LABEL = Color.rgb(190, 200, 214),
  LEGEND_BG = Color.rgb(18, 22, 30),
}

local COLOR_SPANS = {}

local DEFAULT_SERIES_COLORS = {
  Color.rgb(80, 220, 255),
  Color.rgb(255, 170, 80),
  Color.rgb(120, 240, 140),
  Color.rgb(255, 105, 180),
  Color.rgb(255, 215, 0),
  Color.rgb(180, 130, 255),
  Color.rgb(255, 99, 71),
  Color.rgb(0, 191, 255),
}

local function resolve_color_input(color)
  if color == nil then return nil end
  if type(color) == "number" then return color end
  if type(color) == "string" and #color > 0 then
    local b0 = byte(color, 1)
    if b0 == 35 then
      local hex = string.sub(color, 2)
      if #hex == 3 then
        local r = tonumber(string.sub(hex, 1, 1), 16)
        local g = tonumber(string.sub(hex, 2, 2), 16)
        local b = tonumber(string.sub(hex, 3, 3), 16)
        if r and g and b then
          return Color.rgb(r * 17, g * 17, b * 17)
        end
      elseif #hex == 6 then
        local r = tonumber(string.sub(hex, 1, 2), 16)
        local g = tonumber(string.sub(hex, 3, 4), 16)
        local b = tonumber(string.sub(hex, 5, 6), 16)
        if r and g and b then return Color.rgb(r, g, b) end
      end
    end
    local numeric = tonumber(color)
    if numeric then return numeric end
    local palette = cell.palette
    if palette then
      local packed = palette.lookup(color)
      if packed and packed ~= 0 then return packed end
    end
    if Markup then
      local n = Markup.parse(color, COLOR_SPANS)
      if n > 0 and COLOR_SPANS[1].fg ~= 0 then return COLOR_SPANS[1].fg end
    end
  end
  return nil
end

local function packed_rgb(color)
  if band(color, Color.FLAG_RGB) ~= 0 then
    return band(rshift(color, 16), 0xFF), band(rshift(color, 8), 0xFF),
      band(color, 0xFF)
  end
  if band(color, Color.FLAG_256) ~= 0 then
    local idx = band(color, 0xFF)
    if idx < 16 then return Color.ansi16_rgb(idx) end
    return Color.ansi256_rgb(idx)
  end
  return 200, 200, 200
end

local function resolve_series_color(series, index)
  local source = series.color
  if source == nil and series.style then
    if type(series.style) == "table" then source = series.style.fg end
  end
  local color = series._color_resolved
  if color == nil or series._color_source ~= source then
    if type(source) == "number" then
      color = source
    elseif type(source) == "string" then
      color = resolve_color_input(source)
    else
      color = nil
    end
    series._color_resolved = color
    series._color_source = source
  end
  if type(color) ~= "number" or color == 0 then
    color = DEFAULT_SERIES_COLORS[(index - 1) % #DEFAULT_SERIES_COLORS + 1]
  end
  return color
end

-- The color of areas and bars in braille.
local function dimmed(color)
  local r, g, b = packed_rgb(color)
  return Color.rgb(
    math.floor(r * 0.45 + 0.5),
    math.floor(g * 0.45 + 0.5),
    math.floor(b * 0.45 + 0.5)
  )
end

local function normalize_style(style)
  if type(style) ~= "table" then return style end
  local fg = resolve_color_input(style.fg)
  local bg = resolve_color_input(style.bg)
  if fg == style.fg and bg == style.bg then return style end
  return { fg = fg, bg = bg, attrs = style.attrs }
end

Colors.resolve = resolve_color_input
Colors.rgb = packed_rgb
Colors.of_series = resolve_series_color
Colors.dimmed = dimmed
Colors.normalize_style = normalize_style

return Colors
