local ffi = require("ffi")
local bit = require("bit")
local band, bor, bnot = bit.band, bit.bor, bit.bnot
local lshift, rshift = bit.lshift, bit.rshift

local ok_cdef, cdef_err = pcall(ffi.cdef, [[
typedef struct Cell {
  unsigned char ch[8];
  unsigned char ch_len;
  unsigned char width;
  unsigned short attrs;
  unsigned int fg;
  unsigned int bg;
} Cell;
]])
if not ok_cdef and not tostring(cdef_err):match("redefine") then
  error(cdef_err, 0)
end

local CELL_SIZE = ffi.sizeof("Cell")

local function assert_abi()
  assert(CELL_SIZE == 20, string.format("ABI mismatch: sizeof(Cell) = %d, expected 20", CELL_SIZE))
  assert(ffi.offsetof("Cell", "ch") == 0, "ABI mismatch: offsetof(Cell, ch)")
  assert(ffi.offsetof("Cell", "ch_len") == 8, "ABI mismatch: offsetof(Cell, ch_len)")
  assert(ffi.offsetof("Cell", "width") == 9, "ABI mismatch: offsetof(Cell, width)")
  assert(ffi.offsetof("Cell", "attrs") == 10, "ABI mismatch: offsetof(Cell, attrs)")
  assert(ffi.offsetof("Cell", "fg") == 12, "ABI mismatch: offsetof(Cell, fg)")
  assert(ffi.offsetof("Cell", "bg") == 16, "ABI mismatch: offsetof(Cell, bg)")
  return true
end

assert_abi()

local function clamp255(value)
  value = math.floor(tonumber(value) or 0)
  if value < 0 then return 0 end
  if value > 255 then return 255 end
  return value
end

local Color = {
  DEFAULT = 0,
  FLAG_256 = 0x01000000,
  FLAG_RGB = 0x02000000,
  VALUE_MASK = 0x00FFFFFF,
}

function Color.default()
  return 0
end

function Color.rgb(r, g, b)
  local rr = clamp255(r)
  local gg = clamp255(g)
  local bb = clamp255(b)
  return bor(Color.FLAG_RGB, lshift(rr, 16), lshift(gg, 8), bb)
end

function Color.ansi256(idx)
  return bor(Color.FLAG_256, band(clamp255(idx), 0xFF))
end

Color.ansi16 = Color.ansi256

function Color.is_default(color)
  return color == 0
end

function Color.is_rgb(color)
  return band(color, Color.FLAG_RGB) ~= 0
end

function Color.is_ansi256(color)
  return band(color, Color.FLAG_256) ~= 0
end

function Color.kind(color)
  if color == 0 then return "default" end
  if band(color, Color.FLAG_RGB) ~= 0 then return "rgb" end
  if band(color, Color.FLAG_256) ~= 0 then return "ansi256" end
  return "unknown"
end

function Color.components(color)
  if color == 0 then return 0, 0, 0 end
  if band(color, Color.FLAG_RGB) ~= 0 then
    return band(rshift(color, 16), 0xFF), band(rshift(color, 8), 0xFF), band(color, 0xFF)
  end
  if band(color, Color.FLAG_256) ~= 0 then
    return band(color, 0xFF)
  end
  return 0, 0, 0
end

local ANSI16_RGB = {
  { 0, 0, 0 }, { 128, 0, 0 }, { 0, 128, 0 }, { 128, 128, 0 },
  { 0, 0, 128 }, { 128, 0, 128 }, { 0, 128, 128 }, { 192, 192, 192 },
  { 128, 128, 128 }, { 255, 0, 0 }, { 0, 255, 0 }, { 255, 255, 0 },
  { 0, 0, 255 }, { 255, 0, 255 }, { 0, 255, 255 }, { 255, 255, 255 },
}
local CUBE_LEVELS = { 0, 95, 135, 175, 215, 255 }

function Color.ansi256_rgb(idx)
  local index = clamp255(idx)
  if index < 16 then
    local entry = ANSI16_RGB[index + 1]
    return entry[1], entry[2], entry[3]
  elseif index < 232 then
    local n = index - 16
    local ri = math.floor(n / 36)
    local gi = math.floor((n % 36) / 6)
    local bi = n % 6
    return CUBE_LEVELS[ri + 1], CUBE_LEVELS[gi + 1], CUBE_LEVELS[bi + 1]
  end
  local gray = 8 + (index - 232) * 10
  return gray, gray, gray
end

