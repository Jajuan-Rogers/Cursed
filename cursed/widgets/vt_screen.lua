-- VT100/xterm screen and scrollback for the PTY widget. Child bytes are untrusted:
-- only validated, control-free glyphs ever reach the cell arrays.
local ffi = require("ffi")
local bit = require("bit")
local cell = require("cursed.core.cell")
local Common = require("cursed.widgets.common")

local band, bor, bxor, rshift = bit.band, bit.bor, bit.bxor, bit.rshift
local floor, ceil, huge = math.floor, math.ceil, math.huge
local char_width, is_combining = cell.char_width, cell.is_combining
local to_int = Common.to_int

local MAX_DIM = 1000
local MAX_CELLS = 4194304
local REPLY_CAP = 256
local PALETTE, RGB = 0x01000000, 0x02000000
local BOLD, DIM, ITALIC, UNDERLINE, BLINK, REVERSE, STRIKE =
  0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40

-- "unsigned char", or just "char" where that is unsigned, as on ARM Linux.
local BYTE_NAME = tostring(ffi.typeof("uint8_t[1]")):match("^ctype<(.-) ?%[")

local GROUND, ESC, CSI, CHARSET, STRING, STRING_ESC, ESC_INTER = 0, 1, 2, 3, 4, 5, 6

-- DEC special graphics for bytes 0x5F..0x7E.
local GRAPHICS = ffi.new("int32_t[32]", {
  0x20, 0x25C6, 0x2592, 0x2409, 0x240C, 0x240D, 0x240A, 0xB0,
  0xB1, 0x2424, 0x240B, 0x2518, 0x2510, 0x250C, 0x2514, 0x253C,
  0x23BA, 0x23BB, 0x2500, 0x23BC, 0x23BD, 0x251C, 0x2524, 0x2534,
  0x252C, 0x2502, 0x2264, 0x2265, 0x3C0, 0x2260, 0xA3, 0xB7,
})

local VtScreen = {}
VtScreen.__index = VtScreen

-- Grid ---------------------------------------------------------------------

-- The glyph is also viewed as two words so that copies need no byte loop.
local function blank_cell(g, i, bg)
  g.g32[i * 2] = 32
  g.g32[i * 2 + 1] = 0
  g.len[i] = 1
  g.wid[i] = 1
  g.attr[i] = 0
  g.fg[i] = 0
  g.bg[i] = bg
end

local function blank_glyph(g, i)
  g.g32[i * 2] = 32
  g.g32[i * 2 + 1] = 0
  g.len[i] = 1
  g.wid[i] = 1
end

local function copy_cell(dg, d, sg, s)
  dg.g32[d * 2] = sg.g32[s * 2]
  dg.g32[d * 2 + 1] = sg.g32[s * 2 + 1]
  dg.len[d] = sg.len[s]
  dg.wid[d] = sg.wid[s]
  dg.attr[d] = sg.attr[s]
  dg.fg[d] = sg.fg[s]
  dg.bg[d] = sg.bg[s]
end

-- `map` holds row slots, so region scrolls permute integers instead of cells.
local function new_grid(cols, rows, max_history)
  local cap = max_history + rows
  local n = cap * cols
  local glyph = ffi.new("uint8_t[?]", n * 8)
  local g = {
    glyph = glyph,
    g32 = ffi.cast("uint32_t *", glyph),
    len = ffi.new("uint8_t[?]", n),
    wid = ffi.new("uint8_t[?]", n),
    attr = ffi.new("uint16_t[?]", n),
    fg = ffi.new("uint32_t[?]", n),
    bg = ffi.new("uint32_t[?]", n),
    map = ffi.new("int32_t[?]", cap),
    cap = cap, head = 0, count = 0, max = max_history, cols = cols,
  }
  for i = 0, cap - 1 do g.map[i] = i end
  for i = 0, n - 1 do blank_cell(g, i, 0) end
  return g
end

local function row_base(g, y)
  return g.map[(g.head + g.count + y) % g.cap] * g.cols
end

local function mark_rows(self, y0, y1)
  for y = y0, y1 do self._dirty[y] = 1 end
end

local function mark_all(self)
  mark_rows(self, 0, self.rows - 1)
end

-- Editing ------------------------------------------------------------------

-- Blanks a wide glyph that straddles the boundary before column x.
local function split(self, base, x)
  local g = self._g
  if x > 0 and x < self.cols and g.wid[base + x] == 0 then
    blank_glyph(g, base + x - 1)
    blank_glyph(g, base + x)
  end
end

-- Erases columns [x0, x1) with the current background (BCE).
local function erase_span(self, y, x0, x1)
  local g = self._g
  local base = row_base(g, y)
  split(self, base, x0)
  split(self, base, x1)
  local bg = self._bg
  for x = x0, x1 - 1 do blank_cell(g, base + x, bg) end
  self._dirty[y] = 1
end

local function erase_rows(self, y0, y1)
  for y = y0, y1 do erase_span(self, y, 0, self.cols) end
end

-- Positive n moves content up, negative n moves it down.
local function rotate(self, top, bot, n)
  local g = self._g
  local map, tmp = g.map, self._tmp
  local size = bot - top + 1
  local first = g.head + g.count + top
  for y = 0, size - 1 do tmp[y] = map[(first + y) % g.cap] end
  for y = 0, size - 1 do map[(first + y) % g.cap] = tmp[(y + n) % size] end
  if n > 0 then
    erase_rows(self, bot - n + 1, bot)
  else
    erase_rows(self, top, top - n - 1)
  end
  mark_rows(self, top, bot)
end

