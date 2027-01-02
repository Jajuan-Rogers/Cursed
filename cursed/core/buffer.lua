local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift = bit.band, bit.bor, bit.lshift

local cell = require("cursed.core.cell")
local decode_ptr = require("cursed.core.sanitize").decode
local Color = cell.Color
local Style = cell.Style

local Buffer = {}
Buffer.__index = Buffer

local CELL_SIZE = cell.CELL_SIZE
local MAX_GLYPH_BYTES = cell.MAX_GLYPH_BYTES

-- Defensive upper bound on width*height so a malformed resize/terminal report
-- cannot trigger runaway allocation. ~4M cells * 20 bytes = ~80 MB.
local MAX_CELLS = 4194304

local function to_int(value, default)
  local number = tonumber(value)
  if not number or number ~= number or number == math.huge or number == -math.huge then
    return default or 0
  end
  return math.floor(number)
end

local function check_dims(width, height, label)
  local number = tonumber(width)
  if not number or number ~= number or number == math.huge or number == -math.huge then
    error(label .. " requires finite width", 3)
  end
  local number_h = tonumber(height)
  if not number_h or number_h ~= number_h or number_h == math.huge or number_h == -math.huge then
    error(label .. " requires finite height", 3)
  end
  local w = math.floor(number)
  local h = math.floor(number_h)
  if w < 0 or h < 0 then
    error(label .. " requires non-negative dimensions", 3)
  end
  if w * h > MAX_CELLS then
    error(label .. " dimensions exceed the cell cap", 3)
  end
  return w, h
end

local function index_of(self, x, y)
  return (y - 1) * self.width + (x - 1)
end

local function style_components(style, bg, attrs)
  local fg_value, bg_value, attrs_value = 0, 0, 0
  if type(style) == "table" then
    fg_value = style.fg or style.foreground or 0
    bg_value = style.bg or style.background or 0
    attrs_value = style.attrs or style.attr or 0
  elseif type(style) == "number" then
    fg_value = style
    bg_value = bg or 0
    attrs_value = attrs or 0
  end
  return fg_value, bg_value, band(attrs_value, 0xFFFF)
end

-- `_u8` and `_u32` view the storage of `cells`, which keeps it alive. The per-cell
-- writers use them because `cells[i].field` creates a cdata reference whenever it
-- runs outside a compiled trace. Offsets follow cell.assert_abi().
local function allocate_cells(self)
  self.cells = ffi.new("Cell[?]", self.count > 0 and self.count or 1)
  self._u8 = ffi.cast("uint8_t *", self.cells)
  self._u32 = ffi.cast("uint32_t *", self.cells)
end

local CELL_WORDS = CELL_SIZE / 4

-- As the background of a glyph: leaves the one that the cell already has.
local KEEP_BG = -1
Buffer.KEEP_BG = KEEP_BG
local LEN_OFFSET = 8
local WIDTH_OFFSET = 9

function Buffer.new(width, height)
  local w, h = check_dims(width, height, "Buffer.new")

  local self = setmetatable({
    width = w,
    height = h,
    count = w * h,
    see_through = false,
  }, Buffer)

  allocate_cells(self)
  self:clear()
  return self
end

function Buffer:index(x, y)
  return index_of(self, x, y)
end

local function set_empty(u32, idx, first_byte, ch_len, width, fg, bg, attrs)
  local base = idx * CELL_WORDS
  u32[base] = first_byte
  u32[base + 1] = 0
  u32[base + 2] = bor(ch_len, lshift(width, 8), lshift(attrs, 16))
  u32[base + 3] = fg
  u32[base + 4] = bg
end

-- Fills the cells `first`..`last` with one glyph of width 1. Buffer:clear and
-- Buffer:fill share this loop on purpose: the clear at the start of a frame gets it
-- compiled, so that widgets jump to that trace. A loop of their own would be unrolled
-- into the widget's trace, and its exits then hold more values than x64 has registers.
local function fill_cells(u32, first, last, word, ch_len, fg, bg, attrs)
  for idx = first, last do
    set_empty(u32, idx, word, ch_len, 1, fg, bg, attrs)
  end
end

