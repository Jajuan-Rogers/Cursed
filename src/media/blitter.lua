local ffi = require("ffi")
local bit = require("bit")
local band = bit.band
local bor = bit.bor
local lshift = bit.lshift
local rshift = bit.rshift

local function load_relative(full_name, alt_name, relative_path)
  for _, name in ipairs({ full_name, alt_name }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, load_err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      package.loaded[alt_name] = mod
      return mod
    end
    error(load_err, 0)
  end
  return require(full_name)
end

local cell = load_relative("src.core.cell", "core.cell", "../core/cell.lua")
local RGB_FLAG = cell.Color.FLAG_RGB
local FX = 65536
local ALPHA_THRESHOLD = 128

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
  local ptr = ffi.cast("const uint8_t *", rgba)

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

local function pick_channel(idx, r0, g0, b0, r1, g1, b1, r2, g2, b2,
  r3, g3, b3, r4, g4, b4, r5, g5, b5)
  if idx == 0 then return r0, g0, b0
  elseif idx == 1 then return r1, g1, b1
  elseif idx == 2 then return r2, g2, b2
  elseif idx == 3 then return r3, g3, b3
  elseif idx == 4 then return r4, g4, b4
  else return r5, g5, b5 end
end

local function dist_sq(r, g, b, tr, tg, tb)
  local dr = r - tr
  local dg = g - tg
  local db = b - tb
  return dr * dr + dg * dg + db * db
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
  local ptr = ffi.cast("const uint8_t *", rgba)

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
  local glyphs = SEXTANT_GLYPHS
  local lengths = SEXTANT_LENGTHS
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

      local off = base0 + xoff0
      local r0, g0, b0, a0 = ptr[off], ptr[off + 1], ptr[off + 2], ptr[off + 3]
      off = base0 + xoff1
      local r1, g1, b1, a1 = ptr[off], ptr[off + 1], ptr[off + 2], ptr[off + 3]
      off = base1 + xoff0
      local r2, g2, b2, a2 = ptr[off], ptr[off + 1], ptr[off + 2], ptr[off + 3]
      off = base1 + xoff1
      local r3, g3, b3, a3 = ptr[off], ptr[off + 1], ptr[off + 2], ptr[off + 3]
      off = base2 + xoff0
      local r4, g4, b4, a4 = ptr[off], ptr[off + 1], ptr[off + 2], ptr[off + 3]
      off = base2 + xoff1
      local r5, g5, b5, a5 = ptr[off], ptr[off + 1], ptr[off + 2], ptr[off + 3]

      local opaque = 0
      local opaque_mask = 0
      local first_r, first_g, first_b = 0, 0, 0
      if a0 >= ALPHA_THRESHOLD then
        opaque = 1; opaque_mask = 1
        first_r, first_g, first_b = r0, g0, b0
      end
      if a1 >= ALPHA_THRESHOLD then
        opaque = opaque + 1; opaque_mask = bor(opaque_mask, 2)
        if opaque == 1 then first_r, first_g, first_b = r1, g1, b1 end
      end
      if a2 >= ALPHA_THRESHOLD then
        opaque = opaque + 1; opaque_mask = bor(opaque_mask, 4)
        if opaque == 1 then first_r, first_g, first_b = r2, g2, b2 end
      end
      if a3 >= ALPHA_THRESHOLD then
        opaque = opaque + 1; opaque_mask = bor(opaque_mask, 8)
        if opaque == 1 then first_r, first_g, first_b = r3, g3, b3 end
      end
      if a4 >= ALPHA_THRESHOLD then
        opaque = opaque + 1; opaque_mask = bor(opaque_mask, 16)
        if opaque == 1 then first_r, first_g, first_b = r4, g4, b4 end
      end
      if a5 >= ALPHA_THRESHOLD then
        opaque = opaque + 1; opaque_mask = bor(opaque_mask, 32)
        if opaque == 1 then first_r, first_g, first_b = r5, g5, b5 end
      end

      if opaque == 0 then
        -- Fully transparent cell: leave the buffer untouched.
      else
        local c = cells[cell_base + (cx - 1)]
        clear_wide_partner(cells, cell_base, cx, bw, c)
        if opaque < 6 then
          local row = glyphs[opaque_mask]
          local len = lengths[opaque_mask]
          if len == 4 then
            c.ch[0] = row[0]
            c.ch[1] = row[1]
            c.ch[2] = row[2]
            c.ch[3] = row[3]
          elseif len == 3 then
            c.ch[0] = row[0]
            c.ch[1] = row[1]
            c.ch[2] = row[2]
          else
            c.ch[0] = row[0]
          end
          c.ch_len = len
          c.width = 1
          c.attrs = 0
          c.fg = pack_rgb(first_r, first_g, first_b)
        else
          local lum0 = r0 * LUM_R + g0 * LUM_G + b0 * LUM_B
          local min_i, max_i = 0, 0
          local min_lum, max_lum = lum0, lum0
          local lum = r1 * LUM_R + g1 * LUM_G + b1 * LUM_B
          if lum < min_lum then min_lum = lum; min_i = 1 end
          if lum > max_lum then max_lum = lum; max_i = 1 end
          lum = r2 * LUM_R + g2 * LUM_G + b2 * LUM_B
          if lum < min_lum then min_lum = lum; min_i = 2 end
          if lum > max_lum then max_lum = lum; max_i = 2 end
          lum = r3 * LUM_R + g3 * LUM_G + b3 * LUM_B
          if lum < min_lum then min_lum = lum; min_i = 3 end
          if lum > max_lum then max_lum = lum; max_i = 3 end
          lum = r4 * LUM_R + g4 * LUM_G + b4 * LUM_B
          if lum < min_lum then min_lum = lum; min_i = 4 end
          if lum > max_lum then max_lum = lum; max_i = 4 end
          lum = r5 * LUM_R + g5 * LUM_G + b5 * LUM_B
          if lum < min_lum then min_lum = lum; min_i = 5 end
          if lum > max_lum then max_lum = lum; max_i = 5 end

          local hi_i, lo_i = max_i, min_i
          if min_lum == max_lum then
            local farthest, farthest_dist = 0, -1
            local d = dist_sq(r1, g1, b1, r0, g0, b0)
            if d > farthest_dist then farthest_dist = d; farthest = 1 end
            d = dist_sq(r2, g2, b2, r0, g0, b0)
            if d > farthest_dist then farthest_dist = d; farthest = 2 end
            d = dist_sq(r3, g3, b3, r0, g0, b0)
            if d > farthest_dist then farthest_dist = d; farthest = 3 end
            d = dist_sq(r4, g4, b4, r0, g0, b0)
            if d > farthest_dist then farthest_dist = d; farthest = 4 end
            d = dist_sq(r5, g5, b5, r0, g0, b0)
            if d > farthest_dist then farthest_dist = d; farthest = 5 end
            if farthest_dist > 0 then
              hi_i = farthest
              lo_i = 0
            end
          end

          local fr, fg_c, fb = pick_channel(hi_i, r0, g0, b0, r1, g1, b1,
            r2, g2, b2, r3, g3, b3, r4, g4, b4, r5, g5, b5)
          local br, bg_c, bb = pick_channel(lo_i, r0, g0, b0, r1, g1, b1,
            r2, g2, b2, r3, g3, b3, r4, g4, b4, r5, g5, b5)

          local mask = 0
          if dist_sq(r0, g0, b0, fr, fg_c, fb) <= dist_sq(r0, g0, b0, br, bg_c, bb) then
            mask = bor(mask, 1)
          end
          if dist_sq(r1, g1, b1, fr, fg_c, fb) <= dist_sq(r1, g1, b1, br, bg_c, bb) then
            mask = bor(mask, 2)
          end
          if dist_sq(r2, g2, b2, fr, fg_c, fb) <= dist_sq(r2, g2, b2, br, bg_c, bb) then
            mask = bor(mask, 4)
          end
          if dist_sq(r3, g3, b3, fr, fg_c, fb) <= dist_sq(r3, g3, b3, br, bg_c, bb) then
            mask = bor(mask, 8)
          end
          if dist_sq(r4, g4, b4, fr, fg_c, fb) <= dist_sq(r4, g4, b4, br, bg_c, bb) then
            mask = bor(mask, 16)
          end
          if dist_sq(r5, g5, b5, fr, fg_c, fb) <= dist_sq(r5, g5, b5, br, bg_c, bb) then
            mask = bor(mask, 32)
          end

          local row = glyphs[mask]
          local len = lengths[mask]
          if len == 4 then
            c.ch[0] = row[0]
            c.ch[1] = row[1]
            c.ch[2] = row[2]
            c.ch[3] = row[3]
          elseif len == 3 then
            c.ch[0] = row[0]
            c.ch[1] = row[1]
            c.ch[2] = row[2]
          else
            c.ch[0] = row[0]
          end
          c.ch_len = len
          c.width = 1
          c.attrs = 0
          c.fg = pack_rgb(fr, fg_c, fb)
          c.bg = pack_rgb(br, bg_c, bb)
        end
      end
    end
  end

  return true, cols, rows
end

function Blitter.blit(mode, buffer, rect, rgba, src_w, src_h, opts)
  if mode == "halfblock" then
    return Blitter.halfblock(buffer, rect, rgba, src_w, src_h, opts)
  elseif mode == "sextant" then
    return Blitter.sextant(buffer, rect, rgba, src_w, src_h, opts)
  end
  return false
end

return Blitter