local function scroll_up(self, top, bot, n, history)
  local size = bot - top + 1
  if n > size then n = size end
  if n <= 0 then return end
  if not (history and top == 0 and bot == self.rows - 1) then
    return rotate(self, top, bot, n)
  end
  local g = self._g
  for _ = 1, n do
    if g.count < g.max then
      g.count = g.count + 1
    else
      g.head = (g.head + 1) % g.cap
    end
    -- keep a scrolled-up viewport on the same lines
    if self._view > 0 then
      self._view = self._view + 1
      if self._view > g.count then self._view = g.count end
    end
    erase_span(self, self.rows - 1, 0, self.cols)
  end
  mark_all(self)
end

local function scroll_down(self, top, bot, n)
  local size = bot - top + 1
  if n > size then n = size end
  if n > 0 then rotate(self, top, bot, -n) end
end

local function linefeed(self)
  self._pending = false
  if self._cy == self._bot then
    scroll_up(self, self._top, self._bot, 1, true)
  elseif self._cy < self.rows - 1 then
    self._cy = self._cy + 1
  end
end

local function reverse_index(self)
  self._pending = false
  if self._cy == self._top then
    scroll_down(self, self._top, self._bot, 1)
  elseif self._cy > 0 then
    self._cy = self._cy - 1
  end
end

local function insert_chars(self, n)
  local g, cols, cx = self._g, self.cols, self._cx
  if n > cols - cx then n = cols - cx end
  local base = row_base(g, self._cy)
  split(self, base, cx)
  split(self, base, cols - n)
  for x = cols - 1, cx + n, -1 do copy_cell(g, base + x, g, base + x - n) end
  local bg = self._bg
  for x = cx, cx + n - 1 do blank_cell(g, base + x, bg) end
  self._dirty[self._cy] = 1
end

local function delete_chars(self, n)
  local g, cols, cx = self._g, self.cols, self._cx
  if n > cols - cx then n = cols - cx end
  local base = row_base(g, self._cy)
  split(self, base, cx)
  split(self, base, cx + n)
  for x = cx, cols - 1 - n do copy_cell(g, base + x, g, base + x + n) end
  local bg = self._bg
  for x = cols - n, cols - 1 do blank_cell(g, base + x, bg) end
  self._dirty[self._cy] = 1
end

-- Printing -----------------------------------------------------------------

local function encode(out, cp)
  if cp < 0x80 then
    out[0] = cp
    return 1
  elseif cp < 0x800 then
    out[0] = bor(0xC0, rshift(cp, 6))
    out[1] = bor(0x80, band(cp, 63))
    return 2
  elseif cp < 0x10000 then
    out[0] = bor(0xE0, rshift(cp, 12))
    out[1] = bor(0x80, band(rshift(cp, 6), 63))
    out[2] = bor(0x80, band(cp, 63))
    return 3
  end
  out[0] = bor(0xF0, rshift(cp, 18))
  out[1] = bor(0x80, band(rshift(cp, 12), 63))
  out[2] = bor(0x80, band(rshift(cp, 6), 63))
  out[3] = bor(0x80, band(cp, 63))
  return 4
end

local function put(self, cp, w)
  local cols = self.cols
  if w == 2 and cols == 1 then cp, w = 32, 1 end
  if self._pending then
    if self._autowrap then
      self._cx = 0
      linefeed(self)
    end
    self._pending = false
  end
  if w == 2 and self._cx == cols - 1 then
    if self._autowrap then
      self._cx = 0
      linefeed(self)
    else
      self._cx = cols - 2
    end
  end
  if self._insert then insert_chars(self, w) end

  local g, cx = self._g, self._cx
  local base = row_base(g, self._cy)
  split(self, base, cx)
  split(self, base, cx + w)
  local i = base + cx
  local enc = self._enc
  local n = encode(enc, cp)
  g.g32[i * 2] = 0
  g.g32[i * 2 + 1] = 0
  for k = 0, n - 1 do g.glyph[i * 8 + k] = enc[k] end
  g.len[i] = n
  g.wid[i] = w
  g.attr[i] = self._attrs
  g.fg[i] = self._fg
  g.bg[i] = self._bg
  if w == 2 then
    blank_cell(g, i + 1, self._bg)
    g.len[i + 1] = 0
    g.wid[i + 1] = 0
    g.attr[i + 1] = self._attrs
    g.fg[i + 1] = self._fg
  end
  self._dirty[self._cy] = 1
  cx = cx + w
  if cx >= cols then
    cx = cols - 1
    self._pending = true
  end
  self._cx = cx
end

local function combine(self, cp)
  local x = self._cx
  if not self._pending then x = x - 1 end
  if x < 0 then return end
  local g = self._g
  local base = row_base(g, self._cy)
  if g.wid[base + x] == 0 then x = x - 1 end
  local i = base + x
  local enc = self._enc
  local n = encode(enc, cp)
  local len = g.len[i]
  if len + n > 8 then return end
  for k = 0, n - 1 do g.glyph[i * 8 + len + k] = enc[k] end
  g.len[i] = len + n
  self._dirty[self._cy] = 1
end

local function graphics_active(self)
  if self._shift == 0 then return self._g0 == 1 end
  return self._g1 == 1
end

local function print_cp(self, cp)
  if cp >= 0x80 and cp <= 0x9F then return end
  if cp >= 0x5F and cp <= 0x7E and graphics_active(self) then
    cp = GRAPHICS[cp - 0x5F]
  end
  local w = 1
  if cp >= 0x7F then
    w = char_width(cp)
    if w <= 0 then
      if is_combining(cp) then combine(self, cp) end
      return
    end
  end
  self._last_cp, self._last_w = cp, w
  put(self, cp, w)
end