local function fill_glyph(u32, idx, word, tail, fg)
  local base = idx * CELL_WORDS
  u32[base] = word
  u32[base + 1] = 0
  u32[base + 2] = tail
  u32[base + 3] = fg
end

-- The same, but leaves the backgrounds.
local function fill_glyphs(u32, first, last, word, tail, fg)
  if last - first < 2 then
    -- Short runs stay out of the loop, see has_control_or_c1.
    fill_glyph(u32, first, word, tail, fg)
    if last > first then fill_glyph(u32, last, word, tail, fg) end
    return
  end
  for base = first * CELL_WORDS, last * CELL_WORDS, CELL_WORDS do
    u32[base] = word
    u32[base + 1] = 0
    u32[base + 2] = tail
    u32[base + 3] = fg
  end
end

-- Copies one encoded codepoint (1..4 bytes) to offset `at` of the cell's glyph.
local function put_codepoint(u8, idx, at, ptr, i, span)
  local base = idx * CELL_SIZE
  local dst = base + at
  u8[dst] = ptr[i]
  if span > 1 then u8[dst + 1] = ptr[i + 1] end
  if span > 2 then u8[dst + 2] = ptr[i + 2] end
  if span > 3 then u8[dst + 3] = ptr[i + 3] end
  u8[base + LEN_OFFSET] = at + span
end

function Buffer:clear(style, bg, attrs)
  local fg_value, bg_value, attrs_value = style_components(style, bg, attrs)
  fill_cells(self._u32, 0, self.count - 1, 32, 1, fg_value, bg_value, attrs_value)
  return true
end

function Buffer:resize(new_w, new_h)
  local w, h = check_dims(new_w, new_h, "Buffer:resize")

  self.width = w
  self.height = h
  self.count = w * h
  allocate_cells(self)
  self:clear()
  return true
end

function Buffer:_blank_at(x, y, fg, bg, attrs)
  if bg == KEEP_BG then bg = self._u32[index_of(self, x, y) * CELL_WORDS + 4] end
  set_empty(self._u32, index_of(self, x, y), 32, 1, 1,
    fg or 0, bg or 0, band(attrs or 0, 0xFFFF))
end

local function clamp_utf8_len(source, start_i, byte_len)
  if byte_len <= MAX_GLYPH_BYTES then return byte_len end
  local limit = start_i + MAX_GLYPH_BYTES - 1
  local pos = start_i
  local last_end = start_i - 1
  while pos <= limit do
    local cp, next_i = cell.decode_utf8(source, pos)
    if not cp or next_i <= pos then break end
    if next_i - 1 > limit then break end
    last_end = next_i - 1
    pos = next_i
  end
  local clamped = last_end - start_i + 1
  if clamped < 0 then return 0 end
  return clamped
end

-- Whether the codepoint at `i` is a control character, and where the next one starts.
local function check_codepoint(str, i)
  local b = str:byte(i)
  if b < 0x80 then return b < 0x20 or b == 0x7F, i + 1 end
  local cp, next_i = cell.decode_utf8(str, i)
  return cp < 0xA0 or (cp == 0xFFFD and b <= 0x9F), next_i
end

-- The glyph of a cell is nearly always one codepoint, and seldom more than two. The loop
-- would run only once for it, and LuaJIT would blacklist it with everything that calls
-- set_cell: see aa_line_loop in raster_canvas.lua. So it is left to longer strings.
local function has_control_or_c1(str)
  local len = #str
  if len == 1 then
    local b = str:byte(1)
    return b < 0x20 or b >= 0x7F
  end
  local control, i = check_codepoint(str, 1)
  if control or i > len then return control end
  control, i = check_codepoint(str, i)
  if control or i > len then return control end
  i = 1
  while i <= len do
    control, i = check_codepoint(str, i)
    if control then return true end
  end
  return false
end

