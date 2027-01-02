local ffi = require("ffi")
local bit = require("bit")
local band, bor, bnot, rshift = bit.band, bit.bor, bit.bnot, bit.rshift

local cell = require("cursed.core.cell")
local Buffer = require("cursed.core.buffer")
local base64 = require("cursed.kgp.base64")
local Guard = require("cursed.core.jit_guard")
local Rect = require("cursed.layout.rect")
local Frame = require("cursed.core.frame")
local Color = cell.Color
local Style = cell.Style
local CELL_SIZE = cell.CELL_SIZE

local SYNC_BEGIN = "\x1b[?2026h"
local SYNC_END = "\x1b[?2026l"
local ALT_SCREEN_ENTER = "\x1b[?1049h"
local ALT_SCREEN_EXIT = "\x1b[?1049l"
local CURSOR_HIDE = "\x1b[?25l"
local CURSOR_SHOW = "\x1b[?25h"
local SGR_RESET = "\x1b[0m"
local WRAP_ENABLE = "\x1b[?7h"
local WRAP_DISABLE = "\x1b[?7l"
local ERASE_BELOW = "\x1b[J"
local CURSOR_SAVE = "\x1b7"
local CURSOR_RESTORE = "\x1b8"
local CURSOR_QUERY = "\x1b[6n"
local STRING_TERMINATOR = "\x1b\\"
local MOUSE_ENABLE = "\x1b[?1000h\x1b[?1002h\x1b[?1006h"
local MOUSE_DISABLE = "\x1b[?1000l\x1b[?1002l\x1b[?1006l"
local MOUSE_MOTION_ENABLE = "\x1b[?1003h"
local MOUSE_MOTION_DISABLE = "\x1b[?1003l"
local FOCUS_ENABLE = "\x1b[?1004h"
local FOCUS_DISABLE = "\x1b[?1004l"
local PASTE_ENABLE = "\x1b[?2004h"
local PASTE_DISABLE = "\x1b[?2004l"
-- Saving and restoring the title needs a terminal with a title stack. Others ignore it.
local TITLE_SAVE = "\x1b[22;2t"
local TITLE_RESTORE = "\x1b[23;2t"
local KITTY_KEYBOARD_ENABLE_PREFIX = "\x1b[>"
local KITTY_KEYBOARD_ENABLE_SUFFIX = "u"
local KITTY_KEYBOARD_DISABLE = "\x1b[<u"

-- Matches Buffer's defensive cell cap; renderer clamps resize to this.
local RENDERER_MAX_CELLS = 4194304

local ATTR_SIMPLE = {
  { Style.ITALIC, 3, 23 },
  { Style.UNDERLINE, 4, 24 },
  { Style.BLINK, 5, 25 },
  { Style.REVERSE, 7, 27 },
  { Style.STRIKETHROUGH, 9, 29 },
}

local function ensure_cap(self, pos, extra)
  local needed = pos + extra
  if needed <= self.out_cap then return end
  local cap = self.out_cap
  while cap < needed do
    cap = cap * 2
  end
  local new_buf = ffi.new("uint8_t[?]", cap)
  ffi.copy(new_buf, self.out_buf, pos)
  self.out_buf = new_buf
  self.out_cap = cap
end

local function append_byte(self, pos, byte)
  ensure_cap(self, pos, 1)
  self.out_buf[pos] = byte
  return pos + 1
end

local function append_literal(self, pos, text)
  local len = #text
  ensure_cap(self, pos, len)
  ffi.copy(self.out_buf + pos, text, len)
  return pos + len
end

local function append_uint(self, pos, value)
  local n = tonumber(value)
  if not n or n ~= n or n == math.huge or n == -math.huge then
    return append_byte(self, pos, 48)
  end
  n = math.floor(n)
  if n < 0 then
    pos = append_byte(self, pos, 45)
    n = -n
  end
  if n == 0 then
    return append_byte(self, pos, 48)
  end
  if n >= 9007199254740992 then
    return append_literal(self, pos, string.format("%.0f", n))
  end

  ensure_cap(self, pos, 20)
  local out = self.out_buf
  local start = pos
  while n > 0 do
    local digit = n % 10
    out[pos] = 48 + digit
    pos = pos + 1
    n = math.floor(n / 10)
  end

  local i, j = start, pos - 1
  while i < j do
    local tmp = out[i]
    out[i] = out[j]
    out[j] = tmp
    i = i + 1
    j = j - 1
  end
  return pos
end

local function append_cursor_move(self, pos, row, col)
  pos = append_literal(self, pos, "\x1b[")
  pos = append_uint(self, pos, row)
  pos = append_byte(self, pos, 59)
  pos = append_uint(self, pos, col)
  pos = append_byte(self, pos, 72)
  return pos
end

-- `\x1b[<n><final>`, or nothing for 0.
local function append_move(self, pos, count, final)
  if count <= 0 then return pos end
  pos = append_literal(self, pos, "\x1b[")
  if count > 1 then pos = append_uint(self, pos, count) end
  return append_byte(self, pos, final)
end

-- Inline mode does not know its place on the screen, so moves are relative to the row the
-- cursor is in. That stays right when the terminal scrolls.
local function append_inline_move(self, pos, from_row, row, col)
  pos = append_move(self, pos, row - from_row, 66)
  pos = append_move(self, pos, from_row - row, 65)
  if col == 1 then return append_byte(self, pos, 13) end
  return append_move(self, pos, col, 71)
end

local function append_attr_param(self, pos, first, code)
  if not first then
    pos = append_byte(self, pos, 59)
  end
  pos = append_uint(self, pos, code)
  return pos, false
end

