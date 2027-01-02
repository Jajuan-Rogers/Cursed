-- Turns RGBA pixels into sixel images, for terminals without the Kitty graphics protocol.
--
-- A sixel image has at most 255 colors here. If the picture has no more, it is exact. Else the
-- colors are chosen for it by median cut, and dithering hides the steps between them.
--
-- Everything is 0-indexed, and pixels are 0xAABBGGRR words.
local ffi = require("ffi")
local bit = require("bit")
local OutBuf = require("cursed.core.outbuf")

local band, bor, bxor, rshift, lshift = bit.band, bit.bor, bit.bxor, bit.rshift, bit.lshift
local floor, min, max, abs = math.floor, math.min, math.max, math.abs

local Encoder = {}

local MAX_COLORS = 255
local CLEAR = 255
-- Colors are counted with 5 bits for each channel.
local BINS = 32768
local NO_COLOR = 0xFFFF
-- A difference that nobody sees, summed over the channels.
local CLOSE = 6
-- Larger images are only sampled to choose the colors.
local SAMPLES = 262144

Encoder.MAX_COLORS = MAX_COLORS

local counts = ffi.new("uint32_t[?]", BINS)
local sums_r = ffi.new("double[?]", BINS)
local sums_g = ffi.new("double[?]", BINS)
local sums_b = ffi.new("double[?]", BINS)
-- The palette index of each bin, once it was needed.
local lookup = ffi.new("uint16_t[?]", BINS)
-- The bins in use, sorted into boxes by the median cut.
local bins = ffi.new("uint16_t[?]", BINS)
local spare = ffi.new("uint16_t[?]", BINS)

local pal_r = ffi.new("int32_t[256]")
local pal_g = ffi.new("int32_t[256]")
local pal_b = ffi.new("int32_t[256]")

local box_first = ffi.new("int32_t[256]")
local box_last = ffi.new("int32_t[256]")
-- How much a box would gain from being cut, and the channel (bit shift) to cut it along.
local box_score = ffi.new("double[256]")
local box_shift = ffi.new("int32_t[256]")
local levels = ffi.new("double[256]")

-- Exact colors, by open addressing. A key of 0 is free, since colors are stored opaque.
local HASH = 1024
local hash_keys = ffi.new("uint32_t[?]", HASH)
local hash_values = ffi.new("uint8_t[?]", HASH)

-- The 8x8 Bayer matrix, from -0.5 to 0.5.
local BAYER = ffi.new("double[64]")
do
  local function value(x, y)
    local v = 0
    for i = 0, 2 do
      local bx, by = band(rshift(x, i), 1), band(rshift(y, i), 1)
      v = v * 4 + bxor(bx, by) * 2 + by
    end
    return v
  end
  for y = 0, 7 do
    for x = 0, 7 do BAYER[y * 8 + x] = (value(x, y) + 0.5) / 64 - 0.5 end
  end
end

-- One palette index per pixel, and the entries of a band: see append_band.
local indexes, index_cap = ffi.new("uint8_t[1]"), 0
local entry_x, entry_bits, entry_next, entry_run, entry_cap = nil, nil, nil, nil, 0
local heads = ffi.new("int32_t[256]")
local tails = ffi.new("int32_t[256]")
-- The colors of the band, in the order in which they appear.
local next_color = ffi.new("int32_t[256]")

-- Colors --------------------------------------------------------------------------

