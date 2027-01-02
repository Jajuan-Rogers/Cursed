-- Scales RGBA pixels to the size they have on the screen, which a terminal does not do for
-- sixel images. Translucent pixels are mixed with the background, because a sixel is either
-- there or not.
--
-- Everything is 0-indexed, and pixels are 0xAABBGGRR words.
local ffi = require("ffi")
local bit = require("bit")

local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift
local floor, min, max = math.floor, math.min, math.max

local OPAQUE = bit.tobit(0xFF000000)
-- Fainter pixels are not drawn at all.
local MIN_ALPHA = 8

-- For each column of the result: the column to start from, how far to the next one the pixel
-- is, and the sums of the pixels so far.
local columns = ffi.new("int32_t[1]")
local fractions, sum_r, sum_g, sum_b, sum_a, sum_n = nil, nil, nil, nil, nil, nil
local cap = 0

local function grow(count)
  if count <= cap then return end
  cap = count
  columns = ffi.new("int32_t[?]", count)
  fractions = ffi.new("double[?]", count)
  sum_r, sum_g = ffi.new("double[?]", count), ffi.new("double[?]", count)
  sum_b, sum_a = ffi.new("double[?]", count), ffi.new("double[?]", count)
  sum_n = ffi.new("double[?]", count)
end

local function pack(r, g, b)
  return bor(OPAQUE, lshift(floor(b + 0.5), 16), lshift(floor(g + 0.5), 8), floor(r + 0.5))
end

-- Returns whether all pixels are drawn.
local function copy(source, dest, count, red, green, blue)
  local solid = true
  for i = 0, count - 1 do
    local color = source[i]
    local alpha = rshift(color, 24)
    if alpha == 255 then
      dest[i] = color
    elseif alpha < MIN_ALPHA then
      dest[i] = 0
      solid = false
    else
      local part = alpha / 255
      local rest = 1 - part
      dest[i] = pack(band(color, 0xFF) * part + red * rest,
        band(rshift(color, 8), 0xFF) * part + green * rest,
        band(rshift(color, 16), 0xFF) * part + blue * rest)
    end
  end
  return solid
end

-- Each pixel of the source is added to one pixel of the result.
local function shrink(source, width, height, dest, to_width, to_height, red, green, blue)
  local solid = true
  for x = 0, width - 1 do columns[x] = floor(x * to_width / width) end
  local out = 0
  local y = 0
  for to_y = 0, to_height - 1 do
    ffi.fill(sum_r, to_width * 8)
    ffi.fill(sum_g, to_width * 8)
    ffi.fill(sum_b, to_width * 8)
    ffi.fill(sum_a, to_width * 8)
    ffi.fill(sum_n, to_width * 8)
    local last = floor((to_y + 1) * height / to_height)
    local x, at = 0, y * width
    for _ = 1, (last - y) * width do
      local color = source[at]
      local alpha = rshift(color, 24)
      local to = columns[x]
      sum_r[to] = sum_r[to] + band(color, 0xFF) * alpha
      sum_g[to] = sum_g[to] + band(rshift(color, 8), 0xFF) * alpha
      sum_b[to] = sum_b[to] + band(rshift(color, 16), 0xFF) * alpha
      sum_a[to] = sum_a[to] + alpha
      sum_n[to] = sum_n[to] + 1
      x, at = x + 1, at + 1
      if x == width then x = 0 end
    end
    y = last
    for to = 0, to_width - 1 do
      local all = sum_n[to] * 255
      local alpha = sum_a[to]
      if alpha * 255 < MIN_ALPHA * all then
        dest[out] = 0
        solid = false
      else
        local part = 1 / all
        local rest = 1 - alpha * part
        dest[out] = pack(sum_r[to] * part + red * rest, sum_g[to] * part + green * rest,
          sum_b[to] * part + blue * rest)
      end
      out = out + 1
    end
  end
  return solid
end

-- Each pixel of the result is mixed from the four pixels around its place in the source.
local function stretch(source, width, height, dest, to_width, to_height, red, green, blue)
  local solid = true
  for x = 0, to_width - 1 do
    local at = max(0, min(width - 1, (x + 0.5) * width / to_width - 0.5))
    columns[x] = floor(at)
    fractions[x] = at - floor(at)
  end
  local x, y = 0, 0
  local top, below, down = 0, 0, 0
  for out = 0, to_width * to_height - 1 do
    if x == 0 then
      local at = max(0, min(height - 1, (y + 0.5) * height / to_height - 0.5))
      local row = floor(at)
      top, down = row * width, at - row
      below = min(row + 1, height - 1) * width
    end
    local left = columns[x]
    local right = min(left + 1, width - 1)
    local across = fractions[x]
    local c1, c2 = source[top + left], source[top + right]
    local c3, c4 = source[below + left], source[below + right]
    local p4 = across * down
    local p2, p3 = across - p4, down - p4
    local p1 = 1 - across - p3
    p1, p2 = p1 * rshift(c1, 24), p2 * rshift(c2, 24)
    p3, p4 = p3 * rshift(c3, 24), p4 * rshift(c4, 24)
    local alpha = p1 + p2 + p3 + p4
    if alpha < MIN_ALPHA then
      dest[out] = 0
      solid = false
    else
      local rest = 255 - alpha
      local r = band(c1, 0xFF) * p1 + band(c2, 0xFF) * p2 + band(c3, 0xFF) * p3
        + band(c4, 0xFF) * p4 + red * rest
      local g = band(rshift(c1, 8), 0xFF) * p1 + band(rshift(c2, 8), 0xFF) * p2
        + band(rshift(c3, 8), 0xFF) * p3 + band(rshift(c4, 8), 0xFF) * p4 + green * rest
      local b = band(rshift(c1, 16), 0xFF) * p1 + band(rshift(c2, 16), 0xFF) * p2
        + band(rshift(c3, 16), 0xFF) * p3 + band(rshift(c4, 16), 0xFF) * p4 + blue * rest
      dest[out] = pack(r / 255, g / 255, b / 255)
    end
    x = x + 1
    if x == to_width then x, y = 0, y + 1 end
  end
  return solid
end

-- Fills `dest` with `source` in another size. `background` is 0xRRGGBB. Every pixel of the
-- result has an alpha of 0 or 255. Returns whether none of them is 0.
return function(source, width, height, dest, to_width, to_height, background)
  local red = band(rshift(background, 16), 0xFF)
  local green, blue = band(rshift(background, 8), 0xFF), band(background, 0xFF)
  if width == to_width and height == to_height then
    return copy(source, dest, width * height, red, green, blue)
  end
  grow(max(width, to_width))
  if width >= to_width and height >= to_height then
    return shrink(source, width, height, dest, to_width, to_height, red, green, blue)
  end
  return stretch(source, width, height, dest, to_width, to_height, red, green, blue)
end
