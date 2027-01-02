local ffi = require("ffi")
local bit = require("bit")
local band = bit.band
local bor = bit.bor
local lshift = bit.lshift
local rshift = bit.rshift

local cell = require("cursed.core.cell")
local RGB_FLAG = cell.Color.FLAG_RGB
local FX = 65536
local ALPHA_THRESHOLD = 128

local BYTE_ARRAY = ffi.typeof("uint8_t[?]")

-- Byte arrays are read directly, because a cast allocates in interpreted code.
local function byte_source(rgba)
  if ffi.istype(BYTE_ARRAY, rgba) then return rgba end
  return ffi.cast("const uint8_t *", rgba)
end

local SEXTANT_GLYPHS = ffi.new("uint8_t[64][4]")
local SEXTANT_LENGTHS = ffi.new("uint8_t[64]")

local function init_sextant_table()
  for mask = 0, 63 do
    local row = SEXTANT_GLYPHS[mask]
    local len
    if mask == 0 then
      row[0] = 32
      len = 1
    elseif mask == 63 then
      row[0] = 0xE2
      row[1] = 0x96
      row[2] = 0x88
      len = 3
    elseif mask == 21 then
      row[0] = 0xE2
      row[1] = 0x96
      row[2] = 0x8C
      len = 3
    elseif mask == 42 then
      row[0] = 0xE2
      row[1] = 0x96
      row[2] = 0x90
      len = 3
    else
      local cp = 0x1FB00 + mask - 1
      if mask > 21 then cp = cp - 1 end
      if mask > 42 then cp = cp - 1 end
      row[0] = bor(0xF0, rshift(cp, 18))
      row[1] = bor(0x80, band(rshift(cp, 12), 0x3F))
      row[2] = bor(0x80, band(rshift(cp, 6), 0x3F))
      row[3] = bor(0x80, band(cp, 0x3F))
      len = 4
    end
    SEXTANT_LENGTHS[mask] = len
  end
end

init_sextant_table()

local Blitter = {}
Blitter.SEXTANT_GLYPHS = SEXTANT_GLYPHS
Blitter.SEXTANT_LENGTHS = SEXTANT_LENGTHS

local function to_int(value, default)
  local number = tonumber(value)
  if not number or number ~= number
    or number == math.huge or number == -math.huge then
    return default or 0
  end
  return math.floor(number)
end

local function blank_cell(c)
  c.ch[0] = 32
  c.ch[1] = 0
  c.ch[2] = 0
  c.ch[3] = 0
  c.ch[4] = 0
  c.ch[5] = 0
  c.ch[6] = 0
  c.ch[7] = 0
  c.ch_len = 1
  c.width = 1
  c.fg = 0
  c.bg = 0
  c.attrs = 0
end

local function clear_wide_partner(cells, cell_base, cx, bw, c)
  local w = c.width
  if w == 2 then
    if cx < bw then
      local right = cells[cell_base + cx]
      if right.width == 0 then blank_cell(right) end
    end
  elseif w == 0 then
    if cx > 1 then
      local left = cells[cell_base + cx - 2]
      if left.width == 2 then blank_cell(left) end
    end
  end
end

local function resolve_cell_px(opts)
  local cw, ch = 1, 2
  if type(opts) == "table" then
    local cell_px = opts.cell_px
    if type(cell_px) == "table" then
      local w = tonumber(cell_px.w or cell_px.width)
      local h = tonumber(cell_px.h or cell_px.height)
      if w and w > 0 then cw = w end
      if h and h > 0 then ch = h end
    end
    if opts.cell_w ~= nil then
      local w = tonumber(opts.cell_w)
      if w and w > 0 then cw = w end
    end
    if opts.cell_h ~= nil then
      local h = tonumber(opts.cell_h)
      if h and h > 0 then ch = h end
    end
  end
  if cw < 1 then cw = 1 end
  if ch < 1 then ch = 1 end
  return cw, ch
end

local function resolve_dest_rect(rect, sw, sh, opts)
  if type(rect) ~= "table" then return nil end
  local rx = to_int(rect.x or rect.col, 1)
  local ry = to_int(rect.y or rect.row, 1)
  local rw = to_int(rect.width or rect.cols or rect.w, 0)
  local rh = to_int(rect.height or rect.rows or rect.h, 0)
  if rw <= 0 or rh <= 0 then return nil end

  local fit = nil
  if type(opts) == "table" then fit = opts.fit end
  if fit == "stretch" or fit == "fill" then
    return rx, ry, rw, rh
  end

  local cw, ch = resolve_cell_px(opts)
  local box_w = rw * cw
  local box_h = rh * ch
  if sw <= 0 or sh <= 0 or box_w <= 0 or box_h <= 0 then
    return rx, ry, rw, rh
  end

  local cols = rw
  local rows = rh
  if sw * box_h > sh * box_w then
    cols = rw
    rows = math.floor((box_w * sh * 2 + sw * ch) / (2 * sw * ch))
    if rows < 1 then rows = 1 end
    if rows > rh then rows = rh end
  else
    rows = rh
    cols = math.floor((box_h * sw * 2 + sh * cw) / (2 * sh * cw))
    if cols < 1 then cols = 1 end
    if cols > rw then cols = rw end
  end
  return rx, ry, cols, rows