local function append_color_sgr(self, pos, first, is_fg, color)
  if not first then
    pos = append_byte(self, pos, 59)
  end
  first = false

  if color == 0 then
    pos = append_literal(self, pos, is_fg and "39" or "49")
  elseif band(color, Color.FLAG_RGB) ~= 0 then
    if self.caps and self.caps.truecolor == false then
      -- No 24-bit color: quantize to the nearest xterm 256 index (6x6x6 cube
      -- 16..231 vs 24-step gray ramp 232..255, nearest squared distance).
      pos = append_literal(self, pos, is_fg and "38;5;" or "48;5;")
      pos = append_uint(self, pos, Color.to_ansi256(color))
    else
      pos = append_literal(self, pos, is_fg and "38;2;" or "48;2;")
      pos = append_uint(self, pos, band(rshift(color, 16), 0xFF))
      pos = append_byte(self, pos, 59)
      pos = append_uint(self, pos, band(rshift(color, 8), 0xFF))
      pos = append_byte(self, pos, 59)
      pos = append_uint(self, pos, band(color, 0xFF))
    end
  elseif band(color, Color.FLAG_256) ~= 0 then
    pos = append_literal(self, pos, is_fg and "38;5;" or "48;5;")
    pos = append_uint(self, pos, band(color, 0xFF))
  else
    pos = append_literal(self, pos, is_fg and "39" or "49")
  end
  return pos, first
end

local function append_attrs_sgr(self, pos, first, old_attrs, new_attrs)
  old_attrs = band(old_attrs or 0, 0xFFFF)
  new_attrs = band(new_attrs or 0, 0xFFFF)
  local turned_on = band(new_attrs, bnot(old_attrs))
  local turned_off = band(old_attrs, bnot(new_attrs))
  local bold_dim = bor(Style.BOLD, Style.DIM)
  local bold_dim_off = band(turned_off, bold_dim) ~= 0

  if bold_dim_off then
    pos, first = append_attr_param(self, pos, first, 22)
  end
  if band(new_attrs, Style.BOLD) ~= 0
    and (band(turned_on, Style.BOLD) ~= 0 or bold_dim_off) then
    pos, first = append_attr_param(self, pos, first, 1)
  end
  if band(new_attrs, Style.DIM) ~= 0
    and (band(turned_on, Style.DIM) ~= 0 or bold_dim_off) then
    pos, first = append_attr_param(self, pos, first, 2)
  end

  for i = 1, #ATTR_SIMPLE do
    local entry = ATTR_SIMPLE[i]
    local flag = entry[1]
    if band(turned_off, flag) ~= 0 then
      pos, first = append_attr_param(self, pos, first, entry[3])
    end
    if band(turned_on, flag) ~= 0 then
      pos, first = append_attr_param(self, pos, first, entry[2])
    end
  end

  return pos, first
end

local function cells_equal(a, b)
  local pa = ffi.cast("const uint32_t *", a)
  local pb = ffi.cast("const uint32_t *", b)
  return pa[0] == pb[0]
    and pa[1] == pb[1]
    and pa[2] == pb[2]
    and pa[3] == pb[3]
    and pa[4] == pb[4]
end

local Renderer = {}
Renderer.__index = Renderer

Renderer.SYNC_BEGIN = SYNC_BEGIN
Renderer.SYNC_END = SYNC_END
Renderer.ALT_SCREEN_ENTER = ALT_SCREEN_ENTER
Renderer.ALT_SCREEN_EXIT = ALT_SCREEN_EXIT
Renderer.CURSOR_HIDE = CURSOR_HIDE
Renderer.CURSOR_SHOW = CURSOR_SHOW
Renderer.MOUSE_ENABLE = MOUSE_ENABLE
Renderer.MOUSE_DISABLE = MOUSE_DISABLE
Renderer.KITTY_KEYBOARD_DISABLE = KITTY_KEYBOARD_DISABLE
Renderer.KITTY_KEYBOARD_ENABLE_PREFIX = KITTY_KEYBOARD_ENABLE_PREFIX
Renderer.KITTY_KEYBOARD_ENABLE_SUFFIX = KITTY_KEYBOARD_ENABLE_SUFFIX

-- Widgets draw sixel images like those of Kitty, only with another image manager.
local function widget_blitter(blitter)
  return blitter == "sixel" and "kgp" or blitter
end

local function to_int(value, default)
  local number = tonumber(value)
  if not number then return default or 0 end
  return math.floor(number)
end

local function bind_terminal_cleanup(renderer, terminal)
  if type(terminal) == "table" then
    terminal._renderer_cleanup = function()
      return renderer:teardown()
    end
  end
end