-- Gives each pixel the index of its color. Returns how many colors there are, or nil when
-- they are more than `limit`.
local function index_exact(pixels, stride, x0, y0, width, height, limit)
  ffi.fill(hash_keys, HASH * 4)
  local count = 0
  local last, last_index = 0, CLEAR
  local x, source, dest = 0, y0 * stride + x0, 0
  local skip = stride - width
  for _ = 1, width * height do
    local color = pixels[source]
    if color ~= last then
      last = color
      if color < 0x80000000 then
        last_index = CLEAR
      else
        local slot = band(color + rshift(color, 9) * 7 + rshift(color, 17) * 13, HASH - 1)
        local key = hash_keys[slot]
        while key ~= color and key ~= 0 do
          slot = band(slot + 1, HASH - 1)
          key = hash_keys[slot]
        end
        if key == 0 then
          if count == limit then return nil end
          hash_keys[slot] = color
          hash_values[slot] = count
          pal_r[count] = band(color, 0xFF)
          pal_g[count] = band(rshift(color, 8), 0xFF)
          pal_b[count] = band(rshift(color, 16), 0xFF)
          count = count + 1
        end
        last_index = hash_values[slot]
      end
    end
    indexes[dest] = last_index
    dest, source, x = dest + 1, source + 1, x + 1
    if x == width then x, source = 0, source + skip end
  end
  return count
end

local function count_colors(pixels, stride, x0, y0, width, height)
  ffi.fill(counts, BINS * 4)
  ffi.fill(sums_r, BINS * 8)
  ffi.fill(sums_g, BINS * 8)
  ffi.fill(sums_b, BINS * 8)
  -- An odd step, so that it does not follow columns.
  local step = floor(width * height / SAMPLES)
  if step > 0 then step = step * 2 + 1 else step = 1 end
  local x, source = 0, y0 * stride + x0
  local skip = stride - width
  for _ = 1, floor((width * height + step - 1) / step) do
    local color = pixels[source]
    if color >= 0x80000000 then
      local r, g, b = band(color, 0xFF), band(rshift(color, 8), 0xFF), band(rshift(color, 16), 0xFF)
      local bin = bor(rshift(r, 3), lshift(rshift(g, 3), 5), lshift(rshift(b, 3), 10))
      counts[bin] = counts[bin] + 1
      sums_r[bin] = sums_r[bin] + r
      sums_g[bin] = sums_g[bin] + g
      sums_b[bin] = sums_b[bin] + b
    end
    x, source = x + step, source + step
    if x >= width then
      local rows = floor(x / width)
      x, source = x - rows * width, source + rows * skip
    end
  end
  local used = 0
  for bin = 0, BINS - 1 do
    lookup[bin] = NO_COLOR
    bins[used] = bin
    if counts[bin] > 0 then used = used + 1 end
  end
  return used
end

-- Green counts most for the eye, and blue least.
local function measure_box(box)
  local first, last = box_first[box], box_last[box]
  local total = 0
  local r_min, r_max, g_min, g_max, b_min, b_max = 31, 0, 31, 0, 31, 0
  for i = first, last do
    local bin = bins[i]
    local r, g, b = band(bin, 31), band(rshift(bin, 5), 31), rshift(bin, 10)
    total = total + counts[bin]
    r_min, r_max = min(r_min, r), max(r_max, r)
    g_min, g_max = min(g_min, g), max(g_max, g)
    b_min, b_max = min(b_min, b), max(b_max, b)
  end
  local r, g, b = (r_max - r_min) * 1.4, (g_max - g_min) * 2, b_max - b_min
  local shift, range = 5, g
  if r > range then shift, range = 0, r end
  if b > range then shift, range = 10, b end
  box_shift[box] = shift
  -- The square root lets small areas have their own colors, too.
  box_score[box] = first == last and 0 or range * math.sqrt(total)
end