function Color.ansi16_rgb(idx)
  local index = math.floor(tonumber(idx) or 0)
  if index < 0 then index = 0 elseif index > 15 then index = 15 end
  local entry = ANSI16_RGB[index + 1]
  return entry[1], entry[2], entry[3]
end

function Color.to_ansi256(packed)
  if packed == 0 then return 0 end
  if band(packed, Color.FLAG_256) ~= 0 then
    return band(packed, 0xFF)
  end
  if band(packed, Color.FLAG_RGB) == 0 then return 0 end
  local r = band(rshift(packed, 16), 0xFF)
  local g = band(rshift(packed, 8), 0xFF)
  local b = band(packed, 0xFF)

  local ri, gi, bi = 0, 0, 0
  local rd, gd, bd = 1e9, 1e9, 1e9
  for i = 0, 5 do
    local level = CUBE_LEVELS[i + 1]
    local dr = r - level
    local dist = dr * dr
    if dist < rd then rd = dist; ri = i end
    local dg = g - level
    dist = dg * dg
    if dist < gd then gd = dist; gi = i end
    local db = b - level
    dist = db * db
    if dist < bd then bd = dist; bi = i end
  end
  local cube_index = 16 + ri * 36 + gi * 6 + bi
  local cube_dist = rd + gd + bd

  local gray_k = math.floor((r + g + b - 9) / 30)
  if gray_k < 0 then gray_k = 0 elseif gray_k > 23 then gray_k = 23 end
  local gray_val = 8 + gray_k * 10
  local dr = r - gray_val
  local dg = g - gray_val
  local db = b - gray_val
  local gray_dist = dr * dr + dg * dg + db * db
  if gray_dist < cube_dist then
    return 232 + gray_k
  end
  return cube_index
end

function Color.to_ansi16(packed)
  if packed == 0 then return 0 end
  local r, g, b
  if band(packed, Color.FLAG_RGB) ~= 0 then
    r = band(rshift(packed, 16), 0xFF)
    g = band(rshift(packed, 8), 0xFF)
    b = band(packed, 0xFF)
  elseif band(packed, Color.FLAG_256) ~= 0 then
    local idx = band(packed, 0xFF)
    if idx < 16 then return idx end
    r, g, b = Color.ansi256_rgb(idx)
  else
    return 0
  end
  local best = 0
  local best_dist = 1e9
  for i = 0, 15 do
    local entry = ANSI16_RGB[i + 1]
    local dr = r - entry[1]
    local dg = g - entry[2]
    local db = b - entry[3]
    local dist = dr * dr + dg * dg + db * db
    if dist < best_dist then
      best_dist = dist
      best = i
    end
  end
  return best
end

function Color.downgrade(packed, system)
  if packed == 0 then return 0 end
  if system == "truecolor" then return packed end
  if system == "256" then
    if band(packed, Color.FLAG_RGB) == 0 then return packed end
    return Color.ansi256(Color.to_ansi256(packed))
  end
  if system == "16" then
    if band(packed, Color.FLAG_256) ~= 0
      and band(packed, 0xFF) < 16 then
      return Color.ansi256(band(packed, 0xFF))
    end
    return Color.ansi256(Color.to_ansi16(packed))
  end
  return nil
end

local Style = {
  NONE = 0,
  BOLD = 0x01,
  DIM = 0x02,
  ITALIC = 0x04,
  UNDERLINE = 0x08,
  BLINK = 0x10,
  REVERSE = 0x20,
  STRIKETHROUGH = 0x40,
}

local ATTR_NAMES = {
  bold = Style.BOLD,
  dim = Style.DIM,
  faint = Style.DIM,
  italic = Style.ITALIC,
  underline = Style.UNDERLINE,
  blink = Style.BLINK,
  reverse = Style.REVERSE,
  inverse = Style.REVERSE,
  strikethrough = Style.STRIKETHROUGH,
  strike = Style.STRIKETHROUGH,
}

local function apply_attr(mask, value)
  if type(value) == "number" then
    return bor(mask, band(value, 0xFFFF))
  elseif type(value) == "string" then
    local bit_value = ATTR_NAMES[string.lower(value)]
    if not bit_value then
      error("unknown style attr: " .. value, 3)
    end
    return bor(mask, bit_value)
  elseif value == true then
    return mask
  end
  return mask
end

function Style.attrs(...)
  local count = select("#", ...)
  local mask = 0
  if count == 1 and type((...)) == "table" then
    local list = (...)
    for i = 1, #list do
      mask = apply_attr(mask, list[i])
    end
    return mask
  end
  for i = 1, count do
    mask = apply_attr(mask, select(i, ...))
  end
  return mask
