local ffi = require("ffi")
local bit = require("bit")
local band = bit.band
local bor = bit.bor
local lshift = bit.lshift
local rshift = bit.rshift

local OutBuf = require("cursed.core.outbuf")
local Sanitize = require("cursed.core.sanitize")

local STATE_GROUND = 0
local STATE_ESC = 1
local STATE_CSI = 2
local STATE_SS3 = 3
local STATE_UTF8 = 4
local STATE_OSC = 5
local STATE_STRING = 6
local STATE_CSI_IGNORE = 7
local STATE_X10 = 8
-- Between CSI 200~ and CSI 201~, see Renderer:enable_paste.
local STATE_PASTE = 9

local MAX_ACC = 64
local MAX_STRING_LEN = 4096
local INPUT_CAP = 4096
-- The rest of a larger paste is dropped.
local MAX_PASTE = 16777216
local PASTE_CAP = 4096
-- A buffer that grew larger than this is not kept.
local PASTE_KEEP = 65536
local PASTE_END = { [0] = 27, 91, 50, 48, 49, 126 }
local PASTE_END_LEN = 6

local ASCII = {}
for i = 0, 127 do
  ASCII[i] = string.char(i)
end

local KEY_ENTER = "enter"
local KEY_TAB = "tab"
local KEY_BACKSPACE = "backspace"
local KEY_ESC = "esc"

local Parser = {}
Parser.__index = Parser

Parser.STATE_GROUND = STATE_GROUND
Parser.STATE_ESC = STATE_ESC
Parser.STATE_CSI = STATE_CSI
Parser.STATE_SS3 = STATE_SS3
Parser.STATE_UTF8 = STATE_UTF8
Parser.STATE_OSC = STATE_OSC
Parser.STATE_STRING = STATE_STRING
Parser.STATE_CSI_IGNORE = STATE_CSI_IGNORE
Parser.STATE_X10 = STATE_X10
Parser.STATE_PASTE = STATE_PASTE
Parser.MAX_PASTE = MAX_PASTE
Parser.MAX_ACC = MAX_ACC
Parser.MAX_STRING_LEN = MAX_STRING_LEN

local function alloc_event(self)
  local idx = self._pool_idx + 1
  self._pool_idx = idx
  local ev = self._pool[idx]
  if not ev then
    ev = {}
    self._pool[idx] = ev
  end
  return ev
end

local function push_key(self, target, key, ctrl, alt, shift, codepoint, char, super, event_type)
  local ev = alloc_event(self)
  ev.type = "key"
  ev.key = key
  ev.char = char
  ev.ctrl = ctrl == true
  ev.alt = alt == true
  ev.shift = shift == true
  ev.super = super == true
  ev.event_type = event_type or "press"
  ev.codepoint = codepoint
  ev.kind = nil
  ev.button = nil
  ev.x = nil
  ev.y = nil
  ev.text = nil
  local index = #target + 1
  target[index] = ev
  return index
end

local function push_mouse(self, target, kind, button, x, y, shift, alt, ctrl)
  local ev = alloc_event(self)
  ev.type = "mouse"
  ev.kind = kind
  ev.button = button
  ev.x = x
  ev.y = y
  ev.shift = shift == true
  ev.alt = alt == true
  ev.ctrl = ctrl == true
  ev.key = nil
  ev.char = nil
  ev.super = nil
  ev.event_type = nil
  ev.codepoint = nil
  ev.text = nil
  local index = #target + 1
  target[index] = ev
  return index
end