end

local function make_step(src_len, dst_len)
  if dst_len <= 0 then return 0 end
  local step = math.floor((src_len * FX) / dst_len + 0.5)
  if step < 1 then step = 1 end
  return step
end

local function sample_fx(step, index, src_len)
  local value = math.floor((step * index + step * 0.5) / FX)
  if value < 0 then return 0 end
  if value >= src_len then return src_len - 1 end
  return value
end

local function pack_rgb(r, g, b)
  return bor(RGB_FLAG, lshift(r, 16), lshift(g, 8), b)
end

local function write_glyph3(c, b0, b1, b2)
  c.ch[0] = b0
  c.ch[1] = b1
  c.ch[2] = b2
  c.ch_len = 3
  c.width = 1
  c.attrs = 0
end

function Blitter.halfblock(buffer, rect, rgba, src_w, src_h, opts)
  if type(buffer) ~= "table" or type(rect) ~= "table" then return false end
  if not buffer.cells then return false end
  local bw = to_int(buffer.width, 0)
  local bh = to_int(buffer.height, 0)
  if bw <= 0 or bh <= 0 then return false end

  local sw = to_int(src_w, 0)
  local sh = to_int(src_h, 0)
  if sw <= 0 or sh <= 0 or type(rgba) ~= "cdata" then return false end
  local ptr = byte_source(rgba)

  local rx, ry, cols, rows = resolve_dest_rect(rect, sw, sh, opts)
  if not rx or cols <= 0 or rows <= 0 then return false end

  local x0 = rx
  if x0 < 1 then x0 = 1 end
  local x1 = rx + cols - 1
  if x1 > bw then x1 = bw end
  local y0 = ry
  if y0 < 1 then y0 = 1 end
  local y1 = ry + rows - 1
  if y1 > bh then y1 = bh end
  if x1 < x0 or y1 < y0 then return true, cols, rows end

  local cells = buffer.cells
  local dst_h = rows * 2
  local step_x = make_step(sw, cols)
  local step_y = make_step(sh, dst_h)
  local row_stride = sw * 4

  for cy = y0, y1 do
    local cell_row = cy - ry
    local sy_top = sample_fx(step_y, cell_row * 2, sh)
    local sy_bottom = sample_fx(step_y, cell_row * 2 + 1, sh)
    local base_top = sy_top * row_stride
    local base_bottom = sy_bottom * row_stride
    local cell_base = (cy - 1) * bw
    for cx = x0, x1 do
      local cell_col = cx - rx
      local sx = sample_fx(step_x, cell_col, sw)
      local x_off = sx * 4
      local off_top = base_top + x_off
      local off_bottom = base_bottom + x_off

      local ta = ptr[off_top + 3]
      local ba = ptr[off_bottom + 3]
      local top_opaque = ta >= ALPHA_THRESHOLD
      local bottom_opaque = ba >= ALPHA_THRESHOLD

      if top_opaque or bottom_opaque then
        local c = cells[cell_base + (cx - 1)]
        clear_wide_partner(cells, cell_base, cx, bw, c)
        if top_opaque and bottom_opaque then
          write_glyph3(c, 0xE2, 0x96, 0x80)
          c.fg = pack_rgb(ptr[off_top], ptr[off_top + 1], ptr[off_top + 2])
          c.bg = pack_rgb(ptr[off_bottom], ptr[off_bottom + 1], ptr[off_bottom + 2])
        elseif top_opaque then
          write_glyph3(c, 0xE2, 0x96, 0x80)
          c.fg = pack_rgb(ptr[off_top], ptr[off_top + 1], ptr[off_top + 2])
        else
          write_glyph3(c, 0xE2, 0x96, 0x84)
          c.fg = pack_rgb(ptr[off_bottom], ptr[off_bottom + 1], ptr[off_bottom + 2])
        end
      end
    end
  end

  return true, cols, rows
end

local LUM_R = 299
local LUM_G = 587
local LUM_B = 114
local min = math.min
local max = math.max

-- Six RGBA samples of the current cell, in sextant bit order. Keeping them in
-- memory instead of locals is what lets the cell loop compile: 24 live channel
-- values exceed what LuaJIT's register coalescing can handle. The helpers below
-- are unrolled because nested loops would end the trace at every cell and force
-- the cdata cell references onto the heap.
local SAMPLES = ffi.new("uint8_t[24]")

