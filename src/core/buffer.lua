local ffi = require("ffi")
local bit = require("bit")
local band = bit.band

local function load_cell()
  for _, name in ipairs({ "src.core.cell", "core.cell" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end

  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, load_err = loadfile(dir .. "/cell.lua")
    if loader then
      local mod = loader()
      package.loaded["src.core.cell"] = mod
      package.loaded["core.cell"] = mod
      return mod
    end
    error(load_err, 0)
  end

  return require("src.core.cell")
end

local cell = load_cell()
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

function Buffer.new(width, height)
  local w, h = check_dims(width, height, "Buffer.new")

  local self = setmetatable({
    width = w,
    height = h,
    count = w * h,
  }, Buffer)

  self.cells = ffi.new("Cell[?]", self.count > 0 and self.count or 1)
  self:clear()
  return self
end

function Buffer:index(x, y)
  return index_of(self, x, y)
end

local function zero_ch(c)
  local u32 = ffi.cast("uint32_t *", c.ch)
  u32[0] = 0
  u32[1] = 0
end

function Buffer:clear(style, bg, attrs)
  local fg_value, bg_value, attrs_value = style_components(style, bg, attrs)
  local cells = self.cells
  local count = self.count
  if count <= 0 then return true end

  local c0 = cells[0]
  zero_ch(c0)
  c0.ch[0] = 32
  c0.ch_len = 1
  c0.width = 1
  c0.fg = fg_value
  c0.bg = bg_value
  c0.attrs = attrs_value

  local filled = 1
  while filled < count do
    local chunk = count - filled
    if chunk > filled then chunk = filled end
    ffi.copy(cells + filled, cells, chunk * CELL_SIZE)
    filled = filled + chunk
  end
  return true
end

function Buffer:resize(new_w, new_h)
  local w, h = check_dims(new_w, new_h, "Buffer:resize")

  self.width = w
  self.height = h
  self.count = w * h
  self.cells = ffi.new("Cell[?]", self.count > 0 and self.count or 1)
  self:clear()
  return true
end

function Buffer:_blank_at(x, y, fg, bg, attrs)
  local c = self.cells[index_of(self, x, y)]
  zero_ch(c)
  c.ch[0] = 32
  c.ch_len = 1
  c.width = 1
  c.fg = fg or 0
  c.bg = bg or 0
  c.attrs = band(attrs or 0, 0xFFFF)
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

local function has_control_or_c1(str)
  local len = #str
  if len == 1 then
    local b = str:byte(1)
    if b >= 0x20 and b < 0x7F then return false end
    return true
  end
  local i = 1
  while i <= len do
    local b = str:byte(i)
    if b < 0x20 or b == 0x7F then return true end
    if b < 0x80 then
      i = i + 1
    else
      local cp, next_i = cell.decode_utf8(str, i)
      if not cp then break end
      if cp < 0x20 or (cp >= 0x7F and cp < 0xA0) then return true end
      if cp == 0xFFFD and b >= 0x80 and b <= 0x9F then return true end
      i = (next_i and next_i > i) and next_i or (i + 1)
    end
  end
  return false
end

function Buffer:_write_glyph(idx, source, start_i, byte_len, fg, bg, attrs, width)
  local c = self.cells[idx]
  zero_ch(c)
  local n = clamp_utf8_len(source, start_i, byte_len)
  for k = 0, n - 1 do
    c.ch[k] = source:byte(start_i + k)
  end
  c.ch_len = n
  c.width = width
  c.fg = fg or 0
  c.bg = bg or 0
  c.attrs = band(attrs or 0, 0xFFFF)
end

function Buffer:_set_cell_source(xi, yi, source, start_i, byte_len, fg, bg, attrs, width)
  local idx = index_of(self, xi, yi)
  local cells = self.cells
  local fg_value = fg or 0
  local bg_value = bg or 0
  local attrs_value = band(attrs or 0, 0xFFFF)

  local old = cells[idx]
  if old.width == 2 then
    if xi < self.width and cells[idx + 1].width == 0 then
      self:_blank_at(xi + 1, yi, fg_value, bg_value, attrs_value)
    end
  elseif old.width == 0 then
    if xi > 1 and cells[idx - 1].width == 2 then
      self:_blank_at(xi - 1, yi, fg_value, bg_value, attrs_value)
    end
  end

  if width == 2 then
    if xi < self.width then
      local right = cells[idx + 1]
      if right.width == 2 and xi + 1 < self.width and cells[idx + 2].width == 0 then
        self:_blank_at(xi + 2, yi, fg_value, bg_value, attrs_value)
      end
    end
  end

  self:_write_glyph(idx, source, start_i, byte_len, fg_value, bg_value, attrs_value, width)

  if width == 2 then
    local cont = cells[idx + 1]
    zero_ch(cont)
    cont.ch_len = 0
    cont.width = 0
    cont.fg = fg_value
    cont.bg = bg_value
    cont.attrs = attrs_value
  end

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
          local c = self.cells[last_idx]
          local old_len = c.ch_len
          if old_len + span <= MAX_GLYPH_BYTES then
            for k = 0, span - 1 do
              c.ch[old_len + k] = str:byte(i + k)
            end
            c.ch_len = old_len + span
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