end

Style.attr = Style.attrs

function Style.has(attrs, bitmask)
  return band(attrs, bitmask) ~= 0
end

local ZERO_WIDTH_RANGES = {
  { 0x0300, 0x036F },
  { 0x0483, 0x0489 },
  { 0x0591, 0x05BD },
  { 0x05BF, 0x05BF },
  { 0x05C1, 0x05C2 },
  { 0x05C4, 0x05C5 },
  { 0x05C7, 0x05C7 },
  { 0x0610, 0x061A },
  { 0x064B, 0x065F },
  { 0x0670, 0x0670 },
  { 0x06D6, 0x06DC },
  { 0x06DF, 0x06E4 },
  { 0x06E7, 0x06E8 },
  { 0x06EA, 0x06ED },
  { 0x0711, 0x0711 },
  { 0x0730, 0x074A },
  { 0x07A6, 0x07B0 },
  { 0x07EB, 0x07F3 },
  { 0x0816, 0x0819 },
  { 0x081B, 0x0823 },
  { 0x0825, 0x0827 },
  { 0x0829, 0x082D },
  { 0x0859, 0x085B },
  { 0x08D3, 0x08E1 },
  { 0x08E3, 0x0902 },
  { 0x093A, 0x093A },
  { 0x093C, 0x093C },
  { 0x0941, 0x0948 },
  { 0x094D, 0x094D },
  { 0x0951, 0x0957 },
  { 0x0962, 0x0963 },
  { 0x0981, 0x0981 },
  { 0x09BC, 0x09BC },
  { 0x09C1, 0x09C4 },
  { 0x09CD, 0x09CD },
  { 0x09E2, 0x09E3 },
  { 0x0A01, 0x0A02 },
  { 0x0A3C, 0x0A3C },
  { 0x0A41, 0x0A42 },
  { 0x0A47, 0x0A48 },
  { 0x0A4B, 0x0A4D },
  { 0x0A51, 0x0A51 },
  { 0x0A70, 0x0A71 },
  { 0x0A75, 0x0A75 },
  { 0x0A81, 0x0A82 },
  { 0x0ABC, 0x0ABC },
  { 0x0AC1, 0x0AC5 },
  { 0x0AC7, 0x0AC8 },
  { 0x0ACD, 0x0ACD },
  { 0x0AE2, 0x0AE3 },
  { 0x0B01, 0x0B01 },
  { 0x0B3C, 0x0B3C },
  { 0x0B3F, 0x0B3F },
  { 0x0B41, 0x0B44 },
  { 0x0B4D, 0x0B4D },
  { 0x0B56, 0x0B56 },
  { 0x0B62, 0x0B63 },
  { 0x0B82, 0x0B82 },
  { 0x0BC0, 0x0BC0 },
  { 0x0BCD, 0x0BCD },
  { 0x0C00, 0x0C00 },
  { 0x0C3E, 0x0C40 },
  { 0x0C46, 0x0C48 },
  { 0x0C4A, 0x0C4D },
  { 0x0C55, 0x0C56 },
  { 0x0C62, 0x0C63 },
  { 0x0C81, 0x0C81 },
  { 0x0CBC, 0x0CBC },
  { 0x0CBF, 0x0CBF },
  { 0x0CC6, 0x0CC6 },
  { 0x0CCC, 0x0CCD },
  { 0x0CE2, 0x0CE3 },
  { 0x0D01, 0x0D01 },
  { 0x0D41, 0x0D44 },
  { 0x0D4D, 0x0D4D },
  { 0x0D62, 0x0D63 },
  { 0x0DCA, 0x0DCA },
  { 0x0DD2, 0x0DD4 },
  { 0x0DD6, 0x0DD6 },
  { 0x0E31, 0x0E31 },
  { 0x0E34, 0x0E3A },
  { 0x0E47, 0x0E4E },
  { 0x0EB1, 0x0EB1 },
  { 0x0EB4, 0x0EB9 },
  { 0x0EBB, 0x0EBC },
  { 0x0EC8, 0x0ECD },
  { 0x0F18, 0x0F19 },
  { 0x0F35, 0x0F35 },
  { 0x0F37, 0x0F37 },
  { 0x0F39, 0x0F39 },
  { 0x0F71, 0x0F7E },
  { 0x0F80, 0x0F84 },
  { 0x0F86, 0x0F87 },
  { 0x0F8D, 0x0F97 },
  { 0x0F99, 0x0FBC },
  { 0x0FC6, 0x0FC6 },
  { 0x102D, 0x1030 },
  { 0x1032, 0x1037 },
  { 0x1039, 0x103A },
  { 0x103D, 0x103E },
  { 0x1058, 0x1059 },
  { 0x105E, 0x1060 },
  { 0x1071, 0x1074 },
  { 0x1082, 0x1082 },
  { 0x1085, 0x1086 },
  { 0x108D, 0x108D },
  { 0x109D, 0x109D },
  { 0x135D, 0x135F },
  { 0x1712, 0x1714 },
  { 0x1732, 0x1734 },
  { 0x1752, 0x1753 },
  { 0x1772, 0x1773 },
  { 0x17B4, 0x17B5 },
  { 0x17B7, 0x17BD },
  { 0x17C6, 0x17C6 },
  { 0x17C9, 0x17D3 },
  { 0x17DD, 0x17DD },
  { 0x180B, 0x180E },
  { 0x1885, 0x1886 },
  { 0x18A9, 0x18A9 },
  { 0x1920, 0x1922 },
  { 0x1927, 0x1928 },
  { 0x1932, 0x1932 },
  { 0x1939, 0x193B },
  { 0x1A17, 0x1A18 },
  { 0x1A1B, 0x1A1B },
  { 0x1A56, 0x1A56 },
  { 0x1A58, 0x1A5E },
  { 0x1A60, 0x1A60 },
  { 0x1A62, 0x1A62 },
  { 0x1A65, 0x1A6C },
  { 0x1A73, 0x1A7C },
  { 0x1A7F, 0x1A7F },
  { 0x1AB0, 0x1AFF },
  { 0x1B00, 0x1B03 },
  { 0x1B34, 0x1B34 },
  { 0x1B36, 0x1B3A },
  { 0x1B3C, 0x1B3C },
  { 0x1B42, 0x1B42 },
  { 0x1B6B, 0x1B73 },
  { 0x1B80, 0x1B81 },
  { 0x1BA2, 0x1BA5 },
  { 0x1BA8, 0x1BA9 },
  { 0x1BAB, 0x1BAD },
  { 0x1BE6, 0x1BE6 },
  { 0x1BE8, 0x1BE9 },
  { 0x1BED, 0x1BED },
  { 0x1BEF, 0x1BF1 },
  { 0x1C2C, 0x1C33 },
  { 0x1C36, 0x1C37 },
  { 0x1CD0, 0x1CD2 },
  { 0x1CD4, 0x1CE0 },
  { 0x1CE2, 0x1CE8 },
  { 0x1CED, 0x1CED },
  { 0x1CF4, 0x1CF4 },
  { 0x1CF8, 0x1CF9 },
  { 0x1DC0, 0x1DFF },
  { 0x200B, 0x200F },
  { 0x202A, 0x202E },
  { 0x2060, 0x206F },
  { 0x20D0, 0x20FF },
  { 0x2CEF, 0x2CF1 },
  { 0x2D7F, 0x2D7F },
  { 0x2DE0, 0x2DFF },
  { 0x302A, 0x302D },
  { 0x3099, 0x309A },
  { 0xA66F, 0xA672 },
  { 0xA674, 0xA67D },
  { 0xA69E, 0xA69F },
  { 0xA6F0, 0xA6F1 },
  { 0xA802, 0xA802 },
  { 0xA806, 0xA806 },
  { 0xA80B, 0xA80B },
  { 0xA825, 0xA826 },
  { 0xA8C4, 0xA8C5 },
  { 0xA8E0, 0xA8F1 },
  { 0xA926, 0xA92D },
  { 0xA947, 0xA951 },
  { 0xA980, 0xA982 },
  { 0xA9B3, 0xA9B3 },
  { 0xA9B6, 0xA9B9 },
  { 0xA9BC, 0xA9BD },
  { 0xA9E5, 0xA9E5 },
  { 0xAA29, 0xAA2E },
  { 0xAA31, 0xAA32 },
  { 0xAA35, 0xAA36 },
  { 0xAA43, 0xAA43 },
  { 0xAA4C, 0xAA4C },
  { 0xAA7C, 0xAA7C },
  { 0xAAB0, 0xAAB0 },
  { 0xAAB2, 0xAAB4 },
  { 0xAAB7, 0xAAB8 },
  { 0xAABE, 0xAABF },
  { 0xAAC1, 0xAAC1 },
  { 0xAAEC, 0xAAED },
  { 0xAAF6, 0xAAF6 },
  { 0xABE5, 0xABE5 },
  { 0xABE8, 0xABE8 },
  { 0xABED, 0xABED },
  { 0xFB1E, 0xFB1E },
  { 0xFE00, 0xFE0F },
  { 0xFE20, 0xFE2F },
  { 0xFEFF, 0xFEFF },
  { 0x101FD, 0x101FD },
  { 0x102E0, 0x102E0 },
  { 0x10376, 0x1037A },
  { 0x10A01, 0x10A03 },
  { 0x10A05, 0x10A06 },
  { 0x10A0C, 0x10A0F },
  { 0x10A38, 0x10A3A },
  { 0x10A3F, 0x10A3F },
  { 0x10AE5, 0x10AE6 },
  { 0x11001, 0x11001 },
  { 0x11038, 0x11046 },
  { 0x1107F, 0x11081 },
  { 0x110B3, 0x110B6 },
  { 0x110B9, 0x110BA },
  { 0x11100, 0x11102 },
  { 0x11127, 0x1112B },
  { 0x1112D, 0x11134 },
  { 0x11173, 0x11173 },
  { 0x11180, 0x11181 },
  { 0x111B6, 0x111BE },
  { 0x111CA, 0x111CC },
  { 0x1122F, 0x11231 },
  { 0x11234, 0x11234 },
  { 0x11236, 0x11237 },
  { 0x1123E, 0x1123E },
  { 0x112DF, 0x112DF },
  { 0x112E3, 0x112EA },
  { 0x11300, 0x11301 },
  { 0x1133C, 0x1133C },
  { 0x11340, 0x11340 },
  { 0x11366, 0x1136C },
  { 0x11370, 0x11374 },
  { 0x11438, 0x1143F },
  { 0x11442, 0x11444 },
  { 0x11446, 0x11446 },
  { 0x114B3, 0x114B8 },
  { 0x114BA, 0x114BA },
  { 0x114BF, 0x114C0 },
  { 0x114C2, 0x114C3 },
  { 0x115B2, 0x115B5 },
  { 0x115BC, 0x115BD },
  { 0x115BF, 0x115C0 },
  { 0x115DC, 0x115DD },
  { 0x11633, 0x1163A },
  { 0x1163D, 0x1163D },
  { 0x1163F, 0x11640 },
  { 0x116AB, 0x116AB },
  { 0x116AD, 0x116AD },
  { 0x116B0, 0x116B5 },
  { 0x116B7, 0x116B7 },
  { 0x1171D, 0x1171F },
  { 0x11722, 0x11725 },
  { 0x11727, 0x1172B },
  { 0x1182F, 0x11837 },
  { 0x11839, 0x1183A },
  { 0x1193B, 0x1193C },
  { 0x1193E, 0x1193E },
  { 0x11943, 0x11943 },
  { 0x119D4, 0x119D7 },
  { 0x119DA, 0x119DB },
  { 0x119E0, 0x119E0 },
  { 0x11A01, 0x11A0A },
  { 0x11A33, 0x11A38 },
  { 0x11A3B, 0x11A3E },
  { 0x11A47, 0x11A47 },
  { 0x11A51, 0x11A56 },
  { 0x11A59, 0x11A5B },
  { 0x11A8A, 0x11A96 },
  { 0x11A98, 0x11A99 },
  { 0x11C30, 0x11C36 },
  { 0x11C38, 0x11C3D },
  { 0x11C3F, 0x11C3F },
  { 0x11C92, 0x11CA7 },
  { 0x11CAA, 0x11CB0 },
  { 0x11CB2, 0x11CB3 },
  { 0x11CB5, 0x11CB6 },
  { 0x11D31, 0x11D36 },
  { 0x11D3A, 0x11D3A },
  { 0x11D3C, 0x11D3D },
  { 0x11D3F, 0x11D45 },
  { 0x11D47, 0x11D47 },
  { 0x11D90, 0x11D91 },
  { 0x11D95, 0x11D95 },
  { 0x11D97, 0x11D97 },
  { 0x11EF3, 0x11EF4 },
  { 0x16AF0, 0x16AF4 },
  { 0x16B30, 0x16B36 },
  { 0x16F4F, 0x16F4F },
  { 0x16F8F, 0x16F92 },
  { 0x1BC9D, 0x1BC9E },
  { 0x1D167, 0x1D169 },
  { 0x1D17B, 0x1D182 },
  { 0x1D185, 0x1D18B },
  { 0x1D1AA, 0x1D1AD },
  { 0x1D242, 0x1D244 },
  { 0x1DA00, 0x1DA36 },
  { 0x1DA3B, 0x1DA6C },
  { 0x1DA75, 0x1DA75 },
  { 0x1DA84, 0x1DA84 },
  { 0x1DA9B, 0x1DA9F },
  { 0x1DAA1, 0x1DAAF },
  { 0x1E000, 0x1E006 },
  { 0x1E008, 0x1E018 },
  { 0x1E01B, 0x1E021 },
  { 0x1E023, 0x1E024 },
  { 0x1E026, 0x1E02A },
  { 0x1E130, 0x1E136 },
  { 0x1E2EC, 0x1E2EF },
  { 0x1E8D0, 0x1E8D6 },
  { 0x1E944, 0x1E94A },
  { 0xE0100, 0xE01EF },
  { 0x1F3FB, 0x1F3FF },
  { 0x0600, 0x0605 },
  { 0x061C, 0x061C },
  { 0x06DD, 0x06DD },
  { 0x070F, 0x070F },
  { 0x07FD, 0x07FD },
  { 0x0890, 0x0891 },
  { 0x0898, 0x089F },
  { 0x08CA, 0x08D2 },
  { 0x08E2, 0x08E2 },
  { 0x09FE, 0x09FE },
  { 0x0AFA, 0x0AFF },
  { 0x0B55, 0x0B55 },
  { 0x0C04, 0x0C04 },
  { 0x0C3C, 0x0C3C },
  { 0x0D00, 0x0D00 },
  { 0x0D3B, 0x0D3C },
  { 0x0D81, 0x0D81 },
  { 0x0EBA, 0x0EBA },
  { 0x0ECE, 0x0ECE },
  { 0x1160, 0x11FF },
  { 0x180F, 0x180F },
  { 0xA82C, 0xA82C },
  { 0xA8FF, 0xA8FF },
  { 0xD7B0, 0xD7FF },
  { 0xFFF9, 0xFFFB },
  { 0x10D24, 0x10D27 },
  { 0x10EAB, 0x10EAC },
  { 0x10EFD, 0x10EFF },
  { 0x10F46, 0x10F50 },
  { 0x10F82, 0x10F85 },
  { 0x11070, 0x11070 },
  { 0x11073, 0x11074 },
  { 0x110BD, 0x110BD },
  { 0x110C2, 0x110C2 },
  { 0x110CD, 0x110CD },
  { 0x111C9, 0x111C9 },
  { 0x111CF, 0x111CF },
  { 0x11241, 0x11241 },
  { 0x1133B, 0x1133B },
  { 0x1145E, 0x1145E },
  { 0x11F00, 0x11F01 },
  { 0x11F36, 0x11F3A },
  { 0x11F40, 0x11F40 },
  { 0x11F42, 0x11F42 },
  { 0x13430, 0x13440 },
  { 0x13447, 0x13455 },
  { 0x16FE4, 0x16FE4 },
  { 0x1BCA0, 0x1BCA3 },
  { 0x1CF00, 0x1CF2D },
  { 0x1CF30, 0x1CF46 },
  { 0x1D173, 0x1D17A },
  { 0x1E08F, 0x1E08F },
  { 0x1E2AE, 0x1E2AE },
  { 0x1E4EC, 0x1E4EF },
  { 0xE0001, 0xE0001 },
  { 0xE0020, 0xE007F },
}

