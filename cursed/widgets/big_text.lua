-- Large text drawn with a built-in 5x7 bitmap font.
local ffi = require("ffi")
local bit = require("bit")
local band, rshift = bit.band, bit.rshift
local floor = math.floor

local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local cell = require("cursed.core.cell")
local Blitter = require("cursed.media.blitter")

local WHERE = "tui.big_text"
local MAX_BYTES = 4096
local MAX_SPACING = 16
local KEYS = Options.set_of("text mode align color bg spacing wrap")
local ALIGNS = Options.set_of("left center right")

-- Classic public-domain 5x7 LCD font for 0x20..0x7E: 5 column bytes per glyph, with
-- the top row in bit 0. The last glyph, a hollow box, stands for everything else.
local FONT_HEX =
  "0000000000" .. "00005F0000" .. "0007000700" .. "147F147F14" ..
  "242A7F2A12" .. "2313086462" .. "3649552250" .. "0005030000" ..
  "001C224100" .. "0041221C00" .. "14083E0814" .. "08083E0808" ..
  "0050300000" .. "0808080808" .. "0060600000" .. "2010080402" ..
  "3E5149453E" .. "00427F4000" .. "4261514946" .. "2141454B31" ..
  "1814127F10" .. "2745454539" .. "3C4A494930" .. "0171090503" ..
  "3649494936" .. "064949291E" .. "0036360000" .. "0056360000" ..
  "0814224100" .. "1414141414" .. "0041221408" .. "0201510906" ..
  "324979413E" .. "7E1111117E" .. "7F49494936" .. "3E41414122" ..
  "7F4141221C" .. "7F49494941" .. "7F09090901" .. "3E4149497A" ..
  "7F0808087F" .. "00417F4100" .. "2040413F01" .. "7F08142241" ..
  "7F40404040" .. "7F020C027F" .. "7F0408107F" .. "3E4141413E" ..
  "7F09090906" .. "3E4151215E" .. "7F09192946" .. "4649494931" ..
  "01017F0101" .. "3F4040403F" .. "1F2040201F" .. "3F4038403F" ..
  "6314081463" .. "0708700807" .. "6151494543" .. "007F414100" ..
  "0204081020" .. "0041417F00" .. "0402010204" .. "4040404040" ..
  "0001020400" .. "2054545478" .. "7F48444438" .. "3844444420" ..
  "384444487F" .. "3854545418" .. "087E090102" .. "0C5252523E" ..
  "7F08040478" .. "00447D4000" .. "2040443D00" .. "7F10284400" ..
  "00417F4000" .. "7C04180478" .. "7C08040478" .. "3844444438" ..
  "7C14141408" .. "081414187C" .. "7C08040408" .. "4854545420" ..
  "043F444020" .. "3C4040207C" .. "1C2040201C" .. "3C4030403C" ..
  "4428102844" .. "0C5050503C" .. "4464544C44" .. "0008364100" ..
  "00007F0000" .. "0041360800" .. "0201020402" .. "7F4141417F"

