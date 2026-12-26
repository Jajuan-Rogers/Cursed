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
local SEXTANT_SCRATCH = ffi.new("uint8_t[24]")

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
  if not number then return default or 0 end
  return math.floor(number)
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
  local value = rshift(step * index + rshift(step, 1), 16)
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

      local ta = tonumber(ptr[off_top + 3])
      local ba = tonumber(ptr[off_bottom + 3])
      local top_opaque = ta >= ALPHA_THRESHOLD
      local bottom_opaque = ba >= ALPHA_THRESHOLD

      if top_opaque or bottom_opaque then
        local c = cells[cell_base + (cx - 1)]
        if top_opaque and bottom_opaque then
          local tr = tonumber(ptr[off_top])
          local tg = tonumber(ptr[off_top + 1])
          local tb = tonumber(ptr[off_top + 2])
          local br = tonumber(ptr[off_bottom])
          local bgc = tonumber(ptr[off_bottom + 1])
          local bb = tonumber(ptr[off_bottom + 2])
          write_glyph3(c, 0xE2, 0x96, 0x80)
          c.fg = pack_rgb(tr, tg, tb)
          c.bg = pack_rgb(br, bgc, bb)
        elseif top_opaque then
          local tr = tonumber(ptr[off_top])
          local tg = tonumber(ptr[off_top + 1])
          local tb = tonumber(ptr[off_top + 2])
          write_glyph3(c, 0xE2, 0x96, 0x80)
          c.fg = pack_rgb(tr, tg, tb)
        else
          local br = tonumber(ptr[off_bottom])
          local bgc = tonumber(ptr[off_bottom + 1])
          local bb = tonumber(ptr[off_bottom + 2])
          write_glyph3(c, 0xE2, 0x96, 0x84)
          c.fg = pack_rgb(br, bgc, bb)
        end
      end
    end
  end

  return true, cols, rows
end

local LUM_R = 299
local LUM_G = 587
local LUM_B = 114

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
  local scratch = SEXTANT_SCRATCH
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
      scratch[0] = ptr[off]
      scratch[1] = ptr[off + 1]
      scratch[2] = ptr[off + 2]
      scratch[3] = ptr[off + 3]
      off = base0 + xoff1
      scratch[4] = ptr[off]
      scratch[5] = ptr[off + 1]
      scratch[6] = ptr[off + 2]
      scratch[7] = ptr[off + 3]
      off = base1 + xoff0
      scratch[8] = ptr[off]
      scratch[9] = ptr[off + 1]
      scratch[10] = ptr[off + 2]
      scratch[11] = ptr[off + 3]
      off = base1 + xoff1
      scratch[12] = ptr[off]
      scratch[13] = ptr[off + 1]
      scratch[14] = ptr[off + 2]
      scratch[15] = ptr[off + 3]
      off = base2 + xoff0
      scratch[16] = ptr[off]
      scratch[17] = ptr[off + 1]
      scratch[18] = ptr[off + 2]
      scratch[19] = ptr[off + 3]
      off = base2 + xoff1
      scratch[20] = ptr[off]
      scratch[21] = ptr[off + 1]
      scratch[22] = ptr[off + 2]
      scratch[23] = ptr[off + 3]

      local opaque = 0
      local opaque_mask = 0
      local first_r, first_g, first_b = 0, 0, 0
      for p = 0, 5 do
        local b = p * 4
        if scratch[b + 3] >= ALPHA_THRESHOLD then
          opaque = opaque + 1
          opaque_mask = bor(opaque_mask, lshift(1, p))
          if opaque == 1 then
            first_r = scratch[b]
            first_g = scratch[b + 1]
            first_b = scratch[b + 2]
          end
        end
      end

      if opaque == 0 then
        -- Fully transparent cell: leave the buffer untouched.
      else
        local c = cells[cell_base + (cx - 1)]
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
          local r0 = scratch[0]
          local g0 = scratch[1]
          local b0 = scratch[2]
          local lum0 = r0 * LUM_R + g0 * LUM_G + b0 * LUM_B
          local min_i = 0
          local max_i = 0
          local min_lum = lum0
          local max_lum = lum0
          for p = 1, 5 do
            local b = p * 4
            local lum = scratch[b] * LUM_R
              + scratch[b + 1] * LUM_G
              + scratch[b + 2] * LUM_B
            if lum < min_lum then
              min_lum = lum
              min_i = p
            end
            if lum > max_lum then
              max_lum = lum
              max_i = p
            end
          end

          local hi_i = max_i
          local lo_i = min_i
          if min_lum == max_lum then
            local farthest = 0
            local farthest_dist = -1
            for p = 1, 5 do
              local b = p * 4
              local dr = scratch[b] - r0
              local dg = scratch[b + 1] - g0
              local db = scratch[b + 2] - b0
              local dist = dr * dr + dg * dg + db * db
              if dist > farthest_dist then
                farthest_dist = dist
                farthest = p
              end
            end
            if farthest_dist > 0 then
              hi_i = farthest
              lo_i = 0
            end
          end

          local hi_base = hi_i * 4
          local lo_base = lo_i * 4
          local fr = scratch[hi_base]
          local fg_c = scratch[hi_base + 1]
          local fb = scratch[hi_base + 2]
          local br = scratch[lo_base]
          local bg_c = scratch[lo_base + 1]
          local bb = scratch[lo_base + 2]

          local mask = 0
          for p = 0, 5 do
            local base = p * 4
            local r = scratch[base]
            local g = scratch[base + 1]
            local bcol = scratch[base + 2]
            local drf = r - fr
            local dgf = g - fg_c
            local dbf = bcol - fb
            local drb = r - br
            local dgb = g - bg_c
            local dbb = bcol - bb
            local df = drf * drf + dgf * dgf + dbf * dbf
            local dbg = drb * drb + dgb * dgb + dbb * dbb
            if df <= dbg then
              mask = bor(mask, lshift(1, p))
            end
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
