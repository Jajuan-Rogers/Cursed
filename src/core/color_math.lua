local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local function load_cell()
  local names = { "src.core.cell", "core.cell" }
  for i = 1, #names do
    local loaded = package.loaded[names[i]]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/cell.lua")
    if loader then
      local mod = loader()
      package.loaded["src.core.cell"] = mod
      package.loaded["core.cell"] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.core.cell")
end

local cell = load_cell()
local Color = cell.Color

local FLAG_RGB = Color.FLAG_RGB or 0x02000000
local FLAG_256 = Color.FLAG_256 or 0x01000000

local function pack_rgb(r, g, b)
  if r < 0 then r = 0 elseif r > 255 then r = 255 end
  if g < 0 then g = 0 elseif g > 255 then g = 255 end
  if b < 0 then b = 0 elseif b > 255 then b = 255 end
  return bor(FLAG_RGB, lshift(r, 16), lshift(g, 8), b)
end

local function unpack_rgb(color)
  local c = tonumber(color)
  if not c or c == 0 then return 0, 0, 0 end
  if band(c, FLAG_RGB) ~= 0 then
    return band(rshift(c, 16), 0xFF), band(rshift(c, 8), 0xFF), band(c, 0xFF)
  end
  if band(c, FLAG_256) ~= 0 then
    local idx = band(c, 0xFF)
    local r, g, b = Color.ansi256_rgb(idx)
    return r, g, b
  end
  return 0, 0, 0
end

local function clamp_unit(t)
  local v = tonumber(t)
  if not v or v ~= v then return 0 end
  if v <= 0 then return 0 end
  if v >= 1 then return 1 end
  return v
end

function Color.lerp_rgb(c1, c2, t)
  local f = clamp_unit(t)
  local r1, g1, b1 = unpack_rgb(c1)
  local r2, g2, b2 = unpack_rgb(c2)
  if f <= 0 then return pack_rgb(r1, g1, b1) end
  if f >= 1 then return pack_rgb(r2, g2, b2) end
  local r = math.floor(r1 + (r2 - r1) * f + 0.5)
  local g = math.floor(g1 + (g2 - g1) * f + 0.5)
  local b = math.floor(b1 + (b2 - b1) * f + 0.5)
  return pack_rgb(r, g, b)
end

local SRGB_TO_LINEAR = ffi.new("double[256]")
for i = 0, 255 do
  local c = i / 255
  if c <= 0.04045 then
    SRGB_TO_LINEAR[i] = c / 12.92
  else
    SRGB_TO_LINEAR[i] = ((c + 0.055) / 1.055) ^ 2.4
  end
end

local function linear_to_srgb8(c)
  if c <= 0 then return 0 end
  if c >= 1 then return 255 end
  local v
  if c <= 0.0031308 then
    v = 12.92 * c
  else
    v = 1.055 * (c ^ (1 / 2.4)) - 0.055
  end
  if v < 0 then v = 0 elseif v > 1 then v = 1 end
  return math.floor(v * 255 + 0.5)
end

local function rgb_to_oklab(r8, g8, b8)
  local r = SRGB_TO_LINEAR[r8]
  local g = SRGB_TO_LINEAR[g8]
  local b = SRGB_TO_LINEAR[b8]
  local l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
  local m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
  local s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
  local l_ = l ^ (1 / 3)
  local m_ = m ^ (1 / 3)
  local s_ = s ^ (1 / 3)
  local L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
  local A = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
  local B = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
  return L, A, B
end

local function oklab_to_rgb8(L, A, B)
  local l_ = L + 0.3963377774 * A + 0.2158037573 * B
  local m_ = L - 0.1055613458 * A - 0.0638541728 * B
  local s_ = L - 0.0894841775 * A - 1.2914855480 * B
  local l = l_ * l_ * l_
  local m = m_ * m_ * m_
  local s = s_ * s_ * s_
  local r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
  local g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
  local b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
  return linear_to_srgb8(r), linear_to_srgb8(g), linear_to_srgb8(b)
end