local WIDE_RANGES = {
  { 0x1100, 0x115F },
  { 0x231A, 0x231B },
  { 0x2329, 0x232A },
  { 0x23E9, 0x23EC },
  { 0x23F0, 0x23F0 },
  { 0x23F3, 0x23F3 },
  { 0x25FD, 0x25FE },
  { 0x2614, 0x2615 },
  { 0x2648, 0x2653 },
  { 0x267F, 0x267F },
  { 0x2693, 0x2693 },
  { 0x26A1, 0x26A1 },
  { 0x26AA, 0x26AB },
  { 0x26BD, 0x26BE },
  { 0x26C4, 0x26C5 },
  { 0x26CE, 0x26CE },
  { 0x26D4, 0x26D4 },
  { 0x26EA, 0x26EA },
  { 0x26F2, 0x26F3 },
  { 0x26F5, 0x26F5 },
  { 0x26FA, 0x26FA },
  { 0x26FD, 0x26FD },
  { 0x2705, 0x2705 },
  { 0x270A, 0x270B },
  { 0x2728, 0x2728 },
  { 0x274C, 0x274C },
  { 0x274E, 0x274E },
  { 0x2753, 0x2755 },
  { 0x2757, 0x2757 },
  { 0x2795, 0x2797 },
  { 0x27B0, 0x27B0 },
  { 0x27BF, 0x27BF },
  { 0x2B1B, 0x2B1C },
  { 0x2B50, 0x2B50 },
  { 0x2B55, 0x2B55 },
  { 0x2E80, 0x303E },
  { 0x3041, 0x33FF },
  { 0x3400, 0x4DBF },
  { 0x4E00, 0x9FFF },
  { 0xA000, 0xA4CF },
  { 0xA960, 0xA97F },
  { 0xAC00, 0xD7A3 },
  { 0xF900, 0xFAFF },
  { 0xFE10, 0xFE19 },
  { 0xFE30, 0xFE6F },
  { 0xFF00, 0xFF60 },
  { 0xFFE0, 0xFFE6 },
  { 0x16FE0, 0x16FE4 },
  { 0x17000, 0x187FF },
  { 0x18800, 0x18AFF },
  { 0x1B000, 0x1B2FF },
  { 0x1F004, 0x1F004 },
  { 0x1F0CF, 0x1F0CF },
  { 0x1F18E, 0x1F18E },
  { 0x1F191, 0x1F19A },
  { 0x1F200, 0x1F251 },
  { 0x1F260, 0x1F265 },
  { 0x1F300, 0x1FAFF },
  { 0x18B00, 0x18CD5 },
  { 0x18D00, 0x18D08 },
  { 0x1AFF0, 0x1AFF3 },
  { 0x1AFF5, 0x1AFFB },
  { 0x1AFFD, 0x1AFFE },
  { 0x20000, 0x3FFFD },
}

