local function find_root()
  local script = (arg and arg[0]) or "tests/test_buffer_and_renderer.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/core/buffer.lua", "r")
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
local Buffer = require("cursed.core.buffer")
local Renderer = require("cursed.core.renderer")
local cell = require("cursed.core.cell")
local Color = cell.Color
local Style = cell.Style

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function make_renderer(width, height)
  local state = {
    chunks = {},
    total_bytes = 0,
    writes = 0,
  }

  local function sink(ptr, len)
    local s = ffi.string(ptr, len)
    state.chunks[#state.chunks + 1] = s
    state.total_bytes = state.total_bytes + len
    state.writes = state.writes + 1
  end

  state.renderer = Renderer.new(width, height, sink)
  state.reset = function()
    state.chunks = {}
    state.total_bytes = 0
    state.writes = 0
  end
  state.output = function()
    return table.concat(state.chunks)
  end
  return state.renderer, state
end

local function glyph(c)
  return ffi.string(c.ch, c.ch_len)
end

local function count_pattern(text, pattern)
  local count = 0
  local pos = 1
  while true do
    local s = text:find(pattern, pos)
    if not s then break end
    count = count + 1
    pos = s + 1
  end
  return count
end

local function test_buffer_basics()
  local buf = Buffer.new(4, 2)
  check(buf.width == 4 and buf.height == 2, "buffer dimensions")
  check(buf:get_cell(1, 1).width == 1, "clear creates width-1 blank cells")
  check(buf:get_cell(1, 1).ch[0] == 32, "clear fills spaces")

  check(buf:set_cell(0, 1, "X") == false, "x=0 should clip")
  check(buf:set_cell(5, 1, "X") == false, "x>width should clip")
  check(buf:set_cell(1, 3, "X") == false, "y>height should clip")
  check(buf:set_string(1, 3, "X") == 0, "set_string y clipping")

  check(buf:set_string(4, 1, "ABCD", 0, 0, 0) == 1, "set_string right clipping")
  check(glyph(buf:get_cell(4, 1)) == "A", "clipped string keeps first cell")
  check(buf:get_cell(4, 1).width == 1, "clipped string width")

  local written = buf:set_string(1, 2, "hello", 0, 0, 0, 3)
  check(written == 3, "max_width should limit written columns")
  check(glyph(buf:get_cell(1, 2)) == "h", "max_width cell 1")
  check(glyph(buf:get_cell(2, 2)) == "e", "max_width cell 2")
  check(glyph(buf:get_cell(3, 2)) == "l", "max_width cell 3")
  check(buf:get_cell(4, 2).ch[0] == 32, "max_width leaves rest untouched")
end

local function test_wide_cell_cleanup()
  local buf = Buffer.new(6, 2)
  local fg = Color.rgb(10, 20, 30)
  local style = Style.attrs("bold", "underline")

  check(buf:set_cell(1, 1, "中", fg, Color.default(), style, 2) == true, "wide set_cell")
  local left = buf:get_cell(1, 1)
  local right = buf:get_cell(2, 1)
  check(left.width == 2, "wide cell width 2")
  check(right.width == 0, "continuation cell width 0")
  check(glyph(left) == "中", "wide glyph bytes")
  check(left.fg == fg and left.attrs == style, "wide style stored")

  check(buf:set_cell(1, 1, "A", fg, 0, style, 1) == true, "overwrite wide left")
  check(buf:get_cell(1, 1).width == 1, "left half becomes width 1")
  check(glyph(buf:get_cell(1, 1)) == "A", "left half new glyph")
  check(buf:get_cell(2, 1).width == 1, "old continuation cleaned to width 1")
  check(glyph(buf:get_cell(2, 1)) == " ", "old continuation becomes space")

  check(buf:set_cell(1, 1, "中", fg, 0, style, 2) == true, "wide again")
  check(buf:set_cell(2, 1, "B", fg, 0, style, 1) == true, "overwrite wide right")
  check(buf:get_cell(1, 1).width == 1, "orphaned left half cleaned")
  check(glyph(buf:get_cell(1, 1)) == " ", "orphaned left half becomes space")
  check(buf:get_cell(2, 1).width == 1, "right half new width 1")
  check(glyph(buf:get_cell(2, 1)) == "B", "right half new glyph")

  check(buf:set_cell(6, 1, "中", 0, 0, 0, 2) == false, "wide at last column clips")

  local wide_buf = Buffer.new(8, 2)
  local count = wide_buf:set_string(1, 1, "A中B", 0, 0, 0)
  check(count == 4, "set_string CJK column count")
  check(wide_buf:get_cell(1, 1).width == 1, "A width")
  check(wide_buf:get_cell(2, 1).width == 2, "中 width")
  check(wide_buf:get_cell(3, 1).width == 0, "中 continuation")
  check(wide_buf:get_cell(4, 1).width == 1, "B width")
  check(glyph(wide_buf:get_cell(2, 1)) == "中", "CJK glyph")
  check(glyph(wide_buf:get_cell(4, 1)) == "B", "B glyph")

  local narrow_buf = Buffer.new(2, 1)
  check(narrow_buf:set_string(2, 1, "中", 0, 0, 0) == 0, "wide char clipped at right edge")
  check(narrow_buf:get_cell(2, 1).width == 1, "clipped wide leaves blank")

  local combining_buf = Buffer.new(4, 1)
  local written = combining_buf:set_string(1, 1, "e\204\129X", 0, 0, 0)
  check(written == 2, "combining cluster column count")
  check(glyph(combining_buf:get_cell(1, 1)) == "e\204\129", "combining mark stored in base cell")
  check(combining_buf:get_cell(1, 1).width == 1, "combining cluster width")
  check(glyph(combining_buf:get_cell(2, 1)) == "X", "char after cluster")
end

local function test_identical_frame_zero_bytes()
  local renderer, state = make_renderer(4, 2)
  renderer.curr:set_cell(1, 1, "A", Color.default(), Color.default(), 0)
  renderer:flush()
  check(state.total_bytes > 0, "first frame emits full redraw")
  check(state.output():find(Renderer.SYNC_BEGIN, 1, true), "first frame begins sync")
  check(state.output():find(Renderer.SYNC_END, 1, true), "first frame ends sync")

  state.reset()
  local emitted = renderer:flush()
  check(emitted == 0, "identical frame emits zero bytes")
  check(state.total_bytes == 0 and state.writes == 0, "identical frame does not call sink")
end

local function test_single_cell_diff()
  local renderer, state = make_renderer(4, 2)
  renderer:flush()
  state.reset()

  local fg = Color.rgb(255, 0, 0)
  local attrs = Style.attrs("bold")
  renderer.curr:set_cell(2, 1, "A", fg, Color.default(), attrs)
  local bytes = renderer:flush()

  local expected = Renderer.SYNC_BEGIN
    .. "\x1b[1;2H"
    .. "\x1b[38;2;255;0;0;1m"
    .. "A"
    .. Renderer.SYNC_END
  check(state.output() == expected,
    "single cell diff mismatch:\nexpected: " .. string.format("%q", expected)
    .. "\nactual:   " .. string.format("%q", state.output()))
  check(bytes == #expected, "flush returns byte count")
  check(state.writes == 1, "one sink call per non-empty frame")
  check(count_pattern(state.output(), "\x1b%[[0-9]+;[0-9]+H") == 1,
    "exactly one cursor move")
  check(count_pattern(state.output(), "\x1b%[[0-9;]*m") == 1,
    "exactly one SGR sequence")
end

local function test_adjacent_same_style()
  local renderer, state = make_renderer(5, 2)
  renderer:flush()
  state.reset()

  local fg = Color.ansi256(200)
  local bg = Color.rgb(1, 2, 3)
  local attrs = Style.attrs("italic", "underline")
  renderer.curr:set_cell(2, 1, "A", fg, bg, attrs)
  renderer.curr:set_cell(3, 1, "B", fg, bg, attrs)
  renderer.curr:set_cell(4, 1, "C", fg, bg, attrs)
  renderer:flush()

  local expected = Renderer.SYNC_BEGIN
    .. "\x1b[1;2H"
    .. "\x1b[38;5;200;48;2;1;2;3;3;4m"
    .. "ABC"
    .. Renderer.SYNC_END
  check(state.output() == expected,
    "adjacent style diff mismatch:\nexpected: " .. string.format("%q", expected)
    .. "\nactual:   " .. string.format("%q", state.output()))
  check(count_pattern(state.output(), "\x1b%[[0-9]+;[0-9]+H") == 1,
    "adjacent cells share one cursor move")
  check(count_pattern(state.output(), "\x1b%[[0-9;]*m") == 1,
    "adjacent cells share one SGR sequence")
end

local function test_wide_renderer_diff()
  local renderer, state = make_renderer(6, 1)
  renderer:flush()
  state.reset()

  renderer.curr:set_string(1, 1, "中A", 0, 0, 0)
  renderer:flush()

  local expected = Renderer.SYNC_BEGIN .. "\x1b[1;1H中\x1b[1;3HA" .. Renderer.SYNC_END
  check(state.output() == expected,
    "wide renderer output mismatch:\nexpected: " .. string.format("%q", expected)
    .. "\nactual:   " .. string.format("%q", state.output()))
  check(count_pattern(state.output(), "\x1b%[[0-9]+;[0-9]+H") == 2,
    "wide glyph forces an explicit CUP sync before the next cell")
end

local function test_resize_invalidate_full_redraw()
  local renderer, state = make_renderer(4, 2)
  renderer:flush()
  state.reset()

  renderer:resize(6, 2)
  renderer:invalidate()
  renderer.curr:set_cell(1, 1, "X", 0, 0, 0)
  renderer.curr:set_cell(1, 2, "Y", 0, 0, 0)
  local bytes = renderer:flush()

  local expected = Renderer.SYNC_BEGIN
    .. "\x1b[1;1HX     "
    .. "\x1b[2;1HY     "
    .. Renderer.SYNC_END
  check(state.output() == expected,
    "resize/invalidate full redraw mismatch:\nexpected: " .. string.format("%q", expected)
    .. "\nactual:   " .. string.format("%q", state.output()))
  check(bytes == #expected, "full redraw byte count")
  check(count_pattern(state.output(), "\x1b%[[0-9]+;[0-9]+H") == 2,
    "full redraw emits one move per row")
  check(renderer.prev.width == 6 and renderer.prev.height == 2, "prev resized")
  check(glyph(renderer.prev:get_cell(1, 1)) == "X", "prev copied after flush")

  state.reset()
  check(renderer:flush() == 0, "frame after full redraw is empty diff")
end

local function test_screen_helpers()
  local renderer, state = make_renderer(3, 1)
  renderer:enter_alt_screen()
  check(state.output() == "\x1b[?1049h", "enter_alt_screen sequence")
  state.reset()
  renderer:hide_cursor()
  check(state.output() == "\x1b[?25l", "hide_cursor sequence")
  state.reset()
  renderer:show_cursor()
  check(state.output() == "\x1b[?25h", "show_cursor sequence")
  state.reset()
  renderer:exit_alt_screen()
  check(state.output() == "\x1b[?1049l", "exit_alt_screen sequence")
end

test_buffer_basics()
test_wide_cell_cleanup()
test_identical_frame_zero_bytes()
test_single_cell_diff()
test_adjacent_same_style()
test_wide_renderer_diff()
test_resize_invalidate_full_redraw()
test_screen_helpers()

print("[PASS] test_buffer_and_renderer.lua")
return true
