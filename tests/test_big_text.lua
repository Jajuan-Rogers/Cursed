local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local BigText = require("cursed.widgets.big_text")

local function cell_text(buffer, x, y)
  local c = buffer:get_cell(x, y)
  if not c then return nil end
  return ffi.string(c.ch, c.ch_len)
end

local function count_non_space(buffer)
  local n = 0
  for y = 1, buffer.height do
    for x = 1, buffer.width do
      if cell_text(buffer, x, y) ~= " " then n = n + 1 end
    end
  end
  return n
end

local function leftmost_non_space(buffer)
  for x = 1, buffer.width do
    for y = 1, buffer.height do
      if cell_text(buffer, x, y) ~= " " then return x end
    end
  end
  return 0
end

local function any_row(buffer, y)
  for x = 1, buffer.width do
    if cell_text(buffer, x, y) ~= " " then return true end
  end
  return false
end

local function assert_clean(buffer, label)
  for y = 1, buffer.height do
    for x = 1, buffer.width do
      local s = cell_text(buffer, x, y)
      for i = 1, #s do
        local b = s:byte(i)
        check(b >= 0x20 and b ~= 0x7F, label .. ": control byte")
      end
    end
  end
end

local tests = {}

function tests.exact_cells()
  local frame = Frame.new({ buffer = Buffer.new(20, 5) })
  local bt = BigText.new({ text = "H" })
  bt:render(frame, { x = 1, y = 1, width = 20, height = 5 })
  -- H = columns 0x7F,0x08,0x08,0x08,0x7F in halfblock mode.
  check_eq(cell_text(frame.buffer, 1, 1), "\226\150\136", "H full block")
  check_eq(cell_text(frame.buffer, 1, 4), "\226\150\128", "H upper block")
  check_eq(cell_text(frame.buffer, 2, 2), "\226\150\132", "H lower block")
  check_eq(cell_text(frame.buffer, 5, 1), "\226\150\136", "H right column full")
end

function tests.all_modes()
  local modes = { "halfblock", "sextant", "braille", "block", "ascii" }
  for i = 1, #modes do
    local frame = Frame.new({ buffer = Buffer.new(20, 10) })
    local bt = BigText.new({ text = "H", mode = modes[i] })
    bt:render(frame, { x = 1, y = 1, width = 20, height = 10 })
    check(count_non_space(frame.buffer) > 0, modes[i] .. " non-empty")
    local first = { "█", "▌", "⣇", "█", "#" }
    check_eq(cell_text(frame.buffer, 1, 1), first[i], modes[i] .. " top left of H")
    assert_clean(frame.buffer, modes[i] .. " clean")
  end
end

function tests.alignment()
  local function render_align(a)
    local frame = Frame.new({ buffer = Buffer.new(20, 8) })
    local bt = BigText.new({ text = "A", spacing = 0, align = a })
    bt:render(frame, { x = 1, y = 1, width = 20, height = 8 })
    return leftmost_non_space(frame.buffer)
  end
  check_eq(render_align("left"), 1, "left aligned")
  check_eq(render_align("center"), 8, "center aligned")
  check_eq(render_align("right"), 16, "right aligned")
end

function tests.wrap()
  local f1 = Frame.new({ buffer = Buffer.new(20, 10) })
  local bt1 = BigText.new({ text = "abcde", spacing = 0, wrap = true })
  bt1:render(f1, { x = 1, y = 1, width = 15, height = 10 })
  check(any_row(f1.buffer, 1), "wrapped line 1")
  check(any_row(f1.buffer, 5), "wrapped line 2")
  check(not any_row(f1.buffer, 9), "no third wrapped line")

  local f2 = Frame.new({ buffer = Buffer.new(20, 10) })
  local bt2 = BigText.new({ text = "abcde", spacing = 0 })
  bt2:render(f2, { x = 1, y = 1, width = 15, height = 10 })
  check(any_row(f2.buffer, 1), "unwrapped line 1")
  check(not any_row(f2.buffer, 5), "unwrapped single line")
end

function tests.measure()
  local bt = BigText.new({ text = "AB", spacing = 0 })
  local cols, rows = bt:measure()
  check_eq(cols, 10, "measure cols")
  check_eq(rows, 4, "measure rows")

  local bt2 = BigText.new({ text = "A\nBC", spacing = 0 })
  local c2, r2 = bt2:measure()
  check_eq(c2, 10, "multiline cols")
  check_eq(r2, 8, "multiline rows")

  local bt3 = BigText.new()
  local c3, r3 = bt3:measure()
  check_eq(c3, 0, "empty cols")
  check_eq(r3, 0, "empty rows")
end

function tests.empty_and_long()
  local frame = Frame.new({ buffer = Buffer.new(20, 10) })
  local bt = BigText.new()
  bt:render(frame, { x = 1, y = 1, width = 20, height = 10 })
  check_eq(count_non_space(frame.buffer), 0, "empty text renders nothing")

  check(BigText.new({ text = string.rep("a", 4096) }) ~= nil, "4096 bytes ok")
  check_error("4096", BigText.new, { text = string.rep("a", 4097) })
