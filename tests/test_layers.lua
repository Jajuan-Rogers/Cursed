-- Layers and transparent colors.
package.path = "./?.lua;./?/init.lua;" .. package.path

local ffi = require("ffi")
local tui = require("cursed")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error

local RGB = 0x02000000
local FRAME = 1 / 240

-- Draws `frames` frames and returns the last one as rows, and as a list of cells.
local function draw(fn, options)
  options = options or {}
  local steps = {}
  for i = 1, #(options.script or {}) do
    if options.script[i] then steps[#steps + 1] = options.script[i] end
    steps[#steps + 1] = function() tui.sleep(FRAME * 1.2) end
  end
  steps[#steps + 1] = function() tui.event.quit() end
  local term = support.fake_terminal(steps, options.cols or 12, options.rows or 4)
  tui.draw, tui.load = fn, options.load
  tui.mousepressed, tui.wheelmoved = options.mousepressed, options.wheelmoved
  local code, err = tui.run({ terminal = term, exit = false, caps = options.caps or support.CAPS,
    target_fps = 1 / FRAME, image_manager_opts = { tmux_mode = false },
    image_manager = options.manager })
  tui.draw, tui.load, tui.mousepressed, tui.wheelmoved = nil, nil, nil, nil
  tui.setBackgroundColor()
  support.check_restored(term, "layers")
  if code ~= 0 then error(tostring(err), 2) end
  local buffer, lines = support.last_buffer(), {}
  for y = 1, buffer.height do
    local parts = {}
    for x = 1, buffer.width do
      local c = buffer:get_cell(x, y)
      parts[x] = ffi.string(c.ch, c.ch_len)
      check(c.fg < 0x04000000 and c.bg < 0x04000000, "a transparent color is left in the frame")
      check(c.width ~= 2 or x < buffer.width and buffer:get_cell(x + 1, y).width == 0,
        "half a wide glyph")
      check(c.width ~= 0 or x > 1 and buffer:get_cell(x - 1, y).width == 2, "half a wide glyph")
    end
    lines[y] = table.concat(parts)
  end
  return lines, buffer, term
end

local function near(actual, red, green, blue, label)
  local value = actual - RGB
  local function channel(shift) return bit.band(bit.rshift(value, shift), 255) end
  if math.abs(channel(16) - red) > 2 or math.abs(channel(8) - green) > 2
    or math.abs(channel(0) - blue) > 2 then
    error(("%s: expected %d,%d,%d, got %d,%d,%d"):format(label or "color", red, green, blue,
      channel(16), channel(8), channel(0)), 2)
  end
end

local tests = {}

-- Transparent colors ----------------------------------------------------------------------

tests["alpha_mixes_shapes_and_text"] = function()
  local lines, buffer = draw(function()
    tui.setColor(1, 0, 0)
    tui.rectangle("fill", 1, 1, 12, 1)
    tui.setColor(1, 1, 1)
    tui.print("text", 1, 1)
    tui.setColor(0, 0, 1, 0.5)
    tui.rectangle("fill", 1, 1, 2, 1)
    tui.setColor(0, 1, 0, 0.5)
    tui.print("see", 6, 1)
  end)
  check_eq(lines[1], "text see    ")
  near(buffer:get_cell(1, 1).bg, 127, 0, 128, "shape")
  near(buffer:get_cell(1, 1).fg, 127, 127, 255, "text below a shape")
  near(buffer:get_cell(3, 1).bg, 255, 0, 0, "next to it")
  near(buffer:get_cell(6, 1).fg, 127, 128, 0, "text")
  near(buffer:get_cell(6, 1).bg, 255, 0, 0, "below text")
end

tests["alpha_has_many_notations"] = function()
  local _, buffer = draw(function()
    local function box(x) tui.rectangle("fill", x, 1, 1, 1) end
    tui.setColor("#ff000080") box(1)
    tui.setColor("#f007") box(2)
    tui.setColor({ 1, 0, 0, 0.5 }) box(3)
    tui.setColor(tui.getColor()) box(4)
    tui.setColor(1, 0, 0, 1) box(5)
    tui.setColor(1, 0, 0, 7) box(6)
    tui.setColor(1, 0, 0, 0) box(7)
    tui.setColor(1, 0, 0, -3) box(8)
    tui.push("all")
    tui.setColor("blue")
    tui.pop()
    tui.setColor("white", "#ff000080")
    tui.print("a", 9, 1)
    tui.printf("b", 10, 1, 1)
  end)
  for _, x in ipairs({ 1, 2, 3, 4, 9, 10 }) do
    near(buffer:get_cell(x, 1).bg, x == 2 and 119 or 128, 0, 0, "column " .. x)
  end
  check_eq(buffer:get_cell(5, 1).bg, RGB + 0xFF0000)
  check_eq(buffer:get_cell(6, 1).bg, RGB + 0xFF0000)
  check_eq(buffer:get_cell(7, 1).bg, 0, "invisible")
  check_eq(buffer:get_cell(8, 1).bg, 0, "invisible")
  for _, bad in ipairs({ "#ff00008", "#ggggggg", "#gggg", "#", "#12345678 " }) do
    check_error("unknown color", draw, function() tui.setColor(bad) end)
  end
  check_error("from 0 to 1", draw, function() tui.setColor(1, 0, 0, 0 / 0) end)
  check_error("from 0 to 1", draw, function() tui.setColor({ 1, 0, 0, 0 / 0 }) end)
  check_error("unknown color", draw, function() tui.setColor(2 ^ 40) end)
end

tests["alpha_uses_the_colors_of_the_terminal"] = function()
  local caps = { blitter = "halfblock", truecolor = true, default_fg = 0x000000,
    default_bg = 0xFFFFFF }
  local function content()
    tui.print("x", 1, 1)
    tui.setColor(0, 0, 0, 0.5)
    tui.rectangle("fill", 1, 1, 2, 1)
  end
  local _, buffer = draw(content, { caps = caps })
  near(buffer:get_cell(1, 1).bg, 127, 127, 127)
  near(buffer:get_cell(1, 1).fg, 0, 0, 0)
  check_eq(buffer:get_cell(3, 1).bg, 0, "cells without a color keep that of the terminal")
  _, buffer = draw(content, { load = function() tui.setBackgroundColor(1, 0, 0) end })
  near(buffer:get_cell(2, 1).bg, 127, 0, 0)
end

tests["alpha_works_in_every_drawing_call"] = function()
  draw(function()
    for _, name in ipairs({ "plain", "double" }) do
      tui.setLineStyle(name)
      tui.setColor("#ffffff80", "#ff000080")
      tui.rectangle("line", 1, 1, 12, 4)
      tui.rectangle("line", 3, 1, 1, 4)
      tui.rectangle("line", 1, 2, 9, 1)
      tui.line(1, 2, 12, 2)
      tui.line(1, 1, 12, 4, 3, 3)
      tui.points(4, 4)
      tui.polygon("fill", 1, 1, 9, 1, 5, 4)
      tui.polygon("line", 1, 1, 9, 1, 5, 4)
      tui.circle("fill", 6, 3, 30)
      tui.ellipse("line", 6, 3, 3, 1)
      tui.printf("many words in here, and \228\184\173\230\150\135", { x = 2, y = 1, width = 5, height = 3 }, "right")
      tui.print("a\n\nb\n", -2, 1)
      tui.panel({ x = 1, y = 1, width = 12, height = 4 }, "title")
      tui.setScissor(2, 2, 3, 2)
      tui.rectangle("fill", -1e12, -1e12, 2e12, 2e12)
      tui.setScissor()
      tui.clear("#00000040")
    end
  end)
end

-- Layers ------------------------------------------------------------------------------------

local function letters()
  tui.setColor("red")
  for y = 1, 4 do tui.print("abcdefghijkl", 1, y) end
end

tests["layers_let_the_rest_show_through"] = function()
  local layer = tui.layer({ x = 3, y = 2, width = 4, height = 2 })
  local seen
  local lines, buffer = draw(function()
    letters()
    check_eq(tui.graphics.layer(layer, function(area)
      seen = table.concat({ area.x, area.y, area.width, area.height, tui.getWidth() }, " ")
      tui.setColor("blue")
      tui.print("X too long", 1, 1)
      tui.print("Y", 4, 2)
      tui.print("outside", 1, 3)
    end), true)
    check_eq(tui.getWidth(), 12)
  end)
  check_eq(seen, "1 1 4 2 4")
  check_eq(table.concat(lines, "|"), "abcdefghijkl|abX toghijkl|abcdeYghijkl|abcdefghijkl")
  check_eq(buffer:get_cell(3, 2).fg, tui.Color.rgb(0, 0, 255))
  check_eq(buffer:get_cell(3, 3).fg, tui.Color.rgb(255, 0, 0))
end

tests["layers_fade"] = function()
  local layer = tui.layer({ width = 12, height = 1 })
  for _, case in ipairs({ { 0, "abcdefghijkl", 0 }, { 0.25, "abcdefghijkl", 64 },
    { 0.75, "HIcdefghijkl", 191 }, { 1, "HI          ", 255 } }) do
    layer:set_opacity(case[1])
    local lines, buffer = draw(function()
      letters()
      tui.graphics.layer(layer, function()
        tui.clear("white")
        tui.setColor("black")
        tui.print("HI", 1, 1)
      end)
    end)
    check_eq(lines[1], case[2], "opacity " .. case[1])
    if case[3] > 0 then near(buffer:get_cell(6, 1).bg, case[3], case[3], case[3]) end
    check_eq(buffer:get_cell(1, 2).bg, 0)
  end
end

tests["layers_mix_their_own_alpha"] = function()
  local outer, inner = tui.layer(), tui.layer({ x = 2, opacity = 0.5 })
  local _, buffer = draw(function()
    tui.setColor("white")
    tui.rectangle("fill", 1, 1, 12, 4)
    tui.graphics.layer(outer, function()
      tui.setColor(1, 0, 0, 0.5)
      tui.rectangle("fill", 1, 1, 1, 1)
      tui.rectangle("fill", 1, 2, 1, 1)
      tui.rectangle("fill", 1, 2, 1, 1)
      tui.print("a", 5, 1)
      tui.graphics.layer(inner, function()
        tui.setColor(0, 0, 0)
        tui.rectangle("fill", 2, 1, 1, 1)
      end)
      tui.setColor("blue")
      tui.rectangle("fill", 1, 3, 5, 1)
      tui.setScissor(1, 3, 2, 1)
      tui.clear()
      tui.setScissor()
    end)
  end)
  near(buffer:get_cell(1, 1).bg, 255, 127, 127, "once")
  near(buffer:get_cell(1, 2).bg, 255, 64, 64, "twice")
  near(buffer:get_cell(3, 1).bg, 127, 127, 127, "nested")
  near(buffer:get_cell(5, 1).fg, 255, 127, 127, "text")
  near(buffer:get_cell(1, 3).bg, 255, 255, 255, "cleared")
  near(buffer:get_cell(3, 3).bg, 0, 0, 255, "not cleared")
end

tests["layers_keep_their_content"] = function()
  local layer, calls, shown = tui.layer({ x = 2, width = 3, height = 1 }), 0, {}
  local lines = draw(function()
    letters()
    if calls == 0 then shown[#shown + 1] = tui.graphics.layer(layer) end
    if calls < 1 then
      tui.graphics.layer(layer, function() calls = calls + 1 tui.print("new", 1, 1) end)
    else
      layer:set_position(5, 2)
      shown[#shown + 1] = tui.graphics.layer(layer)
      tui.graphics.draw(layer, 9, 3)
    end
  end, { script = { false, false } })
  check_eq(calls, 1)
  check_eq(shown[1], false, "nothing to show yet")
  check_eq(shown[2], true)
  check_eq(lines[2], "abcdnewhijkl")
  check_eq(lines[3], "abcdefghnewl")
end

tests["layers_with_a_z_are_in_front"] = function()
  local one, two = tui.layer({ z = 1 }), tui.layer({ z = 2 })
  local same, late = tui.layer({ z = 2, width = 9, height = 1 }), tui.layer()
  local area = tui.scroll_area({ content_width = 50, content_height = 50 })
  area:scroll_to(20, 20)
  local lines = draw(function()
    tui.graphics.layer(two, function() tui.print("22", 1, 1) end)
    tui.graphics.layer(one, function() tui.print("1111", 1, 1) end)
    tui.graphics.scrollArea(area, { x = 5, y = 2, width = 5, height = 3 }, function()
      tui.graphics.layer(same, function() tui.print("3", 2, 1) end)
    end)
    tui.graphics.layer(late, function() tui.print("000000", 1, 1) end)
  end)
  check_eq(lines[1], "231100      ")
end

tests["layers_cut_wide_glyphs_cleanly"] = function()
  local layer = tui.layer({ height = 1 })
  for x = -3, 12 do
    for width = 1, 5 do
      for _, opacity in ipairs({ 0.3, 0.8, 1 }) do
        layer:set_position(x, 2):set_size(width, 1):set_opacity(opacity)
        draw(function()
          tui.print("\228\184\173\230\150\135\228\184\173\230\150\135\228\184\173\230\150\135", 1 + x % 2, 2)
          tui.graphics.layer(layer, function()
            tui.setColor("white", width % 2 == 0 and "#ff000080" or "red")
            tui.print("\228\184\173\230\150\135\228\184\173", 1 - x % 2, 1)
          end)
        end, { script = {} })
      end
    end
  end
end

tests["layers_reverse_styles_before_mixing"] = function()
  local layer = tui.layer({ opacity = 0.5 })
  local _, buffer = draw(function()
    tui.setColor(0, 0, 0)
    tui.rectangle("fill", 1, 1, 12, 4)
    tui.graphics.layer(layer, function()
      tui.setColor("white", "red")
      tui.setStyle("reverse", "bold")
      tui.print("R", 1, 1)
    end)
  end)
  local c = buffer:get_cell(1, 1)
  check_eq(c.attrs, tui.Style.BOLD)
  near(c.bg, 127, 127, 127)
end

tests["layers_work_with_the_draw_context"] = function()
  local layer = tui.layer({ x = 2, y = 1 })
  local calls = 0
  local lines = support.draw_ok(function(g)
    g.print(1, 1, "......")
    check_eq(g.layer(layer, function(inner, area)
      calls = calls + 1
      check_eq(inner.width, 12)
      inner.print(area.x, 1, "ab")
    end), true)
    check_eq(g.layer(layer), true)
    check_error("expects a tui.layer", g.layer, {}, function() end)
    check_error("expects a function", g.layer, layer, 5)
  end, 12, 3)
  check_eq(calls, 1)
  check_eq(lines[1]:sub(1, 6), ".ab...")
end

tests["images_show_through_layers"] = function()
  local image
  local caps = { kgp = true, blitter = "kgp", truecolor = true }
  local covering, away = tui.layer(), tui.layer()
  local lines, buffer, term = draw(function()
    tui.graphics.draw(image, 1, 1, 4, 2)
    tui.graphics.draw(image, 7, 1, 4, 2)
    tui.graphics.layer(away, function() tui.print("below", 1, 4) end)
    tui.graphics.layer(covering, function()
      tui.print("hi", 2, 1)
      tui.setColor("white", "blue")
      tui.print("x", 2, 2)
    end)
  end, { caps = caps, load = function()
    image = tui.image.blank(8, 8)
    image:fill(255, 0, 0)
    tui.setBackgroundColor("#102030")
  end })
  local out = term:output()
  check_eq(support.count(out, ",z=-1073741825"), 1, "only the covered image is lowered")
  check_eq(support.count(out, "a=p,"), 2, "both images are placed once")
  check_eq(lines[1]:sub(1, 4), " hi ")
  check_eq(buffer:get_cell(1, 1).bg, 0, "the image shows through")
  check_eq(buffer:get_cell(2, 1).bg, 0, "also behind text")
  check_eq(buffer:get_cell(2, 2).bg, tui.Color.rgb(0, 0, 255))
  check_eq(buffer:get_cell(12, 4).bg, RGB + 0x102030)
end

tests["images_on_a_layer_are_made_of_cells"] = function()
  local image
  local layer = tui.layer({ opacity = 0.5, width = 4, height = 2 })
  local _, buffer, term = draw(function()
    tui.graphics.layer(layer, function(area) tui.graphics.draw(image, area) end)
  end, { caps = { kgp = true, blitter = "kgp", truecolor = true }, load = function()
    image = tui.image.blank(8, 8)
    image:fill(255, 0, 0)
  end })
  check_eq(support.count(term:output(), "a=p,"), 0)
  near(buffer:get_cell(1, 1).bg, 128, 0, 0)
end

-- Input -------------------------------------------------------------------------------------

local function click(x, y) return ("\27[<0;%d;%dM\27[<0;%d;%dm"):format(x, y, x, y) end

tests["widgets_on_layers_get_the_mouse"] = function()
  local below, above = tui.checkbox("below"), tui.checkbox("above")
  local layer = tui.layer({ x = 3, y = 2, width = 9, height = 2 })
  local presses = {}
  local function play(z)
    layer:set_z(z)
    draw(function()
      if z then
        tui.graphics.layer(layer, function() tui.graphics.draw(above, 2, 1, 8, 1) end)
      end
      tui.graphics.draw(below, 1, 2, 12, 2)
      if not z then
        tui.graphics.layer(layer, function() tui.graphics.draw(above, 2, 1, 8, 1) end)
      end
    end, { script = { false, click(5, 2), click(3, 2), click(4, 3) },
      mousepressed = function(x, y) presses[#presses + 1] = x .. "," .. y end })
  end
  play(nil)
  check_eq(above:is_checked(), true, "the widget on the layer is clicked")
  check_eq(below:is_checked(), true, "once through the empty part, in its first row")
  play(3)
  check_eq(above:is_checked(), false, "also when it was drawn first")
  check_eq(table.concat(presses, " "), "4,3 4,3", "what no widget uses goes to the app")
end

tests["layers_hide_what_is_below_from_the_mouse"] = function()
  local below = tui.checkbox("below")
  local list = tui.list({ items = { "a", "b", "c", "d", "e", "f", "g", "h" } })
  local layer = tui.layer({ width = 4, height = 4 })
  local presses, wheels = 0, 0
  local function play(opacity)
    presses, wheels = 0, 0
    layer:set_opacity(opacity)
    draw(function()
      tui.graphics.draw(below, 1, 1, 12, 1)
      tui.graphics.draw(list, 1, 2, 12, 3)
      tui.graphics.layer(layer, function() tui.clear("navy") end)
    end, { script = { false, click(2, 1), "\27[<65;2;3M" },
      mousepressed = function() presses = presses + 1 end,
      wheelmoved = function() wheels = wheels + 1 end })
  end
  play(1)
  check_eq(below:is_checked(), false)
  check_eq(presses, 1, "the app gets the click")
  check_eq(wheels, 1)
  play(0)
  check_eq(below:is_checked(), true, "an invisible layer is not in the way")
  check_eq(presses, 0)
end

-- Robustness --------------------------------------------------------------------------------

tests["layers_check_their_options"] = function()
  for _, bad in ipairs({ { opacity = 2 }, { opacity = -1 }, { opacity = 0 / 0 }, { width = -1 },
    { height = 1 / 0 }, { x = "a" }, { z = 0 / 0 }, { depth = 1 } }) do
    check_error("tui.layer", tui.layer, bad)
  end
  local layer = tui.layer()
  check_error("opacity", layer.set_opacity, layer, 3)
  check_error("x must be", layer.set_position, layer, 0 / 0)
  check_eq(layer:set_position(2.7):set_size(3, 4):set_z(1):set_opacity(0.5), layer)
  local x, y = layer:position()
  local width, height = layer:size()
  check_eq(x .. y .. width .. height .. layer:z() .. layer:opacity(), "213410.5")
  check_error("made by tui.layer", draw, function() tui.graphics.layer({}, function() end) end)
  check_error("expected a function", draw, function() tui.graphics.layer(layer, 1) end)
  check_error("already being drawn", draw, function()
    tui.graphics.layer(layer, function() tui.graphics.layer(layer, function() end) end)
  end)
end

-- LuaJIT can begin to compile anywhere, so each setter is called first after other counts.
tests["layer_setters_can_be_compiled_from_everywhere"] = function()
  local traceerr = require("jit.vmdef").traceerr
  local layer = tui.layer({ width = 3, height = 3 })
  local setters = {
    function(i) layer:set_opacity(i % 50 / 50) end,
    function(i) layer:set_position(i % 9, 2) end,
    function(i) layer:set_size(i % 9, 2) end,
    function(i) layer:set_z(i % 9) end,
  }
  local problem
  local function on_trace(what, _, _, _, code)
    local text = what == "abort" and tostring(traceerr[code])
    if text and text:find("NYI", 1, true) then problem = text end
  end
  jit.attach(on_trace, "trace")
  for n = 1, #setters do
    for first = 1, 40 do
      jit.flush()
      for i = 1, first do setters[n](i) end
      for i = 1, 200 do setters[n](i) end
    end
  end
  jit.attach(on_trace)
  check_eq(problem, nil)
end

tests["layers_survive_odd_sizes_and_errors"] = function()
  for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 2, 2 }, { 200, 60 } }) do
    for _, at in ipairs({ -1e6, -1, 0, 1, 5, 1e6 }) do
      local layer = tui.layer({ x = at, y = at, opacity = 0.5 })
      local z = tui.layer({ x = at, y = at, width = 3, height = 3, z = at })
      draw(function()
        letters()
        tui.graphics.layer(layer, letters)
        tui.graphics.layer(z, letters)
      end, { cols = size[1], rows = size[2] })
    end
  end
  check_error("too large", draw, function()
    tui.graphics.layer(tui.layer({ width = 1e6, height = 1e6 }), letters)
  end)
  local layer = tui.layer({ opacity = 0.5 })
  check_error("oops", draw, function() tui.graphics.layer(layer, function() error("oops") end) end)
  local lines = draw(function()
    pcall(tui.graphics.layer, layer, function() error("oops") end)
    letters()
  end)
  check_eq(lines[1], "abcdefghijkl", "the frame is restored after an error")
end

tests["layers_follow_the_size_of_the_screen"] = function()
  local layer, sizes = tui.layer(), {}
  draw(function()
    tui.graphics.layer(layer, function(area)
      sizes[#sizes + 1] = area.width .. "x" .. area.height
      tui.clear("blue")
    end)
  end, { script = { function(term) term.cols, term.rows = 30, 9 return "resize" end, false,
    function(term) term.cols, term.rows = 3, 2 return "resize" end, false } })
  check_eq(sizes[1], "12x4")
  check_eq(sizes[#sizes], "3x2")
end

support.run_tests("tests/test_layers.lua", tests)
return true