-- Moves the upper half of `box` to the new box `other`.
local function cut_box(box, other)
  local first, last, shift = box_first[box], box_last[box], box_shift[box]
  ffi.fill(levels, 32 * 8)
  local total = 0
  for i = first, last do
    local bin = bins[i]
    local level = band(rshift(bin, shift), 31)
    levels[level] = levels[level] + counts[bin]
    total = total + counts[bin]
  end
  -- Both halves get at least one level.
  local low, high = 31, 0
  for level = 0, 31 do
    if levels[level] > 0 then
      low, high = min(low, level), level
    end
  end
  local cut, sum = high, 0
  for level = low, high do
    sum = sum + levels[level]
    if sum * 2 >= total and cut == high then cut = level + 1 end
  end
  cut = min(max(cut, low + 1), high)

  local lower, upper = first, 0
  for i = first, last do
    local bin = bins[i]
    if band(rshift(bin, shift), 31) < cut then
      bins[lower] = bin
      lower = lower + 1
    else
      spare[upper] = bin
      upper = upper + 1
    end
  end
  ffi.copy(bins + lower, spare, upper * 2)
  box_last[box] = lower - 1
  box_first[other], box_last[other] = lower, last
  measure_box(box)
  measure_box(other)
end

local function average_box(box)
  local r, g, b, total = 0, 0, 0, 0
  for i = box_first[box], box_last[box] do
    local bin = bins[i]
    r, g, b = r + sums_r[bin], g + sums_g[bin], b + sums_b[bin]
    total = total + counts[bin]
  end
  pal_r[box] = floor(r / total + 0.5)
  pal_g[box] = floor(g / total + 0.5)
  pal_b[box] = floor(b / total + 0.5)
end

local function choose_colors(used, limit)
  if used == 0 then return 0 end
  box_first[0], box_last[0] = 0, used - 1
  measure_box(0)
  local count = 1
  while count < limit do
    local best, best_score = -1, 0
    for box = 0, count - 1 do
      local score = box_score[box]
      if score > best_score then best, best_score = box, score end
    end
    if best < 0 then break end
    cut_box(best, count)
    count = count + 1
  end
  for box = 0, count - 1 do average_box(box) end
  return count
end

-- The palette by green, with an entry far away at both ends.
local sorted = ffi.new("int32_t[258]")
local sorted_green = ffi.new("int32_t[258]")
local FAR = 10000

local function sort_palette(count)
  sorted_green[0], sorted_green[count + 1] = -FAR, FAR
  ffi.fill(levels, 256 * 8)
  for i = 0, count - 1 do levels[pal_g[i]] = levels[pal_g[i]] + 1 end
  local at = 1
  for green = 0, 255 do
    local here = levels[green]
    levels[green] = at
    at = at + here
  end
  for i = 0, count - 1 do
    local green = pal_g[i]
    local place = levels[green]
    sorted[place], sorted_green[place] = i, green
    levels[green] = place + 1
  end
end

-- Looked up once for each bin. Often that is the color of its own box, but not always. Starts
-- with the colors that have about the same green, and stops when no other can be nearer.
local function nearest(bin)
  local r = band(bin, 31) * 8 + 4
  local g = band(rshift(bin, 5), 31) * 8 + 4
  local b = rshift(bin, 10) * 8 + 4
  -- `levels` has the place after the last color with this green.
  local above = levels[g]
  local below = above - 1
  local best, best_distance = 0, math.huge
  while true do
    local down, up = g - sorted_green[below], sorted_green[above] - g
    local dg, at = up, above
    if down < up then
      dg, at = down, below
      below = below - 1
    else
      above = above + 1
    end
    local distance = dg * dg * 4
    if distance >= best_distance or dg > 255 then break end
    local i = sorted[at]
    local dr, db = pal_r[i] - r, pal_b[i] - b
    distance = distance + dr * dr * 2 + db * db
    if distance < best_distance then best, best_distance = i, distance end
  end
  lookup[bin] = best
  return best
end