-- Fast path for a run of printable ASCII; returns the next unread index.
local function ascii_run(self, p, i, n)
  if self._pending then
    if self._autowrap then
      self._cx = 0
      linefeed(self)
    end
    self._pending = false
  end
  local g, cx, cols = self._g, self._cx, self.cols
  local stop = i + cols - cx
  if stop > n then stop = n end
  local j = i + 1
  while j < stop do
    local b = p[j]
    if b < 32 or b >= 127 then break end
    j = j + 1
  end
  local count = j - i
  local base = row_base(g, self._cy)
  split(self, base, cx)
  split(self, base, cx + count)
  local fg, bg, attrs = self._fg, self._bg, self._attrs
  local at = base + cx
  for k = 0, count - 1 do
    local c = at + k
    g.g32[c * 2] = p[i + k]
    g.g32[c * 2 + 1] = 0
    g.len[c] = 1
    g.wid[c] = 1
    g.attr[c] = attrs
    g.fg[c] = fg
    g.bg[c] = bg
  end
  self._last_cp, self._last_w = p[j - 1], 1
  self._dirty[self._cy] = 1
  cx = cx + count
  if cx >= cols then
    cx = cols - 1
    self._pending = true
  end
  self._cx = cx
  return j
end

-- Cursor, screens, reset ----------------------------------------------------

local function move_to(self, x, y)
  if x < 0 then x = 0 elseif x > self.cols - 1 then x = self.cols - 1 end
  if y < 0 then y = 0 elseif y > self.rows - 1 then y = self.rows - 1 end
  self._cx, self._cy = x, y
  self._pending = false
end

-- Row addressing as CUP/VPA see it (relative to the region in origin mode).
local function address_row(self, row)
  if not self._origin then return row end
  row = row + self._top
  if row > self._bot then row = self._bot end
  return row
end

local function home(self)
  move_to(self, 0, address_row(self, 0))
end

local function new_slot()
  return { x = 0, y = 0, pending = false, fg = 0, bg = 0, attrs = 0,
    origin = false, g0 = 0, g1 = 0, shift = 0 }
end

local function reset_slot(s)
  s.x, s.y, s.pending, s.fg, s.bg, s.attrs = 0, 0, false, 0, 0, 0
  s.origin, s.g0, s.g1, s.shift = false, 0, 0, 0
end

local function save_cursor(self)
  local s = self.alt_active and self._saved_alt or self._saved_main
  s.x, s.y, s.pending = self._cx, self._cy, self._pending
  s.fg, s.bg, s.attrs = self._fg, self._bg, self._attrs
  s.origin, s.g0, s.g1, s.shift = self._origin, self._g0, self._g1, self._shift
end

local function restore_cursor(self)
  local s = self.alt_active and self._saved_alt or self._saved_main
  move_to(self, s.x, s.y)
  self._pending = s.pending and self._cx == self.cols - 1
  self._fg, self._bg, self._attrs = s.fg, s.bg, s.attrs
  self._origin, self._g0, self._g1, self._shift = s.origin, s.g0, s.g1, s.shift
end

local function set_alt(self, on)
  if on == self.alt_active then return end
  if on then self._main_cy = self._cy end
  self.alt_active = on
  self._g = on and self._alt or self._main
  self._view = 0
  mark_all(self)
end

local function reset_tabs(self)
  for x = 0, MAX_DIM - 1 do
    self._tabs[x] = (x > 0 and x % 8 == 0) and 1 or 0
  end
end

local function soft_reset(self)
  self.cursor_visible = true
  self.app_cursor = false
  self._origin, self._autowrap, self._insert = false, true, false
  self._top, self._bot = 0, self.rows - 1
  self._fg, self._bg, self._attrs = 0, 0, 0
  self._g0, self._g1, self._shift = 0, 0, 0
  self._pending = false
  reset_slot(self._saved_main)
  reset_slot(self._saved_alt)
end

local function full_reset(self)
  set_alt(self, false)
  soft_reset(self)
  self.bracketed_paste = false
  self._view = 0
  self._cx, self._cy, self._main_cy = 0, 0, 0
  self._state, self._need, self._scount = GROUND, 0, 0
  self._last_cp, self._last_w = 0, 1
  reset_tabs(self)
  self._g = self._alt
  erase_rows(self, 0, self.rows - 1)
  self._g = self._main
  erase_rows(self, 0, self.rows - 1)
end

-- Replies ------------------------------------------------------------------

local function put_text(out, pos, text)
  for i = 1, #text do
    out[pos] = text:byte(i)
    pos = pos + 1
  end
  return pos
end

local function put_number(out, pos, v)
  local d = 1
  while v >= d * 10 do d = d * 10 end
  while d >= 1 do
    out[pos] = 48 + floor(v / d) % 10
    pos = pos + 1
    d = d / 10
  end
  return pos
end

-- A reply that does not fit completely is dropped.
local function queue_reply(self, n)
  local at = self._reply_len
  if at + n > REPLY_CAP then return end
  for i = 0, n - 1 do self._reply[at + i] = self._tmp_reply[i] end
  self._reply_len = at + n
end

-- CSI ----------------------------------------------------------------------

local function arg(self, i, default)
  if i < self._np then
    local v = self._par[i]
    if v > 0 then return v end
  end
  return default
end

local function clamp_byte(v)
  if v > 255 then return 255 end
  return v
end

local function set_color(self, target, value)
  if target == 38 then
    self._fg = value
  elseif target == 48 then
    self._bg = value
  end
  -- 58 (underline colour) is parsed so its arguments are not read as SGR codes
end

local function set_rgb(self, target, at)
  local par = self._par
  set_color(self, target, bor(RGB,
    clamp_byte(par[at]) * 65536 + clamp_byte(par[at + 1]) * 256 + clamp_byte(par[at + 2])))
end

local function set_indexed(self, target, index)
  if index <= 255 then set_color(self, target, bor(PALETTE, index)) end
