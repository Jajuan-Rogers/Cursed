-- Transparency. A packed color has room for six more bits above its flags, which hold how
-- transparent it is: 0 is opaque, so ordinary colors need no change, and 63 is invisible.
--
-- Only the buffers of layers keep transparent colors. In the frame, a transparent
-- background is mixed with what is there right away. Transparent text is mixed at the end
-- of the frame, by Blend.resolve. So the renderer never sees these bits.
local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local cell = require("cursed.core.cell")

local Blend = {}

local SPACE = 32
local CELL_WORDS = cell.CELL_SIZE / 4
local FLAG_256, FLAG_RGB = cell.Color.FLAG_256, cell.Color.FLAG_RGB
local REVERSE = cell.Style.REVERSE
local COLOR_MASK = 0x03FFFFFF
-- One step of transparency. Every packed value from here on is transparent.
local STEP = 0x04000000
local INVISIBLE = 63
local CLEAR = INVISIBLE * STEP
-- The third word of a cell that nothing was drawn to: no bytes, one column, no style.
local UNTOUCHED = 256
local OPAQUE = 256

Blend.STEP = STEP
Blend.CLEAR = CLEAR
Blend.OPAQUE = OPAQUE

local ANSI = ffi.new("uint32_t[256]")
for i = 0, 255 do
  local red, green, blue = cell.Color.ansi256_rgb(i)
  ANSI[i] = red * 65536 + green * 256 + blue
end

-- How much of a color shows, from 0 to 256, for each step of transparency and back.
local WEIGHT, TRANSPARENCY = ffi.new("int32_t[64]"), ffi.new("int32_t[257]")
for i = 0, 63 do WEIGHT[i] = math.floor((63 - i) * 256 / 63 + 0.5) end
for i = 0, 256 do TRANSPARENCY[i] = math.floor((256 - i) * 63 / 256 + 0.5) end

-- What the terminal's own colors look like. Most terminals tell, see capabilities.lua.
local FALLBACK_FG, FALLBACK_BG = 0xD0D0D0, 0x000000
local default_fg, default_bg = FALLBACK_FG, FALLBACK_BG

local function rgb_of(color, default)
  if band(color, FLAG_RGB) ~= 0 then return band(color, 0xFFFFFF) end
  if band(color, FLAG_256) ~= 0 then return ANSI[band(color, 0xFF)] end
  return default
end

-- `background` is the packed color of tui.setBackgroundColor, or 0.
function Blend.set_defaults(caps, background)
  default_fg, default_bg = FALLBACK_FG, FALLBACK_BG
  if caps ~= nil then
    default_fg, default_bg = caps.default_fg or FALLBACK_FG, caps.default_bg or FALLBACK_BG
  end
  default_bg = rgb_of(background, default_bg)
end

-- Two 24-bit colors, with `weight` of 256 parts of `above`. Red and blue share a product.
local function mix(below, above, weight)
  local rest = 256 - weight
  local rb = band(below, 0xFF00FF) * rest + band(above, 0xFF00FF) * weight + 0x800080
  local g = band(below, 0x00FF00) * rest + band(above, 0x00FF00) * weight + 0x008000
  return band(rshift(rb, 8), 0xFF00FF) + band(rshift(g, 8), 0x00FF00)
end
Blend.mix = mix

-- `color` with an opacity from 0 to 1.
function Blend.with_alpha(color, alpha)
  local steps = math.floor((1 - alpha) * INVISIBLE + 0.5)
  if steps <= 0 then return band(color, COLOR_MASK) end
  if steps > INVISIBLE then steps = INVISIBLE end
  return band(color, COLOR_MASK) + steps * STEP
end

-- From 0 to 256.
local function weight_of(color) return WEIGHT[rshift(color, 26)] end