function Color.lerp_oklab(c1, c2, t)
  local f = clamp_unit(t)
  local r1, g1, b1 = unpack_rgb(c1)
  if f <= 0 then return pack_rgb(r1, g1, b1) end
  local r2, g2, b2 = unpack_rgb(c2)
  if f >= 1 then return pack_rgb(r2, g2, b2) end
  local L1, A1, B1 = rgb_to_oklab(r1, g1, b1)
  local L2, A2, B2 = rgb_to_oklab(r2, g2, b2)
  local L = L1 + (L2 - L1) * f
  local A = A1 + (A2 - A1) * f
  local B = B1 + (B2 - B1) * f
  local r, g, b = oklab_to_rgb8(L, A, B)
  return pack_rgb(r, g, b)
end

local MAX_STOPS = 1024
local MAX_GRADIENT_STEPS = 1048576
local STOP_POS = ffi.new("double[?]", MAX_STOPS + 1)
local STOP_COL = ffi.new("uint32_t[?]", MAX_STOPS + 1)
local STOP_R = ffi.new("uint8_t[?]", MAX_STOPS + 1)
local STOP_G = ffi.new("uint8_t[?]", MAX_STOPS + 1)
local STOP_B = ffi.new("uint8_t[?]", MAX_STOPS + 1)
local STOP_L = ffi.new("double[?]", MAX_STOPS + 1)
local STOP_A = ffi.new("double[?]", MAX_STOPS + 1)
local STOP_C = ffi.new("double[?]", MAX_STOPS + 1)

local function parse_stop(stop, index, count)
  local pos
  local color
  if type(stop) == "number" then
    color = stop
    if count > 1 then pos = (index - 1) / (count - 1) else pos = 0 end
  elseif type(stop) == "table" then
    local p = stop[1]
    local c = stop[2]
    if type(p) ~= "number" then
      if stop.pos ~= nil then p = stop.pos
      elseif stop.position ~= nil then p = stop.position
      else p = stop.t end
    end
    if c == nil then
      if stop.color ~= nil then c = stop.color
      elseif stop.value ~= nil then c = stop.value end
    end
    if c == nil and type(p) == "number" and band(p, 0x0F000000) ~= 0 then
      c = p
      p = nil
    end
    color = c
    pos = p
    if type(pos) ~= "number" or pos ~= pos then
      if count > 1 then pos = (index - 1) / (count - 1) else pos = 0 end
    end
  else
    color = 0
    if count > 1 then pos = (index - 1) / (count - 1) else pos = 0 end
  end
  if pos < 0 then pos = 0 elseif pos > 1 then pos = 1 end
  local c = tonumber(color)
  if not c or c ~= c or c == math.huge or c == -math.huge then c = 0 end
  return pos, c
end

