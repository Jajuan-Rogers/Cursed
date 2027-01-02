local bit = require("bit")
local bor, band, lshift, rshift = bit.bor, bit.band, bit.lshift, bit.rshift

local FLAG_RGB = 0x02000000
local HASH_SIZE = 512
local HASH_MASK = HASH_SIZE - 1

local NAMES = {
  { "alice_blue", 240, 248, 255 },
  { "antique_white", 250, 235, 215 },
  { "aqua", 0, 255, 255 },
  { "aquamarine", 127, 255, 212 },
  { "azure", 240, 255, 255 },
  { "beige", 245, 245, 220 },
  { "bisque", 255, 228, 196 },
  { "black", 0, 0, 0 },
  { "blanched_almond", 255, 235, 205 },
  { "blue", 0, 0, 255 },
  { "blue_violet", 138, 43, 226 },
  { "brown", 165, 42, 42 },
  { "burly_wood", 222, 184, 135 },
  { "cadet_blue", 95, 158, 160 },
  { "chartreuse", 127, 255, 0 },
  { "chocolate", 210, 105, 30 },
  { "coral", 255, 127, 80 },
  { "cornflower_blue", 100, 149, 237 },
  { "cornsilk", 255, 248, 220 },
  { "crimson", 220, 20, 60 },
  { "cyan", 0, 255, 255 },
  { "dark_blue", 0, 0, 139 },
  { "dark_cyan", 0, 139, 139 },
  { "dark_goldenrod", 184, 134, 11 },
  { "dark_gray", 169, 169, 169 },
  { "dark_green", 0, 100, 0 },
  { "dark_khaki", 189, 183, 107 },
  { "dark_magenta", 139, 0, 139 },
  { "dark_olive_green", 85, 107, 47 },
  { "dark_orange", 255, 140, 0 },
  { "dark_orchid", 153, 50, 204 },
  { "dark_red", 139, 0, 0 },
  { "dark_salmon", 233, 150, 122 },
  { "dark_sea_green", 143, 188, 143 },
  { "dark_slate_blue", 72, 61, 139 },
  { "dark_slate_gray", 47, 79, 79 },
  { "dark_turquoise", 0, 206, 209 },
  { "dark_violet", 148, 0, 211 },
  { "deep_pink", 255, 20, 147 },
  { "deep_sky_blue", 0, 191, 255 },
  { "dim_gray", 105, 105, 105 },
  { "dodger_blue", 30, 144, 255 },
  { "firebrick", 178, 34, 34 },
  { "floral_white", 255, 250, 240 },
  { "forest_green", 34, 139, 34 },
  { "fuchsia", 255, 0, 255 },
  { "gainsboro", 220, 220, 220 },
  { "ghost_white", 248, 248, 255 },
  { "gold", 255, 215, 0 },
  { "goldenrod", 218, 165, 32 },
  { "gray", 128, 128, 128 },
  { "green", 0, 128, 0 },
  { "green_yellow", 173, 255, 47 },
  { "honeydew", 240, 255, 240 },
  { "hot_pink", 255, 105, 180 },
  { "indian_red", 205, 92, 92 },
  { "indigo", 75, 0, 130 },
  { "ivory", 255, 255, 240 },
  { "khaki", 240, 230, 140 },
  { "lavender", 230, 230, 250 },
  { "lavender_blush", 255, 240, 245 },
  { "lawn_green", 124, 252, 0 },
  { "lemon_chiffon", 255, 250, 205 },
  { "light_blue", 173, 216, 230 },
  { "light_coral", 240, 128, 128 },
  { "light_cyan", 224, 255, 255 },
  { "light_goldenrod_yellow", 250, 250, 210 },
  { "light_gray", 211, 211, 211 },
  { "light_green", 144, 238, 144 },
  { "light_pink", 255, 182, 193 },
  { "light_salmon", 255, 160, 122 },
  { "light_sea_green", 32, 178, 170 },
  { "light_sky_blue", 135, 206, 250 },
  { "light_slate_gray", 119, 136, 153 },
  { "light_steel_blue", 176, 196, 222 },
  { "light_yellow", 255, 255, 224 },
  { "lime", 0, 255, 0 },
  { "lime_green", 50, 205, 50 },
  { "linen", 250, 240, 230 },
  { "magenta", 255, 0, 255 },
  { "maroon", 128, 0, 0 },
  { "medium_aquamarine", 102, 205, 170 },
  { "medium_blue", 0, 0, 205 },
  { "medium_orchid", 186, 85, 211 },
  { "medium_purple", 147, 112, 219 },
  { "medium_sea_green", 60, 179, 113 },
  { "medium_slate_blue", 123, 104, 238 },
  { "medium_spring_green", 0, 250, 154 },
  { "medium_turquoise", 72, 209, 204 },
  { "medium_violet_red", 199, 21, 133 },
  { "midnight_blue", 25, 25, 112 },
  { "mint_cream", 245, 255, 250 },
  { "misty_rose", 255, 228, 225 },
  { "moccasin", 255, 228, 181 },
  { "navajo_white", 255, 222, 173 },
  { "navy", 0, 0, 128 },
  { "old_lace", 253, 245, 230 },
  { "olive", 128, 128, 0 },
  { "olive_drab", 107, 142, 35 },
  { "orange", 255, 165, 0 },
  { "orange_red", 255, 69, 0 },
  { "orchid", 218, 112, 214 },
  { "pale_goldenrod", 238, 232, 170 },
  { "pale_green", 152, 251, 152 },
  { "pale_turquoise", 175, 238, 238 },
  { "pale_violet_red", 219, 112, 147 },
  { "papaya_whip", 255, 239, 213 },
  { "peach_puff", 255, 218, 185 },
  { "peru", 205, 133, 63 },
  { "pink", 255, 192, 203 },
  { "plum", 221, 160, 221 },
  { "powder_blue", 176, 224, 230 },
  { "purple", 128, 0, 128 },
  { "rebecca_purple", 102, 51, 153 },
  { "red", 255, 0, 0 },
  { "rosy_brown", 188, 143, 143 },
  { "royal_blue", 65, 105, 225 },
  { "saddle_brown", 139, 69, 19 },
  { "salmon", 250, 128, 114 },
  { "sandy_brown", 244, 164, 96 },
  { "sea_green", 46, 139, 87 },
  { "seashell", 255, 245, 238 },
  { "sienna", 160, 82, 45 },
  { "silver", 192, 192, 192 },
  { "sky_blue", 135, 206, 235 },
  { "slate_blue", 106, 90, 205 },
  { "slate_gray", 112, 128, 144 },
  { "snow", 255, 250, 250 },
  { "spring_green", 0, 255, 127 },
  { "steel_blue", 70, 130, 180 },
  { "tan", 210, 180, 140 },
  { "teal", 0, 128, 128 },
  { "thistle", 216, 191, 216 },
  { "tomato", 255, 99, 71 },
  { "turquoise", 64, 224, 208 },
  { "violet", 238, 130, 238 },
  { "wheat", 245, 222, 179 },
  { "white", 255, 255, 255 },
  { "white_smoke", 245, 245, 245 },
  { "yellow", 255, 255, 0 },
  { "yellow_green", 154, 205, 50 },

  { "bright_black", 128, 128, 128 },
  { "bright_red", 255, 0, 0 },
  { "bright_green", 0, 255, 0 },
  { "bright_yellow", 255, 255, 0 },
  { "bright_blue", 0, 0, 255 },
  { "bright_magenta", 255, 0, 255 },
  { "bright_cyan", 0, 255, 255 },
  { "bright_white", 255, 255, 255 },
  { "grey", 128, 128, 128 },
  { "dark_grey", 169, 169, 169 },
  { "dim_grey", 105, 105, 105 },
  { "light_grey", 211, 211, 211 },
  { "slate_grey", 112, 128, 144 },
  { "light_slate_grey", 119, 136, 153 },
  { "dark_slate_grey", 47, 79, 79 },
}