-- One background over another. `below` may be transparent too; `above` counts as `weight`.
local function over(below, above, weight)
  if weight >= 256 then return band(above, COLOR_MASK) end
  if weight <= 0 then return below end
  local hidden = rshift(below, 26)
  if hidden == 0 then
    -- The terminal's own background over itself needs no guess at its color.
    if below == band(above, COLOR_MASK) then return below end
    return FLAG_RGB + mix(rgb_of(below, default_bg), rgb_of(above, default_bg), weight)
  end
  if hidden == INVISIBLE then return band(above, COLOR_MASK) + TRANSPARENCY[weight] * STEP end
  local total = weight + WEIGHT[hidden] * (256 - weight) / 256
  return FLAG_RGB + TRANSPARENCY[math.floor(total)] * STEP
    + mix(rgb_of(below, default_bg), rgb_of(above, default_bg), math.floor(weight * 256 / total))
end

-- Text under a transparent background takes on its color, and stays as visible as it was.
local function tint(fg, above, weight)
  return FLAG_RGB + band(rshift(fg, 26), 63) * STEP
    + mix(rgb_of(fg, default_fg), rgb_of(above, default_bg), weight)
end

local function tint_cell(u32, at, color, weight)
  u32[at + 4] = over(u32[at + 4], color, weight)
  local word = u32[at]
  if word ~= 32 and word ~= 0 then u32[at + 3] = tint(u32[at + 3], color, weight) end
end

local function fill_row(u32, first, last, color, weight)
  -- Neighbors mostly look the same, so the last results are kept.
  local old_bg, new_bg, old_fg, new_fg = -1, 0, -1, 0
  for at = first, last, CELL_WORDS do
    local bg = u32[at + 4]
    if bg ~= old_bg then old_bg, new_bg = bg, over(bg, color, weight) end
    u32[at + 4] = new_bg
    local word = u32[at]
    if word ~= 32 and word ~= 0 then
      local fg = u32[at + 3]
      if fg ~= old_fg then old_fg, new_fg = fg, tint(fg, color, weight) end
      u32[at + 3] = new_fg
    end
  end
end

-- One or two cells stay out of the loop, which LuaJIT would blacklist: see aa_line_loop in
-- raster_canvas.lua. So do one or two rows, below.
local function tint_row(u32, first, last, color, weight)
  if last - first >= 2 * CELL_WORDS then return fill_row(u32, first, last, color, weight) end
  tint_cell(u32, first, color, weight)
  if last > first then tint_cell(u32, last, color, weight) end
end

-- Lays a transparent color over the cells of an inclusive range. Their text stays.
function Blend.fill(buffer, x1, y1, x2, y2, color)
  local width, height = buffer.width, buffer.height
  if x1 < 1 then x1 = 1 end
  if y1 < 1 then y1 = 1 end
  if x2 > width then x2 = width end
  if y2 > height then y2 = height end
  if x2 < x1 or y2 < y1 then return end
  local u32, weight = buffer._u32, weight_of(color)
  if weight <= 0 then return end
  local stride, span = width * CELL_WORDS, (x2 - x1) * CELL_WORDS
  local first = (y1 - 1) * stride + (x1 - 1) * CELL_WORDS
  local last = first + (y2 - y1) * stride
  if y2 - y1 < 2 then
    tint_row(u32, first, first + span, color, weight)
    if y2 > y1 then tint_row(u32, last, last + span, color, weight) end
    return
  end
  for at = first, last, stride do tint_row(u32, at, at + span, color, weight) end
end

-- Mixes text that was drawn with a transparent color with its background.
function Blend.resolve(buffer)
  local u32 = buffer._u32
  for at = 3, buffer.count * CELL_WORDS - 1, CELL_WORDS do
    local fg = u32[at]
    if fg >= STEP then
      u32[at] = FLAG_RGB
        + mix(rgb_of(u32[at + 1], default_bg), rgb_of(fg, default_fg), weight_of(fg))
    end
  end
end