-- Repairs any wide glyph the write splits, then styles an empty cell (plus the
-- continuation of a wide one). The caller fills in ch and ch_len.
function Buffer:_place_cell(xi, yi, fg, bg, attrs, width)
  local idx = index_of(self, xi, yi)
  local u8 = self._u8
  local u32 = self._u32
  local width_at = idx * CELL_SIZE + WIDTH_OFFSET
  local fg_value = fg or 0
  local bg_value = bg or 0
  if bg_value == KEEP_BG then bg_value = u32[idx * CELL_WORDS + 4] end
  local attrs_value = band(attrs or 0, 0xFFFF)

  local old_width = u8[width_at]
  if old_width == 2 then
    if xi < self.width and u8[width_at + CELL_SIZE] == 0 then
      self:_blank_at(xi + 1, yi, fg_value, bg_value, attrs_value)
    end
  elseif old_width == 0 then
    if xi > 1 and u8[width_at - CELL_SIZE] == 2 then
      self:_blank_at(xi - 1, yi, fg_value, bg_value, attrs_value)
    end
  end

  if width == 2 and xi + 1 < self.width and u8[width_at + CELL_SIZE] == 2
    and u8[width_at + 2 * CELL_SIZE] == 0 then
    self:_blank_at(xi + 2, yi, fg_value, bg_value, attrs_value)
  end

  set_empty(u32, idx, 0, 0, width, fg_value, bg_value, attrs_value)
  if width == 2 then
    set_empty(u32, idx + 1, 0, 0, 0, fg_value, bg_value, attrs_value)
  end

  return idx
end

function Buffer:_set_cell_source(xi, yi, source, start_i, byte_len, fg, bg, attrs, width)
  local idx = self:_place_cell(xi, yi, fg, bg, attrs, width)
  local u8 = self._u8
  local base = idx * CELL_SIZE
  local n = clamp_utf8_len(source, start_i, byte_len)
  -- One codepoint has at most 4 bytes. Only longer clusters need the loop, which
  -- would otherwise split the traces of every caller that draws in a loop.
  if n > 0 then u8[base] = source:byte(start_i) end
  if n > 1 then u8[base + 1] = source:byte(start_i + 1) end
  if n > 2 then u8[base + 2] = source:byte(start_i + 2) end
  if n > 3 then u8[base + 3] = source:byte(start_i + 3) end
  if n > 4 then
    for k = 4, n - 1 do u8[base + k] = source:byte(start_i + k) end
  end
  u8[base + LEN_OFFSET] = n
  return idx
end