local function pack(r, g, b)
  r = band(r, 0xFF)
  g = band(g, 0xFF)
  b = band(b, 0xFF)
  return bor(FLAG_RGB, lshift(r, 16), lshift(g, 8), b)
end

local M = {
  colors = {},
  named = {},
  count = #NAMES,
  FLAG_RGB = FLAG_RGB,
  Style = {
    bold = 0x01,
    dim = 0x02,
    italic = 0x04,
    underline = 0x08,
    blink = 0x10,
    reverse = 0x20,
    strike = 0x40,
  },
}

local hash_slots = {}
local hash_name = {}
local hash_color = {}
local hash_next = {}
local hash_len = {}

local bxor = bit.bxor

local function hash_bytes(str, start_i, end_i)
  local h = 2166136261
  for i = start_i, end_i do
    local b = str:byte(i) or 0
    if b >= 65 and b <= 90 then
      b = b + 32
    elseif b == 45 then
      b = 95
    end
    local x = bxor(h, b)
    local x_lo = band(x, 0xFFFF)
    local x_hi = band(rshift(x, 16), 0xFFFF)
    local lo = x_lo * 0x0193
    local hi = band(x_hi * 0x0193 + x_lo * 0x0100 + rshift(lo, 16), 0xFFFF)
    h = bor(lshift(hi, 16), band(lo, 0xFFFF))
  end
  return h