local function load_sample(slot, ptr, off)
  SAMPLES[slot] = ptr[off]
  SAMPLES[slot + 1] = ptr[off + 1]
  SAMPLES[slot + 2] = ptr[off + 2]
  SAMPLES[slot + 3] = ptr[off + 3]
end

-- ALPHA_THRESHOLD is 128, so "opaque" is exactly the top alpha bit.
local function sample_opaque_mask()
  return bor(
    rshift(SAMPLES[3], 7),
    lshift(rshift(SAMPLES[7], 7), 1),
    lshift(rshift(SAMPLES[11], 7), 2),
    lshift(rshift(SAMPLES[15], 7), 3),
    lshift(rshift(SAMPLES[19], 7), 4),
    lshift(rshift(SAMPLES[23], 7), 5)
  )
end

local FIRST_OPAQUE_SLOT = ffi.new("uint8_t[64]")
for mask = 1, 63 do
  local index = 0
  while band(rshift(mask, index), 1) == 0 do index = index + 1 end
  FIRST_OPAQUE_SLOT[mask] = index * 4
end

local function sample_dist(a, b)
  local dr = SAMPLES[a] - SAMPLES[b]
  local dg = SAMPLES[a + 1] - SAMPLES[b + 1]
  local db = SAMPLES[a + 2] - SAMPLES[b + 2]
  return dr * dr + dg * dg + db * db
end

local function sample_lum(slot)
  return SAMPLES[slot] * LUM_R + SAMPLES[slot + 1] * LUM_G
    + SAMPLES[slot + 2] * LUM_B
end

-- The sample index is packed into the low 3 bits of each comparison key so the
-- selection stays branch-free; ties resolve to the lowest index.
local function select_extremes()
  local k0 = sample_lum(0) * 8
  local k1 = sample_lum(4) * 8
  local k2 = sample_lum(8) * 8
  local k3 = sample_lum(12) * 8
  local k4 = sample_lum(16) * 8
  local k5 = sample_lum(20) * 8
  local lo = min(k0, k1 + 1, k2 + 2, k3 + 3, k4 + 4, k5 + 5)
  local hi = max(k0 + 7, k1 + 6, k2 + 5, k3 + 4, k4 + 3, k5 + 2)
  return band(lo, 7) * 4, (7 - band(hi, 7)) * 4, rshift(lo, 3) == rshift(hi, 3)
end

local function farthest_from_first()
  local best = max(
    sample_dist(4, 0) * 8 + 6,
    sample_dist(8, 0) * 8 + 5,
    sample_dist(12, 0) * 8 + 4,
    sample_dist(16, 0) * 8 + 3,
    sample_dist(20, 0) * 8 + 2
  )
  if best < 8 then return 0 end
  return (7 - band(best, 7)) * 4
end

local function plane_bit(slot, nr, ng, nb, limit)
  return rshift(SAMPLES[slot] * nr + SAMPLES[slot + 1] * ng
    + SAMPLES[slot + 2] * nb - limit, 31)
end

-- A sample takes the foreground color when |s - hi|^2 <= |s - lo|^2. Expanded,
-- that is 2 * s . (lo - hi) <= |lo|^2 - |hi|^2: one dot product per sample. The
-- sign bit of (lhs - rhs - 1) is set exactly when the condition holds.
local function build_sextant_mask(hi_slot, lo_slot)
  local hr, hg, hb = SAMPLES[hi_slot], SAMPLES[hi_slot + 1], SAMPLES[hi_slot + 2]
  local lr, lg, lb = SAMPLES[lo_slot], SAMPLES[lo_slot + 1], SAMPLES[lo_slot + 2]
  local limit = lr * lr + lg * lg + lb * lb - hr * hr - hg * hg - hb * hb + 1
  local nr, ng, nb = 2 * (lr - hr), 2 * (lg - hg), 2 * (lb - hb)
  return bor(
    plane_bit(0, nr, ng, nb, limit),
    lshift(plane_bit(4, nr, ng, nb, limit), 1),
    lshift(plane_bit(8, nr, ng, nb, limit), 2),
    lshift(plane_bit(12, nr, ng, nb, limit), 3),
    lshift(plane_bit(16, nr, ng, nb, limit), 4),
    lshift(plane_bit(20, nr, ng, nb, limit), 5)
  )
end

local function pack_sample(slot)
  return pack_rgb(SAMPLES[slot], SAMPLES[slot + 1], SAMPLES[slot + 2])
end