local GLYPHS = 96
local FALLBACK = GLYPHS - 1
local GLYPH_COLS = 5
assert(#FONT_HEX == GLYPHS * GLYPH_COLS * 2, "big_text: font length")

local function font_pixel(glyph, column, row)
  if column >= GLYPH_COLS or row >= 7 then return 0 end
  local at = (glyph * GLYPH_COLS + column) * 2
  return band(rshift(tonumber(FONT_HEX:sub(at + 1, at + 2), 16), row), 1)
end

local function utf8_char(cp)
  if cp < 0x10000 then
    return string.char(0xE0 + rshift(cp, 12), 0x80 + band(rshift(cp, 6), 0x3F),
      0x80 + band(cp, 0x3F))
  end
  return string.char(0xF0 + rshift(cp, 18), 0x80 + band(rshift(cp, 12), 0x3F),
    0x80 + band(rshift(cp, 6), 0x3F), 0x80 + band(cp, 0x3F))
end

local HALFBLOCKS = { "▀", "▄", "█" }
local OCTANTS, SEXTANTS, BRAILLE = {}, {}, {}
for mask = 1, 63 do
  SEXTANTS[mask] = utf8_char(0x1FB00 + mask - 1 - (mask > 21 and 1 or 0)
    - (mask > 42 and 1 or 0))
end
SEXTANTS[21], SEXTANTS[42], SEXTANTS[63] = "▌", "▐", "█"
for mask = 1, 255 do
  BRAILLE[mask] = utf8_char(0x2800 + mask)
  OCTANTS[mask] = ffi.string(Blitter.OCTANT_GLYPHS[mask], Blitter.OCTANT_LENGTHS[mask])
end

-- A mode packs px_w x px_h font pixels into one cell, whose glyph is glyphs[mask].
-- `weights` are the mask bits of those pixels, row by row. `stretch` repeats a cell.
-- `masks` holds cols x rows cells for every glyph of the font.
local function new_mode(px_w, px_h, stretch, line_height, weights, glyphs)
  local cols = math.ceil(GLYPH_COLS / px_w) * stretch
  local rows = math.ceil(7 / px_h)
  local masks = ffi.new("uint8_t[?]", GLYPHS * cols * rows)
  local at = 0
  for glyph = 0, GLYPHS - 1 do
    for row = 0, rows - 1 do
      for col = 0, cols - 1 do
        local mask, left = 0, floor(col / stretch) * px_w
        for sy = 0, px_h - 1 do
          for sx = 0, px_w - 1 do
            mask = mask + font_pixel(glyph, left + sx, row * px_h + sy)
              * weights[sy * px_w + sx + 1]
          end
        end
        masks[at] = mask
        at = at + 1
      end
    end
  end
  return { px_w = px_w, stretch = stretch, cols = cols, rows = rows,
    line_height = line_height, masks = masks, glyphs = glyphs }
end

local MODES = {
  halfblock = new_mode(1, 2, 1, 4, { 1, 2 }, HALFBLOCKS),
  octant = new_mode(2, 4, 1, 2, { 1, 2, 4, 8, 16, 32, 64, 128 }, OCTANTS),
  sextant = new_mode(2, 3, 1, 3, { 1, 2, 4, 8, 16, 32 }, SEXTANTS),
  braille = new_mode(2, 4, 1, 2,
    { 0x01, 0x08, 0x02, 0x10, 0x04, 0x20, 0x40, 0x80 }, BRAILLE),
  block = new_mode(1, 1, 2, 8, { 1 }, { "█" }),
  ascii = new_mode(1, 1, 1, 8, { 1 }, { "#" }),
}

local BigText = {}
BigText.__index = BigText

local function read_text(value)
  local text = Options.text(WHERE, "text", value, true) or ""
  if #text > MAX_BYTES then
    error(WHERE .. ": text must be at most " .. MAX_BYTES .. " bytes", 0)
  end
  return text
end

-- Splits the text into font glyphs. `breaks` marks the first glyph after a "\n".
local function decode(self)
  local text, glyphs, starts = self.text, self._glyphs, self._par_start
  local count, paragraphs = 0, 0
  if #text > 0 then
    paragraphs = 1
    starts[1] = 1
  end
  local i = 1
  while i <= #text do
    local cp, next_i = cell.decode_utf8(text, i)
    if cp == 10 then
      paragraphs = paragraphs + 1
      starts[paragraphs] = count + 1
    elseif cp == 9 then
      count = count + 1
      glyphs[count] = 0
    elseif cp >= 0x20 and cp <= 0x7E then
      count = count + 1
      glyphs[count] = cp - 0x20
    elseif cell.char_width(cp) > 0 then
      count = count + 1
      glyphs[count] = FALLBACK
    end
    i = next_i
  end
  starts[paragraphs + 1] = count + 1
  self._par_count = paragraphs
end

local function layout(self, max_glyphs)
  local glyphs, starts = self._glyphs, self._par_start
  local first, last = self._line_first, self._line_last
  local lines = 0
  for p = 1, self._par_count do
    local from, to = starts[p], starts[p + 1] - 1
    while self.wrap and to - from + 1 > max_glyphs do
      -- Break at the last space that fits, or within a word that is too long.
      local stop, skip = from + max_glyphs - 1, 0
      for i = from + max_glyphs, from + 1, -1 do
        if glyphs[i] == 0 then
          stop, skip = i - 1, 1
          break
        end
      end
      lines = lines + 1
      first[lines], last[lines] = from, stop
      from = stop + 1 + skip
    end
    lines = lines + 1
    first[lines], last[lines] = from, to
  end
  self._line_count, self._max_glyphs = lines, max_glyphs
end

local function set_step(self)
  local mode = self._mode
  self._step = math.ceil((GLYPH_COLS + self.spacing) / mode.px_w) * mode.stretch
end

---@param opts? table|string|number
BigText.new = Options.guard(function(opts)
  if type(opts) == "string" or type(opts) == "number" then opts = { text = opts } end
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  local mode = Options.choice(WHERE, "mode",
    opts.mode == nil and "halfblock" or opts.mode, MODES)
  local spacing = Options.number(WHERE, "spacing", opts.spacing, 0, MAX_SPACING) or 1
  if spacing ~= floor(spacing) then error(WHERE .. ": spacing must be an integer", 0) end
  local self = setmetatable({
    text = read_text(opts.text),
    mode = mode,
    align = Options.choice(WHERE, "align", opts.align == nil and "left" or opts.align, ALIGNS),
    color = Options.color(WHERE, "color", opts.color) or 0,
    bg = Options.color(WHERE, "bg", opts.bg) or 0,
    spacing = spacing,
    wrap = Options.boolean(WHERE, "wrap", opts.wrap, false),
    _mode = MODES[mode],
    _step = 0,
    _glyphs = {},
    _par_start = {},
    _par_count = 0,
    _line_first = {},
    _line_last = {},
    _line_count = 0,
    -- The line length the lines were laid out for; 0 if they have to be redone.
    _max_glyphs = 0,
  }, BigText)
  set_step(self)
  decode(self)
  return self
end)

local assign_text = Options.guard(function(self, value)
  if value == nil then error(WHERE .. ": text must be text, got nil", 0) end
  local text = read_text(value)
  self._source = value
  if text ~= self.text then
    self.text = text
    decode(self)
    self._max_glyphs = 0
  end
  return self
end)

-- Cheap enough for every frame while the text stays the same.
function BigText:set_text(text)
  if text ~= nil and text == self._source then return self end
  return assign_text(self, text)
end

BigText.set_mode = Options.guard(function(self, mode)
  self.mode = Options.choice(WHERE, "mode", mode, MODES)
  self._mode = MODES[mode]
  set_step(self)
  self._max_glyphs = 0
  return self
end)

BigText.set_align = Options.guard(function(self, align)
  self.align = Options.choice(WHERE, "align", align, ALIGNS)
  return self
end)

-- As with g.color, an omitted color is the terminal default.
BigText.set_color = Options.guard(function(self, color, bg)
  color, bg = Options.color(WHERE, "color", color), Options.color(WHERE, "bg", bg)
  self.color, self.bg = color or 0, bg or 0
  return self
end)

-- The size in cells of the text without wrapping.
function BigText:measure()
  local starts, count = self._par_start, self._par_count
  if count == 0 then return 0, 0 end
  local longest = 0
  for p = 1, count do
    local length = starts[p + 1] - starts[p]
    if length > longest then longest = length end
  end
  local mode = self._mode
  local cols = longest > 0 and (longest - 1) * self._step + mode.cols or 0
  return cols, (count - 1) * mode.line_height + mode.rows
end

-- Draws the part of one font glyph that is within the given cells.
local function draw_glyph(buffer, mode, glyph, x, y, x1, y1, x2, y2, fg, bg)
  local masks, glyphs, cols = mode.masks, mode.glyphs, mode.cols
  local base = glyph * cols * mode.rows
  local col1, col2 = x1 > x and x1 - x or 0, x2 - x
  local row1, row2 = y1 > y and y1 - y or 0, y2 - y
  if col2 > cols - 1 then col2 = cols - 1 end
  if row2 > mode.rows - 1 then row2 = mode.rows - 1 end
  for row = row1, row2 do
    for col = col1, col2 do
      local mask = masks[base + row * cols + col]
      if mask ~= 0 then
        buffer:set_cell(x + col, y + row, glyphs[mask], fg, bg, 0, 1)
      end
    end
  end
end

function BigText:render(frame, rect)
  local buffer = frame.buffer
  local x1, y1, width, height = Common.clip_rect(rect, buffer)
  if width <= 0 or height <= 0 then return false end
  local x2, y2 = x1 + width - 1, y1 + height - 1
  local fg, bg = self.color, self.bg
  if bg ~= 0 then buffer:fill(x1, y1, x2, y2, fg, bg, 0) end

  local left, top = Common.to_int(rect.x, 1), Common.to_int(rect.y, 1)
  local full_width = Common.to_int(rect.width, 0)
  local mode, step = self._mode, self._step
  local max_glyphs = floor((full_width - mode.cols) / step) + 1
  if max_glyphs < 1 then max_glyphs = 1 end
  if self._max_glyphs == 0 or (self.wrap and self._max_glyphs ~= max_glyphs) then
    layout(self, max_glyphs)
  end

  local line_height = mode.line_height
  local line1 = floor((y1 - top) / line_height) + 1
  local line2 = floor((y2 - top) / line_height) + 1
  if line2 > self._line_count then line2 = self._line_count end
  local glyphs, align = self._glyphs, self.align
  for line = line1, line2 do
    local first, last = self._line_first[line], self._line_last[line]
    local x = left
    local free = full_width - (last - first) * step - mode.cols
    if free > 0 then
      if align == "center" then
        x = left + floor(free / 2)
      elseif align == "right" then
        x = left + free
      end
    end
    local y = top + (line - 1) * line_height
    local from, to = floor((x1 - x) / step), floor((x2 - x) / step)
    if from < 0 then from = 0 end
    if to > last - first then to = last - first end
    for i = from, to do
      local glyph = glyphs[first + i]
      if glyph ~= 0 then
        draw_glyph(buffer, mode, glyph, x + i * step, y, x1, y1, x2, y2, fg, bg)
      end
    end
  end
  return true
end

return BigText