function Renderer.new(a, b, c, d)
  local width, height, write_fn, terminal, image_manager, caps, blitter
  local defer_kitty_keyboard = false

  if type(a) == "table" and a.write_all then
    terminal = a
    width, height = b, c
    if width == nil or height == nil then
      local rows, cols, err = terminal:get_size()
      if not rows then
        error("Renderer.new: get_size failed: " .. tostring(cols), 2)
      end
      if width == nil then width = cols end
      if height == nil then height = rows end
    end
    if type(c) == "function" then
      write_fn = c
    elseif type(d) == "function" then
      write_fn = d
    else
      write_fn = function(ptr, len) return terminal:write_all(ptr, len) end
    end
  elseif type(a) == "table" and a.width ~= nil then
    width = a.width
    height = a.height
    terminal = a.terminal
    write_fn = a.write_fn
    image_manager = a.image_manager
    caps = a.caps
    blitter = a.blitter
    defer_kitty_keyboard = a.defer_kitty_keyboard == true
    if not write_fn and terminal then
      write_fn = function(ptr, len) return terminal:write_all(ptr, len) end
    end
  elseif type(a) == "number" then
    width, height = a, b
    if type(c) == "function" then
      write_fn = c
    elseif type(c) == "table" and c.write_all then
      terminal = c
      if type(d) == "function" then
        write_fn = d
      else
        write_fn = function(ptr, len) return terminal:write_all(ptr, len) end
      end
    elseif type(d) == "function" then
      write_fn = d
    end
  end

  width = to_int(width, -1)
  height = to_int(height, -1)
  assert(width >= 0 and height >= 0,
    "Renderer.new requires width and height (or a terminal with a known size)")

  Guard.prepare()
  local cap = math.max(256, width * height * 8 + 64)
  local self = setmetatable({
    width = width,
    height = height,
    terminal = terminal,
    write_fn = write_fn,
    prev = Buffer.new(width, height),
    curr = Buffer.new(width, height),
    out_buf = ffi.new("uint8_t[?]", cap),
    out_cap = cap,
    out_len = 0,
    cur_x = -1,
    cur_y = -1,
    cur_fg = 0,
    cur_bg = 0,
    cur_attrs = 0,
    force_full = true,
    image_manager = image_manager,
    mouse_enabled = false,
    mouse_motion = false,
    caps = type(caps) == "table" and caps or nil,
    blitter = "kgp",
    kitty_keyboard_enabled = false,
    kitty_keyboard_flags = nil,
    -- true: entered here; false: known to be on the main screen; nil: unknown,
    -- because nothing has told this renderer which screen it is on.
    alt_screen_active = nil,
    -- See enter_inline. Not ready: its rows have to be made or found again.
    inline = false,
    inline_ready = false,
    inline_saved = false,
    inline_clear = false,
    _output_desync = false,
  }, Renderer)

  self._kgp_sink = {
    renderer = self,
    pos = 0,
    active = false,
    -- flush() calls the manager's commit() or rollback() after the write.
    defer_commit = true,
    append_bytes = function(sink, ptr, len)
      if len <= 0 then return sink.pos end
      local r = sink.renderer
      local p = sink.pos
      if not sink.active then
        p = append_literal(r, p, SYNC_BEGIN)
        sink.active = true
      end
      ensure_cap(r, p, len)
      ffi.copy(r.out_buf + p, ptr, len)
      sink.pos = p + len
      return sink.pos
    end,
    append_literal = function(sink, text)
      return sink:append_bytes(text, #text)
    end,
  }

  local active_blitter = blitter
  if active_blitter == nil or active_blitter == "auto" then
    if self.caps and self.caps.blitter then
      active_blitter = self.caps.blitter
    else
      active_blitter = "kgp"
    end
  end
  if active_blitter ~= "kgp" and active_blitter ~= "octant" and active_blitter ~= "sextant"
    and active_blitter ~= "halfblock" and active_blitter ~= "sixel" then
    active_blitter = "kgp"
  end
  self.blitter = active_blitter
  active_blitter = widget_blitter(active_blitter)
  if self.image_manager and type(self.image_manager) == "table" then
    self.image_manager.blitter = active_blitter
  end

  local frame = Frame.new({
    buffer = self.curr,
    image_manager = self.image_manager,
    area = Rect.new(1, 1, width, height),
    cell_px = { w = 8, h = 16 },
    caps = self.caps,
    blitter = active_blitter,
  })
  self.frame = frame
  self.frame.buffer = self.curr
  self.frame.image_manager = self.image_manager
  self.frame.caps = self.caps
  self.frame.blitter = active_blitter
  if self.terminal then
    bind_terminal_cleanup(self, self.terminal)
  end

  if self.caps and self.caps.kitty_keyboard == true
    and not defer_kitty_keyboard
    and (self.write_fn or self.terminal) then
    self:enable_kitty_keyboard(3)
  end

  return self
end

local function make_terminal_writer(terminal)
  return function(ptr, len)
    return terminal:write_all(ptr, len)
  end
end

local function ensure_write_fn(self)
  local write_fn = self.write_fn
  if write_fn then return write_fn end
  local terminal = self.terminal
  if terminal then
    write_fn = make_terminal_writer(terminal)
    self.write_fn = write_fn
    return write_fn
  end

  local Terminal = require("cursed.ffi.terminal")
  local term, err = Terminal.new()
  if not term then return nil, err end
  self.terminal = term
  bind_terminal_cleanup(self, term)
  write_fn = make_terminal_writer(term)
  self.write_fn = write_fn
  return write_fn
end

function Renderer:set_write_fn(write_fn)
  self.write_fn = write_fn
  return true
end

function Renderer:set_terminal(terminal)
  self.terminal = terminal
  bind_terminal_cleanup(self, terminal)
  self.write_fn = function(ptr, len) return terminal:write_all(ptr, len) end
  return true
end

function Renderer:set_image_manager(manager)
  self.image_manager = manager
  if self.frame then
    self.frame.image_manager = manager
  end
  if manager and type(manager) == "table" and self.blitter then
    manager.blitter = widget_blitter(self.blitter)
  end
  return true
end

function Renderer:set_caps(caps, defer_kitty_keyboard)
  if type(caps) ~= "table" then
    return nil, "caps must be a table"
  end
  self.caps = caps
  if self.frame then
    self.frame.caps = caps
  end
  local ok, err = self:set_blitter(caps.blitter or "auto")
  if not ok then return nil, err end
  if caps.kitty_keyboard == true and not defer_kitty_keyboard
    and not self.kitty_keyboard_enabled
    and (self.write_fn or self.terminal) then
    local pos, kerr = self:enable_kitty_keyboard(3)
    if not pos then return nil, kerr end
  end
  return true
end

function Renderer:set_blitter(mode)
  local active
  if mode == nil or mode == "auto" then
    if self.caps and self.caps.blitter and self.caps.blitter ~= "auto" then
      active = self.caps.blitter
    else
      active = "kgp"
    end
  elseif mode == "kgp" or mode == "sixel" or mode == "octant" or mode == "sextant"
    or mode == "halfblock" then
    active = mode
  else
    return nil, "invalid blitter mode: " .. tostring(mode)
  end

  local manager = self.image_manager
  if manager and (active == "sixel" or active == "kgp")
    and (active == "sixel") ~= (manager.is_sixel == true) then
    return nil, "changing between kgp and sixel needs another image manager"
  end
  self.blitter = active
  active = widget_blitter(active)
  if self.frame then
    self.frame.blitter = active
    self.frame.caps = self.caps
  end
  if self.image_manager and type(self.image_manager) == "table" then
    self.image_manager.blitter = active
  end
  return true
end

function Renderer:invalidate()
  self.force_full = true
  self.inline_ready = false
  self.cur_x = -1
  self.cur_y = -1
  if self.image_manager and self.image_manager.invalidate then
    self.image_manager:invalidate()
  end
  return true
end

-- Limits a size to the Buffer cell cap so an oversized terminal report cannot OOM.
function Renderer.clamp_size(width, height)
  if width < 0 then width = 0 end
  if height < 0 then height = 0 end

  if width * height > RENDERER_MAX_CELLS then
    local scale = math.sqrt(RENDERER_MAX_CELLS / (width * height))
    width = math.floor(width * scale)
    height = math.floor(height * scale)
    if width < 1 then width = 1 end
    if height < 1 then height = 1 end
  end
  return width, height
end

function Renderer:resize(new_w, new_h)
  local width, height = Renderer.clamp_size(to_int(new_w, 0), to_int(new_h, 0))

  self.width = width
  self.height = height
  self.prev:resize(width, height)
  self.curr:resize(width, height)
  if self.frame then
    local area = self.frame.area
    if type(area) == "table" then
      area.x = 1
      area.y = 1
      area.width = width
      area.height = height
    end
  end
  self:invalidate()
  return true
end

local function emit_now(self, text)
  local write_fn, writer_err = ensure_write_fn(self)
  if not write_fn then return nil, writer_err end
  local pos = append_literal(self, 0, text)
  self.out_len = pos
  local result, err = write_fn(self.out_buf, pos)
  if result == nil and err ~= nil then
    self._output_desync = true
    return nil, err
  end
  return pos
end

-- Inline mode: the app has some rows below the prompt instead of the whole screen.
--
-- Between frames the cursor waits in the first column of the first of these rows. Terminals
-- keep it with its text when they wrap lines anew, so after a resize everything from there on
-- is the app's, whatever became of it. A frame clears it and makes room again.
function Renderer:enter_inline(fresh_line)
  self.inline = true
  self.inline_ready = false
  self.inline_saved = false
  self.alt_screen_active = false
  local manager = self.image_manager
  if type(manager) == "table" then manager.inline = true end
  -- Without wrapping, a glyph that is wider than expected can't push the cursor down a row.
  return emit_now(self, (fresh_line and "\r\n" or "\r") .. WRAP_DISABLE)
end

-- Queues lines that are printed above an inline app with the next frame. They must be
-- sanitized, each ends with CR LF. `long` tells that one of them may wrap.
function Renderer:print_above(lines, long)
  local above = self.above
  if not above then
    above = {}
    self.above = above
  end
  above[#above + 1] = lines
  self.above_long = self.above_long or long
end

-- What sets the text color, for lines of print_above.
function Renderer:color_sequence(color)
  local pos = append_literal(self, 0, "\x1b[")
  pos = append_color_sgr(self, pos, true, true, color)
  return ffi.string(self.out_buf, append_byte(self, pos, 109))
end

-- For images that are painted on the cells, see cursed.sixel.manager. They come before the
-- cells of a frame.
local function append_image_move(self, pos, x, y)
  if not self.inline then return append_cursor_move(self, pos, y, x) end
  -- Where an image leaves the cursor is up to the terminal.
  pos = append_literal(self, pos, CURSOR_RESTORE)
  return append_inline_move(self, pos, 1, y, x)
end

function Renderer:put_image(pos, x, y, ptr, len)
  pos = append_image_move(self, pos, x, y)
  ensure_cap(self, pos, len)
  ffi.copy(self.out_buf + pos, ptr, len)
  return pos + len
end

-- Empties `count` cells of a row.
function Renderer:put_erase(pos, x, y, count, bg)
  pos = append_image_move(self, pos, x, y)
  pos = append_literal(self, pos, "\x1b[0;")
  pos = append_color_sgr(self, pos, true, false, bg)
  pos = append_literal(self, pos, "m\x1b[")
  pos = append_uint(self, pos, count)
  return append_byte(self, pos, 88)
end

-- Starts a frame whose rows have moved or are not there yet. The cursor is at 1, 1 before and
-- after, but that may be another place on the screen.
local function begin_inline(self, pos)
  pos = append_literal(self, pos, SYNC_BEGIN .. SGR_RESET)
  self.cur_fg, self.cur_bg, self.cur_attrs = 0, 0, 0
  -- After a failed write the cursor can be anywhere, but not its saved position.
  if self._output_desync and self.inline_saved then pos = append_literal(self, pos, CURSOR_RESTORE) end
  pos = append_byte(self, pos, 13)
  local manager = self.image_manager
  if manager and manager.invalidate then manager:invalidate() end
  local above = self.above
  if not self.inline_ready or above and self.above_long then
    pos = append_literal(self, pos, ERASE_BELOW)
  end
  if above then
    pos = append_literal(self, pos, WRAP_ENABLE)
    for i = 1, #above do pos = append_literal(self, pos, above[i]) end
    pos = append_literal(self, pos, WRAP_DISABLE)
  end
  for _ = 2, self.height do pos = append_byte(self, pos, 10) end
  pos = append_move(self, pos, self.height - 1, 65)
  pos = append_literal(self, pos, CURSOR_SAVE)
  if self.mouse_enabled then pos = append_literal(self, pos, CURSOR_QUERY) end
  return pos
end

-- The last row that shows something, or 0.
local function last_row(buffer)
  local words, width = buffer._u32, buffer.width
  for y = buffer.height, 1, -1 do
    local first = (y - 1) * width * 5
    for u = first, first + width * 5 - 5, 5 do
      if words[u] ~= 32 or words[u + 4] ~= 0 or rshift(words[u + 2], 16) ~= 0 then return y end
    end
  end
  return 0
end

-- Leaves the last frame on the screen, or removes it, with the cursor below.
local function leave_inline(self)
  local pos = append_literal(self, 0, SGR_RESET)
  if self._output_desync and self.inline_saved then pos = append_literal(self, pos, CURSOR_RESTORE) end
  pos = append_byte(self, pos, 13)
  if self.inline_ready and not self.inline_clear then
    local last = last_row(self.prev)
    pos = append_move(self, pos, last < self.height and last or last - 1, 66)
    if last > 0 and last == self.height then pos = append_literal(self, pos, "\r\n") end
  end
  pos = append_literal(self, pos, ERASE_BELOW .. WRAP_ENABLE)
  self.inline, self.inline_ready = false, false
  return emit_now(self, ffi.string(self.out_buf, pos))
end

-- The main and alternate screens keep separate Kitty keyboard stacks, so a mode
-- pushed on the main screen is popped there and pushed again after the switch.
function Renderer:enter_alt_screen()
  local kitty_flags = nil
  if self.kitty_keyboard_enabled and self.alt_screen_active ~= true then
    kitty_flags = self.kitty_keyboard_flags
    local ok, err = self:disable_kitty_keyboard()
    if not ok then return nil, err end
  end
  local pos, err = emit_now(self, ALT_SCREEN_ENTER)
  if not pos then return nil, err end
  self.alt_screen_active = true
  self.cur_x = -1
  self.cur_y = -1
  self.force_full = true
  if kitty_flags then
    local ok, kitty_err = self:enable_kitty_keyboard(kitty_flags)
    if not ok then return nil, kitty_err end
  end
  return pos
end

function Renderer:exit_alt_screen()
  if self.kitty_keyboard_enabled then
    local ok, err = self:disable_kitty_keyboard()
    if not ok then return nil, err end
  end
  if self.mouse_enabled then
    local ok, err = self:disable_mouse()
    if not ok then return nil, err end
  end
  local pos, err = emit_now(self, ALT_SCREEN_EXIT)
  if not pos then return nil, err end
  if self.alt_screen_active then self.alt_screen_active = false end
  self.cur_x = -1
  self.cur_y = -1
  return pos
end

function Renderer:hide_cursor()
  local pos, err = emit_now(self, CURSOR_HIDE)
  if not pos then return nil, err end
  return pos
end

function Renderer:show_cursor()
  local pos, err = emit_now(self, CURSOR_SHOW)
  if not pos then return nil, err end
  return pos
end

-- `motion` also reports movement while no button is held.
function Renderer:enable_mouse(motion)
  local sequence = motion and MOUSE_ENABLE .. MOUSE_MOTION_ENABLE or MOUSE_ENABLE
  if motion and self.mouse_enabled then sequence = MOUSE_MOTION_ENABLE end
  local pos, err = emit_now(self, sequence)
  if not pos then return nil, err end
  self.mouse_motion = motion == true
  self.mouse_enabled = true
  return pos
end

function Renderer:disable_mouse()
  local pos, err = emit_now(self,
    self.mouse_motion and MOUSE_MOTION_DISABLE .. MOUSE_DISABLE or MOUSE_DISABLE)
  self.mouse_enabled = false
  self.mouse_motion = false
  if not pos then return nil, err end
  return pos
end

-- Reports when the terminal gets or loses the keyboard focus.
function Renderer:enable_focus()
  local pos, err = emit_now(self, FOCUS_ENABLE)
  if not pos then return nil, err end
  self.focus_enabled = true
  return pos
end

function Renderer:disable_focus()
  self.focus_enabled = false
  return emit_now(self, FOCUS_DISABLE)
end

-- Marks pasted text, so that it arrives as one event and not as keys.
function Renderer:enable_paste()
  local pos, err = emit_now(self, PASTE_ENABLE)
  if not pos then return nil, err end
  self.paste_enabled = true
  return pos
end

function Renderer:disable_paste()
  self.paste_enabled = false
  return emit_now(self, PASTE_DISABLE)
end

-- Puts text on the clipboard of the computer with the terminal. Terminals without OSC 52
-- ignore it, and some ask the user first.
function Renderer:set_clipboard(text)
  return emit_now(self, "\x1b]52;c;" .. base64.encode(text) .. STRING_TERMINATOR)
end

-- `title` must not contain control characters. nil brings back the original title.
function Renderer:set_title(title)
  if title == nil then
    if not self.title_saved then return 0 end
    self.title_saved = false
    return emit_now(self, TITLE_RESTORE)
  end
  local save = self.title_saved and "" or TITLE_SAVE
  self.title_saved = true
  return emit_now(self, save .. "\x1b]2;" .. title .. STRING_TERMINATOR)
end

function Renderer:enable_kitty_keyboard(flags)
  local number = tonumber(flags)
  if number == nil then number = 3 end
  number = math.floor(number)
  if number < 0 then number = 0 end
  local sequence = KITTY_KEYBOARD_ENABLE_PREFIX
    .. tostring(number)
    .. KITTY_KEYBOARD_ENABLE_SUFFIX
  local pos, err = emit_now(self, sequence)
  if not pos then return nil, err end
  self.kitty_keyboard_enabled = true
  self.kitty_keyboard_flags = number
  return pos
end

function Renderer:disable_kitty_keyboard()
  local pos, err = emit_now(self, KITTY_KEYBOARD_DISABLE)
  self.kitty_keyboard_enabled = false
  self.kitty_keyboard_flags = nil
  if not pos then return nil, err end
  return pos
end

local function update_frame_size(self, cols, rows, xpixel, ypixel)
  local frame = self.frame
  if not frame then
    frame = Frame.new({
      buffer = self.curr,
      image_manager = self.image_manager,
      area = Rect.new(1, 1, cols, rows),
      cell_px = { w = 8, h = 16 },
      caps = self.caps,
      blitter = widget_blitter(self.blitter),
    })
    self.frame = frame
  end

  frame.buffer = self.curr
  frame.image_manager = self.image_manager
  frame.caps = self.caps
  frame.blitter = widget_blitter(self.blitter)
  if self.image_manager and type(self.image_manager) == "table" then
    self.image_manager.blitter = widget_blitter(self.blitter)
  end

  local area = frame.area
  if type(area) ~= "table" then
    area = Rect.new(1, 1, cols, rows)
    frame.area = area
  end
  area.x = 1
  area.y = 1
  area.width = cols
  area.height = rows

  local caps = self.caps
  local cw, ch = caps and caps.cell_width or 8, caps and caps.cell_height or 16
  if xpixel and xpixel > 0 and cols > 0 then
    local v = math.floor(xpixel / cols)
    if v > 0 then cw = v end
  end
  if ypixel and ypixel > 0 and rows > 0 then
    local v = math.floor(ypixel / rows)
    if v > 0 then ch = v end
  end

  local cell_px = frame.cell_px
  if type(cell_px) ~= "table" then
    cell_px = { w = cw, h = ch }
    frame.cell_px = cell_px
  end
  cell_px.w = cw
  cell_px.h = ch
  frame.cell_w = cw
  frame.cell_h = ch
end

function Renderer:draw(terminal_or_size, draw_fn)
  Guard.frame()
  if type(terminal_or_size) == "function" and draw_fn == nil then
    draw_fn = terminal_or_size
    terminal_or_size = nil
  end

  local cols, rows, xpixel, ypixel
  local size = terminal_or_size
  if type(size) == "table" and type(size.get_size) == "function" then
    local r, c, xp, yp = size:get_size()
    if r then
      rows, cols, xpixel, ypixel = r, c, xp, yp
    end
  elseif type(size) == "table" then
    rows = tonumber(size.rows or size.height or size.h)
    cols = tonumber(size.cols or size.width or size.w)
    xpixel = tonumber(size.xpixel or size.xpix or size.pixel_width)
    ypixel = tonumber(size.ypixel or size.ypix or size.pixel_height)
    if rows == nil or cols == nil then
      local first = tonumber(size[1])
      local second = tonumber(size[2])
      if first and second then
        cols, rows = first, second
      end
    end
  end

  if cols == nil or rows == nil then
    cols = self.width
    rows = self.height
  end
  cols = math.max(0, math.floor(tonumber(cols) or 0))
  rows = math.max(0, math.floor(tonumber(rows) or 0))

  if cols ~= self.width or rows ~= self.height then
    self:resize(cols, rows)
  end

  update_frame_size(self, cols, rows, xpixel, ypixel)
  self.curr:clear()
  local manager = self.image_manager
  if manager and manager.begin_frame then manager:begin_frame() end
  if draw_fn then
    draw_fn(self.frame)
  end
  return self:flush()
end

function Renderer:reset_style()
  local pos, err = emit_now(self, SGR_RESET)
  if not pos then return nil, err end
  self.cur_fg = 0
  self.cur_bg = 0
  self.cur_attrs = 0
  return pos
end

function Renderer:teardown()
  local last_err = nil
  local inline = self.inline
  if inline and self.above then
    -- The images would be drawn again in the wrong place.
    local manager = self.image_manager
    self.image_manager = nil
    pcall(self.flush, self)
    self.image_manager = manager
  end
  local desync = self._output_desync
  if desync then
    -- A failed write may have stopped inside an escape sequence or a
    -- synchronized update. End both so the cleanup below is interpreted.
    pcall(emit_now, self, STRING_TERMINATOR .. SYNC_END)
    self._output_desync = false
  end
  if self.image_manager then
    if type(self.image_manager.cleanup) == "function" then
      local ok, sequence, cleanup_err = pcall(self.image_manager.cleanup, self.image_manager,
        nil, not self.inline_clear)
      if not ok then
        last_err = sequence
      elseif sequence and #sequence > 0 then
        local framed = SYNC_BEGIN .. sequence .. SYNC_END
        local ok_e, pos, err = pcall(emit_now, self, framed)
        if not ok_e then
          last_err = pos
        elseif not pos then
          last_err = err
        end
      elseif cleanup_err then
        last_err = cleanup_err
      end
    end
    if type(self.image_manager.unlink_shm) == "function" then
      local ok_u, u_ok, u_err = pcall(self.image_manager.unlink_shm, self.image_manager)
      if not ok_u then
        if last_err == nil then last_err = u_ok end
      elseif u_ok == false or (u_ok == nil and u_err ~= nil) then
        if last_err == nil then last_err = u_err end
      end
    end
  end
  if self.kitty_keyboard_enabled then
    local ok, pos, err = pcall(self.disable_kitty_keyboard, self)
    if not ok then
      last_err = pos
    elseif not pos then
      last_err = err
    end
  end
  if self.mouse_enabled then
    local ok, pos, err = pcall(self.disable_mouse, self)
    if not ok then
      last_err = pos
    elseif not pos then
      last_err = err
    end
  end
  if self.focus_enabled then
    local ok, pos, err = pcall(self.disable_focus, self)
    if not ok then last_err = pos elseif not pos then last_err = err end
  end
  if self.paste_enabled then
    local ok, pos, err = pcall(self.disable_paste, self)
    if not ok then last_err = pos elseif not pos then last_err = err end
  end
  if self.title_saved then
    local ok, pos, err = pcall(self.set_title, self, nil)
    if not ok then last_err = pos elseif not pos then last_err = err end
  end
  if inline then
    self._output_desync = desync
    local ok, pos, err = pcall(leave_inline, self)
    self._output_desync = false
    if not ok then last_err = pos elseif not pos then last_err = err end
  end
  local ok0, pos0, err0 = pcall(self.reset_style, self)
  if not ok0 then
    last_err = pos0
  elseif not pos0 then
    last_err = err0
  end
  local ok1, pos1, err1 = pcall(self.show_cursor, self)
  if not ok1 then
    last_err = pos1
  elseif not pos1 then
    last_err = err1
  end
  if self.alt_screen_active ~= false then
    local ok2, pos2, err2 = pcall(self.exit_alt_screen, self)
    if not ok2 then
      last_err = pos2
    elseif not pos2 then
      last_err = err2
    end
  end
  if last_err then return nil, last_err end
  return true
end

function Renderer:flush()
  local write_fn, writer_err = ensure_write_fn(self)
  if not write_fn then return nil, writer_err end

  local curr, prev = self.curr, self.prev
  if curr.width ~= self.width or curr.height ~= self.height then
    self.width = curr.width
    self.height = curr.height
    prev:resize(self.width, self.height)
    self.force_full = true
    self.cur_x = -1
    self.cur_y = -1
  end

  local width, height = self.width, self.height
  local force = self.force_full
  local curr_cells = curr.cells
  local prev_cells = prev.cells
  -- Read through the views, because `curr_cells[idx]` creates a cdata reference
  -- whenever it runs outside a compiled trace.
  local curr_u8, curr_u32, prev_u32 = curr._u8, curr._u32, prev._u32
  local pos = 0
  local active = false
  if self._output_desync then
    -- A failed write may have stopped inside an escape sequence, which would
    -- swallow the start of this frame.
    pos = append_literal(self, pos, STRING_TERMINATOR)
  end

  local inline = self.inline
  if inline then
    if self.above or not self.inline_ready or self._output_desync then
      pos = begin_inline(self, pos)
      active, force = true, true
    end
    self.cur_x, self.cur_y = 1, 1
  end

  local manager = self.image_manager
  if manager and manager.is_sixel and manager:is_active() then
    if not active then pos = append_literal(self, pos, SYNC_BEGIN) end
    local start = pos
    pos = manager:emit(self, pos, force)
    force = false
    if pos > start then
      active = true
      pos = append_literal(self, pos, SGR_RESET)
      self.cur_fg, self.cur_bg, self.cur_attrs = 0, 0, 0
      self.cur_x, self.cur_y = -1, -1
      if inline then
        pos = append_literal(self, pos, CURSOR_RESTORE)
        self.cur_x, self.cur_y = 1, 1
      end
    elseif not active then
      pos = pos - #SYNC_BEGIN
    end
  end

  local cur_x, cur_y = self.cur_x, self.cur_y
  local cur_fg, cur_bg, cur_attrs = self.cur_fg, self.cur_bg, self.cur_attrs

  for y = 0, height - 1 do
    local row_base = y * width
    for x = 0, width - 1 do
      local idx = row_base + x
      local u = idx * 5
      local glyph = idx * CELL_SIZE

      if curr_u8[glyph + 9] ~= 0 then
        local changed = force
        if not changed then
          changed = curr_u32[u] ~= prev_u32[u]
            or curr_u32[u + 1] ~= prev_u32[u + 1]
            or curr_u32[u + 2] ~= prev_u32[u + 2]
            or curr_u32[u + 3] ~= prev_u32[u + 3]
            or curr_u32[u + 4] ~= prev_u32[u + 4]
        end
        if changed then
          if not active then
            pos = append_literal(self, pos, SYNC_BEGIN)
            active = true
          end

          local cx = x + 1
          local cy = y + 1
          if cur_x ~= cx or cur_y ~= cy then
            if inline then
              pos = append_inline_move(self, pos, cur_y, cy, cx)
            else
              pos = append_cursor_move(self, pos, cy, cx)
            end
            cur_x = cx
            cur_y = cy
          end

          local fg = curr_u32[u + 3]
          local bg = curr_u32[u + 4]
          local attrs = rshift(curr_u32[u + 2], 16)

          if fg ~= cur_fg or bg ~= cur_bg or attrs ~= cur_attrs then
            pos = append_literal(self, pos, "\x1b[")
            local first = true
            if fg ~= cur_fg then
              pos, first = append_color_sgr(self, pos, first, true, fg)
            end
            if bg ~= cur_bg then
              pos, first = append_color_sgr(self, pos, first, false, bg)
            end
            if attrs ~= cur_attrs then
              pos, first = append_attrs_sgr(self, pos, first, cur_attrs, attrs)
            end
            pos = append_byte(self, pos, 109)
            cur_fg, cur_bg, cur_attrs = fg, bg, attrs
          end

          local ch_len = curr_u8[glyph + 8]
          if ch_len > 8 then ch_len = 8 end
          local non_ascii = false
          if ch_len > 0 then
            ensure_cap(self, pos, ch_len)
            local out_buf = self.out_buf
            if ch_len == 1 then
              local b = curr_u8[glyph]
              if b >= 0x20 and b < 0x7F then
                out_buf[pos] = b
              else
                out_buf[pos] = 32
              end
              pos = pos + 1
            else
              local j = 0
              local emitted = 0
              while j < ch_len do
                local b = curr_u8[glyph + j]
                if b < 0x80 then
                  if b >= 0x20 and b ~= 0x7F then
                    out_buf[pos] = b
                    pos = pos + 1
                    emitted = emitted + 1
                  end
                  j = j + 1
                elseif b == 0xC2 and j + 1 < ch_len then
                  local b2 = curr_u8[glyph + j + 1]
                  if b2 >= 0x80 and b2 <= 0x9F then
                    j = j + 2
                  elseif b2 >= 0xA0 and b2 <= 0xBF then
                    out_buf[pos] = b
                    out_buf[pos + 1] = b2
                    pos = pos + 2
                    emitted = emitted + 2
                    non_ascii = true
                    j = j + 2
                  else
                    j = j + 1
                  end
                elseif b >= 0xC3 and b <= 0xDF and j + 1 < ch_len then
                  local b2 = curr_u8[glyph + j + 1]
                  if b2 >= 0x80 and b2 <= 0xBF then
                    out_buf[pos] = b
                    out_buf[pos + 1] = b2
                    pos = pos + 2
                    emitted = emitted + 2
                    non_ascii = true
                    j = j + 2
                  else
                    j = j + 1
                  end
                elseif b >= 0xE0 and b <= 0xEF and j + 2 < ch_len then
                  local b2 = curr_u8[glyph + j + 1]
                  local b3 = curr_u8[glyph + j + 2]
                  if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                    out_buf[pos] = b
                    out_buf[pos + 1] = b2
                    out_buf[pos + 2] = b3
                    pos = pos + 3
                    emitted = emitted + 3
                    non_ascii = true
                    j = j + 3
                  else
                    j = j + 1
                  end
                elseif b >= 0xF0 and b <= 0xF4 and j + 3 < ch_len then
                  local b2 = curr_u8[glyph + j + 1]
                  local b3 = curr_u8[glyph + j + 2]
                  local b4 = curr_u8[glyph + j + 3]
                  if b2 >= 0x80 and b2 <= 0xBF
                    and b3 >= 0x80 and b3 <= 0xBF
                    and b4 >= 0x80 and b4 <= 0xBF then
                    out_buf[pos] = b
                    out_buf[pos + 1] = b2
                    out_buf[pos + 2] = b3
                    out_buf[pos + 3] = b4
                    pos = pos + 4
                    emitted = emitted + 4
                    non_ascii = true
                    j = j + 4
                  else
                    j = j + 1
                  end
                else
                  j = j + 1
                end
              end
              if emitted == 0 then
                out_buf[pos] = 32
                pos = pos + 1
              end
            end
          else
            pos = append_byte(self, pos, 32)
          end

          if non_ascii then
            -- Terminals disagree on how far the cursor advances after a
            -- non-ASCII glyph (wide/ambiguous/emoji), so invalidate the tracked
            -- column to force an explicit CUP before the next cell write.
            cur_x = -1
          else
            cur_x = cx + 1
          end
          cur_y = cy
        end
      end
    end
  end

  if inline and active then pos = append_inline_move(self, pos, cur_y, 1, 1) end

  local deferred = manager and type(manager.commit) == "function"
    and type(manager.rollback) == "function"
  if manager and type(manager.diff_and_emit) == "function" then
    local kgp_sink = self._kgp_sink
    kgp_sink.pos = pos
    kgp_sink.active = active
    local kgp = manager:diff_and_emit(kgp_sink)
    if kgp_sink.pos ~= pos or kgp_sink.active ~= active then
      pos = kgp_sink.pos
      active = kgp_sink.active
      cur_x = -1
      cur_y = -1
    elseif type(kgp) == "string" and #kgp > 0 then
      if not active then
        pos = append_literal(self, pos, SYNC_BEGIN)
        active = true
      end
      ensure_cap(self, pos, #kgp)
      ffi.copy(self.out_buf + pos, kgp, #kgp)
      pos = pos + #kgp
      cur_x = -1
      cur_y = -1
    end
  end

  if not active then
    if deferred then manager:commit() end
    self.out_len = 0
    return 0
  end

  pos = append_literal(self, pos, SYNC_END)
  self.out_len = pos

  local result, write_err, write_errno = write_fn(self.out_buf, pos)
  if result == false or (result == nil and write_err ~= nil) then
    if deferred then manager:rollback() end
    self._output_desync = true
    self.cur_x = -1
    self.cur_y = -1
    self.cur_fg = -1
    self.cur_bg = -1
    self.cur_attrs = -1
    self.force_full = true
    return nil, write_err or "write failed", write_errno
  end

  if deferred then manager:commit() end
  self._output_desync = false
  if inline then
    self.inline_ready, self.inline_saved = true, true
    self.above, self.above_long = nil, nil
  end
  self.cur_x = cur_x
  self.cur_y = cur_y
  self.cur_fg = cur_fg
  self.cur_bg = cur_bg
  self.cur_attrs = cur_attrs

  if width > 0 and height > 0 then
    ffi.copy(prev_cells, curr_cells, width * height * CELL_SIZE)
  end
  self.force_full = false
  return pos
end

Renderer.render = Renderer.flush

return Renderer