local function write_sextant(c, mask)
  local row = SEXTANT_GLYPHS[mask]
  c.ch[0] = row[0]
  c.ch[1] = row[1]
  c.ch[2] = row[2]
  c.ch[3] = row[3]
  c.ch_len = SEXTANT_LENGTHS[mask]
  c.width = 1
  c.attrs = 0
end

function Blitter.sextant(buffer, rect, rgba, src_w, src_h, opts)
  if type(buffer) ~= "table" or type(rect) ~= "table" then return false end
  if not buffer.cells then return false end
  local bw = to_int(buffer.width, 0)
  local bh = to_int(buffer.height, 0)
  if bw <= 0 or bh <= 0 then return false end

  local sw = to_int(src_w, 0)
  local sh = to_int(src_h, 0)
  if sw <= 0 or sh <= 0 or type(rgba) ~= "cdata" then return false end
  local ptr = byte_source(rgba)

  local rx, ry, cols, rows = resolve_dest_rect(rect, sw, sh, opts)
  if not rx or cols <= 0 or rows <= 0 then return false end

  local x0 = rx
  if x0 < 1 then x0 = 1 end
  local x1 = rx + cols - 1
  if x1 > bw then x1 = bw end
  local y0 = ry
  if y0 < 1 then y0 = 1 end
  local y1 = ry + rows - 1
  if y1 > bh then y1 = bh end
  if x1 < x0 or y1 < y0 then return true, cols, rows end

  local cells = buffer.cells
  local dst_w = cols * 2
  local dst_h = rows * 3
  local step_x = make_step(sw, dst_w)
  local step_y = make_step(sh, dst_h)
  local row_stride = sw * 4

  for cy = y0, y1 do
    local cell_row = cy - ry
    local sy0 = sample_fx(step_y, cell_row * 3, sh)
    local sy1 = sample_fx(step_y, cell_row * 3 + 1, sh)
    local sy2 = sample_fx(step_y, cell_row * 3 + 2, sh)
    local base0 = sy0 * row_stride
    local base1 = sy1 * row_stride
    local base2 = sy2 * row_stride
    local cell_base = (cy - 1) * bw
    for cx = x0, x1 do
      local cell_col = cx - rx
      local sx0 = sample_fx(step_x, cell_col * 2, sw)
      local sx1 = sample_fx(step_x, cell_col * 2 + 1, sw)
      local xoff0 = sx0 * 4
      local xoff1 = sx1 * 4

      load_sample(0, ptr, base0 + xoff0)
      load_sample(4, ptr, base0 + xoff1)
      load_sample(8, ptr, base1 + xoff0)
      load_sample(12, ptr, base1 + xoff1)
      load_sample(16, ptr, base2 + xoff0)
      load_sample(20, ptr, base2 + xoff1)

      local opaque_mask = sample_opaque_mask()
      if opaque_mask ~= 0 then
        local c = cells[cell_base + (cx - 1)]
        clear_wide_partner(cells, cell_base, cx, bw, c)
        if opaque_mask ~= 63 then
          write_sextant(c, opaque_mask)
          c.fg = pack_sample(FIRST_OPAQUE_SLOT[opaque_mask])
        else
          local lo_slot, hi_slot, flat = select_extremes()
          if flat then
            local far = farthest_from_first()
            if far ~= 0 then lo_slot, hi_slot = 0, far end
          end
          write_sextant(c, build_sextant_mask(hi_slot, lo_slot))
          c.fg = pack_sample(hi_slot)
          c.bg = pack_sample(lo_slot)
        end
      end
    end
  end

  return true, cols, rows
end

-- Octants -----------------------------------------------------------------------

-- Characters with 2 x 4 blocks, from Unicode 16. Bit 0 of a mask is the top left block,
-- bit 1 the one to its right, and so on row by row: as the numbers in names such as
-- "BLOCK OCTANT-1235" minus 1. U+1CD00 to U+1CDE5 are in the order of the masks, without
-- those that older characters have.
local OCTANT_GLYPHS = ffi.new("uint8_t[256][4]")
local OCTANT_LENGTHS = ffi.new("uint8_t[256]")
local OLDER_OCTANTS = {
  [0] = 0x20, [1] = 0x1CEA8, [2] = 0x1CEAB, [3] = 0x1FB82, [5] = 0x2598, [10] = 0x259D,
  [15] = 0x2580, [20] = 0x1FBE6, [40] = 0x1FBE7, [63] = 0x1FB85, [64] = 0x1CEA3,
  [80] = 0x2596, [85] = 0x258C, [90] = 0x259E, [95] = 0x259B, [128] = 0x1CEA0,
  [160] = 0x2597, [165] = 0x259A, [170] = 0x2590, [175] = 0x259C, [192] = 0x2582,
  [240] = 0x2584, [245] = 0x2599, [250] = 0x259F, [252] = 0x2586, [255] = 0x2588,
}