local function build_range_arrays(ranges)
  local sorted = {}
  for i = 1, #ranges do
    local r = ranges[i]
    sorted[i] = { r[1], r[2] }
  end
  table.sort(sorted, function(a, b)
    if a[1] == b[1] then return a[2] < b[2] end
    return a[1] < b[1]
  end)
  local merged = {}
  for i = 1, #sorted do
    local cur = sorted[i]
    local n = #merged
    if n > 0 and cur[1] <= merged[n][2] + 1 then
      if cur[2] > merged[n][2] then
        merged[n][2] = cur[2]
      end
    else
      merged[n + 1] = { cur[1], cur[2] }
    end
  end
  local count = #merged
  local lo_arr = ffi.new("uint32_t[?]", count > 0 and count or 1)
  local hi_arr = ffi.new("uint32_t[?]", count > 0 and count or 1)
  for i = 1, count do
    lo_arr[i - 1] = merged[i][1]
    hi_arr[i - 1] = merged[i][2]
  end
  return lo_arr, hi_arr, count
end

local ZERO_LO, ZERO_HI, ZERO_COUNT = build_range_arrays(ZERO_WIDTH_RANGES)
local WIDE_LO, WIDE_HI, WIDE_COUNT = build_range_arrays(WIDE_RANGES)