function Color.gradient_into(out_u8_ptr, steps, stops, opts)
  if out_u8_ptr == nil then return false end
  if type(out_u8_ptr) == "table" and out_u8_ptr.ptr ~= nil then
    out_u8_ptr = out_u8_ptr.ptr
  end
  local nsteps = tonumber(steps)
  if not nsteps or nsteps ~= nsteps
    or nsteps == math.huge or nsteps == -math.huge then
    return false
  end
  nsteps = math.floor(nsteps)
  if nsteps <= 0 or nsteps > MAX_GRADIENT_STEPS then return false end
  if type(stops) ~= "table" then
    ffi.fill(out_u8_ptr, nsteps * 4, 0)
    return false
  end
  local n = #stops
  if n <= 0 then
    ffi.fill(out_u8_ptr, nsteps * 4, 0)
    return false
  end
  if n > MAX_STOPS then n = MAX_STOPS end

  for i = 1, n do
    local pos, color = parse_stop(stops[i], i, n)
    STOP_POS[i] = pos
    STOP_COL[i] = color
  end

  for i = 2, n do
    local p = STOP_POS[i]
    local col = STOP_COL[i]
    local j = i - 1
    while j >= 1 and STOP_POS[j] > p do
      STOP_POS[j + 1] = STOP_POS[j]
      STOP_COL[j + 1] = STOP_COL[j]
      j = j - 1
    end
    STOP_POS[j + 1] = p
    STOP_COL[j + 1] = col
  end

  local use_oklab = true
  if type(opts) == "table" then
    if opts.space == "rgb" then use_oklab = false end
  elseif type(opts) == "string" and opts == "rgb" then
    use_oklab = false
  end

  for i = 1, n do
    local r, g, b = unpack_rgb(STOP_COL[i])
    STOP_R[i] = r
    STOP_G[i] = g
    STOP_B[i] = b
    if use_oklab then
      local L, A, B = rgb_to_oklab(r, g, b)
      STOP_L[i] = L
      STOP_A[i] = A
      STOP_C[i] = B
    end
  end

  local out = out_u8_ptr
  local off = 0
  if n == 1 then
    local r, g, b = STOP_R[1], STOP_G[1], STOP_B[1]
    for _ = 0, nsteps - 1 do
      out[off] = r
      out[off + 1] = g
      out[off + 2] = b
      out[off + 3] = 255
      off = off + 4
    end
    return true
  end

  local p_first = STOP_POS[1]
  local p_last = STOP_POS[n]
  local seg = 1
  local denom_steps = nsteps > 1 and (nsteps - 1) or 1
  for i = 0, nsteps - 1 do
    local t = nsteps > 1 and (i / denom_steps) or 0
    local r, g, b
    if t <= p_first then
      r, g, b = STOP_R[1], STOP_G[1], STOP_B[1]
    elseif t >= p_last then
      r, g, b = STOP_R[n], STOP_G[n], STOP_B[n]
    else
      while seg < n - 1 and t > STOP_POS[seg + 1] do
        seg = seg + 1
      end
      local p1 = STOP_POS[seg]
      local p2 = STOP_POS[seg + 1]
      local f
      if p2 <= p1 then
        f = 1
      else
        f = (t - p1) / (p2 - p1)
        if f < 0 then f = 0 elseif f > 1 then f = 1 end
      end
      if f <= 0 then
        r, g, b = STOP_R[seg], STOP_G[seg], STOP_B[seg]
      elseif f >= 1 then
        r, g, b = STOP_R[seg + 1], STOP_G[seg + 1], STOP_B[seg + 1]
      elseif use_oklab then
        local L = STOP_L[seg] + (STOP_L[seg + 1] - STOP_L[seg]) * f
        local A = STOP_A[seg] + (STOP_A[seg + 1] - STOP_A[seg]) * f
        local B = STOP_C[seg] + (STOP_C[seg + 1] - STOP_C[seg]) * f
        r, g, b = oklab_to_rgb8(L, A, B)
      else
        r = math.floor(STOP_R[seg] + (STOP_R[seg + 1] - STOP_R[seg]) * f + 0.5)
        g = math.floor(STOP_G[seg] + (STOP_G[seg + 1] - STOP_G[seg]) * f + 0.5)
        b = math.floor(STOP_B[seg] + (STOP_B[seg + 1] - STOP_B[seg]) * f + 0.5)
        if r < 0 then r = 0 elseif r > 255 then r = 255 end
        if g < 0 then g = 0 elseif g > 255 then g = 255 end
        if b < 0 then b = 0 elseif b > 255 then b = 255 end
      end
    end
    out[off] = r
    out[off + 1] = g
    out[off + 2] = b
    out[off + 3] = 255
    off = off + 4
  end
  return true
end

local Gradient = {}
Gradient.__index = Gradient

function Gradient:sample(t)
  local n = self.steps
  if n <= 0 then return 0 end
  local f = clamp_unit(t)
  local idx
  if n > 1 then
    idx = math.floor(f * (n - 1) + 0.5)
  else
    idx = 0
  end
  if idx < 0 then idx = 0 elseif idx >= n then idx = n - 1 end
  local off = idx * 4
  local p = self.ptr
  local r = p[off]
  local g = p[off + 1]
  local b = p[off + 2]
  return pack_rgb(r, g, b)
end

Color.Gradient = Gradient

function Color.gradient(stops, steps, opts)
  local n = tonumber(steps)
  if not n or n ~= n or n == math.huge or n == -math.huge
    or n < 0 or n > MAX_GRADIENT_STEPS then
    n = 0
  end
  n = math.floor(n)
  local size = n * 4
  local buf = ffi.new("uint8_t[?]", size)
  local ptr = ffi.cast("uint8_t *", buf)
  local obj = setmetatable({
    steps = n,
    ptr = ptr,
    _buf = buf,
    _size = size,
  }, Gradient)
  if n > 0 then
    Color.gradient_into(ptr, n, stops, opts)
  end
  return obj
end

return Color