local function init_octant_table()
  local next_cp = 0x1CD00
  for mask = 0, 255 do
    local cp = OLDER_OCTANTS[mask]
    if cp == nil then cp, next_cp = next_cp, next_cp + 1 end
    local row = OCTANT_GLYPHS[mask]
    if cp < 0x80 then
      row[0], OCTANT_LENGTHS[mask] = cp, 1
    elseif cp < 0x10000 then
      row[0] = bor(0xE0, rshift(cp, 12))
      row[1] = bor(0x80, band(rshift(cp, 6), 0x3F))
      row[2] = bor(0x80, band(cp, 0x3F))
      OCTANT_LENGTHS[mask] = 3
    else
      row[0] = bor(0xF0, rshift(cp, 18))
      row[1] = bor(0x80, band(rshift(cp, 12), 0x3F))
      row[2] = bor(0x80, band(rshift(cp, 6), 0x3F))
      row[3] = bor(0x80, band(cp, 0x3F))
      OCTANT_LENGTHS[mask] = 4
    end
  end
end

init_octant_table()
Blitter.OCTANT_GLYPHS = OCTANT_GLYPHS
Blitter.OCTANT_LENGTHS = OCTANT_LENGTHS

-- The eight pixels of the current cell as 0xAABBGGRR, in memory for the same reason as
-- SAMPLES. What is done for each of them is written out eight times instead of being in a
-- function: LuaJIT would start traces in a function that is called so often, and give up on
-- it, and on everything that calls it, when they end up in the loop around it.
local PIXELS = ffi.new("int32_t[8]")
local PIXEL_POINTER = ffi.typeof("const int32_t *")
local KEYS = ffi.new("int32_t[8]")

local function opaque_pixels()
  return bor(
    rshift(PIXELS[0], 31),
    lshift(rshift(PIXELS[1], 31), 1),
    lshift(rshift(PIXELS[2], 31), 2),
    lshift(rshift(PIXELS[3], 31), 3),
    lshift(rshift(PIXELS[4], 31), 4),
    lshift(rshift(PIXELS[5], 31), 5),
    lshift(rshift(PIXELS[6], 31), 6),
    lshift(rshift(PIXELS[7], 31), 7)
  )
end

-- Most cells of charts and drawings are.
local function is_one_color()
  local p = PIXELS[0]
  return p == PIXELS[1] and p == PIXELS[2] and p == PIXELS[3] and p == PIXELS[4]
    and p == PIXELS[5] and p == PIXELS[6] and p == PIXELS[7]
end

-- The darkest and the brightest pixel, as in select_extremes.
local function pixel_extremes()
  KEYS[0] = (band(PIXELS[0], 255) * LUM_R + band(rshift(PIXELS[0], 8), 255) * LUM_G
    + band(rshift(PIXELS[0], 16), 255) * LUM_B) * 8
  KEYS[1] = (band(PIXELS[1], 255) * LUM_R + band(rshift(PIXELS[1], 8), 255) * LUM_G
    + band(rshift(PIXELS[1], 16), 255) * LUM_B) * 8
  KEYS[2] = (band(PIXELS[2], 255) * LUM_R + band(rshift(PIXELS[2], 8), 255) * LUM_G
    + band(rshift(PIXELS[2], 16), 255) * LUM_B) * 8
  KEYS[3] = (band(PIXELS[3], 255) * LUM_R + band(rshift(PIXELS[3], 8), 255) * LUM_G
    + band(rshift(PIXELS[3], 16), 255) * LUM_B) * 8
  KEYS[4] = (band(PIXELS[4], 255) * LUM_R + band(rshift(PIXELS[4], 8), 255) * LUM_G
    + band(rshift(PIXELS[4], 16), 255) * LUM_B) * 8
  KEYS[5] = (band(PIXELS[5], 255) * LUM_R + band(rshift(PIXELS[5], 8), 255) * LUM_G
    + band(rshift(PIXELS[5], 16), 255) * LUM_B) * 8
  KEYS[6] = (band(PIXELS[6], 255) * LUM_R + band(rshift(PIXELS[6], 8), 255) * LUM_G
    + band(rshift(PIXELS[6], 16), 255) * LUM_B) * 8
  KEYS[7] = (band(PIXELS[7], 255) * LUM_R + band(rshift(PIXELS[7], 8), 255) * LUM_G
    + band(rshift(PIXELS[7], 16), 255) * LUM_B) * 8
  local lo = min(KEYS[0], KEYS[1] + 1, KEYS[2] + 2, KEYS[3] + 3,
    KEYS[4] + 4, KEYS[5] + 5, KEYS[6] + 6, KEYS[7] + 7)
  local hi = max(KEYS[0] + 7, KEYS[1] + 6, KEYS[2] + 5, KEYS[3] + 4,
    KEYS[4] + 3, KEYS[5] + 2, KEYS[6] + 1, KEYS[7])
  return band(lo, 7), 7 - band(hi, 7), rshift(lo, 3) == rshift(hi, 3)