local function index_dithered(pixels, stride, x0, y0, width, height, count)
  -- About the distance between two colors of the palette.
  local strength = 140 / count ^ (1 / 3)
  local x, y, source = 0, 0, y0 * stride + x0
  local skip = stride - width
  for dest = 0, width * height - 1 do
    local color = pixels[source]
    local index = CLEAR
    if color >= 0x80000000 then
      local r, g, b = band(color, 0xFF), band(rshift(color, 8), 0xFF), band(rshift(color, 16), 0xFF)
      local bin = bor(rshift(r, 3), lshift(rshift(g, 3), 5), lshift(rshift(b, 3), 10))
      index = lookup[bin]
      if index == NO_COLOR then index = nearest(bin) end
      -- Plain areas stay plain, as the palette has their color.
      if abs(pal_r[index] - r) + abs(pal_g[index] - g) + abs(pal_b[index] - b) > CLOSE then
        -- Other patterns for the other channels, so that the hue averages out, too.
        local at = band(y, 7) * 8 + band(x, 7)
        local offset = BAYER[at] * strength
        r = min(255, max(0, r + BAYER[bxor(at, 27)] * strength))
        g, b = min(255, max(0, g + offset)), min(255, max(0, b - offset))
        bin = bor(rshift(r, 3), lshift(rshift(g, 3), 5), lshift(rshift(b, 3), 10))
        index = lookup[bin]
        if index == NO_COLOR then index = nearest(bin) end
      end
    end
    indexes[dest] = index
    x, source = x + 1, source + 1
    if x == width then x, y, source = 0, y + 1, source + skip end
  end
end

-- The errors of the row above and, as far as it is done, of this one. Three channels for each
-- column, with a column to spare on both sides.
local errors, error_cap = nil, 0

local function add_error(at, r, g, b, part)
  errors[at] = errors[at] + r * part
  errors[at + 1] = errors[at + 1] + g * part
  errors[at + 2] = errors[at + 2] + b * part
end

-- Floyd-Steinberg: each pixel passes its error on to the next ones. That looks best, but the
-- pattern of the whole picture changes with a single pixel, so it is not for animations.
local function index_diffused(pixels, stride, x0, y0, width, height, count)
  local columns = width + 2
  if columns * 3 > error_cap then
    error_cap = columns * 3
    errors = ffi.new("double[?]", error_cap)
  end
  ffi.fill(errors, error_cap * 8)
  local x, source = 0, y0 * stride + x0
  local skip = stride - width
  -- From the pixel to the left, and for the one below it, which is stored a step later
  -- because its place still has the error from above.
  local left_r, left_g, left_b = 0, 0, 0
  local next_r, next_g, next_b = 0, 0, 0
  for dest = 0, width * height - 1 do
    local color = pixels[source]
    local index = CLEAR
    local at = x * 3 + 3
    local r, g, b = errors[at] + left_r, errors[at + 1] + left_g, errors[at + 2] + left_b
    errors[at], errors[at + 1], errors[at + 2] = next_r, next_g, next_b
    if color >= 0x80000000 then
      r = min(255, max(0, band(color, 0xFF) + r))
      g = min(255, max(0, band(rshift(color, 8), 0xFF) + g))
      b = min(255, max(0, band(rshift(color, 16), 0xFF) + b))
      local bin = bor(rshift(r, 3), lshift(rshift(g, 3), 5), lshift(rshift(b, 3), 10))
      index = lookup[bin]
      if index == NO_COLOR then index = nearest(bin) end
      r, g, b = r - pal_r[index], g - pal_g[index], b - pal_b[index]
    else
      r, g, b = 0, 0, 0
    end
    left_r, left_g, left_b = r * 0.4375, g * 0.4375, b * 0.4375
    next_r, next_g, next_b = r * 0.0625, g * 0.0625, b * 0.0625
    add_error(at - 3, r, g, b, 0.1875)
    add_error(at, r, g, b, 0.3125)
    indexes[dest] = index
    x, source = x + 1, source + 1
    if x == width then
      x, source = 0, source + skip
      left_r, left_g, left_b, next_r, next_g, next_b = 0, 0, 0, 0, 0, 0
    end
  end
end

-- Output ----------------------------------------------------------------------------

local DIGITS = 48