function Buffer:set_cell(x, y, ch_str, fg, bg, attrs, char_width)
  local xi = to_int(x, 0)
  local yi = to_int(y, 0)
  if xi < 1 or xi > self.width or yi < 1 or yi > self.height then
    return false
  end

  if ch_str == nil then
    ch_str = " "
  elseif type(ch_str) ~= "string" then
    ch_str = tostring(ch_str)
  end
  if #ch_str == 0 then ch_str = " " end
  if has_control_or_c1(ch_str) then
    return false
  end

  local width
  if char_width ~= nil then
    width = to_int(char_width, 1)
  else
    local cp = cell.decode_utf8(ch_str, 1)
    width = cell.char_width(cp)
    if width <= 0 then width = 1 end
  end

  if width < 0 then width = 0 end
  if width > 2 then width = 2 end
  if width == 2 and xi >= self.width then
    return false
  end

  self:_set_cell_source(xi, yi, ch_str, 1, #ch_str, fg, bg, attrs, width)
  return true
end

function Buffer:set_string(x, y, str, fg, bg, attrs, max_width)
  local yi = to_int(y, 0)
  if yi < 1 or yi > self.height then return 0 end
  if type(str) ~= "string" or #str == 0 then return 0 end

  local xi = to_int(x, 0)
  local max_w = nil
  if max_width ~= nil then
    max_w = to_int(max_width, 0)
    if max_w <= 0 then return 0 end
  end

  local limit_x = self.width
  if max_w and xi + max_w - 1 < limit_x then
    limit_x = xi + max_w - 1
  end

  local length = #str
  local first, after_first = cell.decode_utf8(str, 1)
  if after_first > length then
    -- A single glyph stays out of the loop, see has_control_or_c1.
    local b1 = str:byte(1)
    local width = (first == 0xFFFD and b1 >= 0x80 and b1 <= 0x9F) and 0 or cell.char_width(first)
    if width == 0 or xi < 1 or xi + width - 1 > limit_x then return 0 end
    self:_set_cell_source(xi, yi, str, 1, length, fg, bg, attrs, width)
    return width
  end

  local i = 1
  local last_idx = -1
  local written_cols = 0

  while i <= length do
    local b1 = str:byte(i)
    if b1 >= 0x20 and b1 < 0x7F then
      if xi >= 1 then
        if xi > limit_x or xi > self.width then
          break
        end
        last_idx = self:_set_cell_source(xi, yi, str, i, 1, fg, bg, attrs, 1)
        written_cols = written_cols + 1
      end
      xi = xi + 1
      i = i + 1
    else
      local cp, next_i = cell.decode_utf8(str, i)
      if not cp then break end
      local span = next_i - i
      local width = (cp == 0xFFFD and b1 >= 0x80 and b1 <= 0x9F) and 0 or cell.char_width(cp)

      if width == 0 then
        if cell.is_combining(cp) and last_idx >= 0 then
          local u8 = self._u8
          local base = last_idx * CELL_SIZE
          local old_len = u8[base + LEN_OFFSET]
          if old_len + span <= MAX_GLYPH_BYTES then
            for k = 0, span - 1 do
              u8[base + old_len + k] = str:byte(i + k)
            end
            u8[base + LEN_OFFSET] = old_len + span
          end
        end
      else
        if xi >= 1 then
          if xi + width - 1 > limit_x or xi + width - 1 > self.width then
            break
          end
          last_idx = self:_set_cell_source(xi, yi, str, i, span, fg, bg, attrs, width)
          written_cols = written_cols + width
        end
        xi = xi + width
      end

      i = next_i
    end
  end

  return written_cols
end

-- Buffer:set_string for `len` bytes at `ptr` (a `const uint8_t *`), without
-- creating a Lua string. Keep the two loops in step: strings are not read through
-- a pointer because the cast would allocate on every call. `offset` (default 0) is
-- where the bytes start, which spares callers an allocating `ptr + offset`.
function Buffer:set_bytes(x, y, ptr, len, fg, bg, attrs, max_width, offset)
  local yi = to_int(y, 0)
  if yi < 1 or yi > self.height then return 0 end
  if type(ptr) ~= "cdata" or ptr == nil then return 0 end
  local length = to_int(len, 0)
  if length <= 0 then return 0 end
  local i = to_int(offset, 0)
  if i < 0 then return 0 end
  length = i + length

  local xi = to_int(x, 0)
  local max_w = nil
  if max_width ~= nil then
    max_w = to_int(max_width, 0)
    if max_w <= 0 then return 0 end
  end

  local limit_x = self.width
  if max_w and xi + max_w - 1 < limit_x then
    limit_x = xi + max_w - 1
  end

  local u8 = self._u8
  local first, after_first = decode_ptr(ptr, i, length)
  if after_first >= length then
    -- A single glyph stays out of the loop, see has_control_or_c1.
    local width = cell.char_width(first)
    if width == 0 or xi < 1 or xi + width - 1 > limit_x then return 0 end
    put_codepoint(u8, self:_place_cell(xi, yi, fg, bg, attrs, width), 0, ptr, i, length - i)
    return width
  end

  local last_idx = -1
  local written_cols = 0

  while i < length do
    local b1 = ptr[i]
    if b1 >= 0x20 and b1 < 0x7F then
      if xi >= 1 then
        if xi > limit_x then break end
        last_idx = self:_place_cell(xi, yi, fg, bg, attrs, 1)
        put_codepoint(u8, last_idx, 0, ptr, i, 1)
        written_cols = written_cols + 1
      end
      xi = xi + 1
      i = i + 1
    else
      local cp, next_i = decode_ptr(ptr, i, length)
      local span = next_i - i
      local width = cell.char_width(cp)

      if width == 0 then
        if last_idx >= 0 and cell.is_combining(cp) then
          local old_len = u8[last_idx * CELL_SIZE + LEN_OFFSET]
          if old_len + span <= MAX_GLYPH_BYTES then
            put_codepoint(u8, last_idx, old_len, ptr, i, span)
          end
        end
      else
        if xi >= 1 then
          if xi + width - 1 > limit_x then break end
          last_idx = self:_place_cell(xi, yi, fg, bg, attrs, width)
          put_codepoint(u8, last_idx, 0, ptr, i, span)
          written_cols = written_cols + width
        end
        xi = xi + width
      end

      i = next_i
    end
  end

  return written_cols
end

-- Writes a glyph of one column, given as its UTF-8 bytes in a little-endian word. Cells
-- outside of the buffer are skipped. `word` is not checked.
function Buffer:put_word(x, y, word, ch_len, fg, bg, attrs)
  if x < 1 or y < 1 or x > self.width or y > self.height then return false end
  local idx = self:_place_cell(x, y, fg, bg, attrs, 1)
  self._u32[idx * CELL_WORDS] = word
  self._u8[idx * CELL_SIZE + LEN_OFFSET] = ch_len
  return true
end

-- The glyph of a cell as such a word. The cell must be inside of the buffer.
function Buffer:get_word(x, y)
  return self._u32[index_of(self, x, y) * CELL_WORDS]
end

-- Gives every cell with the default background this color instead.
function Buffer:set_default_bg(bg)
  local u32 = self._u32
  for at = 4, self.count * CELL_WORDS - 1, CELL_WORDS do
    if u32[at] == 0 then u32[at] = bg end
  end
end

-- One row of Buffer:fill.
local function fill_row(self, y, x1, x2, fg, bg, attrs, word, ch_len)
  local u8 = self._u8
  local first = index_of(self, x1, y)
  local last = first + x2 - x1
  local first_width = first * CELL_SIZE + WIDTH_OFFSET
  local last_width = last * CELL_SIZE + WIDTH_OFFSET
  if x1 > 1 and u8[first_width] == 0 and u8[first_width - CELL_SIZE] == 2 then
    self:_blank_at(x1 - 1, y, fg, bg, attrs)
  end
  if x2 < self.width and u8[last_width] == 2 and u8[last_width + CELL_SIZE] == 0 then
    self:_blank_at(x2 + 1, y, fg, bg, attrs)
  end
  if bg == KEEP_BG then
    fill_glyphs(self._u32, first, last, word, bor(ch_len, 256, lshift(attrs, 16)), fg)
  else
    fill_cells(self._u32, first, last, word, ch_len, fg, bg, attrs)
  end
end

-- Fills the cells of an inclusive range, clipped to the buffer, with spaces or with
-- `glyph`: one printable codepoint of width 1, which is not checked. Wide glyphs
-- cut by the left or right edge are repaired.
function Buffer:fill(x1, y1, x2, y2, fg, bg, attrs, glyph)
  local word, ch_len = 32, 1
  if glyph then
    local b1, b2, b3, b4 = glyph:byte(1, 4)
    word = bor(b1, lshift(b2 or 0, 8), lshift(b3 or 0, 16), lshift(b4 or 0, 24))
    ch_len = #glyph
  end
  return self:fill_word(x1, y1, x2, y2, fg, bg, attrs, word, ch_len)
end

-- Buffer:fill with the glyph given as in Buffer:put_word.
function Buffer:fill_word(x1, y1, x2, y2, fg, bg, attrs, word, ch_len)
  x1, y1, x2, y2 = to_int(x1, 1), to_int(y1, 1), to_int(x2, 0), to_int(y2, 0)
  if x1 < 1 then x1 = 1 end
  if y1 < 1 then y1 = 1 end
  if x2 > self.width then x2 = self.width end
  if y2 > self.height then y2 = self.height end
  if x2 < x1 or y2 < y1 then return end

  fg, bg, attrs = fg or 0, bg or 0, band(attrs or 0, 0xFFFF)
  if y2 - y1 < 2 then
    -- Most fills are one row high. They stay out of the loop, see has_control_or_c1.
    fill_row(self, y1, x1, x2, fg, bg, attrs, word, ch_len)
    if y2 > y1 then fill_row(self, y2, x1, x2, fg, bg, attrs, word, ch_len) end
    return
  end
  for y = y1, y2 do fill_row(self, y, x1, x2, fg, bg, attrs, word, ch_len) end
end

function Buffer:get_cell(x, y)
  local xi = to_int(x, 0)
  local yi = to_int(y, 0)
  if xi < 1 or xi > self.width or yi < 1 or yi > self.height then
    return nil
  end
  return self.cells[index_of(self, xi, yi)]
end

Buffer.cell_at = Buffer.get_cell

Buffer.Color = Color
Buffer.Style = Style

return Buffer