end

-- The pixel whose color is the least like that of pixel 0, or 0 if they are all the same.
local function farthest_pixel()
  local p = PIXELS[0]
  local r, g, b = band(p, 255), band(rshift(p, 8), 255), band(rshift(p, 16), 255)
  p = PIXELS[1]
  KEYS[1] = (band(p, 255) - r) ^ 2 + (band(rshift(p, 8), 255) - g) ^ 2
    + (band(rshift(p, 16), 255) - b) ^ 2
  p = PIXELS[2]
  KEYS[2] = (band(p, 255) - r) ^ 2 + (band(rshift(p, 8), 255) - g) ^ 2
    + (band(rshift(p, 16), 255) - b) ^ 2
  p = PIXELS[3]
  KEYS[3] = (band(p, 255) - r) ^ 2 + (band(rshift(p, 8), 255) - g) ^ 2
    + (band(rshift(p, 16), 255) - b) ^ 2
  p = PIXELS[4]
  KEYS[4] = (band(p, 255) - r) ^ 2 + (band(rshift(p, 8), 255) - g) ^ 2
    + (band(rshift(p, 16), 255) - b) ^ 2
  p = PIXELS[5]
  KEYS[5] = (band(p, 255) - r) ^ 2 + (band(rshift(p, 8), 255) - g) ^ 2
    + (band(rshift(p, 16), 255) - b) ^ 2
  p = PIXELS[6]
  KEYS[6] = (band(p, 255) - r) ^ 2 + (band(rshift(p, 8), 255) - g) ^ 2
    + (band(rshift(p, 16), 255) - b) ^ 2
  p = PIXELS[7]
  KEYS[7] = (band(p, 255) - r) ^ 2 + (band(rshift(p, 8), 255) - g) ^ 2
    + (band(rshift(p, 16), 255) - b) ^ 2
  local best = max(KEYS[1] * 8 + 6, KEYS[2] * 8 + 5, KEYS[3] * 8 + 4, KEYS[4] * 8 + 3,
    KEYS[5] * 8 + 2, KEYS[6] * 8 + 1, KEYS[7] * 8)
  if best < 8 then return 0 end
  return 7 - band(best, 7)
end

-- The pixels that are closer to `hi` than to `lo`, see build_sextant_mask.
local function build_octant_mask(hi, lo)
  local h, l = PIXELS[hi], PIXELS[lo]
  local hr, hg, hb = band(h, 255), band(rshift(h, 8), 255), band(rshift(h, 16), 255)
  local lr, lg, lb = band(l, 255), band(rshift(l, 8), 255), band(rshift(l, 16), 255)
  local limit = lr * lr + lg * lg + lb * lb - hr * hr - hg * hg - hb * hb + 1
  local nr, ng, nb = 2 * (lr - hr), 2 * (lg - hg), 2 * (lb - hb)
  return bor(
    rshift(band(PIXELS[0], 255) * nr + band(rshift(PIXELS[0], 8), 255) * ng
      + band(rshift(PIXELS[0], 16), 255) * nb - limit, 31),
    lshift(rshift(band(PIXELS[1], 255) * nr + band(rshift(PIXELS[1], 8), 255) * ng
      + band(rshift(PIXELS[1], 16), 255) * nb - limit, 31), 1),
    lshift(rshift(band(PIXELS[2], 255) * nr + band(rshift(PIXELS[2], 8), 255) * ng
      + band(rshift(PIXELS[2], 16), 255) * nb - limit, 31), 2),
    lshift(rshift(band(PIXELS[3], 255) * nr + band(rshift(PIXELS[3], 8), 255) * ng
      + band(rshift(PIXELS[3], 16), 255) * nb - limit, 31), 3),
    lshift(rshift(band(PIXELS[4], 255) * nr + band(rshift(PIXELS[4], 8), 255) * ng
      + band(rshift(PIXELS[4], 16), 255) * nb - limit, 31), 4),
    lshift(rshift(band(PIXELS[5], 255) * nr + band(rshift(PIXELS[5], 8), 255) * ng
      + band(rshift(PIXELS[5], 16), 255) * nb - limit, 31), 5),
    lshift(rshift(band(PIXELS[6], 255) * nr + band(rshift(PIXELS[6], 8), 255) * ng
      + band(rshift(PIXELS[6], 16), 255) * nb - limit, 31), 6),
    lshift(rshift(band(PIXELS[7], 255) * nr + band(rshift(PIXELS[7], 8), 255) * ng
      + band(rshift(PIXELS[7], 16), 255) * nb - limit, 31), 7)
  )