local function in_ranges_bin(cp, lo_arr, hi_arr, count)
  local low = 0
  local high = count - 1
  while low <= high do
    local mid = rshift(low + high, 1)
    local lo = lo_arr[mid]
    if cp < lo then
      high = mid - 1
    elseif cp > hi_arr[mid] then
      low = mid + 1
    else
      return true
    end
  end
  return false
end

-- The widths of the first two planes, which have nearly every character in use. Looking
-- them up is many times faster than searching the ranges.
local PLANES_END = 0x20000
local WIDTHS = ffi.new("uint8_t[?]", PLANES_END)
ffi.fill(WIDTHS, PLANES_END, 1)

local function set_widths(lo_arr, hi_arr, count, width)
  for i = 0, count - 1 do
    local lo, hi = lo_arr[i], hi_arr[i]
    if hi >= PLANES_END then hi = PLANES_END - 1 end
    if lo <= hi then ffi.fill(WIDTHS + lo, hi - lo + 1, width) end
  end
end
set_widths(WIDE_LO, WIDE_HI, WIDE_COUNT, 2)
set_widths(ZERO_LO, ZERO_HI, ZERO_COUNT, 0)
-- Below U+0300 only controls and the soft hyphen have no width.
ffi.fill(WIDTHS, 0x300, 1)
ffi.fill(WIDTHS, 0x20, 0)
ffi.fill(WIDTHS + 0x7F, 0xA0 - 0x7F, 0)
WIDTHS[0xAD] = 0