-- Makes every cell one that nothing was drawn to, with the background `bg` or none.
function Blend.clear(buffer, bg)
  local u32 = buffer._u32
  bg = bg or CLEAR
  for at = 0, buffer.count * CELL_WORDS - 1, CELL_WORDS do
    u32[at], u32[at + 1], u32[at + 2], u32[at + 3], u32[at + 4] = 0, 0, UNTOUCHED, 0, bg
  end
end

-- Gives the cells of an inclusive range that have the background `from` the one `to`,
-- or `text_to` if there is text in them.
function Blend.replace_bg(buffer, x1, y1, x2, y2, from, to, text_to)
  local u32, width = buffer._u32, buffer.width
  if x1 < 1 then x1 = 1 end
  if y1 < 1 then y1 = 1 end
  if x2 > width then x2 = width end
  if y2 > buffer.height then y2 = buffer.height end
  if x2 < x1 or y2 < y1 then return end
  local columns = x2 - x1 + 1
  local first = ((y1 - 1) * width + x1 - 1) * CELL_WORDS + 4
  -- One loop for both directions: an inner one would be too short for narrow images.
  for i = 0, columns * (y2 - y1 + 1) - 1 do
    local column = i % columns
    local at = first + ((i - column) / columns * width + column) * CELL_WORDS
    if u32[at] == from then u32[at] = u32[at - 4] == SPACE and to or text_to or to end
  end
end

-- Whether something visible was drawn to a cell of a layer.
function Blend.is_painted(buffer, x, y)
  if x < 1 or y < 1 or x > buffer.width or y > buffer.height then return false end
  local at = ((y - 1) * buffer.width + x - 1) * CELL_WORDS
  return buffer._u32[at + 2] ~= UNTOUCHED or buffer._u32[at + 4] < CLEAR
end

-- Whether something visible was drawn to a range of cells of a layer, clipped to it.
function Blend.any_painted(buffer, x1, y1, x2, y2)
  if x1 < 1 then x1 = 1 end
  if y1 < 1 then y1 = 1 end
  if x2 > buffer.width then x2 = buffer.width end
  if y2 > buffer.height then y2 = buffer.height end
  local columns = x2 - x1 + 1
  if columns < 1 then return false end
  -- A single loop, because one within another would often end at once.
  for i = 0, columns * (y2 - y1 + 1) - 1 do
    local column = i % columns
    if Blend.is_painted(buffer, x1 + column, y1 + (i - column) / columns) then return true end
  end
  return false
end

-- Puts a glyph of a layer on the frame: at `at` of `from`, to cell x, y of `dst`.
local function put_glyph(dst, x, y, from, at, fg, bg, attrs, columns)
  local to = dst:_place_cell(x, y, fg, bg, attrs, columns) * CELL_WORDS
  local u32 = dst._u32
  u32[to], u32[to + 1] = from[at], from[at + 1]
  u32[to + 2] = bor(band(from[at + 2], 0xFF), lshift(columns, 8), lshift(attrs, 16))
end

-- Everything but a copy of an opaque cell. `columns` is 1, or 2 for a wide glyph.
local function blend_cell(dst, x, y, from, at, columns, opacity)
  local u32, to = dst._u32, ((y - 1) * dst.width + x - 1) * CELL_WORDS
  local fg, bg, attrs = from[at + 3], from[at + 4], rshift(from[at + 2], 16)
  if band(attrs, REVERSE) ~= 0 then
    -- The terminal would swap the colors after mixing, so they are swapped before.
    attrs = attrs - REVERSE
    if fg == 0 then fg = FLAG_RGB + default_fg end
    fg, bg = bg, fg
    if fg >= CLEAR then fg = u32[to + 4] end
    if fg == 0 then fg = FLAG_RGB + default_bg end
  end
  local word = from[at]
  local weight = rshift(weight_of(bg) * opacity, 8)
  local shown = rshift(weight_of(fg) * opacity, 8)
  -- A cell has room for one glyph. A space shows the text below through its background.
  -- Between two glyphs, the one that is easier to see wins.
  local below = u32[to]
  local keep = shown < 128 and below ~= 32 and below ~= 0
  if word == 32 and attrs == 0 and weight > 0 and weight < 256 then keep = true end
  if keep or from[at + 2] == UNTOUCHED then
    if weight > 0 then
      tint_cell(u32, to, bg, weight)
      if columns == 2 then tint_cell(u32, to + CELL_WORDS, bg, weight) end
    end
    return
  end
  bg = over(u32[to + 4], bg, weight)
  if shown < 256 then
    if bg < STEP then
      fg = FLAG_RGB + mix(rgb_of(bg, default_bg), rgb_of(fg, default_fg), shown)
    else
      fg = band(fg, COLOR_MASK) + TRANSPARENCY[shown] * STEP
    end
  end
  put_glyph(dst, x, y, from, at, fg, bg, attrs, columns)
