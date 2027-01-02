-- Inline mode on an emulated terminal: the app has to stay below its output through
-- printing, scrolling, resizing and failed writes.
local ffi = require("ffi")
local support = require("tests.layer1_support")
local tui = require("cursed")
local Renderer = require("cursed.core.renderer")
local VtScreen = require("cursed.widgets.vt_screen")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local checks = 0

local function case(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then error(name .. ": " .. tostring(err), 0) end
  checks = checks + 1
end

-- Runs `app` in a VtScreen on which `before` was printed. Steps are keys or functions.
local function play(app, steps, cols, rows, before)
  local screen = VtScreen.new({ cols = cols or 20, rows = rows or 8, scrollback = 200 })
  screen:feed(before or "$ app\r\n")
  local term
  local function answer()
    if screen:reply_length() == 0 then return nil end
    local text = ffi.string(screen._reply, screen:reply_length())
    screen:clear_reply()
    return text
  end
  local script, now = {}, 0
  for i = 1, #steps do
    local step = steps[i]
    script[#script + 1] = function()
      local reply = answer()
      if type(step) == "function" then
        local event = step(screen, term)
        return event or (reply and "input"), event and nil or reply
      end
      return "input", (reply or "") .. step
    end
    script[#script + 1] = false
  end
  term = support.prepare(app, script, cols or 20, rows or 8)
  app.caps = app.caps or support.CAPS
  app.target_fps = 240
  local write = term.write_all
  function term:write_all(ptr, len)
    if self.fail then return self:fail(ptr, len, screen) end
    screen:feed(ptr, len)
    return write(self, ptr, len)
  end
  term.screen = screen
  -- Each step is followed by a frame.
  local poll = term.poll_events
  function term:poll_events(timeout)
    if timeout > 0 then ffi.C.poll(nil, 0, timeout) end
    return poll(self, 0)
  end
  local code, err = tui.run(app)
  return term, code, err
end

local function all_text(screen)
  local lines, count = {}, screen:scrollback_count()
  local buffer = require("cursed.core.buffer").new(screen.cols, screen.rows)
  for offset = count, 1, -1 do
    screen:scroll_to_bottom()
    screen:scroll(offset)
    buffer:clear()
    screen:render(buffer, { x = 1, y = 1, width = screen.cols, height = screen.rows })
    local parts = {}
    for x = 1, screen.cols do
      local c = buffer:get_cell(x, 1)
      parts[x] = ffi.string(c.ch, c.ch_len)
    end
    lines[#lines + 1] = (table.concat(parts):gsub("%s+$", ""))
  end
  screen:scroll_to_bottom()
  for y = 1, screen.rows do lines[#lines + 1] = (screen:line_text(y):gsub("%s+$", "")) end
  while lines[#lines] == "" do lines[#lines] = nil end
  return lines
end

local function check_lines(screen, expected, label)
  check_eq(table.concat(all_text(screen), "|"), table.concat(expected, "|"), label)
end

-- Three rows that show their own numbers.
local function three(state)
  return function(g)
    for y = 1, g.height do g.print(1, y, "row " .. y .. (state and state.text or "")) end
  end
end

case("the app is below the prompt and stays there at the end", function()
  local term, code = play({ inline = 3, draw = three() }, { function(screen)
    check_eq(screen.alt_active, false)
    check_lines(screen, { "$ app", "row 1", "row 2", "row 3" })
  end, function() tui.quit() end })
  check_eq(code, 0)
  local screen = term.screen
  check_lines(screen, { "$ app", "row 1", "row 2", "row 3" })
  check_eq(screen.cursor_x, 1)
  check_eq(screen.cursor_y, 5)
  check_eq(screen.cursor_visible, true)
  screen:feed(("x"):rep(21))
  check_eq(screen:line_text(6):sub(1, 1), "x", "lines wrap again")
  check(not term:output():find("\27[?1049", 1, true), "the alternate screen was used")
  check(not term:output():find("\27[?1000h", 1, true), "the mouse was captured")
end)

case("at the bottom, older lines scroll into the history", function()
  local before = "1\r\n2\r\n3\r\n4\r\n5\r\n"
  local term = play({ inline = 3, draw = three() }, { function() tui.quit() end }, 20, 6, before)
  check_lines(term.screen, { "1", "2", "3", "4", "5", "row 1", "row 2", "row 3" })
  check_eq(term.screen.cursor_y, 6)
end)

case("a prompt without a line end is kept", function()
  local caps = { kgp = false, truecolor = true, blitter = "halfblock", cursor_col = 4 }
  local term = play({ inline = 1, draw = three(), caps = caps },
    { function() tui.quit() end }, 20, 6, "abc")
  check_lines(term.screen, { "abc", "row 1" })
end)

case("empty rows at the end are given back", function()
  local term = play({ inline = 5, draw = function(g) g.print(1, 1, "one") end },
    { function() tui.quit() end })
  check_lines(term.screen, { "$ app", "one" })
  check_eq(term.screen.cursor_y, 3)
end)

case("inline_clear removes the app", function()
  local term = play({ inline = 3, inline_clear = true, draw = three() },
    { function() tui.quit() end })
  check_lines(term.screen, { "$ app" })
  check_eq(term.screen.cursor_y, 2)
end)

case("print goes above the app", function()
  local old = print
  local term = play({ inline = 3, draw = three() }, {
    function()
      print("one", 2, nil)
      print("two\nthree")
    end,
    function(screen)
      check_lines(screen, { "$ app", "one     2       nil", "two", "three", "row 1", "row 2", "row 3" })
      for i = 1, 10 do print("line " .. i) end
    end,
    function() tui.window.printAbove({ "red", "err", { 0, 1, 0 }, " ok" }, "end") end,
    function() tui.quit() end,
  })
  check(print == old, "print was not restored")
  local expected = { "$ app", "one     2       nil", "two", "three" }
  for i = 1, 10 do expected[#expected + 1] = "line " .. i end
  expected[#expected + 1] = "err ok  end"
  for i = 1, 3 do expected[#expected + 1] = "row " .. i end
  check_lines(term.screen, expected)
end)

case("lines that are too long wrap", function()
  for _, text in ipairs({ ("abcdefghij"):rep(5), ("\228\184\150"):rep(25), ("x"):rep(20),
    ("x"):rep(40) }) do
    local term = play({ inline = 3, draw = function(g) for y = 1, 3 do g.print(1, y, ("#"):rep(20)) end end },
      { function() print(text) end, function() tui.quit() end }, 20, 12)
    local lines = all_text(term.screen)
    local joined = table.concat(lines, ""):gsub(" ", "")
    check_eq(joined:match("^%$app(.-)#+$") or joined, text)
    for i = #lines - 2, #lines do check_eq(lines[i], ("#"):rep(20)) end
  end
end)

case("printed control characters do nothing", function()
  for _, payload in ipairs(support.PAYLOADS) do
    local term = play({ inline = 2, draw = three() },
      { function() print("a" .. payload .. "b") end, function() tui.quit() end }, 40, 10)
    local lines = all_text(term.screen)
    check_eq(lines[#lines], "row 2")
    check_eq(term.screen.alt_active, false)
  end
end)

case("what was printed last is not lost", function()
  local term = play({ inline = 2, draw = three(), quit = function() print("bye") end },
    { function() print("x") tui.quit() end })
  check_lines(term.screen, { "$ app", "x", "bye", "row 1", "row 2" })
  local code, err
  term, code, err = play({ inline = 2, draw = three() },
    { function() print("x") end, function() print("last words") error("boom") end })
  check_eq(code, 1)
  check(err:find("boom", 1, true), err)
  check_lines(term.screen, { "$ app", "x", "last words", "row 1", "row 2" })
  term = play({ inline = 2, draw = three() }, { function() return "signal" end })
  check_lines(term.screen, { "$ app", "row 1", "row 2" })
end)

case("the last frame is drawn after quit", function()
  local state = { text = " busy" }
  local term = play({ inline = 1, draw = three(state) },
    { function() state.text = " done" tui.quit() end })
  check_lines(term.screen, { "$ app", "row 1 done" })
end)

case("resizing", function()
  local sizes = { { 20, 4 }, { 20, 8 }, { 12, 8 }, { 30, 8 }, { 30, 2 }, { 30, 9 }, { 1, 1 },
    { 20, 8 } }
  local steps = {}
  for i = 1, #sizes do
    steps[#steps + 1] = function(screen, term)
      term.cols, term.rows = sizes[i][1], sizes[i][2]
      screen:resize(term.cols, term.rows)
      return "resize"
    end
  end
  steps[#steps + 1] = function() tui.quit() end
  local seen = {}
  local term = play({ inline = 3, draw = three(),
    resize = function(w, h) seen[#seen + 1] = w .. "x" .. h end }, steps)
  check_eq(table.concat(seen, " "), "20x3 20x3 12x3 30x3 30x2 30x3 1x1 20x3" and
    "12x3 30x3 30x2 30x3 1x1 20x3")
  local lines = all_text(term.screen)
  check_eq(lines[#lines], "row 3")
  check_eq(lines[#lines - 2], "row 1")
  local count = 0
  for i = 1, #lines do if lines[i] == "row 2" then count = count + 1 end end
  check_eq(count, 1, "copies of the app")
end)

case("the height can change", function()
  local term = play({ inline = 3, draw = three() }, {
    function() tui.window.setInlineHeight(5) end,
    function(screen)
      check_lines(screen, { "$ app", "row 1", "row 2", "row 3", "row 4", "row 5" })
      tui.window.setInlineHeight(1)
    end,
    function(screen)
      check_lines(screen, { "$ app", "row 1" })
      tui.window.setInlineHeight(1e6)
    end,
    function() check_eq(select(2, tui.window.getDimensions()), 8) tui.window.setInlineHeight(2) end,
    function() tui.quit() end,
  })
  local lines = all_text(term.screen)
  check_eq(lines[#lines], "row 2")
  check_error("rows from 1", function()
    play({ inline = 2, draw = three() }, {})
    error("rows from 1")
  end)
end)

case("the mouse uses the rows of the app", function()
  local seen = {}
  local function log(name)
    return function(x, y) seen[#seen + 1] = name .. x .. "," .. y end
  end
  play({ inline = 3, mouse = true, draw = three(), mousepressed = log("down "),
    mousereleased = log("up "), mousemoved = log("move "), wheelmoved = log("wheel ") }, {
    function() end,
    "\27[<0;2;1M", "\27[<0;2;1m", "\27[<64;1;1M",
    "\27[<0;2;2M", "\27[<32;3;8M", "\27[<0;3;1m",
    function() print("down by one") end,
    function() end,
    "\27[<0;2;5M", "\27[<0;2;5m",
    function() tui.quit() end,
  })
  check_eq(table.concat(seen, " "), "down 2,1 move 3,3 up 3,1 down 2,3 up 2,3")
end)

case("F3 is still a key", function()
  local keys = {}
  play({ inline = 3, mouse = true, draw = three(),
    keypressed = function(key, mods) keys[#keys + 1] = key .. tostring(mods.shift) end },
    { function() end, "\27[1;2R", "\27[R", "\27OR", function() tui.quit() end })
  check_eq(table.concat(keys, " "), "f3true f3false f3false")
end)

case("a failed write is repaired", function()
  for cut = 0, 60, 7 do
    local state = { text = "" }
    local term = play({ inline = 3, draw = three(state) }, {
      function(_, t)
        state.text = " new"
        if cut % 2 == 0 then print("note") end
        function t:fail(ptr, len, screen)
          self.fail = nil
          screen:feed(ptr, math.min(cut, len))
          return nil, "would block"
        end
      end,
      function() end,
      function() tui.quit() end,
    }, 20, 5)
    local lines = all_text(term.screen)
    check_eq(table.concat(lines, "|", #lines - 2), "row 1 new|row 2 new|row 3 new", "cut " .. cut)
  end
end)

case("images are placed relative to the app", function()
  local Protocol = require("cursed.kgp.protocol")
  local sequence = Protocol.place(7, 1, 3, 2, 4, 5, { relative = true, tmux_mode = false })
  check(sequence:find("^\27%[1B\27%[3G\27_G.-\27\\\r\27%[1A$"), "got " .. sequence:gsub("\27", "^"))
  sequence = Protocol.place(7, 1, 1, 1, 4, 5, { relative = true, tmux_mode = false })
  check(sequence:find("^\27%[1G\27_G.-\27\\\r$"), "got " .. sequence:gsub("\27", "^"))
  local function image_app(clear)
    local image
    return {
      inline = 4, inline_clear = clear,
      caps = { kgp = true, truecolor = true, blitter = "kgp" },
      load = function() image = tui.image.blank(4, 4):fill(255, 0, 0) end,
      draw = function(g) g.draw(image, { x = 2, y = 2, width = 3, height = 2 }) end,
    }
  end
  local term, code, err = play(image_app(false),
    { function() print("x") end, function() tui.quit() end })
  check_eq(code, 0, err)
  local out = term:output()
  check(out:find("a=p", 1, true), "the image was not placed")
  check(not out:find("d=A", 1, true), "deletes the images of others")
  check(not out:find("d=I", 1, true), "deletes its own image")
  term = play(image_app(true), { function() tui.quit() end })
  out = term:output()
  check(out:find("d=I", 1, true), "keeps its image")
  check(not out:find("d=A", 1, true), "deletes the images of others")
end)

case("random output and sizes", function()
  math.randomseed(7)
  local printed, steps = {}, {}
  local tick = { text = "" }
  for i = 1, 150 do
    steps[i] = function(screen, term)
      local what = math.random(4)
      if what == 1 then
        printed[#printed + 1] = "note " .. i
        print("note " .. i)
      elseif what == 2 then
        tick.text = " " .. i
      elseif what == 3 then
        term.cols, term.rows = math.random(12, 40), math.random(4, 12)
        screen:resize(term.cols, term.rows)
        return "resize"
      else
        tui.window.setInlineHeight(math.random(1, 4))
      end
    end
  end
  steps[#steps + 1] = function() tui.window.setInlineHeight(3) end
  steps[#steps + 1] = function() tui.quit() end
  local term = play({ inline = 3, draw = three(tick) }, steps)
  local lines = all_text(term.screen)
  check_eq(lines[#lines], "row 3" .. tick.text)
  local notes, rows = {}, 0
  for i = 1, #lines do
    if lines[i]:find("^note") then notes[#notes + 1] = lines[i] end
    if lines[i]:find("^row") then rows = rows + 1 end
  end
  check_eq(table.concat(notes, "|"), table.concat(printed, "|"), "the notes")
  check_eq(rows, 3, "rows of the app")
end)

case("wrong arguments", function()
  for _, value in ipairs({ 0, -1, 0 / 0, math.huge, "3", {} }) do
    check_error("inline must be", tui.run, { inline = value, draw = function() end })
  end
  check_error("inline_clear must be", tui.run, { inline_clear = 1, draw = function() end })
  check_error("while an inline app is running", tui.window.printAbove, "x")
  check_error("while an inline app is running", tui.window.setInlineHeight, 3)
  local _, _, err = play({ draw = function() end }, { function() tui.window.printAbove("x") end })
  check(err:find("while an inline app", 1, true), err)
  for needle, pieces in pairs({ ["unknown color"] = { "nocolor", "x" }, ["expected {"] = { "red" } }) do
    _, _, err = play({ inline = 2, draw = function() end },
      { function() tui.window.printAbove(pieces) end })
    check(err:find(needle, 1, true), err)
  end
  for _, rows in ipairs({ 0, 0 / 0, math.huge, "2" }) do
    _, _, err = play({ inline = 2, draw = function() end },
      { function() tui.window.setInlineHeight(rows) end })
    check(err:find("rows from 1", 1, true), err)
  end
end)

case("an unchanged frame writes nothing, and frames do not allocate", function()
  local written = 0
  local renderer = Renderer.new({ width = 40, height = 10, write_fn = function(_, len)
    written = written + len
    return len
  end })
  renderer:enter_inline()
  local n = 0
  local function draw(frame) frame.buffer:set_string(3, 1 + n % 10, "hello", 0, 0, 0) end
  renderer:draw(draw)
  written = 0
  renderer:draw(draw)
  check_eq(written, 0)
  local kb = support.allocated_kb(function()
    for i = 1, 2000 do
      n = i
      renderer:draw(draw)
    end
  end)
  check(kb < 32, "allocated " .. kb .. " KB")
  renderer:teardown()
end)

print("[PASS] tests/test_inline.lua (" .. checks .. " checks)")
