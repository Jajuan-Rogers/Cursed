local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Checkbox = require("cursed.widgets.checkbox")

local function cell_text(buffer, x, y)
  local c = buffer:get_cell(x, y)
  if not c then return nil end
  return ffi.string(c.ch, c.ch_len)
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

function tests.state()
  local c = Checkbox.new()
  check_eq(c:is_checked(), false, "default unchecked")
  check_eq(c:is_indeterminate(), false, "default not indeterminate")
  check_eq(c:is_disabled(), false, "default enabled")
  check_eq(c:is_focused(), false, "default unfocused")

  check(c:set_checked(true) == c, "set_checked chains")
  check_eq(c:is_checked(), true, "checked")
  check_eq(c:is_indeterminate(), false, "checked clears indeterminate")

  c:set_indeterminate(true)
  check_eq(c:is_indeterminate(), true, "indeterminate set")
  check_eq(c:is_checked(), false, "indeterminate not checked")

  c:toggle()
  check_eq(c:is_checked(), true, "toggle indeterminate -> checked")
  check_eq(c:is_indeterminate(), false, "toggle clears indeterminate")

  c:toggle()
  check_eq(c:is_checked(), false, "toggle checked -> unchecked")
  c:toggle()
  check_eq(c:is_checked(), true, "toggle unchecked -> checked")

  c:set_disabled(true)
  check_eq(c:is_disabled(), true, "disabled")
  c:toggle()
  check_eq(c:is_checked(), true, "toggle no-op when disabled")

  c:set_focused(true)
  check_eq(c:is_focused(), true, "focused")
end

function tests.shorthand()
  local c = Checkbox.new("my label")
  check_eq(c.label, "my label", "string shorthand label")
  local c2 = Checkbox.new(42)
  check_eq(c2.label, "42", "number shorthand label")
end

function tests.key()
  local c = Checkbox.new()
  check_eq(c:handle_key("space"), true, "space toggles")
  check_eq(c:is_checked(), true, "space checked")
  check_eq(c:handle_key(" "), true, "literal space toggles")
  check_eq(c:is_checked(), false, "space unchecked")
  check_eq(c:handle_key("enter"), true, "enter toggles")
  check_eq(c:is_checked(), true, "enter checked")
  check_eq(c:handle_key("x"), false, "other key ignored")
  check_eq(c:is_checked(), true, "no toggle on other key")
  check_eq(c:handle_key("space", { ctrl = true }), false, "ctrl ignored")
  check_eq(c:handle_key("space", { alt = true }), false, "alt ignored")
  check_eq(c:handle_key("space", { super = true }), false, "super ignored")
  c:set_disabled(true)
  check_eq(c:handle_key("space"), false, "disabled key ignored")
end

function tests.mouse()
  local c = Checkbox.new({ label = "hi" })
  local frame = Frame.new({ buffer = Buffer.new(20, 5) })
  check_eq(c:handle_mouse(2, 2), false, "no hit before render")

  c:render(frame, { x = 2, y = 2, width = 10, height = 2 })
  check_eq(c:handle_mouse(4, 2), true, "hit toggles")
  check_eq(c:is_checked(), true, "mouse checked")
  check_eq(c:handle_mouse(8, 2), false, "outside columns")
  check_eq(c:handle_mouse(4, 3), false, "wrong row")
  check_eq(c:handle_mouse(4, 2, "right"), false, "right button ignored")
  check_eq(c:handle_mouse(4, 2, nil), true, "nil button toggles")
  check_eq(c:handle_mouse(0 / 0, 2), false, "NaN x ignored")

  c:set_disabled(true)
  check_eq(c:handle_mouse(4, 2), false, "disabled mouse ignored")
end

function tests.render_basic()
  local frame = Frame.new({ buffer = Buffer.new(20, 5) })
  local c = Checkbox.new({ label = "hi" })
  c:render(frame, { x = 1, y = 1, width = 20, height = 1 })
  check_eq(cell_text(frame.buffer, 1, 1), "[", "glyph open")
  check_eq(cell_text(frame.buffer, 2, 1), " ", "glyph middle")
  check_eq(cell_text(frame.buffer, 3, 1), "]", "glyph close")
  check_eq(cell_text(frame.buffer, 4, 1), " ", "spacer")
  check_eq(cell_text(frame.buffer, 5, 1), "h", "label h")
  check_eq(cell_text(frame.buffer, 6, 1), "i", "label i")
end

function tests.render_checked()
  local frame = Frame.new({ buffer = Buffer.new(20, 5) })
  local c = Checkbox.new({ checked = true, label = "x" })
  c:render(frame, { x = 1, y = 1, width = 20, height = 1 })
  check_eq(cell_text(frame.buffer, 1, 1), "[", "checked glyph open")
  check_eq(cell_text(frame.buffer, 2, 1), "x", "checked glyph x")