local function decode_utf8(str, index)
  local i = index or 1
  local b1 = str:byte(i)
  if not b1 then return nil, i end
  if b1 < 0x80 then return b1, i + 1 end

  if b1 >= 0xC2 and b1 <= 0xDF then
    local b2 = str:byte(i + 1)
    if not b2 or band(b2, 0xC0) ~= 0x80 then
      return 0xFFFD, i + 1
    end
    return bor(lshift(band(b1, 0x1F), 6), band(b2, 0x3F)), i + 2
  end

  if b1 >= 0xE0 and b1 <= 0xEF then
    local b2 = str:byte(i + 1)
    local b3 = str:byte(i + 2)
    if not b2 or not b3 or band(b2, 0xC0) ~= 0x80 or band(b3, 0xC0) ~= 0x80 then
      return 0xFFFD, i + 1
    end
    local cp = bor(
      lshift(band(b1, 0x0F), 12),
      lshift(band(b2, 0x3F), 6),
      band(b3, 0x3F)
    )
    if cp < 0x800 or (cp >= 0xD800 and cp <= 0xDFFF) then
      return 0xFFFD, i + 1
    end
    return cp, i + 3
  end

  if b1 >= 0xF0 and b1 <= 0xF4 then
    local b2 = str:byte(i + 1)
    local b3 = str:byte(i + 2)
    local b4 = str:byte(i + 3)
    if not b2 or not b3 or not b4
      or band(b2, 0xC0) ~= 0x80
      or band(b3, 0xC0) ~= 0x80
      or band(b4, 0xC0) ~= 0x80 then
      return 0xFFFD, i + 1
    end
    local cp = bor(
      lshift(band(b1, 0x07), 18),
      lshift(band(b2, 0x3F), 12),
      lshift(band(b3, 0x3F), 6),
      band(b4, 0x3F)
    )
    if cp < 0x10000 or cp > 0x10FFFF then
      return 0xFFFD, i + 1
    end
    return cp, i + 4
  end

  if b1 >= 0x80 and b1 <= 0x9F then
    -- C1 control byte (U+0080..U+009F): report the codepoint so char_width
    -- returns 0 and callers strip it, instead of emitting a U+FFFD glyph.
    return b1, i + 1
  end

  return 0xFFFD, i + 1
