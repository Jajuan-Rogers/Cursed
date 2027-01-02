-- The LÖVE-style API: tui.draw and friends, tui.graphics, tui.keyboard, tui.mouse, tui.gui.
package.path = "./?.lua;./?/init.lua;" .. package.path

local ffi = require("ffi")
local tui = require("cursed")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local CAPS = support.CAPS

local CALLBACKS = { "load", "update", "draw", "keypressed", "keyreleased", "textinput",
  "mousepressed", "mousereleased", "mousemoved", "wheelmoved", "resize", "focus" }
local real_quit = tui.quit
local FRAME = 1 / 240

local function row_text(buffer, y)
  local parts = {}
  for x = 1, buffer.width do
    local c = buffer:get_cell(x, y)
    parts[x] = ffi.string(c.ch, c.ch_len)
  end
  return table.concat(parts)
end

-- Runs an app whose callbacks are set on tui, as users do. Each item of `script` is one
-- poll. The last frame is returned as rows, and as the buffer.
local function play(callbacks, script, cols, rows, options)
  for i = 1, #CALLBACKS do tui[CALLBACKS[i]] = callbacks[CALLBACKS[i]] end
  tui.quit = callbacks.quit or real_quit
  if not tui.draw then function tui.draw() end end
  script = script or {}
  -- `false` waits for the next frame, and every input is followed by one.
  local steps = {}
  for i = 1, #script do
    if script[i] then steps[#steps + 1] = script[i] end
    steps[#steps + 1] = function() tui.sleep(FRAME * 1.2) end
  end
  steps[#steps + 1] = function() tui.event.quit() end
  local term = support.fake_terminal(steps, cols or 20, rows or 6)
  options = options or {}
  options.terminal, options.exit, options.target_fps = term, false, 1 / FRAME
  options.caps = options.caps or CAPS
  options.image_manager_opts = { tmux_mode = false }
  local lines, buffer = {}, nil
  local code, err = tui.run(options)
  buffer = support.last_buffer()
  if buffer then for y = 1, buffer.height do lines[y] = row_text(buffer, y) end end
  for i = 1, #CALLBACKS do tui[CALLBACKS[i]] = nil end
  tui.quit = real_quit
  tui.setBackgroundColor()
  support.check_restored(term, "play")
  return { code = code, err = err, term = term, lines = lines, buffer = buffer }
end

local function draw(fn, cols, rows)
  local result = play({ draw = fn }, nil, cols, rows)
  if result.code ~= 0 then error(tostring(result.err), 2) end
  return result.lines, result.buffer
end

local function trim(text) return (text:gsub("%s+$", "")) end

local tests = {}

-- Callbacks -------------------------------------------------------------------------

tests["callbacks_get_the_names_of_love"] = function()
  local log = {}
  local function record(name)
    return function(...)
      local parts = { name }
      for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) ~= "table" then parts[#parts + 1] = tostring(v) end
      end
      log[#log + 1] = table.concat(parts, " ")
    end
  end
  local result = play({
    load = record("load"), keypressed = record("key"), keyreleased = record("up"),
    textinput = record("text"), mousepressed = record("press"),
    mousereleased = record("release"), wheelmoved = record("wheel"), focus = record("focus"),
  }, { "A", "\27[27u", "\r", " ", "\27[97;1:3u", "\27[<0;3;2M", "\27[<0;3;2m", "\27[<2;4;2M",
    "\27[<64;3;2M", "\27[<65;3;2M", "\27[O", "\27[I", "\195\169" })
  check_eq(result.code, 0, tostring(result.err))
  local text = table.concat(log, "\n")
  check(log[1]:find("^load"), log[1])
  table.remove(log, 1)
  check_eq(table.concat(log, "|"), table.concat({ "key a", "text A", "key escape", "key return",
    "key space", "text  ", "up a", "press 3 2 1", "release 3 2 1", "press 4 2 2",
    "wheel 0 1", "wheel 0 -1", "focus false", "focus true", "key \195\169", "text \195\169",
  }, "|"), text)
end

tests["old_apps_keep_the_old_names"] = function()
  local seen = {}
  local app = { keypressed = function(key) seen[#seen + 1] = key end,
    mousepressed = function(_, _, button) seen[#seen + 1] = button end }
  support.run(app, { "\r", "\27[27u", "A", " ", "\27[<0;1;1M" })
  check_eq(table.concat(seen, "|"), "enter|esc|A| |left")
end

tests["callbacks_can_be_replaced_while_running"] = function()
  local first, second = 0, 0
  play({ draw = function()
    first = first + 1
    tui.draw = function() second = second + 1 end
  end }, { false, false, false })
  check_eq(first, 1)
  check(second >= 1, "the new tui.draw runs")
end

tests["quit_can_be_refused"] = function()
  local asked, frames = 0, 0
  local result = play({
    draw = function() frames = frames + 1 end,
    quit = function(reason)
      asked = asked + 1
      check_eq(reason, asked == 1 and "interrupt" or "quit")
      return asked == 1
    end,
  }, { "\3", false, false })
  check_eq(result.code, 0, tostring(result.err))
  check_eq(asked, 2, "asked once for each try")
  check(frames >= 2, "goes on after the refusal")
end

tests["a_signal_cannot_be_refused"] = function()
  tui.draw, tui.quit = function() end, function() return true end
  local asked = tui.run({ terminal = support.fake_terminal({}), caps = CAPS, exit = false,
    image_manager_opts = { tmux_mode = false } })
  tui.draw, tui.quit = nil, real_quit
  check_eq(asked, 143)
end

tests["errors_restore_the_terminal"] = function()
  for _, name in ipairs({ "load", "update", "draw", "keypressed", "focus" }) do
    local result = play({ [name] = function() error("boom " .. name) end }, { "a", "\27[O" })
    check_eq(result.code, 1, name)
    check(tostring(result.err):find("boom " .. name, 1, true), name)
    local out = result.term:output()
    check_eq(support.count(out, "\27[?1004h"), support.count(out, "\27[?1004l"), "focus mode")
  end
  check_error("only be used inside of tui.draw", tui.print, "x", 1, 1)
  check_error("only be used inside of tui.draw", tui.setColor, "red")
end

-- tui.graphics ------------------------------------------------------------------------

tests["print"] = function()
  local lines, buffer = draw(function()
    tui.print("one\ntwo", 2, 1)
    tui.print(3.14159, 1, 3)
    tui.print(7, 10, 3)
    tui.print(true, 14, 3)
    tui.print({ "red", "ab", { 0, 1, 0 }, "\228\184\173", "#00f", "c\nd" }, 3, 4)
  end)
  check_eq(trim(lines[1]), " one")
  check_eq(trim(lines[2]), " two")
  check_eq(trim(lines[3]), "3.14     7   true")
  check(lines[4]:find("  ab\228\184\173", 1, true) and lines[4]:find("c"), lines[4])
  check_eq(lines[5]:sub(1, 4), "  d ", "a new row starts below x")
  check_eq(buffer:get_cell(3, 4).fg, tui.Color.resolve and tui.Color.resolve("red")
    or buffer:get_cell(4, 4).fg)
  check_eq(buffer:get_cell(5, 4).fg % 2 ^ 24, 0x00FF00)
  check_eq(buffer:get_cell(7, 4).fg % 2 ^ 24, 0x0000FF)
end

tests["text_is_sanitized"] = function()
  for _, payload in ipairs(support.PAYLOADS) do
    local term = play({ load = function() tui.window.setTitle("safe") end, draw = function()
      tui.print(payload, 1, 1)
      tui.print({ "red", payload }, 1, 2)
      tui.printf(payload, 1, 3, 10)
      tui.panel({ x = 1, y = 4, width = 12, height = 3 }, payload)
    end }).term
    local out = term:output():gsub("\27%]2;safe[\7\27]\\?", "")
    support.assert_no_injection(out, "print")
  end
  local out = play({ load = function()
    for _, payload in ipairs(support.PAYLOADS) do tui.window.setTitle(payload) end
  end }).term:output()
  for title in out:gmatch("\27%]2;(.-)[\7\27]") do
    check(not title:find("[%z\1-\31\127]"), "control in a title")
  end
  check_eq(support.count(out, "\27]2;"), #support.PAYLOADS, "one sequence per title")
end

tests["printf"] = function()
  local rows
  local lines = draw(function()
    rows = tui.printf("the quick brown fox", 1, 1, 9)
    tui.printf("abc", 1, 4, 9, "right")
    tui.printf("abc", 1, 5, 9, "center")
    tui.printf("abcdefghijk", { x = 12, y = 1, width = 4, height = 2 })
  end)
  check_eq(rows, 2)
  check_eq(lines[1], "the quick  abcd     ")
  check_eq(lines[2], "brown fox  efgh     ")
  check_eq(trim(lines[3]), "", "cut off below the rect")
  check_eq(trim(lines[4]), "      abc")
  check_eq(trim(lines[5]), "   abc")
  draw(function()
    check_eq(tui.printf("", 1, 1, 5), 1)
    check_eq(tui.printf("\228\184\173\228\184\173", 1, 1, 1), 2, "wider than the limit")
    check_error("limit must be", tui.printf, "a", 1, 1, 0)
    check_error("align must be", tui.printf, "a", 1, 1, 5, "justify")
  end)
end

tests["shapes"] = function()
  local lines, buffer = draw(function()
    tui.setColor("red")
    tui.rectangle("fill", 1, 1, 3, 2)
    tui.setColor("white")
    tui.print("x", 2, 1)
    tui.rectangle("line", 5, 1, 4, 3)
    tui.line(1, 5, 5, 5)
    tui.line(10, 1, 10, 3)
    tui.setLineStyle("double")
    tui.rectangle("line", 12, 1, 3, 3)
    tui.circle("fill", 18, 3, 2)
  end)
  check_eq(lines[1]:sub(1, 3), " x ")
  check_eq(buffer:get_cell(2, 1).bg, buffer:get_cell(1, 1).bg, "text keeps the background")
  check(buffer:get_cell(1, 1).bg ~= 0)
  check_eq(buffer:get_cell(4, 1).bg, 0)
  check(lines[1]:find("┌──┐ │ ╔═╗", 1, true), lines[1])
  check(lines[2]:find("│  │ │ ║ ║", 1, true), lines[2])
  check(lines[3]:find("└──┘ │ ╚═╝", 1, true), lines[3])
  check_eq(trim(lines[5]), "─────")
  check(buffer:get_cell(18, 3).bg ~= 0, "center of the circle")
end

tests["dots_join_in_a_cell"] = function()
  local lines = draw(function()
    tui.points(1, 1)
    tui.points({ 0.5, 1, 99, 99, -5, -5 })
    tui.line(3, 1, 6, 4)
    tui.polygon("line", 8, 1, 12, 5, 8, 5)
    tui.polygon("fill", 14, 1, 19, 1, 14, 5)
  end)
  check_eq(lines[1]:sub(1, 3), "⠤", "two dots in one cell")
  check(lines[2]:find("[\226]"), "the diagonal continues")
end

tests["transform_and_state"] = function()
  local lines, buffer = draw(function()
    tui.push("all")
    tui.translate(3, 1)
    tui.setColor("red")
    tui.setStyle("bold")
    tui.print("a", 1, 1)
    tui.push()
    tui.translate(2, 0)
    tui.print("b", 1, 1)
    tui.pop()
    tui.print("c", 2, 1)
    tui.origin()
    tui.print("o", 1, 1)
    tui.pop()
    check_eq(tui.getColor(), 0)
    tui.print("d", 1, 2)
    check_error("nothing was pushed", tui.pop)
    for _ = 1, 64 do tui.push() end
    check_error("without a pop", tui.push)
  end)
  check_eq(trim(lines[1]), "o")
  check_eq(trim(lines[2]), "d  acb")
  check(buffer:get_cell(4, 2).attrs ~= 0 and buffer:get_cell(1, 2).attrs == 0)
end

tests["scissor"] = function()
  local lines = draw(function()
    tui.setScissor(3, 1, 4, 2)
    tui.print("0123456789", 1, 1)
    tui.print("0123456789", 1, 3)
    tui.setScissor(100, 100, 5, 5)
    tui.print("hidden", 1, 4)
    tui.rectangle("fill", 1, 4, 5, 1)
    tui.setScissor(2, 5, 0, 0)
    tui.print("hidden", 1, 5)
    tui.setScissor()
    tui.print("free", 1, 6)
  end)
  check_eq(lines[1], "  2345              ")
  check_eq(trim(lines[3]), "")
  check_eq(trim(lines[4]), "")
  check_eq(trim(lines[5]), "")
  check_eq(trim(lines[6]), "free")
end

tests["background_color_stays"] = function()
  local result = play({ load = function() tui.setBackgroundColor(0, 0, 1) end,
    draw = function() tui.print("hi", 1, 1) end }, { false, false })
  for _, x in ipairs({ 1, 20 }) do
    check_eq(result.buffer:get_cell(x, 1).bg % 2 ^ 24, 0x0000FF)
  end
end

tests["colors"] = function()
  draw(function()
    for _, color in ipairs({ "#fff", "#FFFFFF", "white" }) do tui.setColor(color) end
    tui.setColor("#f00")
    local short = tui.getColor()
    tui.setColor(1, 0, 0)
    check_eq(tui.getColor(), short)
    tui.setColor({ 1, 0, 0, 0.5 })
    check_eq(tui.getColor(), short)
    tui.setColor(5, -3, 0)
    check_eq(tui.getColor(), short, "channels are clamped")
    for _, bad in ipairs({ "#ff", "#ggg", "#fffffff", "nope", "", "#" }) do
      check_error("unknown color", tui.setColor, bad)
    end
    check_error("numbers from 0 to 1", tui.setColor, 0 / 0, 0, 0)
    check_error("three numbers", tui.setColor, { 1, 2 })
  end)
end

tests["bad_coordinates"] = function()
  local nan, inf = 0 / 0, 1 / 0
  draw(function()
    for _, bad in ipairs({ nan, inf, -inf, "1", {} }) do
      check(not pcall(tui.print, "a", bad, 1), "print")
      check(not pcall(tui.rectangle, "fill", 1, bad, 1, 1), "rectangle")
      check(not pcall(tui.line, 1, 1, bad, 2), "line")
      check(not pcall(tui.circle, "fill", 1, 1, bad), "circle")
      check(not pcall(tui.polygon, "fill", 1, 1, 2, 2, 3, bad), "polygon")
      check(not pcall(tui.translate, bad, 0), "translate")
    end
    for _, far in ipairs({ 1e300, -1e300, 2 ^ 31, -2 ^ 31, 2 ^ 53 }) do
      tui.print("a", far, far)
      tui.printf("a b", far, far, 5)
      tui.printf("a b", 1, 1, far > 0 and far or 1)
      tui.rectangle("fill", far, far, far, far)
      tui.rectangle("line", -5, -5, far, far)
      tui.rectangle("line", far, 1, 3, 3)
      tui.line(1, 1, far, far)
      tui.line(far, -far, -far, far)
      tui.line(1, 1, far, 1)
      tui.points(far, far)
      tui.circle("fill", 1, 1, math.abs(far))
      tui.circle("line", 1, 1, math.abs(far))
      tui.circle("fill", far, far, 3)
      tui.polygon("fill", far, 1, 1, far, 1, 1)
      tui.setScissor(far, far, 5, 5)
      tui.setScissor(1, 1, math.abs(far), math.abs(far))
      tui.setScissor()
      tui.translate(far, far)
      tui.translate(far, far)
      tui.print("a", 1, 1)
      tui.origin()
    end
  end)
end

tests["tiny_terminals"] = function()
  for _, size in ipairs({ { 1, 1 }, { 2, 1 }, { 1, 5 } }) do
    draw(function()
      tui.print("\228\184\173abc", 1, 1)
      tui.rectangle("line", 1, 1, 1, 1)
      tui.rectangle("line", 1, 1, tui.getDimensions())
      tui.circle("line", 1, 1, 5)
      tui.polygon("fill", 1, 1, 9, 1, 1, 9)
      tui.panel({ x = 1, y = 1, width = 1, height = 1 }, "title")
      tui.graphics.draw(tui.list({ "a", "b" }))
    end, size[1], size[2])
  end
end

tests["layout"] = function()
  local lines = draw(function()
    local head, body = tui.rows(1, "*")
    local left, right = tui.columns(body, 8, "*")
    tui.print("head", head.x, head.y)
    tui.print("in", tui.panel(left, "T").x, 3)
    tui.printf("right", right, "right")
    check_eq(tui.getWidth(), 20)
    check_eq(tui.getHeight(), 6)
    check_eq(tui.getTextWidth("ab\nlonger\n\228\184\173"), 6)
  end)
  check_eq(trim(lines[1]), "head")
  check(lines[2]:find("┌T─────┐", 1, true), lines[2])
  check(lines[2]:find("right$"), lines[2])
  check(lines[3]:find("│in", 1, true), lines[3])
end

-- Input state -----------------------------------------------------------------------

tests["is_down"] = function()
  local seen = {}
  play({ update = function()
    seen[#seen + 1] = (tui.keyboard.isDown("a") and "a" or "-")
      .. (tui.keyboard.isDown("x", "space") and "s" or "-")
      .. (tui.keyboard.isDown("lshift") and "S" or "-")
      .. (tui.mouse.isDown(1) and "1" or "-") .. (tui.mouse.isDown(2, 3) and "2" or "-")
  end }, { "\27[97;2:1;65u", " ", "\27[<0;3;2M", "\27[97;1:3u", "\27[<0;3;2m\27[<2;3;2M" }, 20, 6)
  local all = table.concat(seen, " ")
  check_eq(tui.keyboard.isDown("a"), false, "nothing is down outside of an app")
  check(all:find("a-S--", 1, true), all)
  check(all:find("as---", 1, true), all)
  check(all:find("as-1-", 1, true), all)
end

tests["focus_loss_releases_keys"] = function()
  local down
  play({ focus = function(focused)
    if not focused then down = tui.keyboard.isDown("a") or tui.mouse.isDown(1) end
  end }, { "a", "\27[<0;3;2M", "\27[O" })
  check_eq(down, false)
end

tests["mouse_position"] = function()
  local x, y
  local term = play({ update = function() x, y = tui.mouse.getPosition() end },
    { false, "\27[<35;7;3M", false, false }).term
  check(term:output():find("\27[?1003h", 1, true), "all movement is reported when needed")
  check(x == 7 and y == 3, tostring(x))
end

tests["timer_and_window"] = function()
  play({ load = function()
    local w, h = tui.window.getDimensions()
    check(w == 20 and h == 6)
    check(tui.timer.getTime() <= tui.timer.getTime())
  end, update = function(dt) check_eq(tui.timer.getDelta(), dt) end })
  check_eq(tui.timer.getFPS(), 0)
  check_error("while the app is running", tui.window.setTitle, "x")
  check_error("while the app is running", tui.gui.setFocus, nil)
end

-- Widgets --------------------------------------------------------------------------

local function key_log()
  local keys = {}
  return keys, function(key) keys[#keys + 1] = key end
end

tests["list_handles_input"] = function()
  local keys, keypressed = key_log()
  local list = tui.list({ items = { "one", "two", "three" }, border = true })
  local log = {}
  function list.changed(_, row) log[#log + 1] = "c" .. row end
  function list.activated(_, row) log[#log + 1] = "a" .. row end
  local result = play({ keypressed = keypressed, draw = function()
    tui.graphics.draw(list, 1, 1, 10, 5)
  end }, { false, "\27[B", "\27[B", "\r", "q", "\27[<0;3;2M", "\27[<0;3;2M", "\27[<65;3;2M",
    "\27[<0;15;2M", "\27[F", "\27[H" })
  check_eq(result.code, 0, tostring(result.err))
  check_eq(table.concat(log, " "), "c1 c2 a2 c1 a1 c2 c3 c1")
  check_eq(table.concat(keys, " "), "q", "the app gets what the list does not use")
  check_eq(list:selected(), 1)
  local row, item = list:select(2):selected()
  check(row == 2 and item == "two")
  check_eq(list:select(99):selected(), 3)
  check_eq(list:select(nil):selected(), nil)
  check_error("row number", list.select, list, 0 / 0)
  check_error("row number", list.select, list, "x")
  list:set_items({})
  check_eq(list:select(1):selected(), nil)
end

tests["focus_moves_between_widgets"] = function()
  local keys, keypressed = key_log()
  local a, b = tui.checkbox("a"), tui.checkbox("b")
  local off = tui.checkbox("off")
  off.interactive = false
  local focus = {}
  play({ keypressed = keypressed, draw = function()
    tui.graphics.draw(a, 1, 1, 10, 1)
    tui.graphics.draw(off, 1, 2, 10, 1)
    tui.graphics.draw(b, 1, 3, 10, 1)
    focus[#focus + 1] = tui.gui.getFocus()
  end }, { false, " ", "\t", " ", "\27[<0;1;2M", "\27[Z", " ", "\27[<0;1;3M" })
  check_eq(a:is_checked(), false, "toggled twice")
  check_eq(b:is_checked(), false, "toggled by a key and by a click")
  check_eq(off:is_checked(), false)
  check_eq(#keys, 0)
end

tests["set_focus"] = function()
  local a, b = tui.checkbox("a"), tui.checkbox("b")
  local keys, keypressed = key_log()
  play({ load = function() tui.gui.setFocus(b) end, keypressed = keypressed, draw = function()
    tui.graphics.draw(a, 1, 1, 10, 1)
    tui.graphics.draw(b, 1, 3, 10, 1)
  end }, { false, " ", function() tui.gui.setFocus(false) end, " " })
  check(b:is_checked() and not a:is_checked())
  check_eq(table.concat(keys, " "), "space", "without a focus the app gets the keys")
end

tests["modal_takes_all_input"] = function()
  local keys, keypressed = key_log()
  local outside, within = tui.checkbox("out"), tui.checkbox("in")
  local modal = tui.modal({ title = "M", width = 12, height = 4 })
  play({ load = function() modal:open() end, keypressed = keypressed, draw = function()
    tui.graphics.draw(outside, 1, 1, 10, 1)
    tui.graphics.modal(modal, function(area) tui.graphics.draw(within, area) end)
  end }, { false, " ", "q", "\27[<0;1;1M" }, 30, 10)
  check(within:is_checked() and not outside:is_checked())
  check_eq(#keys, 0)
end

tests["modal_keypressed"] = function()
  local keys, keypressed = key_log()
  local got = {}
  local modal = tui.modal({ title = "M", width = 12, height = 4 })
  function modal.keypressed(self, key)
    got[#got + 1] = key
    if key == "y" then self:close() end
  end
  play({ load = function() modal:open() end, keypressed = keypressed, draw = function()
    tui.graphics.modal(modal, function() end)
  end }, { false, "\r", "y", "z" }, 30, 10)
  check_eq(table.concat(got, " "), "return y")
  check_eq(table.concat(keys, " "), "z")
end

tests["modal_closes_with_escape"] = function()
  local keys, keypressed = key_log()
  local modal = tui.modal({ title = "M", width = 12, height = 4 })
  play({ load = function() modal:open() end, keypressed = keypressed, draw = function()
    tui.graphics.modal(modal, function(area) tui.print("x", area.x, area.y) end)
  end }, { false, "\27[27u", false, "\27[27u" }, 30, 10)
  check(not modal:is_open())
  check_eq(table.concat(keys, " "), "escape", "only the second one reaches the app")
end

tests["scroll_area"] = function()
  local area = tui.scroll_area({ content_height = 10 })
  local box = tui.checkbox("deep")
  local result = play({ draw = function()
    tui.graphics.scrollArea(area, { x = 1, y = 1, width = 12, height = 4 }, function()
      for i = 1, 9 do tui.print("row " .. i, 1, i) end
      tui.graphics.draw(box, 1, 10, 8, 1)
    end)
    tui.print("after", 14, 1)
  end }, { false, "\27[<65;2;2M", "\27[<65;2;2M", false })
  check_eq(result.code, 0, tostring(result.err))
  check(not result.lines[1]:find("row 1 ", 1, true), "scrolled: " .. result.lines[1])
  check(result.lines[1]:find("after", 1, true), "state returns after the area")
end

tests["tabs_and_table"] = function()
  local tabs = tui.tabs({ "One", "Two", "Three" })
  local grid = tui.table({ header = { "A" }, rows = { { "1" }, { "2" } }, widths = { 5 } })
  local value
  function tabs.changed(_, index) value = index end
  play({ draw = function()
    tui.graphics.draw(tabs, 1, 1, 20, 1)
    tui.graphics.draw(grid, 1, 2, 10, 4)
  end }, { false, "\27[C", "\27[D", "\27[C", "\t", "\27[B" })
  check_eq(value, 2)
  check_eq(tabs:_value(), 2)
  check_eq(grid:selected(), 1)
end

support.run_tests("test_love.lua", tests)