end

local BIT_COUNT = ffi.new("uint8_t[256]")
for mask = 1, 255 do BIT_COUNT[mask] = BIT_COUNT[rshift(mask, 1)] + band(mask, 1) end

-- 65536 / count, rounded up. That divides sums of up to 8 * 255 without an error.
local RECIPROCALS = ffi.new("int32_t[9]")
for count = 1, 8 do RECIPROCALS[count] = math.ceil(65536 / count) end

-- Gives the cell the average color of the pixels in the mask, and that of the others as the
-- background if `all` is true. That is closer to the picture than the color of any one pixel.
-- Red and blue are added up in one number: sums of eight do not overflow into each other.
local function set_colors(c, mask, all)
  local rb = band(PIXELS[0], 0xFF00FF, -band(mask, 1))
    + band(PIXELS[1], 0xFF00FF, -band(rshift(mask, 1), 1))
    + band(PIXELS[2], 0xFF00FF, -band(rshift(mask, 2), 1))
    + band(PIXELS[3], 0xFF00FF, -band(rshift(mask, 3), 1))
    + band(PIXELS[4], 0xFF00FF, -band(rshift(mask, 4), 1))
    + band(PIXELS[5], 0xFF00FF, -band(rshift(mask, 5), 1))
    + band(PIXELS[6], 0xFF00FF, -band(rshift(mask, 6), 1))
    + band(PIXELS[7], 0xFF00FF, -band(rshift(mask, 7), 1))
  local g = band(rshift(PIXELS[0], 8), 0xFF, -band(mask, 1))
    + band(rshift(PIXELS[1], 8), 0xFF, -band(rshift(mask, 1), 1))
    + band(rshift(PIXELS[2], 8), 0xFF, -band(rshift(mask, 2), 1))
    + band(rshift(PIXELS[3], 8), 0xFF, -band(rshift(mask, 3), 1))
    + band(rshift(PIXELS[4], 8), 0xFF, -band(rshift(mask, 4), 1))
    + band(rshift(PIXELS[5], 8), 0xFF, -band(rshift(mask, 5), 1))
    + band(rshift(PIXELS[6], 8), 0xFF, -band(rshift(mask, 6), 1))
    + band(rshift(PIXELS[7], 8), 0xFF, -band(rshift(mask, 7), 1))
  local count = BIT_COUNT[mask]
  local scale, half = RECIPROCALS[count], rshift(count, 1)
  c.fg = bor(RGB_FLAG,
    lshift(rshift((band(rb, 0xFFFF) + half) * scale, 16), 16),
    lshift(rshift((g + half) * scale, 16), 8),
    rshift((rshift(rb, 16) + half) * scale, 16))
  if not all then return end
  -- All pixels are the same when the mask is full.
  if mask == 255 then
    c.bg = c.fg
    return
  end
  rb = band(PIXELS[0], 0xFF00FF)
    + band(PIXELS[1], 0xFF00FF)
    + band(PIXELS[2], 0xFF00FF)
    + band(PIXELS[3], 0xFF00FF)
    + band(PIXELS[4], 0xFF00FF)
    + band(PIXELS[5], 0xFF00FF)
    + band(PIXELS[6], 0xFF00FF)
    + band(PIXELS[7], 0xFF00FF) - rb
  g = band(rshift(PIXELS[0], 8), 0xFF)
    + band(rshift(PIXELS[1], 8), 0xFF)
    + band(rshift(PIXELS[2], 8), 0xFF)
    + band(rshift(PIXELS[3], 8), 0xFF)
    + band(rshift(PIXELS[4], 8), 0xFF)
    + band(rshift(PIXELS[5], 8), 0xFF)
    + band(rshift(PIXELS[6], 8), 0xFF)
    + band(rshift(PIXELS[7], 8), 0xFF) - g
  scale, half = RECIPROCALS[8 - count], rshift(8 - count, 1)
  c.bg = bor(RGB_FLAG,
    lshift(rshift((band(rb, 0xFFFF) + half) * scale, 16), 16),
    lshift(rshift((g + half) * scale, 16), 8),
    rshift((rshift(rb, 16) + half) * scale, 16))
end

local function write_octant(c, mask)
  local row = OCTANT_GLYPHS[mask]
  c.ch[0] = row[0]
  c.ch[1] = row[1]
  c.ch[2] = row[2]
  c.ch[3] = row[3]
  c.ch_len = OCTANT_LENGTHS[mask]
  c.width = 1
  c.attrs = 0
end