local function put_number(buf, pos, value)
  if value < 10 then
    buf[pos] = DIGITS + value
    return pos + 1
  end
  if value < 100 then
    local tens = floor(value / 10)
    buf[pos], buf[pos + 1] = DIGITS + tens, DIGITS + value - tens * 10
    return pos + 2
  end
  if value < 1000 then
    local hundreds = floor(value / 100)
    local rest = value - hundreds * 100
    local tens = floor(rest / 10)
    buf[pos], buf[pos + 1] = DIGITS + hundreds, DIGITS + tens
    buf[pos + 2] = DIGITS + rest - tens * 10
    return pos + 3
  end
  local thousands = floor(value / 1000)
  pos = put_number(buf, pos, thousands)
  local rest = value - thousands * 1000
  buf[pos] = DIGITS + floor(rest / 100)
  buf[pos + 1] = DIGITS + floor(rest / 10) % 10
  buf[pos + 2] = DIGITS + rest % 10
  return pos + 3
end

-- `count` times the same sixel. "!5~" is shorter than "~~~~~".
local function put_run(buf, pos, sixel, count)
  if count > 3 then
    buf[pos] = 33
    pos = put_number(buf, pos + 1, count)
    buf[pos] = sixel
    return pos + 1
  end
  buf[pos] = sixel
  if count > 1 then buf[pos + 1] = sixel end
  if count > 2 then buf[pos + 2] = sixel end
  return pos + count
end

-- A column has at most six sixels. Writing past its last one does no harm, because a new sixel
-- sets its own value.
local function spread_run(column, run)
  entry_run[column + 1], entry_run[column + 2], entry_run[column + 3] = run, run, run
  entry_run[column + 4], entry_run[column + 5] = run, run
end

-- A band is six rows of pixels. A sixel paints one color in one column of it, so each color
-- has a pass over the band. `indexes` is read once, into a list of the sixels of each color.
-- Returns the number of sixels and the first color.
local function collect_band(first, stride, width, rows)
  ffi.fill(heads, 1024, 0xFF)
  ffi.fill(tails, 1024, 0xFF)
  local entries, x, row, at = 0, 0, 0, first
  local first_color, last_color = -1, -1
  -- The sixels of the last column begin here. They go on while the columns are the same.
  local column = 0
  while x < width do
    if row == 0 and x > 0 and rows == 6
      and indexes[at] == indexes[at - 1]
      and indexes[at + stride] == indexes[at + stride - 1]
      and indexes[at + stride * 2] == indexes[at + stride * 2 - 1]
      and indexes[at + stride * 3] == indexes[at + stride * 3 - 1]
      and indexes[at + stride * 4] == indexes[at + stride * 4 - 1]
      and indexes[at + stride * 5] == indexes[at + stride * 5 - 1] then
      entry_run[column] = entry_run[column] + 1
      x, at = x + 1, at + 1
    else
      if row == 0 then
        -- Only the first sixel of a column has counted how often it repeats.
        local run = entry_run[column]
        if run > 1 then
          spread_run(column, run)
        end
        column = entries
        entry_run[column] = 1
      end
      local color = indexes[at]
      if color ~= CLEAR then
        local tail = tails[color]
        if tail >= column then
          entry_bits[tail] = bor(entry_bits[tail], lshift(1, row))
        else
          entry_x[entries], entry_bits[entries], entry_next[entries] = x, lshift(1, row), -1
          entry_run[entries] = 1
          if tail >= 0 then
            entry_next[tail] = entries
          else
            heads[color] = entries
            next_color[color] = -1
            if last_color >= 0 then next_color[last_color] = color else first_color = color end
            last_color = color
          end
          tails[color] = entries
          entries = entries + 1
        end
      end
      row, at = row + 1, at + stride
      if row == rows then
        row, x = 0, x + 1
        at = first + x
      end
    end
  end
  local run = entry_run[column]
  if run > 1 then
    spread_run(column, run)
  end
  return entries, first_color
end