end

local function name_matches(str, start_i, end_i, name)
  local len = end_i - start_i + 1
  if len ~= #name then return false end
  for i = 1, len do
    local b = str:byte(start_i + i - 1)
    if b >= 65 and b <= 90 then
      b = b + 32
    elseif b == 45 then
      b = 95
    end
    if b ~= name:byte(i) then return false end
  end
  return true
end

local function lookup_bytes(str, start_i, end_i)
  if type(str) ~= "string" or not start_i or not end_i then return nil end
  if start_i < 1 then start_i = 1 end
  if end_i > #str then end_i = #str end
  if end_i < start_i then return nil end
  local h = hash_bytes(str, start_i, end_i)
  local start_idx = band(h, HASH_MASK) + 1
  local idx = start_idx
  while true do
    local slot = hash_slots[idx]
    if slot == nil or slot == 0 then return nil end
    local name = hash_name[slot]
    if #name == end_i - start_i + 1
      and name_matches(str, start_i, end_i, name) then
      return hash_color[slot]
    end
    idx = idx + 1
    if idx > HASH_SIZE then idx = 1 end
    if idx == start_idx then return nil end
  end
end

local function lookup_name(name)
  if type(name) ~= "string" then return nil end
  return lookup_bytes(name, 1, #name)
end

local MAX_PACKED = 0x03FFFFFF

local function hex_digit(b)
  if b == nil then return nil end
  if b >= 48 and b <= 57 then return b - 48 end
  if b >= 65 and b <= 70 then return b - 55 end
  if b >= 97 and b <= 102 then return b - 87 end
  return nil
end

-- "#rgb" or "#rrggbb" as a packed color, else nil.
local function parse_hex(text)
  local size = #text
  if size ~= 7 and size ~= 4 then return nil end
  local value = 0
  for i = 2, size do
    local digit = hex_digit(text:byte(i))
    if digit == nil then return nil end
    value = value * 16 + digit
    if size == 4 then value = value * 16 + digit end
  end
  return FLAG_RGB + value
end

-- Resolves a palette name, "default", "#rrggbb", "#rgb" or a packed color. Returns nil for anything else.
local function resolve(color)
  if type(color) == "number" then
    if color >= 0 and color <= MAX_PACKED and color == math.floor(color) then return color end
  elseif type(color) == "string" then
    if color == "default" then return 0 end
    local named = M.colors[color]
    if named then return named end
    if color:byte(1) == 35 then return parse_hex(color) end
    return lookup_name(color)
  end
  return nil
end

local function install(Color, Style)
  if type(Color) == "table" then
    for i = 1, #M.named do
      local entry = M.named[i]
      Color[entry.name] = entry.color
    end
    Color.palette = M
  end
  if type(Style) == "table" then
    Style.bold = Style.BOLD
    Style.dim = Style.DIM
    Style.italic = Style.ITALIC
    Style.underline = Style.UNDERLINE
    Style.blink = Style.BLINK
    Style.reverse = Style.REVERSE
    Style.strike = Style.STRIKETHROUGH
  end
  return M
end

for i = 1, #NAMES do
  local entry = NAMES[i]
  local name = entry[1]
  local packed = pack(entry[2], entry[3], entry[4])
  M.colors[name] = packed
  M[name] = packed
  M.named[i] = { name = name, color = packed }
end

for i = 1, HASH_SIZE do
  hash_slots[i] = 0
end

for i = 1, #NAMES do
  local name = NAMES[i][1]
  local h = hash_bytes(name, 1, #name)
  local idx = band(h, HASH_MASK) + 1
  while hash_slots[idx] ~= 0 do
    idx = idx + 1
    if idx > HASH_SIZE then idx = 1 end
  end
  hash_slots[idx] = i
  hash_name[i] = name
  hash_color[i] = M.colors[name]
  hash_len[i] = #name
end

M.bold = 0x01
M.dim = 0x02
M.italic = 0x04
M.underline = 0x08
M.blink = 0x10
M.reverse = 0x20
M.strike = 0x40
M.lookup = lookup_name
M.resolve = resolve
M.lookup_bytes = lookup_bytes
M.install = install
M.pack = pack

local loaded_cell = package.loaded["cursed.core.cell"]
if type(loaded_cell) == "table" and loaded_cell.Color and loaded_cell.Style then
  install(loaded_cell.Color, loaded_cell.Style)
end

return M
