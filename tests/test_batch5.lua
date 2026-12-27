-- Batch 5 regressions: [F-16][F-23][F-25][F-26][F-33][F-34][F-35][F-36][F-37][F-41][F-45][F-49]

local SELF = "test_batch5.lua"

local function find_root()
  local script = (arg and arg[0]) or ("tests/" .. SELF)
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/init.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local ffi = require("ffi")
local tui = require("cursed")
local Parser = require("cursed.input.parser")
local Buffer = require("cursed.core.buffer")
local Renderer = require("cursed.core.renderer")
local cell = require("cursed.core.cell")
local Layout = require("cursed.layout.layout")
local Constraint = Layout.Constraint
local Rect = Layout.Rect

local Color = tui.Color
local Style = tui.Style

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function contains(haystack, needle)
  return type(haystack) == "string" and haystack:find(needle, 1, true) ~= nil
end

-- [F-16] Alt+P/X/]/_/^ string introducer timeout disambiguation -------------

local function test_f16_introducer_timeout()
  -- ESC P (DCS), ESC X (SOS), ESC ] (OSC), ESC _ (APC), ESC ^ (PM)
  local cases = {
    { "\x1bP", "P", true },   -- Alt+Shift+P
    { "\x1bX", "X", true },   -- Alt+Shift+X
    { "\x1b]", "]", false },  -- Alt+]
    { "\x1b_", "_", true },   -- Alt+Shift+_
    { "\x1b^", "^", true },   -- Alt+Shift+^
  }
  for i = 1, #cases do
    local seq, key, shifted = cases[i][1], cases[i][2], cases[i][3]
    local p = Parser.new()
    local ev = {}
    check(p:feed(seq, nil, ev) == 0, "F-16: lone introducer holds no event")
    check(p:has_pending_esc(), "F-16: introducer is pending")
    check(p:flush_pending_esc(ev) == 1, "F-16: flush emits one event")
    check(ev[1].type == "key" and ev[1].key == key and ev[1].alt
      and ev[1].shift == shifted, "F-16: flush emits Alt+key " .. key)
    check(not p:has_pending_esc(), "F-16: introducer cleared after flush")
  end

  -- Genuine OSC/DCS payloads (split across chunks) parse intact.
  local p = Parser.new()
  local ev = {}
  p:feed("\x1b]0;title", nil, ev)
  check(#ev == 0, "F-16: partial OSC held")
  p:feed("\x07Z", nil, ev)
  check(#ev == 1 and ev[1].key == "Z", "F-16: OSC terminator, trailing key kept")
  check(not p:has_pending_esc(), "F-16: OSC consumed")

  local p2 = Parser.new()
  local ev2 = {}
  p2:feed("\x1bP1;2;3", nil, ev2)
  p2:feed("\x1b\\Q", nil, ev2)
  check(#ev2 == 1 and ev2[1].key == "Q", "F-16: DCS ST terminator, trailing key kept")

  -- A non-empty unterminated string is dropped on flush (not emitted as keys).
  local p3 = Parser.new()
  local ev3 = {}
  p3:feed("\x1b]9;partial", nil, ev3)
  check(p3:flush_pending_esc(ev3) == 0, "F-16: partial payload flush emits nothing")
  check(not p3:has_pending_esc(), "F-16: partial payload cleared")
end

-- [F-33] Mouse scroll 66/67, high buttons 128+, Kitty keypad PUA -------------

local function mouse_of(text)
  local p = Parser.new()
  local ev = {}
  p:feed(text, nil, ev)
  check(#ev == 1 and ev[1].type == "mouse", "F-33: expected one mouse event")
  return ev[1]
end

local function test_f33_mouse_and_keypad()
  local m = mouse_of("\x1b[<66;5;6M")
  check(m.kind == "scroll_left" and m.button == "none", "F-33: SGR scroll left 66")
  m = mouse_of("\x1b[<67;5;6M")
  check(m.kind == "scroll_right" and m.button == "none", "F-33: SGR scroll right 67")

  m = mouse_of("\x1b[<128;7;8M")
  check(m.kind == "down" and m.button == "button8", "F-33: extra button 8")
  m = mouse_of("\x1b[<131;7;8M")
  check(m.kind == "down" and m.button == "button11", "F-33: extra button 11")
  m = mouse_of("\x1b[<160;7;8M")
  check(m.kind == "drag" and m.button == "button8", "F-33: extra button 8 drag")

  -- X10 mouse (CSI M + 3 raw bytes) must not leak as keys.
  local p = Parser.new()
  local ev = {}
  p:feed("\x1b[M" .. string.char(32, 33, 34) .. "X", nil, ev)
  check(#ev == 2 and ev[1].type == "mouse" and ev[2].key == "X",
    "F-33: X10 mouse decoded, trailing key kept")
  check(ev[1].kind == "down" and ev[1].button == "left"
    and ev[1].x == 1 and ev[1].y == 2, "F-33: X10 mouse coordinates")

  -- Kitty keypad PUA 57399..57427
  local kp = {
    { 57399, "kp_0", "0" }, { 57408, "kp_9", "9" },
    { 57409, "kp_decimal", "." }, { 57410, "kp_divide", "/" },
    { 57411, "kp_multiply", "*" }, { 57412, "kp_subtract", "-" },
    { 57413, "kp_add", "+" }, { 57414, "kp_enter", nil },
    { 57415, "kp_equal", "=" }, { 57416, "kp_separator", nil },
    { 57417, "kp_left", nil }, { 57418, "kp_right", nil },
    { 57419, "kp_up", nil }, { 57420, "kp_down", nil },
    { 57421, "kp_pageup", nil }, { 57422, "kp_pagedown", nil },
    { 57423, "kp_home", nil }, { 57424, "kp_end", nil },
    { 57425, "kp_insert", nil }, { 57426, "kp_delete", nil },
    { 57427, "kp_begin", nil },
  }
  for i = 1, #kp do
    local cp, name, ch = kp[i][1], kp[i][2], kp[i][3]
    local p2 = Parser.new()
    local e2 = {}
    p2:feed("\x1b[" .. cp .. "u", nil, e2)
    check(#e2 == 1 and e2[1].type == "key" and e2[1].key == name,
      "F-33: kitty keypad " .. name)
    if ch then
      check(e2[1].char == ch, "F-33: kitty keypad char " .. name)
    end
  end
end

-- [F-41] Strict UTF-8 validation + C1 stripping -----------------------------

local function test_f41_utf8_validation()
  -- Overlong 2/3/4-byte, surrogate, >0x10FFFF, stray continuation.
  local invalid = {
    "\xC0\xAF",            -- overlong 2-byte
    "\xE0\x80\xAF",        -- overlong 3-byte
    "\xF0\x80\x80\xAF",    -- overlong 4-byte
    "\xED\xA0\x80",        -- UTF-16 surrogate
    "\xF4\x90\x80\x80",    -- > U+10FFFF
    "\xBF",                -- stray continuation
    "\xF0\x9F",            -- truncated 4-byte
  }
  for i = 1, #invalid do
    local cp, next_i = cell.decode_utf8(invalid[i], 1)
    check(cp == 0xFFFD and next_i == 2,
      "F-41: invalid sequence " .. i .. " decodes to U+FFFD")
  end

  -- Raw C1 bytes (0x80..0x9F) decode to their C1 codepoint (width 0), not U+FFFD.
  check(cell.decode_utf8("\x80", 1) == 0x80, "F-41: raw 0x80 is C1")
  check(cell.decode_utf8("\x9B", 1) == 0x9B, "F-41: raw 0x9B is C1")

  -- C1 controls (U+0080..U+009F) are stripped (zero width), raw and UTF-8.
  check(cell.char_width(0x9B) == 0, "F-41: raw C1 CSI width 0")
  check(cell.char_width(0x9D) == 0, "F-41: raw C1 OSC width 0")
  local cp = cell.decode_utf8("\xC2\x9B", 1)
  check(cp == 0x9B, "F-41: UTF-8 C1 CSI decodes to C1 codepoint")
  check(cell.char_width(cp) == 0, "F-41: UTF-8 C1 CSI width 0")
  check(cell.string_width("\xC2\x9B") == 0, "F-41: C1 stripped from string width")

  -- Buffer must not store C1 bytes.
  local buf = Buffer.new(4, 1)
  local written = buf:set_string(1, 1, "A\xC2\x9BB", 0, 0, 0)
  check(written == 2, "F-41: C1 skipped in set_string")
  check(buf:get_cell(1, 1).ch[0] == 65, "F-41: 'A' kept")
  check(buf:get_cell(2, 1).ch[0] == 66, "F-41: 'B' kept after C1")
  check(buf:set_cell(3, 1, "\xC2\x9B", 0, 0, 0) == false,
    "F-41: set_cell rejects C1")

  -- Valid boundary codepoints still work.
  check(cell.string_width("中") == 2, "F-41: CJK width 2")
  check(cell.string_width("A") == 1, "F-41: ASCII width 1")
  check(cell.string_width("😀") == 2, "F-41: emoji width 2")
end

-- [F-25] EastAsianWidth binary search + non-ASCII CUP sync ------------------

local function test_f25_width_and_cup()
  -- ASCII width 1.
  check(cell.char_width(0x41) == 1, "F-25: ASCII width 1")
  -- CJK / fullwidth / emoji width 2.
  check(cell.char_width(0x4E2D) == 2, "F-25: CJK 中 width 2")
  check(cell.char_width(0x3042) == 2, "F-25: Hiragana width 2")
  check(cell.char_width(0x1F600) == 2, "F-25: emoji width 2")
  check(cell.char_width(0xFF01) == 2, "F-25: fullwidth width 2")
  check(cell.char_width(0x18B00) == 2, "F-25: Unicode 15.1 Khitan width 2")
  -- Combining marks / zero-width.
  check(cell.char_width(0x0301) == 0, "F-25: combining acute width 0")
  check(cell.char_width(0x200D) == 0, "F-25: ZWJ width 0")
  check(cell.char_width(0x1160) == 0, "F-25: Hangul Jamo V width 0")
  check(cell.string_width("e\xCC\x81") == 1, "F-25: e+combining width 1")

  -- CUP sync: after a non-ASCII glyph the renderer must re-position.
  local state = { chunks = {} }
  local function sink(ptr, len)
    state.chunks[#state.chunks + 1] = ffi.string(ptr, len)
    return len
  end
  local r = Renderer.new(6, 1, sink)
  r:flush()
  state.chunks = {}
  r.curr:set_string(1, 1, "中A", 0, 0, 0)
  r:flush()
  local out = table.concat(state.chunks)
  check(contains(out, "\x1b[1;1H") and contains(out, "\x1b[1;3H"),
    "F-25: wide glyph forces CUP sync before next cell")
end

-- [F-26] truecolor == false ANSI-256 fallback -------------------------------

local function test_f26_truecolor_fallback()
  local function render_caps(caps)
    local state = { chunks = {} }
    local function sink(ptr, len)
      state.chunks[#state.chunks + 1] = ffi.string(ptr, len)
      return len
    end
    local r = Renderer.new({ width = 2, height = 1, write_fn = sink, caps = caps })
    r:flush()
    state.chunks = {}
    r.curr:set_cell(1, 1, "A", Color.rgb(255, 0, 0), Color.rgb(0, 255, 0), 0)
    r:flush()
    return table.concat(state.chunks)
  end

  local s = render_caps({ truecolor = true })
  check(contains(s, "38;2;255;0;0") and contains(s, "48;2;0;255;0"),
    "F-26: truecolor emits 24-bit codes")
  check(not contains(s, "38;5;"), "F-26: truecolor does not emit 256 codes")

  s = render_caps({ truecolor = false })
  check(not contains(s, "38;2;") and not contains(s, "48;2;"),
    "F-26: no 24-bit codes when truecolor is off")
  check(contains(s, "38;5;196") and contains(s, "48;5;46"),
    "F-26: pure primaries quantize to 256 (red 196, green 46)")

  -- Quantizer accuracy for exact values.
  check(Color.to_ansi256(Color.rgb(0, 0, 0)) == 16, "F-26: black -> 16")
  check(Color.to_ansi256(Color.rgb(255, 255, 255)) == 231, "F-26: white -> 231")
  check(Color.to_ansi256(Color.rgb(128, 128, 128)) == 244, "F-26: mid-gray -> ramp 244")
end

-- [F-45] Buffer max cell cap ------------------------------------------------

local function test_f45_buffer_cap()
  local ok = pcall(Buffer.new, 0, 0)
  check(ok, "F-45: 0x0 buffer allowed")
  local bad = {
    { -1, 5 }, { 5, -1 }, { 0 / 0, 5 }, { 5, 0 / 0 },
    { math.huge, 5 }, { 5, math.huge }, { -math.huge, 5 },
    { 100000, 100000 }, { 1e9, 1e9 }, { 2 ^ 31, 2 ^ 31 },
  }
  for i = 1, #bad do
    local ok2 = pcall(Buffer.new, bad[i][1], bad[i][2])
    check(not ok2, "F-45: Buffer.new rejects invalid dims case " .. i)
  end

  local b = Buffer.new(4, 4)
  local okr = pcall(function() b:resize(1e6, 1e6) end)
  check(not okr, "F-45: Buffer:resize rejects oversized")
  check(b.width == 4 and b.height == 4, "F-45: failed resize leaves buffer intact")
end

-- [F-35] Percentage/ratio remainder distribution ----------------------------

local function test_f35_layout_remainder()
  local out = {}
  Layout.split(Rect.new(1, 1, 100, 1), "horizontal",
    { Constraint.percentage(33.33), Constraint.percentage(33.33), Constraint.percentage(33.33) }, nil, out)
  check(out[1].width + out[2].width + out[3].width == 100,
    "F-35: 3x33.33% sums to 100")

  Layout.split(Rect.new(1, 1, 100, 1), "horizontal",
    { Constraint.ratio(1, 3), Constraint.ratio(1, 3), Constraint.ratio(1, 3) }, nil, out)
  check(out[1].width + out[2].width + out[3].width == 100,
    "F-35: 3x1/3 sums to 100")

  Layout.split(Rect.new(1, 1, 10, 1), "horizontal",
    { Constraint.percentage(33.33), Constraint.percentage(33.33), Constraint.percentage(33.33) }, nil, out)
  check(out[1].width + out[2].width + out[3].width == 10,
    "F-35: 3x33.33% of 10 sums to 10")

  Layout.split(Rect.new(1, 1, 2, 1), "horizontal",
    { Constraint.percentage(50), Constraint.percentage(50) }, nil, out)
  check(out[1].width + out[2].width == 2, "F-35: 50/50 of 2 sums to 2")

  Layout.split(Rect.new(1, 1, 1, 1), "horizontal",
    { Constraint.percentage(33), Constraint.percentage(33), Constraint.percentage(33) }, nil, out)
  check(out[1].width + out[2].width + out[3].width == 1, "F-35: 3x33% of 1 sums to 1")
end

-- [F-23] Inline Console wrapping/clipping -----------------------------------

local function test_f23_inline_wrap()
  local chunks = {}
  local c = tui.Console.new({
    color_system = "none", is_tty = true, term = "xterm-256color",
    width = 10, height = 4, signals = false,
    write_fn = function(ptr, len) chunks[#chunks + 1] = ffi.string(ptr, len); return len end,
  })
  local reg = c:inline_region({ max_lines = 4, signals = false })
  reg:update({ "abcdefghijklmnop" })
  local out = table.concat(chunks)
  check(contains(out, "abcdefghij") and contains(out, "klmnop"),
    "F-23: long ASCII wraps")
  -- A 10-col row must not exceed the right edge: 10 chars then wrap.
  local body = out:gsub("\x1b%[[0-9;?]*[A-Za-z]", "")
  check(not body:find("\r\n\x1b%[K\r", 1), "F-23: no stray wrap artifacts")
  reg:stop()

  -- Wide CJK line crossing the boundary.
  chunks = {}
  local c2 = tui.Console.new({
    color_system = "none", is_tty = true, width = 5, height = 3, signals = false,
    write_fn = function(ptr, len) chunks[#chunks + 1] = ffi.string(ptr, len); return len end,
  })
  local reg2 = c2:inline_region({ max_lines = 3, signals = false })
  reg2:update({ "中中中中" })
  local out2 = table.concat(chunks)
  -- Four CJK chars are 8 columns; width 5 means wrap after 2 chars (4 cols).
  check(contains(out2, "\x1b[K\n\r"), "F-23: wide CJK wraps at width boundary")
  reg2:stop()

  -- Vertical clipping: more items than rows.
  chunks = {}
  local c3 = tui.Console.new({
    color_system = "none", is_tty = true, width = 10, height = 2, signals = false,
    write_fn = function(ptr, len) chunks[#chunks + 1] = ffi.string(ptr, len); return len end,
  })
  local reg3 = c3:inline_region({ max_lines = 2, signals = false })
  reg3:update({ "a", "b", "c" })
  local out3 = table.concat(chunks)
  check(contains(out3, "a") and contains(out3, "b") and not contains(out3, "c"),
    "F-23: vertical clip to allocated height")
  reg3:stop()
end

-- [F-34] Table/List hit-testing & numeric cells -----------------------------

local function row_has(buf, y, text)
  local parts = {}
  for x = 1, buf.width do
    local c = buf:get_cell(x, y)
    if c and c.width > 0 then
      parts[#parts + 1] = ffi.string(c.ch, c.ch_len)
    end
  end
  return table.concat(parts):find(text, 1, true) ~= nil
end

local function test_f34_table_list()
  local frame, buf = (function()
    local b = Buffer.new(14, 6)
    return tui.Frame.new({ buffer = b, area = Rect.new(1, 1, 14, 6) }), b
  end)()

  local table_widget = tui.Table.new({
    header = { "Name", "Value" },
    rows = { { "alpha", 1 }, { "beta", -42 }, { "gamma", 3.14 } },
    widths = { Constraint.length(6), Constraint.fill(1) },
    highlight_style = { fg = 0x112233 },
  })
  local state = tui.TableState.new({ selected = 1 })
  frame:render_stateful_widget(table_widget, Rect.new(1, 1, 14, 4), state)
  -- Header (row 1) -> nil.
  check(state:select_at_click(Rect.new(1, 1, 14, 4), 1) == nil, "F-34: table header returns nil")
  -- First data row (row 2) -> index 1.
  check(state:select_at_click(Rect.new(1, 1, 14, 4), 2) == 1, "F-34: table data row 1")
  -- Past last row -> nil.
  check(state:select_at_click(Rect.new(1, 1, 14, 4), 6) == nil, "F-34: table past last row nil")

  -- Numeric cells render (no crash, correct text).
  check(row_has(buf, 2, "1"), "F-34: numeric cell 1 rendered")
  check(row_has(buf, 3, "-42"), "F-34: numeric cell -42 rendered")

  -- Scrolled hit-testing: 5 data rows in a 4-row rect (1 header + 3 visible).
  local tw2 = tui.Table.new({
    header = { "Name" },
    rows = { { "a" }, { "b" }, { "c" }, { "d" }, { "e" } },
    widths = { Constraint.fill(1) },
  })
  local st2 = tui.TableState.new({ selected = 5 })
  frame:render_stateful_widget(tw2, Rect.new(1, 1, 14, 4), st2)
  check(st2.offset == 2, "F-34: scrolled offset")
  check(st2:select_at_click(Rect.new(1, 1, 14, 4), 2) == 3,
    "F-34: scrolled table hit-test accounts for offset")

  -- List hit-testing + numeric items.
  local list = tui.List.new({ items = { "one", 2, "three" } })
  local lstate = tui.ListState.new({ selected = 1 })
  frame:render_stateful_widget(list, Rect.new(1, 1, 10, 3), lstate)
  check(lstate:select_at_click(Rect.new(1, 1, 10, 3), 1) == 1, "F-34: list row 1")
  check(lstate:select_at_click(Rect.new(1, 1, 10, 3), 99) == nil, "F-34: list outside nil")
  check(lstate:select_at_click(Rect.new(1, 1, 10, 3), 0 / 0) == nil, "F-34: list NaN nil")
end

-- [F-36] with_progress argument forwarding ----------------------------------

local function test_f36_with_progress()
  local console = tui.Console.new({
    color_system = "none", is_tty = false, width = 60, height = 10, signals = false,
    write_fn = function(ptr, len) return len end,
  })
  local mp = tui.MultiProgress.new({ console = console, max_hz = 20 })
  mp:add_task({ description = "task", total = 10 })

  local seen = nil
  local ok, a, b, c = mp:with_progress(function(x, y, z)
    seen = { x, y, z }
    return "r1", "r2"
  end, "arg1", "arg2", "arg3")
  check(ok == "r1" and a == "r2" and b == nil and c == nil,
    "F-36: multiple return values preserved")
  check(seen[1] == "arg1" and seen[2] == "arg2" and seen[3] == "arg3",
    "F-36: all extra args forwarded")

  -- Error propagation + teardown.
  local perr = pcall(function()
    mp:with_progress(function() error("with_progress boom") end)
  end)
  check(not perr, "F-36: error propagates")
  check(mp.stopped == true, "F-36: teardown cleanup on error")
end

-- [F-37] Wrapped multi-span Paragraph width --------------------------------

local function test_f37_paragraph_spans()
  local p = tui.Paragraph.new({
    text = { spans = { { text = "AAAA", style = { fg = Color.red } }, { text = "BBBB" } } },
    wrap = true,
  })
  p:_ensure_layout(6)
  local wrapped = p._wrapped
  check(#wrapped == 2, "F-37: two visual lines")
  local w1 = 0
  for s = 1, wrapped[1].count do w1 = w1 + wrapped[1].segments[s].width end
  check(w1 == 6, "F-37: first line width is exactly 6 (not over-counted)")

  -- Wide CJK spanning styled runs.
  local p2 = tui.Paragraph.new({
    text = { spans = { { text = "中中" }, { text = "中中" } } },
    wrap = true,
  })
  p2:_ensure_layout(4)
  check(p2._wrapped[1].width == 4, "F-37: wide CJK wraps at width 4")
  check(#p2._wrapped == 2, "F-37: wide CJK produces 2 lines")
end

-- [F-49] Paragraph tab expansion --------------------------------------------

local function test_f49_paragraph_tabs()
  local p = tui.Paragraph.new({ text = "\tab\tcd", wrap = false })
  -- tab_width default 4: "\t" -> 4 spaces, "ab" -> col 2, "\t" -> 2 spaces.
  local line = p._source_lines[1]
  local text = line.spans[1].text
  check(text == "    ab  cd", "F-49: tabs expand to aligned spaces (got " .. string.format("%q", text) .. ")")

  local p2 = tui.Paragraph.new({ text = "\t\t" })
  check(p2._source_lines[1].spans[1].text == "        ", "F-49: consecutive tabs expand")

  local p3 = tui.Paragraph.new({ text = { spans = { { text = "a\tb" }, { text = "\tc" } } }, tab_width = 4 })
  -- Column tracking persists across spans: "a"=1, tab -> 3 spaces, "b"; tab at col 5 -> 3 spaces, "c"
  local l3 = p3._source_lines[1]
  check(l3.spans[1].text == "a   b" and l3.spans[2].text == "   c",
    "F-49: tab stops track column across spans")
end

test_f16_introducer_timeout()
test_f33_mouse_and_keypad()
test_f41_utf8_validation()
test_f25_width_and_cup()
test_f26_truecolor_fallback()
test_f45_buffer_cap()
test_f35_layout_remainder()
test_f23_inline_wrap()
test_f34_table_list()
test_f36_with_progress()
test_f37_paragraph_spans()
test_f49_paragraph_tabs()

print("[PASS] test_batch5.lua")
return true