-- Appends the band that starts at `first`.
local function append_band(out, first, stride, width, rows)
  entry_run[0] = 1
  local entries, color = collect_band(first, stride, width, rows)
  if entries == 0 then return end
  -- At most: a gap, a run and a color for each sixel.
  out:ensure(entries * 18 + 16)
  local buf, pos = out.buf, out.pos
  buf[pos] = 35
  pos = put_number(buf, pos + 1, color)
  local entry = heads[color]
  local column, run_bits, run = 0, 0, 0
  for _ = 1, entries do
    local x, bits, repeats = entry_x[entry], entry_bits[entry], entry_run[entry]
    if x == column and bits == run_bits then
      run = run + repeats
    else
      if run > 0 then pos = put_run(buf, pos, 63 + run_bits, run) end
      if x > column then pos = put_run(buf, pos, 63, x - column) end
      run_bits, run, column = bits, repeats, x
    end
    column = column + repeats
    entry = entry_next[entry]
    if entry < 0 then
      pos = put_run(buf, pos, 63 + run_bits, run)
      run = 0
      color = next_color[color]
      if color >= 0 then
        buf[pos], buf[pos + 1] = 36, 35
        pos = put_number(buf, pos + 2, color)
        entry, column, run_bits = heads[color], 0, 0
      end
    end
  end
  out.pos, out.len = pos, pos
end

local function grow(width, height)
  if width * height > index_cap then
    index_cap = width * height
    indexes = ffi.new("uint8_t[?]", index_cap)
  end
  if width * 6 + 6 > entry_cap then
    entry_cap = width * 6 + 6
    entry_run = ffi.new("int32_t[?]", entry_cap)
    entry_x = ffi.new("int32_t[?]", entry_cap)
    entry_bits = ffi.new("uint8_t[?]", entry_cap)
    entry_next = ffi.new("int32_t[?]", entry_cap)
  end
end

-- Chooses the colors for a part of `pixels`, whose rows are `stride` pixels wide. Pixels with
-- an alpha below 128 are left out, and the others are drawn as if they were solid. Returns the
-- number of colors, which is 0 when there is nothing to draw.
--
-- `still` is for pictures that do not change all the time: they look better that way.
function Encoder.prepare(pixels, stride, x, y, width, height, max_colors, still)
  grow(width, height)
  local limit = max(2, min(MAX_COLORS, max_colors or MAX_COLORS))
  local count = index_exact(pixels, stride, x, y, width, height, limit)
  if count then return count end
  count = choose_colors(count_colors(pixels, stride, x, y, width, height), limit)
  sort_palette(count)
  if still then
    index_diffused(pixels, stride, x, y, width, height, count)
  else
    index_dithered(pixels, stride, x, y, width, height, count)
  end
  return count
end

local function percent(value) return floor(value * 100 / 255 + 0.5) end

-- Appends a part of what was prepared as one image. `stride` is the width given to prepare,
-- and `count` what it returned.
function Encoder.append(out, stride, x, y, width, height, count)
  -- P2 = 1 leaves the pixels without a color as they are.
  out:append_literal("\27P0;1;0q\"1;1;")
  out:ensure(64 + count * 20)
  local buf = out.buf
  local pos = put_number(buf, out.pos, width)
  buf[pos] = 59
  pos = put_number(buf, pos + 1, height)
  for i = 0, count - 1 do
    buf[pos] = 35
    pos = put_number(buf, pos + 1, i)
    buf[pos], buf[pos + 1], buf[pos + 2] = 59, 50, 59
    pos = put_number(buf, pos + 3, percent(pal_r[i]))
    buf[pos] = 59
    pos = put_number(buf, pos + 1, percent(pal_g[i]))
    buf[pos] = 59
    pos = put_number(buf, pos + 1, percent(pal_b[i]))
  end
  out.pos, out.len = pos, pos
  local row = 0
  while row < height do
    if row > 0 then out:append_byte(45) end
    append_band(out, (y + row) * stride + x, stride, width, min(6, height - row))
    row = row + 6
  end
  out:append_literal("\27\\")
end

return Encoder