end

-- One cell of a layer. `is_last` and `is_first` tell if it is at the edge of what is shown.
local function compose_cell(dst, x, y, from, at, opacity, is_first, is_last)
  local tail, bg = from[at + 2], from[at + 4]
  -- Nothing was drawn to most cells of most layers.
  if tail == UNTOUCHED and bg >= CLEAR then return end
  local columns = band(rshift(tail, 8), 0xFF)
  if columns == 1 then
    if opacity == 256 and bg < STEP and from[at + 3] < STEP then
      local u32, to = dst._u32, ((y - 1) * dst.width + x - 1) * CELL_WORDS
      if band(u32[to + 2], 0xFF00) == 256 then
        u32[to], u32[to + 1], u32[to + 2] = from[at], from[at + 1], tail
        u32[to + 3], u32[to + 4] = from[at + 3], bg
        return
      end
    end
    return blend_cell(dst, x, y, from, at, 1, opacity)
  end
  if columns == 2 and not is_last then return blend_cell(dst, x, y, from, at, 2, opacity) end
  if columns == 0 and not is_first then return end
  -- Half a glyph at the edge. Only its background is drawn.
  local weight = rshift(weight_of(bg) * opacity, 8)
  if weight >= 256 then
    dst:put_word(x, y, 32, 1, 0, bg, 0)
  elseif weight > 0 then
    tint_cell(dst._u32, ((y - 1) * dst.width + x - 1) * CELL_WORDS, bg, weight)
  end
end

local function compose_row(dst, x, y, from, at, count, opacity)
  if count < 3 then
    -- See tint_row.
    compose_cell(dst, x, y, from, at, opacity, true, count == 1)
    if count == 2 then
      compose_cell(dst, x + 1, y, from, at + CELL_WORDS, opacity, false, true)
    end
    return
  end
  for i = 0, count - 1 do
    compose_cell(dst, x + i, y, from, at + i * CELL_WORDS, opacity, i == 0, i == count - 1)
  end
end

-- Draws the layer `src` with its first cell at x, y of `dst`. `opacity` is from 0 to 256.
function Blend.compose(dst, src, x, y, opacity)
  local first_x, first_y, last_x, last_y = 1, 1, src.width, src.height
  if x < 1 then first_x = 2 - x end
  if y < 1 then first_y = 2 - y end
  if x + last_x - 1 > dst.width then last_x = dst.width - x + 1 end
  if y + last_y - 1 > dst.height then last_y = dst.height - y + 1 end
  if opacity <= 0 or last_x < first_x or last_y < first_y then return end

  local from, stride = src._u32, src.width * CELL_WORDS
  local left, top, count = x + first_x - 1, y - 1, last_x - first_x + 1
  local at = (first_y - 1) * stride + (first_x - 1) * CELL_WORDS
  if last_y - first_y < 2 then
    compose_row(dst, left, top + first_y, from, at, count, opacity)
    if last_y > first_y then
      compose_row(dst, left, top + last_y, from, at + stride, count, opacity)
    end
    return
  end
  for row = first_y, last_y do
    compose_row(dst, left, top + row, from, at, count, opacity)
    at = at + stride
  end
end

return Blend