-- Draws one cell from the pixels at the columns `left` and `right` of four rows.
local function octant_cell(cells, cell_base, cx, bw, pixels, left, right, row0, row1, row2, row3)
  PIXELS[0], PIXELS[1] = pixels[row0 + left], pixels[row0 + right]
  PIXELS[2], PIXELS[3] = pixels[row1 + left], pixels[row1 + right]
  PIXELS[4], PIXELS[5] = pixels[row2 + left], pixels[row2 + right]
  PIXELS[6], PIXELS[7] = pixels[row3 + left], pixels[row3 + right]

  local opaque = opaque_pixels()
  if opaque == 0 then return end
  local c = cells[cell_base + (cx - 1)]
  clear_wide_partner(cells, cell_base, cx, bw, c)
  if opaque ~= 255 then
    write_octant(c, opaque)
    set_colors(c, opaque, false)
  elseif is_one_color() then
    write_octant(c, 255)
    local p = PIXELS[0]
    c.fg = pack_rgb(band(p, 255), band(rshift(p, 8), 255), band(rshift(p, 16), 255))
    c.bg = c.fg
  else
    local lo, hi, flat = pixel_extremes()
    if flat then
      local far = farthest_pixel()
      if far ~= 0 then lo, hi = 0, far end
    end
    local mask = build_octant_mask(hi, lo)
    write_octant(c, mask)
    set_colors(c, mask, true)
  end
end

-- Draws the row `cy` of the screen.
local function draw_octant_row(cells, bw, ptr, cy, rx, ry, x0, x1, step_x, step_y, sw, sh)
  local row = (cy - ry) * 4
  local row0 = sample_fx(step_y, row, sh) * sw
  local row1 = sample_fx(step_y, row + 1, sh) * sw
  local row2 = sample_fx(step_y, row + 2, sh) * sw
  local row3 = sample_fx(step_y, row + 3, sh) * sw
  local cell_base = (cy - 1) * bw
  if x1 - x0 > 1 then
    for cx = x0, x1 do
      local col = (cx - rx) * 2
      octant_cell(cells, cell_base, cx, bw, ptr, sample_fx(step_x, col, sw),
        sample_fx(step_x, col + 1, sw), row0, row1, row2, row3)
    end
  else
    local col = (x0 - rx) * 2
    octant_cell(cells, cell_base, x0, bw, ptr, sample_fx(step_x, col, sw),
      sample_fx(step_x, col + 1, sw), row0, row1, row2, row3)
    if x1 > x0 then
      octant_cell(cells, cell_base, x1, bw, ptr, sample_fx(step_x, col + 2, sw),
        sample_fx(step_x, col + 3, sw), row0, row1, row2, row3)
    end
  end
end

function Blitter.octant(buffer, rect, rgba, src_w, src_h, opts)
  if type(buffer) ~= "table" or type(rect) ~= "table" then return false end
  if not buffer.cells then return false end
  local bw = to_int(buffer.width, 0)
  local bh = to_int(buffer.height, 0)
  if bw <= 0 or bh <= 0 then return false end

  local sw = to_int(src_w, 0)
  local sh = to_int(src_h, 0)
  if sw <= 0 or sh <= 0 or type(rgba) ~= "cdata" then return false end

  local rx, ry, cols, rows = resolve_dest_rect(rect, sw, sh, opts)
  if not rx or cols <= 0 or rows <= 0 then return false end

  local x0 = rx < 1 and 1 or rx
  local x1 = rx + cols - 1
  if x1 > bw then x1 = bw end
  local y0 = ry < 1 and 1 or ry
  local y1 = ry + rows - 1
  if y1 > bh then y1 = bh end
  if x1 < x0 or y1 < y0 then return true, cols, rows end

  local ptr = ffi.cast(PIXEL_POINTER, rgba)
  local cells = buffer.cells
  local step_x = make_step(sw, cols * 2)
  local step_y = make_step(sh, rows * 4)

  -- One or two rows stay out of the loop as well.
  if y1 - y0 > 1 then
    for cy = y0, y1 do
      draw_octant_row(cells, bw, ptr, cy, rx, ry, x0, x1, step_x, step_y, sw, sh)
    end
  else
    draw_octant_row(cells, bw, ptr, y0, rx, ry, x0, x1, step_x, step_y, sw, sh)
    if y1 > y0 then draw_octant_row(cells, bw, ptr, y1, rx, ry, x0, x1, step_x, step_y, sw, sh) end
  end

  return true, cols, rows
end

function Blitter.blit(mode, buffer, rect, rgba, src_w, src_h, opts)
  if mode == "halfblock" then
    return Blitter.halfblock(buffer, rect, rgba, src_w, src_h, opts)
  elseif mode == "octant" then
    return Blitter.octant(buffer, rect, rgba, src_w, src_h, opts)
  elseif mode == "sextant" then
    return Blitter.sextant(buffer, rect, rgba, src_w, src_h, opts)
  end
  return false
end

return Blitter