end

function tests.fallback()
  local frame = Frame.new({ buffer = Buffer.new(20, 10) })
  local bt = BigText.new({ text = "\195\169" }) -- U+00E9
  bt:render(frame, { x = 1, y = 1, width = 20, height = 10 })
  check(count_non_space(frame.buffer) > 0, "non-ASCII fallback non-empty")
  assert_clean(frame.buffer, "non-ASCII fallback clean")
end

function tests.resize()
  local bt = BigText.new({ text = "hello world", wrap = true })
  local f1 = Frame.new({ buffer = Buffer.new(30, 20) })
  bt:render(f1, { x = 1, y = 1, width = 30, height = 20 })
  check(count_non_space(f1.buffer) > 0, "wide render")
  local f2 = Frame.new({ buffer = Buffer.new(30, 20) })
  bt:render(f2, { x = 1, y = 1, width = 10, height = 20 })
  check(count_non_space(f2.buffer) > 0, "narrow render wraps")
  -- The upper cell row of a lowercase "e" is empty.
  check(any_row(f2.buffer, 6), "narrow render has second line")
end

function tests.setters()
  local bt = BigText.new()
  check(bt:set_text("abc") == bt, "set_text chains")
  check(bt:set_text("abc") == bt, "set_text identical ok")
  check_eq(bt.text, "abc", "text set")
  bt:set_mode("braille")
  check_eq(bt.mode, "braille", "mode set")
  bt:set_align("right")
  check_eq(bt.align, "right", "align set")
  bt:set_color("red", "blue")
  check(bt.color ~= 0, "color set")
  check(bt.bg ~= 0, "bg set")
  check_error("unknown mode", function() bt:set_mode("bogus") end)
  check_error("unknown align", function() bt:set_align("bogus") end)
  bt:set_color("red")
  check_eq(bt.bg, 0, "omitted bg is the default")
  check_error("unknown color", function() bt:set_color("bogus") end)
  check_error("must be text", function() bt:set_text(nil) end)
end

function tests.validation()
  check_error("unknown option", BigText.new, { bogus = 1 })
  check_error("unknown mode", BigText.new, { mode = "bogus" })
  check_error("unknown align", BigText.new, { align = "bogus" })
  check_error("spacing must be an integer", BigText.new, { spacing = 2.5 })
  check_error("spacing", BigText.new, { spacing = 17 })
  check_error("spacing", BigText.new, { spacing = -1 })
  check_error("spacing", BigText.new, { spacing = 0 / 0 })
  check_error("must be a boolean", BigText.new, { wrap = "yes" })
  check_error("unknown color", BigText.new, { color = "notacolor" })
  check_error("unknown bg", BigText.new, { bg = {} })
end

function tests.clipping()
  local modes = { "halfblock", "sextant", "braille", "block", "ascii" }
  local rects = {
    { x = 3, y = 3, width = 0, height = 0 }, { x = 3, y = 3, width = 1, height = 1 },
    { x = 3, y = 3, width = 4, height = 3 }, { x = -7, y = -2, width = 12, height = 5 },
    { x = 18, y = 8, width = 40, height = 40 }, { x = 90, y = 90, width = 5, height = 5 },
  }
  for m = 1, #modes do
    for r = 1, #rects do
      local rect = rects[r]
      local buffer = Buffer.new(20, 10)
      buffer:fill(1, 1, 20, 10, 0, 0, 0, "~")
      local text = BigText.new({ text = "Wide text\nline 2", mode = modes[m], bg = "navy",
        align = "center" })
      text:render(Frame.new({ buffer = buffer }), rect)
      for y = 1, 10 do
        for x = 1, 20 do
          local within = x >= rect.x and x < rect.x + rect.width
            and y >= rect.y and y < rect.y + rect.height
          check(within or cell_text(buffer, x, y) == "~", modes[m] .. " bled in rect " .. r)
        end
      end
    end
  end
end

function tests.payloads()
  for i = 1, #support.PAYLOADS do
    local frame = Frame.new({ buffer = Buffer.new(20, 10) })
    local bt = BigText.new({ text = support.PAYLOADS[i] })
    bt:render(frame, { x = 1, y = 1, width = 20, height = 10 })
    assert_clean(frame.buffer, "big_text payload " .. i)
  end
end

function tests.zero_alloc()
  local frame = Frame.new({ buffer = Buffer.new(40, 20) })
  local bt = BigText.new({ text = "hello world" })
  local rect = { x = 1, y = 1, width = 40, height = 20 }
  for i = 1, 200 do bt:render(frame, rect) end
  collectgarbage("collect")
  collectgarbage("stop")
  local before = collectgarbage("count")
  for i = 1, 200 do bt:render(frame, rect) end
  local after = collectgarbage("count")
  local delta = (after - before) * 1024
  collectgarbage("restart")
  check(delta < 32768, "render allocates " .. delta .. " bytes")
end

support.run_tests("tests/test_big_text.lua", tests)