end

local function is_combining(cp)
  if not cp or cp < 0x0300 then return false end
  if cp < PLANES_END then return WIDTHS[cp] == 0 end
  return in_ranges_bin(cp, ZERO_LO, ZERO_HI, ZERO_COUNT)
end

local function char_width(cp)
  if not cp or cp < 0 then return 0 end
  if cp < PLANES_END then return WIDTHS[cp] end
  if in_ranges_bin(cp, ZERO_LO, ZERO_HI, ZERO_COUNT) then return 0 end
  if in_ranges_bin(cp, WIDE_LO, WIDE_HI, WIDE_COUNT) then return 2 end
  return 1
end

local function string_width(str)
  if not str or #str == 0 then return 0 end
  local width = 0
  local i = 1
  local len = #str
  -- One or two characters stay out of the loop, which LuaJIT would blacklist: see
  -- aa_line_loop in raster_canvas.lua.
  local cp1, second = decode_utf8(str, 1)
  if second > len then return char_width(cp1) end
  local cp2, third = decode_utf8(str, second)
  if third > len then return char_width(cp1) + char_width(cp2) end
  while i <= len do
    local cp, next_i = decode_utf8(str, i)
    if not cp then break end
    if not next_i or next_i <= i then next_i = i + 1 end
    width = width + char_width(cp)
    i = next_i
  end
  return width
end

local Cell = {
  ffi = ffi,
  bit = bit,
  Cell = ffi.typeof("Cell"),
  CELL_SIZE = CELL_SIZE,
  MAX_GLYPH_BYTES = 8,
  Color = Color,
  Style = Style,
  ColorValue = Color,
  StyleAttrs = Style,
  decode_utf8 = decode_utf8,
  char_width = char_width,
  string_width = string_width,
  is_combining = is_combining,
  assert_abi = assert_abi,
}

for name, value in pairs(Style) do
  if type(value) == "number" then
    Cell["ATTR_" .. name] = value
  end
end
Cell.ATTR_BOLD = Style.BOLD
Cell.ATTR_DIM = Style.DIM
Cell.ATTR_ITALIC = Style.ITALIC
Cell.ATTR_UNDERLINE = Style.UNDERLINE
Cell.ATTR_BLINK = Style.BLINK
Cell.ATTR_REVERSE = Style.REVERSE
Cell.ATTR_STRIKETHROUGH = Style.STRIKETHROUGH

local palette = require("cursed.core.palette")
palette.install(Color, Style)
Cell.palette = palette

return Cell