end

function tests.render_indeterminate()
  local frame = Frame.new({ buffer = Buffer.new(20, 5) })
  local c = Checkbox.new({ indeterminate = true })
  c:render(frame, { x = 1, y = 1, width = 20, height = 1 })
  check_eq(cell_text(frame.buffer, 2, 1), "-", "indeterminate glyph")
end

function tests.sentinel()
  local frame = Frame.new({ buffer = Buffer.new(20, 5) })
  frame.buffer:fill(1, 1, 20, 5, 0, 0, 0, "S")
  local c = Checkbox.new({ label = "hello" })
  c:render(frame, { x = 3, y = 2, width = 6, height = 2 })
  for y = 1, 5 do
    for x = 1, 20 do
      local inside = (y >= 2 and y <= 3 and x >= 3 and x <= 8)
      if not inside then
        check_eq(cell_text(frame.buffer, x, y), "S", "cell outside rect unchanged")
      end
    end
  end
end

function tests.rect_sizes()
  local frame = Frame.new({ buffer = Buffer.new(20, 5) })
  frame.buffer:fill(1, 1, 20, 5, 0, 0, 0, "S")
  local c = Checkbox.new({ label = "hi" })
  c:render(frame, { x = 1, y = 1, width = 0, height = 0 })
  check_eq(c:handle_mouse(1, 1), false, "0x0 hit reset")

  local f2 = Frame.new({ buffer = Buffer.new(20, 5) })
  f2.buffer:fill(1, 1, 20, 5, 0, 0, 0, "S")
  local c2 = Checkbox.new({ label = "hi" })
  c2:render(f2, { x = 1, y = 1, width = 1, height = 1 })
  check_eq(cell_text(f2.buffer, 1, 1), "[", "1x1 glyph partial")
  check_eq(cell_text(f2.buffer, 2, 1), "S", "1x1 nothing else")

  local f3 = Frame.new({ buffer = Buffer.new(20, 5) })
  local c3 = Checkbox.new({ label = "hi" })
  c3:render(f3, { x = 1, y = 1, width = 4, height = 3 })
  check_eq(cell_text(f3.buffer, 1, 1), "[", "4x3 glyph")

  local f4 = Frame.new({ buffer = Buffer.new(20, 5) })
  f4.buffer:fill(1, 1, 20, 5, 0, 0, 0, "S")
  local c4 = Checkbox.new({ label = "hi" })
  c4:render(f4, { x = 25, y = 25, width = 5, height = 5 })
  check_eq(c4:handle_mouse(1, 1), false, "off-buffer hit reset")
  for y = 1, 5 do
    for x = 1, 20 do
      check_eq(cell_text(f4.buffer, x, y), "S", "off-buffer unchanged")
    end
  end

  local f5 = Frame.new({ buffer = Buffer.new(20, 5) })
  local c5 = Checkbox.new({ label = "hi" })
  c5:render(f5, { x = -1, y = 1, width = 10, height = 1 })
  check_eq(cell_text(f5.buffer, 1, 1), "]", "left-clipped glyph tail")
  check_eq(cell_text(f5.buffer, 2, 1), " ", "spacer after clipped glyph")
  check_eq(cell_text(f5.buffer, 3, 1), "h", "label h after clip")
  check_eq(cell_text(f5.buffer, 4, 1), "i", "label i after clip")
end

function tests.validation()
  check_error("unknown option", Checkbox.new, { bogus = 1 })
  check_error("must be a boolean", Checkbox.new, { checked = "yes" })
  check_error("must be a boolean", Checkbox.new, { indeterminate = 1 })
  check_error("must be a boolean", Checkbox.new, { disabled = 0 })
  check_error("must be text", Checkbox.new, { label = {} })
  local c = Checkbox.new()
  check_error("must be a boolean", function() c:set_checked(nil) end)
  check_error("must be a boolean", function() c:set_indeterminate("x") end)
  check_error("must be a boolean", function() c:set_disabled(1) end)
  check_error("must be a boolean", function() c:set_focused(nil) end)
  check_error("must be text", function() c:set_label(nil) end)
end

function tests.payloads()
  for i = 1, #support.PAYLOADS do
    local frame = Frame.new({ buffer = Buffer.new(20, 5) })
    local c = Checkbox.new({
      label = support.PAYLOADS[i],
      check_glyph = support.PAYLOADS[i],
      unchecked_glyph = support.PAYLOADS[i],
      indeterminate_glyph = support.PAYLOADS[i],
    })
    c:render(frame, { x = 1, y = 1, width = 20, height = 1 })
    assert_clean(frame.buffer, "checkbox payload " .. i)
  end
end

support.run_tests("tests/test_checkbox.lua", tests)