end

-- Handles 38/48/58 at parameter i with colon group end j; returns the next index.
local function extended_color(self, p, i, j)
  local par, np = self._par, self._np
  local size = j - i
  if size > 1 then
    local mode = par[i + 1]
    if mode == 5 and size >= 3 then
      set_indexed(self, p, par[i + 2])
    elseif mode == 2 and size >= 5 then
      -- six or more items carry a colour space id before r:g:b
      set_rgb(self, p, i + (size >= 6 and 3 or 2))
    end
    return j
  end
  if i + 1 >= np then return np end
  local mode = par[i + 1]
  if mode == 5 and i + 2 < np then
    set_indexed(self, p, par[i + 2])
    return i + 3
  elseif mode == 2 and i + 4 < np then
    set_rgb(self, p, i + 2)
    return i + 5
  end
  return np
end

local function sgr_simple(self, p)
  local a = self._attrs
  if p == 0 then
    self._fg, self._bg, a = 0, 0, 0
  elseif p == 1 then a = bor(a, BOLD)
  elseif p == 2 then a = bor(a, DIM)
  elseif p == 3 then a = bor(a, ITALIC)
  elseif p == 4 or p == 21 then a = bor(a, UNDERLINE)
  elseif p == 5 then a = bor(a, BLINK)
  elseif p == 7 then a = bor(a, REVERSE)
  elseif p == 9 then a = bor(a, STRIKE)
  elseif p == 22 then a = band(a, 0xFFFF - BOLD - DIM)
  elseif p == 23 then a = band(a, 0xFFFF - ITALIC)
  elseif p == 24 then a = band(a, 0xFFFF - UNDERLINE)
  elseif p == 25 then a = band(a, 0xFFFF - BLINK)
  elseif p == 27 then a = band(a, 0xFFFF - REVERSE)
  elseif p == 29 then a = band(a, 0xFFFF - STRIKE)
  elseif p >= 30 and p <= 37 then self._fg = bor(PALETTE, p - 30)
  elseif p == 39 then self._fg = 0
  elseif p >= 40 and p <= 47 then self._bg = bor(PALETTE, p - 40)
  elseif p == 49 then self._bg = 0
  elseif p >= 90 and p <= 97 then self._fg = bor(PALETTE, p - 82)
  elseif p >= 100 and p <= 107 then self._bg = bor(PALETTE, p - 92)
  end
  self._attrs = a
end

local function sgr(self)
  local np, par, colon = self._np, self._par, self._colon
  if np == 0 then return sgr_simple(self, 0) end
  local i = 0
  while i < np do
    local p = par[i]
    local j = i + 1
    while j < np and colon[j] == 1 do j = j + 1 end
    if p == 38 or p == 48 or p == 58 then
      i = extended_color(self, p, i, j)
    else
      if p == 4 and j > i + 1 and par[i + 1] == 0 then
        sgr_simple(self, 24)
      else
        sgr_simple(self, p)
      end
      i = j
    end
  end
end

local function private_mode(self, mode, on)
  if mode == 1 then
    self.app_cursor = on
  elseif mode == 6 then
    self._origin = on
    home(self)
  elseif mode == 7 then
    self._autowrap = on
  elseif mode == 25 then
    self.cursor_visible = on
  elseif mode == 47 then
    set_alt(self, on)
  elseif mode == 1047 then
    if not on and self.alt_active then erase_rows(self, 0, self.rows - 1) end
    set_alt(self, on)
  elseif mode == 1048 then
    if on then save_cursor(self) else restore_cursor(self) end
  elseif mode == 1049 then
    -- guarded so that a repeated h or l cannot clobber the saved cursor
    if on and not self.alt_active then
      save_cursor(self)
      set_alt(self, true)
      erase_rows(self, 0, self.rows - 1)
    elseif not on and self.alt_active then
      set_alt(self, false)
      restore_cursor(self)
    end
  elseif mode == 2004 then
    self.bracketed_paste = on
  end
end

local function erase_display(self, mode)
  local cy, rows = self._cy, self.rows
  if mode == 0 then
    self._pending = false
    erase_span(self, cy, self._cx, self.cols)
    erase_rows(self, cy + 1, rows - 1)
  elseif mode == 1 then
    self._pending = false
    erase_rows(self, 0, cy - 1)
    erase_span(self, cy, 0, self._cx + 1)
  elseif mode == 2 then
    self._pending = false
    erase_rows(self, 0, rows - 1)
  elseif mode == 3 then
    self:clear_scrollback()
  end
end

local function tab_forward(self, n)
  local x, last, tabs = self._cx, self.cols - 1, self._tabs
  if n > self.cols then n = self.cols end
  for _ = 1, n do
    if x >= last then break end
    x = x + 1
    while x < last and tabs[x] == 0 do x = x + 1 end
  end
  if x ~= self._cx then move_to(self, x, self._cy) end
end

local function tab_back(self, n)
  local x, tabs = self._cx, self._tabs
  if n > self.cols then n = self.cols end
  for _ = 1, n do
    if x <= 0 then break end
    x = x - 1
    while x > 0 and tabs[x] == 0 do x = x - 1 end
  end
  move_to(self, x, self._cy)
end

