local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local VtScreen = require("cursed.widgets.vt_screen")

local P, RGB = 0x01000000, 0x02000000
local WIDE, WIDE2 = "\228\184\150", "\231\149\140"
local BAD = "\239\191\189"

local function new(cols, rows, scrollback, max_string)
  return VtScreen.new({ cols = cols, rows = rows, scrollback = scrollback or 20,
    max_string_bytes = max_string })
end

local function lines(s, expected, label)
  for y = 1, #expected do
    check_eq(s:line_text(y), expected[y], (label or "screen") .. " line " .. y)
  end
end

local function render(s, opts)
  local b = Buffer.new(s.cols, s.rows)
  s:render(b, { x = 1, y = 1, width = s.cols, height = s.rows }, opts)
  return b
end

local function glyph(b, x, y)
  local c = b:get_cell(x, y)
  return ffi.string(c.ch, c.ch_len)
end

local function row_text(b, y)
  local parts = {}
  for x = 1, b.width do parts[#parts + 1] = glyph(b, x, y) end
  return table.concat(parts)
end

local function snapshot(s)
  local out = { s.cursor_x, s.cursor_y, tostring(s.cursor_visible), tostring(s.alt_active),
    s:scrollback_count() }
  for offset = s:scrollback_count(), 0, -1 do
    s:scroll_to_bottom()
    s:scroll(offset)
    local b = render(s)
    for y = 1, b.height do
      for x = 1, b.width do
        local c = b:get_cell(x, y)
        out[#out + 1] = glyph(b, x, y) .. "," .. c.width .. "," .. tonumber(c.fg)
          .. "," .. tonumber(c.bg) .. "," .. tonumber(c.attrs)
      end
    end
  end
  s:scroll_to_bottom()
  return table.concat(out, "|")
end

local function check_cells(s)
  check(s.cursor_x >= 1 and s.cursor_x <= s.cols, "cursor x out of bounds")
  check(s.cursor_y >= 1 and s.cursor_y <= s.rows, "cursor y out of bounds")
  local b = render(s)
  for y = 1, b.height do
    local x = 1
    while x <= b.width do
      local c = b:get_cell(x, y)
      local text = glyph(b, x, y)
      check(c.width == 1 or c.width == 2, "orphan or invalid width")
      check(#text > 0 and #text <= 8, "glyph length")
      check(not text:find("[%z\1-\31\127]"), "control byte in cell")
      check(not text:find("\194[\128-\159]"), "C1 in cell")
      if c.width == 2 then
        check(x < b.width and b:get_cell(x + 1, y).width == 0, "wide without tail")
      end
      x = x + c.width
    end
  end
end

local tests = {}

function tests.text_c0_and_wrap()
  local s = new(5, 3)
  s:feed("ab\r\ncd\be\a")
  lines(s, { "ab", "ce", "" })
  s:reset()
  s:feed("abcde")
  check_eq(s.cursor_x, 5, "pending wrap keeps the cursor")
  check_eq(s.cursor_y, 1)
  s:feed("f")
  lines(s, { "abcde", "f" })
  check_eq(s.cursor_x, 2)
  check_eq(s.cursor_y, 2)
  s:reset()
  s:feed("abcde\bX")
  lines(s, { "abcXe" })
  s:reset()
  s:feed("\27[?7labcdefg")
  lines(s, { "abcdg", "" })
  s:reset()
  s:feed("a\11b\12c")
  lines(s, { "a", " b", "  c" })
end

function tests.cursor_movement()
  local s = new(10, 5)
  local steps = {
    { "\27[3;5H", 5, 3 }, { "\27[2A", 5, 1 }, { "\27[3B", 5, 4 }, { "\27[2C", 7, 4 },
    { "\27[4D", 3, 4 }, { "\27[E", 1, 5 }, { "\27[2F", 1, 3 }, { "\27[6G", 6, 3 },
    { "\27[2d", 6, 2 }, { "\27[3`", 3, 2 }, { "\27[2a", 5, 2 }, { "\27[e", 5, 3 },
    { "\27[999;999f", 10, 5 }, { "\27[H", 1, 1 }, { "\27D", 1, 2 }, { "ab\27E", 1, 3 },
    { "\27M", 1, 2 }, { "\27[3\nC", 4, 3 },
  }
  for i = 1, #steps do
    s:feed(steps[i][1])
    check_eq(s.cursor_x, steps[i][2], "x after step " .. i)
    check_eq(s.cursor_y, steps[i][3], "y after step " .. i)
  end
end

function tests.erase_insert_delete()
  local function run(sequence, expected)
    local s = new(5, 3)
    s:feed("aaaaa\r\nbbbbb\r\nccccc\27[2;3H" .. sequence)
    lines(s, expected, sequence:sub(2))
  end
  run("\27[K", { "aaaaa", "bb", "ccccc" })
  run("\27[1K", { "aaaaa", "   bb", "ccccc" })
  run("\27[2K", { "aaaaa", "", "ccccc" })
  run("\27[J", { "aaaaa", "bb", "" })
  run("\27[1J", { "", "   bb", "ccccc" })
  run("\27[2J", { "", "", "" })
  run("\27[2X", { "aaaaa", "bb  b", "ccccc" })
  run("\27[L", { "aaaaa", "", "bbbbb" })
  run("\27[M", { "aaaaa", "ccccc", "" })
  local s = new(5, 1)
  s:feed("abcde\27[1;2H\27[2@")
  lines(s, { "a  bc" })
  s:feed("\27[2P")
  lines(s, { "abc" })
  s:feed("\27[4hZ\27[4l")
  lines(s, { "aZbc" })
  s:feed("\27[44m\27[2J")
  check_eq(tonumber(render(s):get_cell(5, 1).bg), P + 4, "erase uses the background")
end

function tests.scroll_regions_and_origin()
  local s = new(5, 5)
  s:feed("1\r\n2\r\n3\r\n4\r\n5\27[2;4r\27[4;1H\n")
  lines(s, { "1", "3", "4", "", "5" })
  s:feed("\27[2;1H\27M")
  lines(s, { "1", "", "3", "4", "5" })
  s:feed("\27[S")
  lines(s, { "1", "3", "4", "", "5" })
  s:feed("\27[T")
  lines(s, { "1", "", "3", "4", "5" })
  check_eq(s:scrollback_count(), 0)
  s:feed("\27[1;3r\27[3;1H\n\n")
  check_eq(s:scrollback_count(), 0, "partial region never reaches scrollback")
  s:reset()
  s:feed("\27[2;4r\27[?6h\27[1;1HX\27[99;1HY")
  lines(s, { "", "X", "", "Y", "" })
  s:feed("\27[1;1H\27[6n")
  check_eq(ffi.string(s._reply, s:reply_length()), "\27[1;1R")
end

function tests.tabs_rep_charsets_and_saved_cursor()
  local s = new(30, 2)
  s:feed("\tX")
  lines(s, { "        X" })
  s:feed("\27[1;20H\27[Z")
  check_eq(s.cursor_x, 17)
  s:feed("\27[2I")
  check_eq(s.cursor_x, 30)
  s:reset()
  s:feed("\27[3g\27[1;5H\27H\r\tY")
  lines(s, { "    Y" })
  s:reset()
  s:feed("a\27[3b")
  lines(s, { "aaaa" })
  s:reset()
  s:feed("\27(0lqk\27(B q\r\n\27)0\14q\15q")
  lines(s, { "\226\148\140\226\148\128\226\148\144 q", "\226\148\128q" })
  s:reset()
  s:feed("\27[2;3H\27[31m\0277\27[H\27[0m\0278X")
  lines(s, { "", "  X" })
  check_eq(tonumber(render(s):get_cell(3, 2).fg), P + 1)
  s:feed("\27[H\27[s\27[2;9H\27[uZ")
  lines(s, { "Z" })
  s:feed("\27[?1h\27[?2004h\27[?25l")
  check(s.app_cursor and s.bracketed_paste and not s.cursor_visible, "modes on")
  s:feed("\27[!p")
  check(not s.app_cursor and s.cursor_visible, "soft reset")
  s:feed("\27c")
  check(not s.bracketed_paste, "RIS")
  lines(s, { "", "" })
end

function tests.sgr()
  local function pen(sequence)
    local s = new(4, 1)
    s:feed(sequence .. "A")
    local c = render(s):get_cell(1, 1)
    return tonumber(c.fg), tonumber(c.bg), tonumber(c.attrs)
  end
  local function is(sequence, fg, bg, attrs)
    local a, b, c = pen(sequence)
    check_eq(a, fg, sequence:sub(2) .. " fg")
    check_eq(b, bg, sequence:sub(2) .. " bg")
    check_eq(c, attrs, sequence:sub(2) .. " attrs")
  end
  is("\27[1;2;3;4;5;7;9m", 0, 0, 0x7F)
  is("\27[1;2;3;4;5;7;9m\27[22;23;24;25;27;29m", 0, 0, 0)
  is("\27[21m", 0, 0, 0x08)
  is("\27[4m\27[4:0m", 0, 0, 0)
  is("\27[4:3m", 0, 0, 0x08)
  is("\27[31;42m", P + 1, P + 2, 0)
  is("\27[91;103m", P + 9, P + 11, 0)
  is("\27[31;42m\27[39;49m", 0, 0, 0)
  is("\27[31;1m\27[m", 0, 0, 0)
  is("\27[38;5;200;48;5;17m", P + 200, P + 17, 0)
  is("\27[38:5:200;1m", P + 200, 0, 1)
  is("\27[38;2;1;2;3m", RGB + 0x010203, 0, 0)
  is("\27[38:2:1:2:3m", RGB + 0x010203, 0, 0)
  is("\27[48:2::1:2:3m", 0, RGB + 0x010203, 0)
  is("\27[38;2;999;0;0m", RGB + 0xFF0000, 0, 0)
  is("\27[38;5;999m", 0, 0, 0)
  is("\27[38;2;1;2m", 0, 0, 0)
  is("\27[58;5;1m", 0, 0, 0)
  is("\27[?1m\27[>4;2m", 0, 0, 0)
end

local STREAM = "h\195\169llo \27[1;38:2::9:8:7m" .. WIDE .. WIDE2 .. "e\204\129\27[0m\r\n"
  .. "\27]0;title\27\\\27_Ga=T,f=32;AAAA\27\\\27P1$r\27\\\240\159\152\128\27[2;3H\27[K"
  .. "\226\130X\192\128\27(0qq\27(B\r\n1\r\n2\r\n3\r\n4\27[?1049hZ\27[?1049l\27[3b"

function tests.chunk_boundaries()
  local whole = new(9, 3)
  whole:feed(STREAM)
  local expected = snapshot(whole)
  for _, size in ipairs({ 1, 3 }) do
    local s = new(9, 3)
    for i = 1, #STREAM, size do s:feed(STREAM:sub(i, i + size - 1)) end
    check_eq(snapshot(s), expected, "chunk size " .. size)
  end
  local bytes = ffi.new("uint8_t[?]", #STREAM)
  ffi.copy(bytes, STREAM, #STREAM)
  local s = new(9, 3)
  s:feed(bytes, #STREAM)
  check_eq(snapshot(s), expected, "cdata input")
end

function tests.malformed_utf8()
  local function is(input, expected)
    local s = new(20, 1)
    s:feed(input)
    check_eq(s:line_text(1), expected, "input " .. input:gsub(".", function(c)
      return string.format("%02X ", c:byte())
    end))
  end
  is("a\192\128b", "a" .. BAD .. BAD .. "b")
  is("\224\128", BAD .. BAD)
  is("\237\160\128", BAD .. BAD .. BAD)
  is("\244\144\128\128", BAD .. BAD .. BAD .. BAD)
  is("\226\130X", BAD .. "X")
  is("\226\27[31mX", BAD .. "X")
  is("\226\r", BAD)
  is("\155x\255", BAD .. "x" .. BAD)
  is("a\194\155\194\128b", "ab")
end

function tests.combining_and_wide()
  local s = new(6, 2)
  s:feed("e\204\129")
  check_eq(s:line_text(1), "e\204\129")
  check_eq(s.cursor_x, 2)
  s:reset()
  s:feed("a" .. string.rep("\204\129", 10))
  check_eq(#s:line_text(1), 7, "glyph capped at 8 bytes")

  local function run(cols, input, expected)
    local w = new(cols, 2)
    w:feed(input)
    lines(w, expected, "wide")
    check_cells(w)
  end
  run(4, "abc" .. WIDE, { "abc", WIDE })
  run(4, "\27[?7labc" .. WIDE, { "ab" .. WIDE, "" })
  run(1, WIDE, { "", "" })
  run(6, WIDE .. WIDE2 .. "\27[1;2HX", { " X" .. WIDE2, "" })
  run(6, WIDE .. WIDE2 .. "\27[1;3HY", { WIDE .. "Y", "" })
  run(6, WIDE .. WIDE2 .. "\27[1;2H\27[X", { "  " .. WIDE2, "" })
  run(6, WIDE .. "ab\27[1;2H\27[@", { "   ab", "" })
  run(6, WIDE .. "ab\27[1;2H\27[P", { " ab", "" })
  run(4, "ab" .. WIDE .. "\27[1;1H\27[@", { " ab", "" })
end

function tests.alternate_screen()
  local s = new(10, 3)
  s:feed("main\27[?1049hALT")
  check(s.alt_active, "alt on")
  lines(s, { "    ALT" })
  s:feed("\27[?1049h")
  lines(s, { "    ALT" })
  s:feed("\r\n\n\n\n\n")
  check_eq(s:scrollback_count(), 0)
  s:feed("\27[?1049l\27[?1049l")
  check(not s.alt_active, "alt off")
  check_eq(s.cursor_x, 5)
  lines(s, { "main", "", "" })
  s:feed("\27[H\27[?47hQ\27[?47l\27[?47h")
  lines(s, { "Q" })
  s:feed("\27[?47l\27[?1047h\27[?1047l\27[?1047h")
  lines(s, { "" })
end

local function numbered(s, from, to)
  for i = from, to do s:feed((i > 1 and "\r\n" or "") .. i) end
end

function tests.scrollback_and_anchoring()
  local s = new(10, 3, 5)
  numbered(s, 1, 20)
  lines(s, { "18", "19", "20" })
  check_eq(s:scrollback_count(), 5)
  check(s:scroll(100), "scroll up")
  check_eq(s:scroll_offset(), 5)
  lines(s, { "13", "14", "15" })
  check(not s:scroll(1), "clamped")
  check(not s:scroll(0 / 0) and not s:scroll(math.huge), "non-finite")
  check(s:scroll_to_bottom() and not s:scroll_to_bottom(), "bottom")
  s:scroll(2)
  lines(s, { "16" })
  numbered(s, 21, 21)
  check_eq(s:scroll_offset(), 3)
  lines(s, { "16" })
  numbered(s, 22, 32)
  check_eq(s:scroll_offset(), 5)
  s:clear_scrollback()
  check_eq(s:scrollback_count(), 0)
  check_eq(s:scroll_offset(), 0)
  lines(s, { "30", "31", "32" })
  numbered(s, 33, 34)
  s:feed("\27[3J")
  check_eq(s:scrollback_count(), 0)
  local none = new(10, 2, 0)
  numbered(none, 1, 9)
  lines(none, { "8", "9" })
  check_eq(none:scrollback_count(), 0)
end

function tests.resize()
  local s = new(10, 4)
  numbered(s, 1, 4)
  s:resize(10, 2)
  lines(s, { "3", "4" })
  check_eq(s:scrollback_count(), 2)
  check_eq(s.cursor_y, 2)
  s:resize(10, 4)
  lines(s, { "3", "4", "", "" })
  s:resize(1, 1)
  lines(s, { "4" })
  check_eq(s:scrollback_count(), 3)
  s:resize(0, 0)
  check_eq(s.cols, 1)
  check_eq(s.rows, 1)
  check_cells(s)
  s:resize(10, 4)
  s:resize(0 / 0, math.huge)
  check_eq(s.cols, 10)
  check_eq(s.rows, 4)
  s:scroll(3)
  lines(s, { "1", "2", "3", "4" })

  s = new(4, 2)
  s:feed("ab" .. WIDE)
  s:resize(3, 2)
  lines(s, { "ab" })
  check_cells(s)

  s = new(5, 3)
  s:feed("m1\r\nm2\r\nm3\27[?1049halt")
  s:resize(5, 2)
  check_cells(s)
  s:feed("\27[?1049l")
  lines(s, { "m2", "m3" })
  check_eq(s:scrollback_count(), 1)
end

function tests.options_are_clamped()
  local s = VtScreen.new({ cols = 0, rows = -5, scrollback = -1 })
  check_eq(s.cols, 1)
  check_eq(s.rows, 1)
  s:feed("abc\27[6n" .. WIDE)
  check_cells(s)
  s = VtScreen.new({ cols = 0 / 0, rows = math.huge, scrollback = 0 / 0 })
  check_eq(s.cols, 80)
  check_eq(s.rows, 24)
  s = VtScreen.new({ cols = 5000, rows = 1, scrollback = 0 })
  check_eq(s.cols, 1000)
end

local function sentinel(w, h)
  local b = Buffer.new(w, h)
  b:fill(1, 1, w, h, 0, 0, 0, "#")
  return b
end

local function check_rows(b, expected)
  for y = 1, #expected do check_eq(row_text(b, y), expected[y], "buffer row " .. y) end
end

function tests.render_clipping()
  local s = new(4, 3)
  s:feed("abcd\r\nefgh\r\nijkl")
  local b = sentinel(6, 5)
  s:render(b, { x = 2, y = 2, width = 3, height = 2 })
  check_rows(b, { "######", "#abc##", "#efg##", "######", "######" })
  b = sentinel(4, 4)
  s:render(b, { x = -1, y = 0, width = 4, height = 3 })
  check_rows(b, { "gh##", "kl##", "####", "####" })
  b = sentinel(4, 3)
  s:render(b, { x = 3, y = 2, width = 100, height = 100 })
  check_rows(b, { "####", "##ab", "##ef" })
  b = sentinel(8, 6)
  s:render(b, { x = 2, y = 2, width = 6, height = 4 })
  check_rows(b, { "########", "#abcd  #", "#efgh  #", "#ijkl  #", "#      #", "########" })
  b = sentinel(3, 1)
  s:render(b, { x = 1, y = 1, width = 0, height = 0 })
  s:render(b, { x = 50, y = 50, width = 2, height = 2 })
  check_rows(b, { "###" })
  s:render(b, { x = 2, y = 1, width = 1, height = 1 })
  check_rows(b, { "#a#" })
  s:render(Buffer.new(0, 0), { x = 1, y = 1, width = 4, height = 3 })

  s = new(6, 1)
  s:feed(WIDE .. WIDE2 .. "ab")
  b = sentinel(8, 1)
  s:render(b, { x = 2, y = 1, width = 3, height = 1 })
  check_rows(b, { "#" .. WIDE .. " ###" .. "#" })
  b = sentinel(8, 1)
  s:render(b, { x = 0, y = 1, width = 4, height = 1 })
  check_rows(b, { " " .. WIDE2 .. "#####" })
end

function tests.cursor_and_default_colors()
  local s = new(5, 2)
  s:feed("ab")
  local function attrs(x, opts) return tonumber(render(s, opts):get_cell(x, 1).attrs) end
  local focused = { focused = true }
  check_eq(attrs(3, focused), 0x20)
  check_eq(attrs(3), 0)
  s:feed("\27[?25l")
  check_eq(attrs(3, focused), 0)
  s:feed("\27[?25h\r\n\n\27[1;3H")
  s:scroll(1)
  check_eq(attrs(3, focused), 0)
  s:reset()
  s:feed(WIDE .. "\27[1;2H")
  check_eq(attrs(1, focused), 0x20)
  check_eq(attrs(2, focused), 0x20)
  check_eq(attrs(3, focused), 0)
  local c = render(s, { fg = P + 3, bg = P + 4 }):get_cell(4, 1)
  check_eq(tonumber(c.fg), P + 3)
  check_eq(tonumber(c.bg), P + 4)
end

function tests.dirty_rows()
  local s = new(5, 3)
  s:clear_dirty()
  s:feed("x")
  check(s:is_dirty(1) and not s:is_dirty(2) and not s:is_dirty(0), "one row")
  s:clear_dirty()
  s:feed("\27[3;1H")
  check(s:is_dirty(1) and s:is_dirty(3), "cursor rows")
end

function tests.replies()
  local s = new(10, 5)
  local function is(input, expected)
    s:clear_reply()
    s:feed(input)
    check_eq(ffi.string(s._reply, s:reply_length()), expected)
  end
  is("\27[5n", "\27[0n")
  is("\27[3;7H\27[6n", "\27[3;7R")
  is("\27[c", "\27[?1;2c")
  is("\27[0c", "\27[?1;2c")
  is("\27[>c\27[?6n\27[21t\27]0;t\7\27]52;c;?\7\27P$qm\27\\\27[1c", "")
  is(string.rep("\27[5n", 100), string.rep("\27[0n", 64))
  is(string.rep("\27[c", 40) .. "\27[5n", string.rep("\27[?1;2c", 36) .. "\27[0n")
end

function tests.huge_params()
  local s = new(10, 3, 5)
  local finals = "XbPLMSTABCDEFGHIZdefa`@Jr"
  for i = 1, #finals do
    s:feed("q\27[999999999999;999999999" .. finals:sub(i, i))
    check_cells(s)
  end
  s:feed("\27[" .. string.rep("1;", 40) .. "mZ")
  check_cells(s)
end

function tests.control_strings_are_discarded()
  local s = new(40, 2, 5, 64)
  s:feed("\27]52;c;ZXZpbA==\7\27]0;title\27\\\27_Ga=T,f=32;AAAA\27\\\27P1$r\7x\27\\"
    .. "\27^pm\27\\\27Xsos\27\\ok")
  lines(s, { "ok", "" })
  s:reset()
  s:feed("\27_Ga=T\27")
  s:feed("\\a\27]0;abc\27[31mR\27Pabc\24Z")
  lines(s, { "aRZ" })
  local starts = { "\27]", "\27P", "\27_", "\27^", "\27X" }
  for i = 1, #starts do
    s:reset()
    s:feed(starts[i] .. string.rep("S", 63))
    lines(s, { "" })
    s:feed("Sok")
    lines(s, { "ok" })
    check_cells(s)
  end
  for i = 1, #support.PAYLOADS do
    s:reset()
    s:feed(support.PAYLOADS[i])
    check_cells(s)
  end
end

function tests.fuzz()
  math.randomseed(12345)
  local random = math.random
  local pieces = { "\27[", "\27[?", ";", ":", "1049", "47", "h", "l", "m", "r", "J", "@", "P",
    "L", "M", "b", "\27]", "\27\\", "\27", "\27(0", "\27M", "\27c", "38;2;", "\r\n", WIDE,
    "\204\129", "\240\159\152\128", "\194\155", "\226\130" }
  local s = new(20, 6, 30, 64)
  for round = 1, 400 do
    local parts, size = {}, 0
    while size < 500 do
      local roll, piece = random(), nil
      if roll < 0.25 then
        piece = string.char(random(0, 255))
      elseif roll < 0.5 then
        piece = pieces[random(#pieces)]
      elseif roll < 0.65 then
        piece = tostring(random(0, 60))
      else
        piece = string.char(random(32, 126))
      end
      parts[#parts + 1] = piece
      size = size + #piece
    end
    s:feed(table.concat(parts))
    check(s.cursor_x >= 1 and s.cursor_x <= s.cols, "cursor x")
    check(s.cursor_y >= 1 and s.cursor_y <= s.rows, "cursor y")
    check(s:scroll_offset() <= s:scrollback_count(), "offset")
    if round % 7 == 0 then s:scroll(random(-10, 10)) end
    if round % 9 == 0 then check_cells(s) end
    if round % 23 == 0 then
      s:resize(random(0, 40), random(0, 12))
      check_cells(s)
    end
  end
end

function tests.feed_stays_inside_of_arrays()
  local bytes = ffi.new("uint8_t[4]", { 97, 98, 99, 100 })
  local s = VtScreen.new({ cols = 20, rows = 2 })
  s:feed(bytes, 1e9)
  check_eq(s:line_text(1), "abcd", "clamped to the array")
  s:feed(bytes, -1):feed(bytes, 0 / 0):feed("xyz", -5)
  check_eq(s:line_text(1), "abcd", "no length")
  check_error("uint8_t array", s.feed, s, ffi.cast("uint8_t *", bytes), 4)
  check_error("uint8_t array", s.feed, s, 1LL, 4)
end

support.run_tests("tests/test_vt_screen.lua", tests)