-- CSI I and CSI O, which the terminal sends after renderer:enable_focus().
local function push_focus(self, target, focused)
  local ev = alloc_event(self)
  ev.type = "focus"
  ev.focused = focused
  ev.key, ev.char, ev.codepoint, ev.event_type = nil, nil, nil, nil
  ev.kind, ev.button, ev.x, ev.y, ev.text = nil, nil, nil, nil, nil
  target[#target + 1] = ev
end

-- The row of the cursor, which Renderer asks for in inline mode.
local function push_position(self, target, row)
  local ev = alloc_event(self)
  ev.type = "position"
  ev.key, ev.char, ev.codepoint, ev.event_type = nil, nil, nil, nil
  ev.kind, ev.button, ev.x, ev.y, ev.text = nil, nil, 1, row, nil
  target[#target + 1] = ev
end

-- Pasted text, as one event. Control characters are gone, and "\n" ends each line.
local function push_paste(self, target)
  local len = self._paste_len
  -- A paste that was cut off may end within a character, which is dropped here.
  local out = OutBuf.new(len)
  Sanitize.append_ptr(out, self._paste, len, true)
  self._paste_len = 0
  if self._paste_cap > PASTE_KEEP then
    self._paste, self._paste_cap = ffi.new("uint8_t[?]", PASTE_CAP), PASTE_CAP
  end
  if out.pos == 0 then return end
  local ev = alloc_event(self)
  ev.type = "paste"
  ev.text = out:get_string()
  ev.key, ev.char, ev.codepoint, ev.event_type = nil, nil, nil, nil
  ev.kind, ev.button, ev.x, ev.y = nil, nil, nil, nil
  target[#target + 1] = ev
end

local function append_paste(self, byte)
  local len = self._paste_len
  local was_cr = self._paste_cr
  self._paste_cr = byte == 13
  -- Terminals send CR for the end of a line, as if Enter was pressed.
  if byte == 13 then byte = 10 elseif byte == 10 and was_cr then return end
  if len >= self._paste_cap then
    if len >= MAX_PASTE then return end
    local cap = self._paste_cap * 2
    local buf = ffi.new("uint8_t[?]", cap)
    ffi.copy(buf, self._paste, len)
    self._paste, self._paste_cap = buf, cap
  end
  self._paste[len] = byte
  self._paste_len = len + 1
end

-- Returns true when the paste has ended.
local function feed_paste(self, byte)
  local matched = self._paste_match
  if byte == PASTE_END[matched] then
    matched = matched + 1
    self._paste_match = matched
    return matched == PASTE_END_LEN
  end
  if matched > 0 then
    self._paste_match = 0
    for i = 0, matched - 1 do append_paste(self, PASTE_END[i]) end
    if byte == 27 then
      self._paste_match = 1
      return false
    end
  end
  append_paste(self, byte)
  return false
end

local function encode_utf8(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + rshift(cp, 6), 0x80 + band(cp, 0x3F))
  elseif cp < 0x10000 then
    return string.char(
      0xE0 + rshift(cp, 12),
      0x80 + band(rshift(cp, 6), 0x3F),
      0x80 + band(cp, 0x3F)
    )
  end
  return string.char(
    0xF0 + rshift(cp, 18),
    0x80 + band(rshift(cp, 12), 0x3F),
    0x80 + band(rshift(cp, 6), 0x3F),
    0x80 + band(cp, 0x3F)
  )
end

function Parser.new()
  local self = setmetatable({
    acc = ffi.new("uint8_t[64]"),
    acc_len = 0,
    state = STATE_GROUND,
    final_byte = 0,
    utf8_cp = 0,
    utf8_expected = 0,
    utf8_min = 0,
    utf8_alt = false,
    utf8_shift = false,
    string_esc = false,
    string_len = 0,
    string_intro = 0,
    p0 = 0,
    p1 = 0,
    p2 = 0,
    nparams = 0,
    params_invalid = false,
    event_code = 0,
    events = {},
    _input = ffi.new("uint8_t[?]", INPUT_CAP),
    _input_cap = INPUT_CAP,
    _pool = {},
    _pool_idx = 0,
    _paste = ffi.new("uint8_t[?]", PASTE_CAP),
    _paste_cap = PASTE_CAP,
    _paste_len = 0,
    _paste_match = 0,
    _paste_cr = false,
    -- Whether answers to CSI 6 n are expected.
    wants_position = false,
  }, Parser)
  return self
end

function Parser:reset()
  self.acc_len = 0
  self.state = STATE_GROUND
  self.final_byte = 0
  self.utf8_cp = 0
  self.utf8_expected = 0
  self.utf8_min = 0
  self.utf8_alt = false
  self.utf8_shift = false
  self.string_esc = false
  self.string_len = 0
  self.string_intro = 0
  self.p0 = 0
  self.p1 = 0
  self.p2 = 0
  self.nparams = 0
  self.params_invalid = false
  self.event_code = 0
  self._paste_len = 0
  self._paste_match = 0
  return self
end

-- Whether a paste has begun and not ended.
function Parser:has_pending_paste() return self.state == STATE_PASTE end

-- Ends a paste whose end got lost, so that the keys work again.
function Parser:flush_paste(out_events)
  if self.state ~= STATE_PASTE then return 0 end
  local target = out_events or self.events
  local before = #target
  if before == 0 then self._pool_idx = 0 end
  self.state = STATE_GROUND
  push_paste(self, target)
  return #target - before, target
end

function Parser:has_pending_esc()
  return self.state == STATE_ESC
    or self.state == STATE_OSC
    or self.state == STATE_STRING
    or self.state == STATE_CSI
    or self.state == STATE_SS3
end

function Parser:_start_utf8(byte, alt, shift)
  if byte >= 0xC2 and byte <= 0xDF then
    self.utf8_cp = band(byte, 0x1F)
    self.utf8_expected = 1
    self.utf8_min = 0x80
  elseif byte >= 0xE0 and byte <= 0xEF then
    self.utf8_cp = band(byte, 0x0F)
    self.utf8_expected = 2
    self.utf8_min = 0x800
  elseif byte >= 0xF0 and byte <= 0xF4 then
    self.utf8_cp = band(byte, 0x07)
    self.utf8_expected = 3
    self.utf8_min = 0x10000
  else
    return false
  end
  self.utf8_alt = alt == true
  self.utf8_shift = shift == true
  self.state = STATE_UTF8
  return true
end

function Parser:_parse_csi_params()
  self.p0 = 0
  self.p1 = 0
  self.p2 = 0
  self.nparams = 0
  self.params_invalid = false
  self.event_code = 0

  local acc = self.acc
  local len = self.acc_len
  local value = 0
  local have = false
  local idx = 0
  local in_sub = false
  local sub_value = 0
  local sub_have = false
  local i = 0

  while i < len do
    local b = acc[i]
    if b >= 48 and b <= 57 then
      if in_sub then
        if sub_value < 100000000 then
          sub_value = sub_value * 10 + (b - 48)
        end
        sub_have = true
      else
        if value < 100000000 then
          value = value * 10 + (b - 48)
        end
        have = true
      end
    elseif b == 58 then
      in_sub = true
      sub_value = 0
      sub_have = false
    elseif b == 59 then
      if idx == 0 then
        self.p0 = value
      elseif idx == 1 then
        self.p1 = value
      elseif idx == 2 then
        self.p2 = value
      end
      if idx == 1 and in_sub and sub_have then
        self.event_code = sub_value
      end
      idx = idx + 1
      value = 0
      have = false
      in_sub = false
      sub_value = 0
      sub_have = false
    else
      self.params_invalid = true
      return
    end
    i = i + 1
  end

  if have or in_sub or idx > 0 then
    if idx == 0 then
      self.p0 = value
    elseif idx == 1 then
      self.p1 = value
    elseif idx == 2 then
      self.p2 = value
    end
    if idx == 1 and in_sub and sub_have then
      self.event_code = sub_value
    end
    self.nparams = idx + 1
  end
end

local function modifier_flags(mod)
  if not mod or mod <= 1 then
    return false, false, false, false
  end
  local mask = mod - 1
  return band(mask, 1) ~= 0, band(mask, 2) ~= 0,
    band(mask, 4) ~= 0, band(mask, 8) ~= 0
end

local function event_type_name(code)
  if code == 2 then return "repeat" end
  if code == 3 then return "release" end
  return "press"
end

local KITTY_FUNCTIONAL = {
  [57348] = "insert",
  [57349] = "delete",
  [57350] = "left",
  [57351] = "right",
  [57352] = "up",
  [57353] = "down",
  [57354] = "pageup",
  [57355] = "pagedown",
  [57356] = "home",
  [57357] = "end",
  [57358] = "caps_lock",
  [57359] = "scroll_lock",
  [57360] = "num_lock",
  [57361] = "print_screen",
  [57362] = "pause",
  [57363] = "menu",
  [57364] = "f1",
  [57365] = "f2",
  [57366] = "f3",
  [57367] = "f4",
  [57368] = "f5",
  [57369] = "f6",
  [57370] = "f7",
  [57371] = "f8",
  [57372] = "f9",
  [57373] = "f10",
  [57374] = "f11",
  [57375] = "f12",
}

local KITTY_KEYPAD = {
  [57399] = "kp_0", [57400] = "kp_1", [57401] = "kp_2", [57402] = "kp_3",
  [57403] = "kp_4", [57404] = "kp_5", [57405] = "kp_6", [57406] = "kp_7",
  [57407] = "kp_8", [57408] = "kp_9", [57409] = "kp_decimal",
  [57410] = "kp_divide", [57411] = "kp_multiply", [57412] = "kp_subtract",
  [57413] = "kp_add", [57414] = "kp_enter", [57415] = "kp_equal",
  [57416] = "kp_separator", [57417] = "kp_left", [57418] = "kp_right",
  [57419] = "kp_up", [57420] = "kp_down", [57421] = "kp_pageup",
  [57422] = "kp_pagedown", [57423] = "kp_home", [57424] = "kp_end",
  [57425] = "kp_insert", [57426] = "kp_delete", [57427] = "kp_begin",
}

local KITTY_KEYPAD_CHARS = {
  [57399] = "0", [57400] = "1", [57401] = "2", [57402] = "3",
  [57403] = "4", [57404] = "5", [57405] = "6", [57406] = "7",
  [57407] = "8", [57408] = "9", [57409] = ".", [57410] = "/",
  [57411] = "*", [57412] = "-", [57413] = "+", [57415] = "=",
}

local function kitty_key_for_code(cp)
  if cp == 27 then return "esc", nil end
  if cp == 13 then return "enter", nil end
  if cp == 9 then return "tab", nil end
  if cp == 127 or cp == 8 then return "backspace", nil end
  local functional = KITTY_FUNCTIONAL[cp]
  if functional then return functional, nil end
  local keypad = KITTY_KEYPAD[cp]
  if keypad then return keypad, KITTY_KEYPAD_CHARS[cp] end
  if cp >= 32 and cp <= 0x10FFFF
    and not (cp >= 0xD800 and cp <= 0xDFFF) then
    local ch = encode_utf8(cp)
    return ch, ch
  end
  return nil, nil
end

local function parse_colon_uints(acc, start_i, end_i)
  local v0, v1, v2 = 0, 0, 0
  local part = 0
  local value = 0
  local any = false
  local i = start_i
  while i < end_i do
    local b = acc[i]
    if b >= 48 and b <= 57 then
      if value < 100000000 then
        value = value * 10 + (b - 48)
      end
      any = true
    elseif b == 58 then
      if part == 0 then
        v0 = value
      elseif part == 1 then
        v1 = value
      else
        v2 = value
      end
      part = part + 1
      value = 0
    else
      return false, 0, 0, 0, 0
    end
    i = i + 1
  end
  if part == 0 then
    v0 = value
  elseif part == 1 then
    v1 = value
  else
    v2 = value
  end
  if not any and end_i > start_i then
    return false, 0, 0, 0, 0
  end
  return true, any and 1 or 0, v0, v1, v2
end

function Parser:_handle_sgr_mouse(target, final, release)
  local acc = self.acc
  local len = self.acc_len
  local v0, v1, v2 = 0, 0, 0
  local idx = 0
  local value = 0
  local have = false
  local i = 1

  while i < len do
    local b = acc[i]
    if b >= 48 and b <= 57 then
      if value < 100000000 then
        value = value * 10 + (b - 48)
      end
      have = true
    elseif b == 59 then
      if idx == 0 then
        v0 = value
      elseif idx == 1 then
        v1 = value
      elseif idx == 2 then
        v2 = value
      end
      idx = idx + 1
      value = 0
      have = false
    else
      return false
    end
    i = i + 1
  end

  if have or idx > 0 then
    if idx == 0 then
      v0 = value
    elseif idx == 1 then
      v1 = value
    elseif idx == 2 then
      v2 = value
    end
    idx = idx + 1
  end
  if idx < 3 then return false end

  local pb = v0
  local x = v1
  local y = v2
  if x < 1 then x = 1 end
  if y < 1 then y = 1 end

  local shift = band(pb, 4) ~= 0
  local alt = band(pb, 8) ~= 0
  local ctrl = band(pb, 16) ~= 0
  local button_code = band(pb, 3)
  local button
  if band(pb, 128) ~= 0 then
    button = "button" .. (8 + button_code)
  elseif button_code == 0 then
    button = "left"
  elseif button_code == 1 then
    button = "middle"
  elseif button_code == 2 then
    button = "right"
  else
    button = "none"
  end

  local kind
  if band(pb, 64) ~= 0 then
    if button_code == 0 then
      kind = "scroll_up"
    elseif button_code == 1 then
      kind = "scroll_down"
    elseif button_code == 2 then
      kind = "scroll_left"
    else
      kind = "scroll_right"
    end
    button = "none"
  elseif release then
    kind = "up"
  elseif band(pb, 32) ~= 0 then
    kind = button == "none" and "move" or "drag"
  else
    kind = "down"
  end

  push_mouse(self, target, kind, button, x, y, shift, alt, ctrl)
  return true
end

function Parser:_handle_csi_u(target)
  local acc = self.acc
  local len = self.acc_len
  if len <= 0 then return end

  local sep1 = nil
  local sep2 = nil
  local i = 0
  while i < len do
    if acc[i] == 59 then
      if not sep1 then
        sep1 = i
      elseif not sep2 then
        sep2 = i
        break
      end
    end
    i = i + 1
  end

  local f0_end = sep1 or len
  local valid, has_key, keycode, shifted_key, base_key =
    parse_colon_uints(acc, 0, f0_end)
  if not valid or has_key == 0 or keycode <= 0 or keycode > 0x10FFFF then
    return
  end

  local modifier = 1
  local event_code = 0
  if sep1 then
    local f1_start = sep1 + 1
    local f1_end = sep2 or len
    if f1_end > f1_start then
      local mvalid, mhas, m0, m1 = parse_colon_uints(acc, f1_start, f1_end)
      if not mvalid then return end
      if mhas > 0 and m0 > 0 then
        modifier = m0
      end
      event_code = m1 or 0
    end
  end

  local has_text = false
  local text_cp = 0
  if sep2 and sep2 + 1 < len then
    local tvalid, thas, t0 = parse_colon_uints(acc, sep2 + 1, len)
    if not tvalid then return end
    if thas > 0 and t0 >= 32 and t0 <= 0x10FFFF
      and not (t0 >= 0x7F and t0 <= 0x9F)
      and not (t0 >= 0xD800 and t0 <= 0xDFFF) then
      has_text = true
      text_cp = t0
    end
  end

  local mask = modifier - 1
  if mask < 0 then mask = 0 end
  local shift = band(mask, 1) ~= 0
  local alt = band(mask, 2) ~= 0
  local ctrl = band(mask, 4) ~= 0
  local super = band(mask, 8) ~= 0

  local key, char = kitty_key_for_code(keycode)
  if not key then return end

  if shift and shifted_key and shifted_key > 0
    and shifted_key <= 0x10FFFF then
    local skey, schar = kitty_key_for_code(shifted_key)
    if schar then
      char = schar
    elseif skey then
      char = skey
    end
  end
  if has_text then
    char = encode_utf8(text_cp)
  end

  push_key(
    self,
    target,
    key,
    ctrl,
    alt,
    shift,
    keycode,
    char,
    super,
    event_type_name(event_code)
  )
end

function Parser:_handle_csi(target)
  local final = self.final_byte

  if self.acc_len >= 1 and self.acc[0] == 60 then
    if final == 77 or final == 109 then
      self:_handle_sgr_mouse(target, final, final == 109)
    end
    return
  end

  if final == 117 then
    self:_handle_csi_u(target)
    return
  end

  if self.acc_len == 0 and (final == 73 or final == 79) then
    push_focus(self, target, final == 73)
    return
  end

  self:_parse_csi_params()
  if self.params_invalid then return end

  local key = nil
  local forced_shift = false
  local mod = 0
  local p0 = self.p0
  local p1 = self.p1
  local np = self.nparams

  if final == 65 then
    key = "up"
  elseif final == 66 then
    key = "down"
  elseif final == 67 then
    key = "right"
  elseif final == 68 then
    key = "left"
  elseif final == 72 then
    key = "home"
  elseif final == 70 then
    key = "end"
  elseif final == 80 then
    key = "f1"
  elseif final == 81 then
    key = "f2"
  elseif final == 82 then
    -- F3 has a modifier here, which is never 1. The cursor is in column 1.
    if self.wants_position and np == 2 and p1 == 1 then
      push_position(self, target, p0)
      return
    end
    key = "f3"
  elseif final == 83 then
    key = "f4"
  elseif final == 90 then
    key = "backtab"
    forced_shift = true
  elseif final == 126 then
    if p0 == 1 or p0 == 7 then
      key = "home"
    elseif p0 == 4 or p0 == 8 then
      key = "end"
    elseif p0 == 2 then
      key = "insert"
    elseif p0 == 3 then
      key = "delete"
    elseif p0 == 5 then
      key = "pageup"
    elseif p0 == 6 then
      key = "pagedown"
    elseif p0 == 11 then
      key = "f1"
    elseif p0 == 12 then
      key = "f2"
    elseif p0 == 13 then
      key = "f3"
    elseif p0 == 14 then
      key = "f4"
    elseif p0 == 15 then
      key = "f5"
    elseif p0 == 17 then
      key = "f6"
    elseif p0 == 18 then
      key = "f7"
    elseif p0 == 19 then
      key = "f8"
    elseif p0 == 20 then
      key = "f9"
    elseif p0 == 21 then
      key = "f10"
    elseif p0 == 23 then
      key = "f11"
    elseif p0 == 24 then
      key = "f12"
    end
  end

  if not key then return end

  if final == 126 then
    if np >= 2 then mod = p1 end
  elseif np >= 2 then
    mod = p1
  end

  local shift, alt, ctrl, super = modifier_flags(mod)
  if forced_shift then shift = true end
  push_key(
    self,
    target,
    key,
    ctrl,
    alt,
    shift,
    nil,
    nil,
    super,
    event_type_name(self.event_code)
  )
end

function Parser:_handle_ss3(target, byte)
  local key = nil
  if byte == 65 then
    key = "up"
  elseif byte == 66 then
    key = "down"
  elseif byte == 67 then
    key = "right"
  elseif byte == 68 then
    key = "left"
  elseif byte == 72 then
    key = "home"
  elseif byte == 70 then
    key = "end"
  elseif byte == 80 then
    key = "f1"
  elseif byte == 81 then
    key = "f2"
  elseif byte == 82 then
    key = "f3"
  elseif byte == 83 then
    key = "f4"
  end
  if key then
    push_key(self, target, key, false, false, false, nil)
  end
end

function Parser:_handle_escape_alt(target, byte)
  if byte == 13 or byte == 10 then
    push_key(self, target, KEY_ENTER, false, true, false, nil)
  elseif byte == 9 then
    push_key(self, target, KEY_TAB, false, true, false, nil)
  elseif byte == 127 or byte == 8 then
    push_key(self, target, KEY_BACKSPACE, false, true, false, nil)
  elseif byte < 0x20 then
    if byte >= 1 and byte <= 26 then
      push_key(self, target, ASCII[byte + 96], true, true, false, nil)
    end
  elseif byte >= 0x20 and byte <= 0x7E then
    local ch = ASCII[byte]
    push_key(self, target, ch, false, true, false, byte, ch, false, "press")
  elseif byte >= 0x80 then
    self:_start_utf8(byte, true, false)
  end
end

function Parser:feed(buf_or_str, len, out_events)
  if buf_or_str == nil then return 0 end

  local target = out_events
  if not target then
    target = self.events
    for i = #target, 1, -1 do
      target[i] = nil
    end
    self._pool_idx = 0
  end
  local start_count = #target
  if start_count == 0 then
    self._pool_idx = 0
  end

  local ptr = nil
  local input_len = 0
  if type(buf_or_str) == "string" then
    if len ~= nil then
      local n = tonumber(len)
      if not n or n ~= n or n == math.huge or n == -math.huge then return 0 end
      input_len = math.floor(n)
    else
      input_len = #buf_or_str
    end
    if input_len > #buf_or_str then input_len = #buf_or_str end
    if input_len <= 0 then return 0 end
    -- Copied, because a cast pointer would allocate on every call.
    if input_len > self._input_cap then
      self._input_cap = math.max(input_len, self._input_cap * 2)
      self._input = ffi.new("uint8_t[?]", self._input_cap)
    end
    ptr = self._input
    ffi.copy(ptr, buf_or_str, input_len)
  elseif type(buf_or_str) == "cdata" then
    ptr = ffi.cast("const uint8_t *", buf_or_str)
    local n = tonumber(len)
    if not n or n ~= n or n == math.huge or n == -math.huge then return 0 end
    input_len = math.floor(n)
  else
    return 0
  end
  if input_len <= 0 then return 0 end

  local acc = self.acc

  for i = 0, input_len - 1 do
    local byte = ptr[i]
    local again = true

    while again do
      again = false
      local state = self.state

      if state == STATE_GROUND then
        if byte == 0x1B then
          self.state = STATE_ESC
        elseif byte == 13 or byte == 10 then
          push_key(self, target, KEY_ENTER, false, false, false, nil)
        elseif byte == 9 then
          push_key(self, target, KEY_TAB, false, false, false, nil)
        elseif byte == 127 or byte == 8 then
          push_key(self, target, KEY_BACKSPACE, false, false, false, nil)
        elseif byte < 0x20 then
          if byte >= 1 and byte <= 26 then
            push_key(self, target, ASCII[byte + 96], true, false, false, nil)
          end
        elseif byte <= 0x7E then
          local ch = ASCII[byte]
          push_key(self, target, ch, false, false, false, byte, ch, false, "press")
        else
          self:_start_utf8(byte, false, false)
        end

      elseif state == STATE_UTF8 then
        if byte >= 0x80 and byte <= 0xBF and self.utf8_expected > 0 then
          self.utf8_cp = bor(lshift(self.utf8_cp, 6), band(byte, 0x3F))
          self.utf8_expected = self.utf8_expected - 1
          if self.utf8_expected == 0 then
            local cp = self.utf8_cp
            local valid = cp >= self.utf8_min
              and cp <= 0x10FFFF
              and not (cp >= 0xD800 and cp <= 0xDFFF)
            if valid then
              local ch = encode_utf8(cp)
              push_key(
                self,
                target,
                ch,
                false,
                self.utf8_alt,
                self.utf8_shift,
                cp,
                ch,
                false,
                "press"
              )
            end
            self.state = STATE_GROUND
          end
        else
          self.state = STATE_GROUND
          again = true
        end

      elseif state == STATE_ESC then
        if byte == 0x1B then
          push_key(self, target, KEY_ESC, false, false, false, nil)
          self.state = STATE_ESC
        elseif byte == 91 then
          self.state = STATE_CSI
          self.acc_len = 0
          self.final_byte = 0
        elseif byte == 79 then
          self.state = STATE_SS3
        elseif byte == 93 then
          self.state = STATE_OSC
          self.string_esc = false
          self.string_len = 0
          self.string_intro = 93
        elseif byte == 95 or byte == 80 or byte == 94 or byte == 88 then
          self.state = STATE_STRING
          self.string_esc = false
          self.string_len = 0
          self.string_intro = byte
        else
          self.state = STATE_GROUND
          self:_handle_escape_alt(target, byte)
        end

      elseif state == STATE_CSI then
        if byte == 0x1B then
          self.state = STATE_ESC
          self.acc_len = 0
        elseif byte >= 0x40 and byte <= 0x7E then
          self.final_byte = byte
          if byte == 77 and self.acc_len == 0 then
            -- X10 mouse report: CSI M followed by three raw bytes.
            self.state = STATE_X10
            self.acc_len = 0
          elseif byte == 126 and self.acc_len == 3 and acc[0] == 50 and acc[1] == 48
            and acc[2] == 48 then
            self.state = STATE_PASTE
            self.acc_len = 0
            self._paste_len, self._paste_match, self._paste_cr = 0, 0, false
          else
            self:_handle_csi(target)
            self.state = STATE_GROUND
            self.acc_len = 0
          end
        elseif self.acc_len < MAX_ACC then
          acc[self.acc_len] = byte
          self.acc_len = self.acc_len + 1
        else
          self.state = STATE_CSI_IGNORE
          self.acc_len = 0
        end

      elseif state == STATE_CSI_IGNORE then
        if byte == 0x1B then
          self.state = STATE_ESC
          self.acc_len = 0
        elseif byte >= 0x40 and byte <= 0x7E then
          self.state = STATE_GROUND
          self.acc_len = 0
        end

      elseif state == STATE_X10 then
        acc[self.acc_len] = byte
        self.acc_len = self.acc_len + 1
        if self.acc_len >= 3 then
          self.state = STATE_GROUND
          self.acc_len = 0
          local pb = acc[0] - 32
          local x = acc[1] - 32
          local y = acc[2] - 32
          if x < 1 then x = 1 end
          if y < 1 then y = 1 end
          local shift = band(pb, 4) ~= 0
          local alt = band(pb, 8) ~= 0
          local ctrl = band(pb, 16) ~= 0
          local button_code = band(pb, 3)
          local button
          if button_code == 0 then
            button = "left"
          elseif button_code == 1 then
            button = "middle"
          elseif button_code == 2 then
            button = "right"
          else
            button = "none"
          end
          local kind
          if band(pb, 32) ~= 0 then
            kind = button_code == 3 and "move" or "drag"
          elseif button_code == 3 then
            kind = "up"
          else
            kind = "down"
          end
          push_mouse(self, target, kind, button, x, y, shift, alt, ctrl)
        end

      elseif state == STATE_OSC or state == STATE_STRING then
        if self.string_esc then
          self.string_esc = false
          if byte == 92 then
            self.state = STATE_GROUND
            self.string_len = 0
            self.string_intro = 0
          elseif byte == 0x1B then
            self.string_esc = true
          else
            self.state = STATE_ESC
            self.string_len = 0
            self.string_intro = 0
            again = true
          end
        elseif byte == 0x07 then
          self.state = STATE_GROUND
          self.string_len = 0
          self.string_intro = 0
        elseif byte == 0x1B then
          self.string_esc = true
        else
          local next_len = self.string_len + 1
          if next_len >= MAX_STRING_LEN then
            self.state = STATE_GROUND
            self.string_esc = false
            self.string_len = 0
            self.string_intro = 0
          else
            self.string_len = next_len
          end
        end

      elseif state == STATE_PASTE then
        if feed_paste(self, byte) then
          self.state = STATE_GROUND
          push_paste(self, target)
        end

      elseif state == STATE_SS3 then
        self.state = STATE_GROUND
        self:_handle_ss3(target, byte)
      end
    end
  end

  return #target - start_count, target
end

function Parser:flush_pending_esc(out_events)
  local state = self.state
  if state ~= STATE_ESC and state ~= STATE_OSC and state ~= STATE_STRING
    and state ~= STATE_CSI and state ~= STATE_SS3 then
    return 0
  end

  local target = out_events
  if not target then
    target = self.events
    for i = #target, 1, -1 do
      target[i] = nil
    end
    self._pool_idx = 0
  end
  local start_count = #target
  if start_count == 0 then
    self._pool_idx = 0
  end

  if state == STATE_ESC then
    push_key(self, target, KEY_ESC, false, false, false, nil)
  elseif state == STATE_CSI then
    if self.acc_len == 0 then
      self:_handle_escape_alt(target, 91)
    end
  elseif state == STATE_SS3 then
    self:_handle_escape_alt(target, 79)
  elseif self.string_len == 0 and self.string_intro ~= 0 then
    -- An incomplete OSC/DCS/APC/PM/SOS introducer with no payload bytes is a
    -- user chord that collides with the string introducer (ESC P = Alt+Shift+P,
    -- ESC ] = Alt+]), so flush it as an Alt+key instead of wedging the parser.
    local intro = self.string_intro
    local ch = ASCII[intro]
    push_key(self, target, ch, false, true, intro ~= 93, intro, ch, false, "press")
  end

  self.state = STATE_GROUND
  self.acc_len = 0
  self.final_byte = 0
  self.string_esc = false
  self.string_len = 0
  self.string_intro = 0
  return #target - start_count, target
end

return Parser