local function csi_cursor(self, f)
  local n = arg(self, 0, 1)
  local cx, cy = self._cx, self._cy
  if f == 65 then -- A
    local limit = cy >= self._top and self._top or 0
    move_to(self, cx, cy - n < limit and limit or cy - n)
  elseif f == 66 or f == 101 then -- B e
    local limit = cy <= self._bot and self._bot or self.rows - 1
    move_to(self, cx, cy + n > limit and limit or cy + n)
  elseif f == 67 or f == 97 then -- C a
    move_to(self, cx + n, cy)
  elseif f == 68 then -- D
    move_to(self, cx - n, cy)
  elseif f == 69 then -- E
    local limit = cy <= self._bot and self._bot or self.rows - 1
    move_to(self, 0, cy + n > limit and limit or cy + n)
  elseif f == 70 then -- F
    local limit = cy >= self._top and self._top or 0
    move_to(self, 0, cy - n < limit and limit or cy - n)
  elseif f == 71 or f == 96 then -- G `
    move_to(self, n - 1, cy)
  elseif f == 72 or f == 102 then -- H f
    move_to(self, arg(self, 1, 1) - 1, address_row(self, n - 1))
  elseif f == 100 then -- d
    move_to(self, cx, address_row(self, n - 1))
  elseif f == 73 then -- I
    tab_forward(self, n)
  elseif f == 90 then -- Z
    tab_back(self, n)
  end
end

local function report(self, f)
  local tmp = self._tmp_reply
  local p = arg(self, 0, 0)
  if f == 99 then
    if p == 0 then queue_reply(self, put_text(tmp, 0, "\27[?1;2c")) end
  elseif p == 5 then
    queue_reply(self, put_text(tmp, 0, "\27[0n"))
  elseif p == 6 then
    local row = self._cy
    if self._origin then row = row - self._top end
    if row < 0 then row = 0 end
    local pos = put_text(tmp, 0, "\27[")
    pos = put_number(tmp, pos, row + 1)
    pos = put_text(tmp, pos, ";")
    pos = put_number(tmp, pos, self._cx + 1)
    pos = put_text(tmp, pos, "R")
    queue_reply(self, pos)
  end
end

local function csi_dispatch(self, f)
  local priv, inter = self._priv, self._inter
  if priv ~= 0 then
    if priv == 63 and inter == 0 and (f == 104 or f == 108) then
      for i = 0, self._np - 1 do private_mode(self, self._par[i], f == 104) end
    end
    return
  end
  if inter ~= 0 then
    if inter == 33 and f == 112 then soft_reset(self) end
    return
  end

  local n = arg(self, 0, 1)
  local cy, rows, cols = self._cy, self.rows, self.cols
  if f == 109 then -- m
    sgr(self)
  elseif f == 74 then -- J
    erase_display(self, arg(self, 0, 0))
  elseif f == 75 then -- K
    local mode = arg(self, 0, 0)
    if mode > 2 then return end
    self._pending = false
    erase_span(self, cy, mode == 0 and self._cx or 0, mode == 1 and self._cx + 1 or cols)
  elseif f == 88 then -- X
    self._pending = false
    local stop = self._cx + n
    erase_span(self, cy, self._cx, stop > cols and cols or stop)
  elseif f == 76 or f == 77 then -- L M
    if cy >= self._top and cy <= self._bot then
      if f == 76 then
        scroll_down(self, cy, self._bot, n)
      else
        scroll_up(self, cy, self._bot, n, false)
      end
      move_to(self, 0, cy)
    end
  elseif f == 80 then -- P
    self._pending = false
    delete_chars(self, n)
  elseif f == 64 then -- @
    self._pending = false
    insert_chars(self, n)
  elseif f == 83 then -- S
    scroll_up(self, self._top, self._bot, n, true)
  elseif f == 84 then -- T (more parameters would be mouse highlight tracking)
    if self._np <= 1 then scroll_down(self, self._top, self._bot, n) end
  elseif f == 98 then -- b
    if self._last_cp ~= 0 then
      if n > cols * rows then n = cols * rows end
      for _ = 1, n do put(self, self._last_cp, self._last_w) end
    end
  elseif f == 114 then -- r
    local top = arg(self, 0, 1)
    local bot = arg(self, 1, rows)
    if bot > rows then bot = rows end
    if top < bot then
      self._top, self._bot = top - 1, bot - 1
      home(self)
    end
  elseif f == 115 then -- s
    save_cursor(self)
  elseif f == 117 then -- u
    restore_cursor(self)
  elseif f == 103 then -- g
    local mode = arg(self, 0, 0)
    if mode == 0 then
      self._tabs[self._cx] = 0
    elseif mode == 3 then
      for x = 0, MAX_DIM - 1 do self._tabs[x] = 0 end
    end
  elseif f == 110 or f == 99 then -- n c
    report(self, f)
  elseif f == 104 or f == 108 then -- h l
    for i = 0, self._np - 1 do
      if self._par[i] == 4 then self._insert = f == 104 end
    end
  else
    csi_cursor(self, f)
  end
end

local function csi_byte(self, b)
  if b >= 48 and b <= 57 then
    if self._inter ~= 0 then self._bad = true end
    if self._np == 0 then
      self._np = 1
      self._par[0], self._colon[0] = 0, 0
    end
    if not self._over then
      local i = self._np - 1
      local v = self._par[i] * 10 + b - 48
      self._par[i] = v > 65535 and 65535 or v
    end
  elseif b == 58 or b == 59 then
    if self._np == 0 then
      self._np = 1
      self._par[0], self._colon[0] = 0, 0
    end
    if self._np < 16 then
      local i = self._np
      self._par[i] = 0
      self._colon[i] = b == 58 and 1 or 0
      self._np = i + 1
    else
      self._over = true
    end
  elseif b >= 60 and b <= 63 then
    if self._np == 0 and self._inter == 0 and self._priv == 0 then
      self._priv = b
    else
      self._bad = true
    end
  elseif b >= 32 and b <= 47 then
    if self._inter ~= 0 then self._bad = true end
    self._inter = b
  elseif b >= 64 and b <= 126 then
    self._state = GROUND
    if not self._bad then csi_dispatch(self, b) end
  end
end

-- Parser -------------------------------------------------------------------

local function control(self, b)
  if b == 13 then
    self._cx, self._pending = 0, false
  elseif b == 10 or b == 11 or b == 12 then
    linefeed(self)
  elseif b == 8 then
    if self._cx > 0 then self._cx = self._cx - 1 end
    self._pending = false
  elseif b == 9 then
    tab_forward(self, 1)
  elseif b == 14 then
    self._shift = 1
  elseif b == 15 then
    self._shift = 0
  elseif b == 27 then
    self._state = ESC
  elseif b == 24 or b == 26 then
    self._state = GROUND
  end
end

local function start_string(self, osc)
  self._state, self._osc, self._scount = STRING, osc, 0
end

local function escape_byte(self, b)
  if b == 127 then return true end
  self._state = GROUND
  if b >= 128 then return false end
  if b == 91 then -- [
    self._state = CSI
    self._np, self._priv, self._inter = 0, 0, 0
    self._bad, self._over = false, false
  elseif b == 93 then -- ]
    start_string(self, true)
  elseif b == 80 or b == 95 or b == 94 or b == 88 then -- P _ ^ X
    start_string(self, false)
  elseif b == 40 or b == 41 then -- ( )
    self._state, self._slot = CHARSET, b - 40
  elseif b >= 32 and b <= 47 then
    self._state = ESC_INTER
  elseif b == 55 then
    save_cursor(self)
  elseif b == 56 then
    restore_cursor(self)
  elseif b == 68 then
    linefeed(self)
  elseif b == 69 then
    self._cx = 0
    linefeed(self)
  elseif b == 77 then
    reverse_index(self)
  elseif b == 99 then
    full_reset(self)
  elseif b == 72 then
    self._tabs[self._cx] = 1
  end
  return true
end

local function utf8_lead(self, b)
  local need, cp, lo, hi = 0, 0, 0x80, 0xBF
  if b >= 0xC2 and b <= 0xDF then
    need, cp = 1, band(b, 0x1F)
  elseif b >= 0xE0 and b <= 0xEF then
    need, cp = 2, band(b, 0x0F)
    if b == 0xE0 then lo = 0xA0 elseif b == 0xED then hi = 0x9F end
  elseif b >= 0xF0 and b <= 0xF4 then
    need, cp = 3, band(b, 0x07)
    if b == 0xF0 then lo = 0x90 elseif b == 0xF4 then hi = 0x8F end
  else
    return print_cp(self, 0xFFFD)
  end
  self._need, self._cp, self._lo, self._hi = need, cp, lo, hi
end

-- Consumes one byte; false means "state changed, feed me this byte again".
local function step(self, b)
  local state = self._state
  if state == STRING then
    if b == 27 then
      self._state = STRING_ESC
    elseif b == 24 or b == 26 or (b == 7 and self._osc) then
      self._state = GROUND
    else
      self._scount = self._scount + 1
      if self._scount >= self._max_string then self._state = GROUND end
    end
    return true
  elseif state == STRING_ESC then
    if b == 92 then
      self._state = GROUND
      return true
    end
    self._state = ESC
    return false
  end

  if self._need > 0 then
    if b >= self._lo and b <= self._hi then
      self._cp = self._cp * 64 + band(b, 63)
      self._lo, self._hi = 0x80, 0xBF
      self._need = self._need - 1
      if self._need == 0 then print_cp(self, self._cp) end
      return true
    end
    self._need = 0
    print_cp(self, 0xFFFD)
    return false
  end

  if b < 32 then
    control(self, b)
  elseif state == GROUND then
    if b < 127 then
      print_cp(self, b)
    elseif b >= 128 then
      utf8_lead(self, b)
    end
  elseif state == ESC then
    return escape_byte(self, b)
  elseif state == CSI then
    csi_byte(self, b)
  else -- charset designation or another two-part escape
    if b >= 128 then
      self._state = GROUND
      return false
    end
    if b >= 48 and b < 127 then
      if state == CHARSET then
        local set = b == 48 and 1 or 0
        if self._slot == 0 then self._g0 = set else self._g1 = set end
      end
      self._state = GROUND
    end
  end
  return true
end

-- Public API ---------------------------------------------------------------

local function sanitize_dim(value, default)
  local n = tonumber(value)
  if not n or n ~= n or n == huge or n == -huge then return default end
  n = floor(n)
  if n < 1 then return 1 end
  if n > MAX_DIM then return MAX_DIM end
  return n
end

local function sanitize_limit(value, default, max)
  local n = to_int(value, default)
  if n < 0 then return 0 end
  if n > max then return max end
  return n
end

local function history_limit(requested, cols, rows)
  local limit = floor(MAX_CELLS / cols) - rows
  if limit > requested then limit = requested end
  if limit < 0 then limit = 0 end
  return limit
end

local function sync_cursor(self)
  self.cursor_x, self.cursor_y = self._cx + 1, self._cy + 1
end

function VtScreen.new(options)
  if type(options) ~= "table" then options = {} end
  local cols = sanitize_dim(options.cols, 80)
  local rows = sanitize_dim(options.rows, 24)
  local requested = sanitize_limit(options.scrollback, 1000, 100000)
  local main = new_grid(cols, rows, history_limit(requested, cols, rows))
  local self = setmetatable({
    cols = cols, rows = rows,
    cursor_x = 1, cursor_y = 1,
    cursor_visible = true, app_cursor = false,
    bracketed_paste = false, alt_active = false,
    _requested = requested,
    _max_string = sanitize_limit(options.max_string_bytes, 1048576, 1073741824),
    _main = main, _alt = new_grid(cols, rows, 0), _g = main,
    _cx = 0, _cy = 0, _main_cy = 0, _pending = false, _view = 0,
    _top = 0, _bot = rows - 1,
    _fg = 0, _bg = 0, _attrs = 0,
    _origin = false, _autowrap = true, _insert = false,
    _g0 = 0, _g1 = 0, _shift = 0, _slot = 0,
    _state = GROUND, _osc = false, _scount = 0,
    _need = 0, _cp = 0, _lo = 0x80, _hi = 0xBF,
    _np = 0, _priv = 0, _inter = 0, _bad = false, _over = false,
    _last_cp = 0, _last_w = 1,
    _par = ffi.new("int32_t[16]"), _colon = ffi.new("uint8_t[16]"),
    _enc = ffi.new("uint8_t[4]"),
    _tabs = ffi.new("uint8_t[?]", MAX_DIM),
    _tmp = ffi.new("int32_t[?]", MAX_DIM),
    _dirty = ffi.new("uint8_t[?]", MAX_DIM),
    _run = ffi.new("uint8_t[?]", MAX_DIM * 8),
    _reply = ffi.new("uint8_t[?]", REPLY_CAP),
    _tmp_reply = ffi.new("uint8_t[32]"),
    _reply_len = 0,
    _in = ffi.new("uint8_t[?]", 4096), _in_cap = 4096,
    _saved_main = new_slot(), _saved_alt = new_slot(),
  }, VtScreen)
  reset_tabs(self)
  mark_all(self)
  return self
end

-- `data` is a string or a uint8_t array. `len` defaults to its size and can't exceed it.
function VtScreen:feed(data, len)
  local kind = type(data)
  local n
  if kind == "string" then
    n = #data
    if len ~= nil then
      local limit = to_int(len, 0)
      if limit < n then n = limit end
    end
    if n <= 0 then return self end
    if n > self._in_cap then
      local cap = self._in_cap
      while cap < n do cap = cap * 2 end
      -- cold: geometric growth, then reused
      self._in, self._in_cap = ffi.new("uint8_t[?]", cap), cap
    end
    ffi.copy(self._in, data, n)
    return self:_feed_bytes(self._in, n)
  elseif kind == "cdata" then
    -- The size of what a pointer points to is unknown.
    local name = tostring(ffi.typeof(data)):match("^ctype<(.-) ?%[")
    if name == nil or name:gsub("const ", "") ~= BYTE_NAME then
      error("VtScreen:feed expects a string or a uint8_t array", 2)
    end
    local size = ffi.sizeof(data)
    n = len == nil and size or to_int(len, 0)
    return self:_feed_bytes(data, n < size and n or size)
  end
  return self
end

-- Internal: `n` isn't checked against the size of the buffer `p`.
function VtScreen:_feed_bytes(p, n)
  local cx, cy, visible = self._cx, self._cy, self.cursor_visible
  local i = 0
  while i < n do
    local b = p[i]
    if b >= 32 and b < 127 and self._state == GROUND and self._need == 0
      and not self._insert and not graphics_active(self) then
      i = ascii_run(self, p, i, n)
    elseif step(self, b) then
      i = i + 1
    end
  end

  if cx ~= self._cx or cy ~= self._cy or visible ~= self.cursor_visible then
    if cy < self.rows then self._dirty[cy] = 1 end
    self._dirty[self._cy] = 1
  end
  sync_cursor(self)
  return self
end

function VtScreen:reset()
  full_reset(self)
  mark_all(self)
  sync_cursor(self)
end

-- Allocates; no reflow. Added rows are blank, at the bottom.
function VtScreen:resize(new_cols, new_rows)
  local cols, rows = self.cols, self.rows
  local nc, nr = sanitize_dim(new_cols, cols), sanitize_dim(new_rows, rows)
  if nc == cols and nr == rows then return end

  local old, old_alt = self._main, self._alt
  local main_cy = self.alt_active and self._main_cy or self._cy
  local shift = main_cy - (nr - 1)
  if shift < 0 then shift = 0 end

  local main = new_grid(nc, nr, history_limit(self._requested, nc, nr))
  local alt = new_grid(nc, nr, 0)
  local lines = old.count + shift
  local kept = lines < main.max and lines or main.max
  local copy = nc < cols and nc or cols
  main.count = kept

  for dest = 0, kept + nr - 1 do
    local source = lines - kept + dest
    if source < old.count + rows then
      local s = old.map[(old.head + source) % old.cap] * cols
      local d = dest * nc
      for x = 0, copy - 1 do copy_cell(main, d + x, old, s + x) end
      if main.wid[d + copy - 1] == 2 and (copy >= nc or main.wid[d + copy] ~= 0) then
        blank_glyph(main, d + copy - 1)
      end
    end
  end
  for y = 0, (nr < rows and nr or rows) - 1 do
    local s, d = row_base(old_alt, y), y * nc
    for x = 0, copy - 1 do copy_cell(alt, d + x, old_alt, s + x) end
    if alt.wid[d + copy - 1] == 2 and (copy >= nc or alt.wid[d + copy] ~= 0) then
      blank_glyph(alt, d + copy - 1)
    end
  end

  local view = self._view
  if view > 0 then view = view + shift end
  if view > kept then view = kept end

  self.cols, self.rows = nc, nr
  self._main, self._alt = main, alt
  self._g = self.alt_active and alt or main
  self._view = view
  self._top, self._bot = 0, nr - 1
  local cy = self._cy
  if not self.alt_active then cy = cy - shift end
  move_to(self, self._cx, cy)
  main_cy = main_cy - shift
  self._main_cy = main_cy < nr and main_cy or nr - 1
  self._saved_main.y = self._saved_main.y > shift and self._saved_main.y - shift or 0
  mark_all(self)
  sync_cursor(self)
end

function VtScreen:clear_scrollback()
  local g = self._main
  g.head = (g.head + g.count) % g.cap
  g.count = 0
  if not self.alt_active then
    self._view = 0
    mark_all(self)
  end
end

function VtScreen:scrollback_count()
  if self.alt_active then return 0 end
  return self._main.count
end

function VtScreen:scroll_offset()
  return self._view
end

function VtScreen:scroll(delta)
  local d = tonumber(delta)
  if not d or d ~= d or d == huge or d == -huge then return false end
  if d < 0 then d = ceil(d) else d = floor(d) end
  local view = self._view + d
  local count = self:scrollback_count()
  if view > count then view = count end
  if view < 0 then view = 0 end
  if view == self._view then return false end
  self._view = view
  mark_all(self)
  return true
end

function VtScreen:scroll_to_bottom()
  if self._view == 0 then return false end
  self._view = 0
  mark_all(self)
  return true
end

local function view_base(self, y)
  local g = self._g
  return g.map[(g.head + g.count - self._view + y) % g.cap] * self.cols
end

-- The colors and attributes that cell i is drawn with.
local function cell_style(g, i, def_fg, def_bg, reverse)
  local fg, bg, attrs = g.fg[i], g.bg[i], g.attr[i]
  if fg == 0 then fg = def_fg end
  if bg == 0 then bg = def_bg end
  if reverse then attrs = bxor(attrs, REVERSE) end
  return fg, bg, attrs
end

local function render_row(self, buffer, x, by, w, sy, rx, def_fg, def_bg, cursor_x)
  local g, run, cols = self._g, self._run, self.cols
  local base = view_base(self, sy)
  local sx = x - rx
  local last = sx + w - 1
  local stop = last < cols - 1 and last or cols - 1
  local lead = -1
  if cursor_x >= 0 then
    lead = cursor_x
    if g.wid[base + lead] == 0 then lead = lead - 1 end
  end

  -- Halves of wide glyphs cut by the clip edges are blanks. Only the outermost columns
  -- can have one, which keeps them out of the loop.
  if sx <= stop and g.wid[base + sx] == 0 then
    local fg, bg, attrs = cell_style(g, base + sx, def_fg, def_bg, sx - 1 == lead)
    buffer:fill(rx + sx, by, rx + sx, by, fg, bg, attrs)
    sx = sx + 1
  end
  local cut = -1
  if sx <= stop and stop == last and g.wid[base + stop] == 2 then
    cut, stop = stop, stop - 1
  end

  -- One flat loop over the cells, with a run of equally stored ones from `start` on.
  -- LuaJIT runs out of registers with loops nested in here or with more live state.
  local start, pos = sx, 0
  while sx <= stop do
    local i = base + sx
    local len = g.len[i]
    if len == 1 then
      run[pos] = g.glyph[i * 8]
    else
      ffi.copy(run + pos, g.glyph + i * 8, len)
    end
    pos = pos + len
    -- The loop has to advance even if a second half without its first ever got here.
    local wd = g.wid[i]
    if wd == 0 then wd = 1 end
    sx = sx + wd
    local j, s = base + sx, base + start
    -- The cursor is drawn differently, so it is a run of its own.
    if sx > stop or sx == lead or start == lead or g.fg[j] ~= g.fg[s]
      or g.bg[j] ~= g.bg[s] or g.attr[j] ~= g.attr[s] then
      local fg, bg, attrs = cell_style(g, s, def_fg, def_bg, start == lead)
      buffer:set_bytes(rx + start, by, run, pos, fg, bg, attrs, sx - start)
      start, pos = sx, 0
    end
  end
  if cut >= 0 then
    local fg, bg, attrs = cell_style(g, base + cut, def_fg, def_bg, cut == lead)
    buffer:fill(rx + cut, by, rx + cut, by, fg, bg, attrs)
  end
  if last >= cols then
    local from = x - rx
    if from < cols then from = cols end
    buffer:fill(rx + from, by, rx + last, by, def_fg, def_bg, 0)
  end
end

function VtScreen:render(buffer, rect, opts)
  local x, y, w, h = Common.clip_rect(rect, buffer)
  if w <= 0 or h <= 0 then return end
  local rx, ry = to_int(rect.x, 1), to_int(rect.y, 1)
  local def_fg, def_bg, focused = 0, 0, false
  if opts then
    def_fg, def_bg = to_int(opts.fg, 0), to_int(opts.bg, 0)
    focused = opts.focused
  end
  local cursor_row = -1
  if focused and self.cursor_visible and self._view == 0 then cursor_row = self._cy end
  for by = y, y + h - 1 do
    local sy = by - ry
    if sy < self.rows then
      render_row(self, buffer, x, by, w, sy, rx, def_fg, def_bg,
        sy == cursor_row and self._cx or -1)
    else
      buffer:fill(x, by, x + w - 1, by, def_fg, def_bg, 0)
    end
  end
end

-- Cold: for tests.
function VtScreen:line_text(y)
  local row = to_int(y, 0) - 1
  if row < 0 or row >= self.rows then return "" end
  local g, base, parts = self._g, view_base(self, row), {}
  for x = 0, self.cols - 1 do
    local i = base + x
    if g.wid[i] ~= 0 then parts[#parts + 1] = ffi.string(g.glyph + i * 8, g.len[i]) end
  end
  return (table.concat(parts):gsub(" +$", ""))
end

function VtScreen:reply_length()
  return self._reply_len
end

function VtScreen:clear_reply()
  self._reply_len = 0
end

function VtScreen:is_dirty(y)
  local row = to_int(y, 0) - 1
  if row < 0 or row >= self.rows then return false end
  return self._dirty[row] == 1
end

function VtScreen:clear_dirty()
  ffi.fill(self._dirty, MAX_DIM)
end

VtScreen.VtScreen = VtScreen
return VtScreen
