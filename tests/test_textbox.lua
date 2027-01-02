-- tui.textbox and pasted text.
package.path = "./?.lua;./?/init.lua;" .. package.path

local ffi = require("ffi")
local tui = require("cursed")
local Parser = require("cursed.input.parser")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error

local FRAME = 1 / 240
local CJK = "\228\184\173\230\150\135"
local REVERSE = tui.Style.REVERSE

local function paste(text) return "\27[200~" .. text .. "\27[201~" end

-- Draws widgets into a bare frame.
local function screen(width, height)
  local buffer = tui.Buffer.new(width, height)
  local frame = tui.Frame.new({ buffer = buffer, area = tui.Rect.new(1, 1, width, height) })
  return function(box, rect)
    buffer:clear()
    box:render(frame, rect or frame.area)
    local rows, cursor = {}, nil
    for y = 1, height do
      local parts = {}
      for x = 1, width do
        local c = buffer:get_cell(x, y)
        parts[x] = ffi.string(c.ch, c.ch_len)
        if bit.band(c.attrs, REVERSE) ~= 0 then cursor = (cursor or "") .. x .. "," .. y .. " " end
      end
      rows[y] = table.concat(parts)
    end
    return rows, cursor and cursor:sub(1, -2)
  end
end

local function press(box, keys, mods)
  for key in keys:gmatch("%S+") do
    local ctrl, alt, shift = false, false, false
    local name = key:gsub("^([cas]+)%-", function(list)
      ctrl, alt, shift = list:find("c") ~= nil, list:find("a") ~= nil, list:find("s") ~= nil
      return ""
    end)
    box:handle_key(name, mods or { ctrl = ctrl, alt = alt, shift = shift })
  end
end

local function at(box)
  local line, column = box:cursor()
  return line .. ":" .. column
end

local tests = {}

-- Pasting -----------------------------------------------------------------------------------

local function events_of(chunks)
  local parser, all = Parser.new(), {}
  for i = 1, #chunks do
    local events = {}
    parser:feed(chunks[i], nil, events)
    for j = 1, #events do
      local event = events[j]
      all[#all + 1] = event.type == "paste" and "<" .. event.text .. ">" or event.key
    end
  end
  return table.concat(all, " "), parser
end

tests["a_paste_is_one_event"] = function()
  check_eq(events_of({ "a" .. paste("hello\rworld\r\nx\n\ty") .. "b" }), "a <hello\nworld\nx\n\ty> b")
  check_eq(events_of({ paste("") .. paste("2") }), "<2>")
  check_eq(events_of({ paste(CJK) }), "<" .. CJK .. ">")
  check_eq(events_of({ paste("\27[A\27]0;t\7\3\127\155\194\155ok\255") }), "<[A]0;tok>",
    "control characters")
  check_eq(events_of({ paste("\27\27[201\27[20") }), "<[201[20>", "almost the end")
  check_eq(events_of({ "\27[201~a" }), "a", "an end without a start")
  check_eq(events_of({ paste("\27[200~in") .. "q" }), "<[200~in> q")
end

tests["a_paste_may_arrive_in_pieces"] = function()
  local text = "x" .. paste("one\r\ntwo " .. CJK .. "\27[2") .. "y"
  local whole = events_of({ text })
  for size = 1, 9 do
    local chunks = {}
    for i = 1, #text, size do chunks[#chunks + 1] = text:sub(i, i + size - 1) end
    check_eq(events_of(chunks), whole, "pieces of " .. size)
  end
end

tests["a_huge_paste_is_cut_off"] = function()
  local parser, events = Parser.new(), {}
  parser:feed("\27[200~", nil, events)
  local chunk = ("\195\169"):rep(524288)
  for _ = 1, 17 do parser:feed(chunk, nil, events) end
  parser:feed("\27[201~k", nil, events)
  check_eq(events[1].type, "paste")
  check_eq(#events[1].text, Parser.MAX_PASTE)
  check_eq(events[2].key, "k")
  check(parser._paste_cap <= 65536, "the buffer is given back")
end

tests["a_paste_without_an_end_does_not_block_the_keys"] = function()
  local _, parser = events_of({ "\27[200~lost" })
  check_eq(parser:has_pending_paste(), true)
  check_eq(parser:has_pending_esc(), false)
  local events = {}
  check_eq(parser:flush_paste(events), 1)
  check_eq(events[1].text, "lost")
  parser:feed("z\27[201~", nil, events)
  check_eq(events[2].key, "z")
  check_eq(#events, 2)

  -- The session does that after two seconds without input.
  local Session = require("cursed.session")
  local pasted, keys = {}, {}
  local script = { "\27[200~half", false, false, "k" }
  local polls = 0
  local session = Session.new({
    draw = function() end,
    pasted = function(text) pasted[#pasted + 1] = text end,
    keypressed = function(key) keys[#keys + 1] = key end,
    terminal = {
      get_size = function() return 5, 20, 0, 0 end,
      poll_events = function()
        polls = polls + 1
        if script[polls] then return "input", script[polls] end
      end,
    },
    write_fn = function(_, len) return len end,
    caps = support.CAPS,
  })
  session:start()
  session:step(0)
  session:step(1)
  session:step(2)
  check_eq(#pasted, 0)
  session:step(3.1)
  session:step(3.2)
  session:close()
  check_eq(table.concat(pasted), "half")
  check_eq(table.concat(keys), "k")
end

local function play(callbacks, script)
  local names = { "draw", "pasted", "keypressed", "textinput" }
  for i = 1, #names do tui[names[i]] = callbacks[names[i]] end
  local steps = {}
  for i = 1, #script do
    if script[i] then steps[#steps + 1] = script[i] end
    steps[#steps + 1] = function() tui.sleep(FRAME * 1.2) end
  end
  steps[#steps + 1] = function() tui.event.quit() end
  local term = support.fake_terminal(steps, 30, 8)
  local code, err = tui.run({ terminal = term, exit = false, caps = support.CAPS,
    target_fps = 1 / FRAME, ctrl_c_quits = callbacks.ctrl_c_quits })
  for i = 1, #names do tui[names[i]] = nil end
  support.check_restored(term, "textbox")
  if code ~= 0 then error(tostring(err), 2) end
  return term:output()
end

tests["a_paste_goes_to_the_widget_or_the_app"] = function()
  local one, two, list = tui.textbox(), tui.textbox({ multiline = true }), tui.list({ "a", "b" })
  local modal = tui.modal({ width = 10, height = 3 })
  local pasted, changes, keys = {}, {}, {}
  function one.changed(_, text) changes[#changes + 1] = text end
  local out = play({
    draw = function()
      tui.graphics.draw(one, 1, 1, 20, 1)
      tui.graphics.draw(two, 1, 2, 20, 3)
      tui.graphics.draw(list, 1, 5, 20, 2)
      tui.graphics.modal(modal, function() end)
    end,
    pasted = function(text) pasted[#pasted + 1] = text end,
    keypressed = function(key) keys[#keys + 1] = key end,
  }, { false, paste("a\rb"), "\t", paste("c\rd"), "\t", paste("e\rf"), function() modal:open() end,
    paste("never") })
  check_eq(one:text(), "a b")
  check_eq(two:text(), "c\nd")
  check_eq(table.concat(pasted, "|"), "e\nf")
  check_eq(table.concat(changes, "|"), "a b", "one change for a paste")
  check_eq(#keys, 0)
  check(out:find("\27[?2004h", 1, true), "pastes are marked")
end

tests["apps_without_pasted_get_keys"] = function()
  local keys, texts = {}, {}
  play({
    draw = function() end,
    keypressed = function(key) keys[#keys + 1] = key end,
    textinput = function(text) texts[#texts + 1] = text end,
  }, { false, paste("aB \r\195\169\t") })
  check_eq(table.concat(keys, "|"), "a|b|space|return|\195\169|tab")
  check_eq(table.concat(texts, "|"), "a|B| |\195\169")
end

tests["other_widgets_take_pastes"] = function()
  local repl = tui.repl({})
  repl:set_input("ab"):handle_key("left")
  check_eq(repl:handle_paste("1\n2\27[31m"), true)
  check_eq(repl:input(), "a1 2[31mb")
  repl:handle_paste(("x"):rep(1e6))
  check(#repl:input() <= 65536)
  local term = tui.terminal({ cmd = "sh", auto_start = false })
  local written = {}
  function term:write(text) written[#written + 1] = text return true end
  term:handle_paste("a\nb\27[201~c")
  term:feed("\27[?2004h")
  term:handle_paste("a\nb\27[201~c")
  check_eq(written[1], "a\rb[201~c")
  check_eq(written[2], "\27[200~a\rb[201~c\27[201~", "the text cannot end the paste")
end

-- Typing ------------------------------------------------------------------------------------

tests["typing_and_deleting"] = function()
  local box = tui.textbox("ab")
  check_eq(at(box), "1:3")
  press(box, "c left left X")
  check_eq(box:text(), "aXbc")
  press(box, "backspace delete")
  check_eq(box:text(), "ac")
  press(box, "home backspace end delete")
  check_eq(box:text(), "ac")
  for _, key in ipairs({ "\228\184\173", "e", "\204\129", "\240\159\152\128" }) do box:handle_key(key) end
  check_eq(box:length(), 6)
  check_eq(at(box), "1:7")
  press(box, "backspace backspace")
  check_eq(box:text(), "ac\228\184\173", "marks are deleted with their letter")
  for _, bad in ipairs({ "f1", "\7", "\155", "\255", "", "insert", "esc", "tab" }) do
    check_eq(box:handle_key(bad), false, "unused key")
  end
  check_eq(box:handle_key(nil), false)
  check_eq(box:handle_key("a", { super = true }), false)
  check_eq(box:handle_key("a", { alt = true }), false)
  check_eq(box:text(), "ac\228\184\173")
end

tests["moving_by_words_and_lines"] = function()
  local box = tui.textbox({ multiline = true, text = "one two_3, four\n\nlast" })
  press(box, "c-home c-right") check_eq(at(box), "1:4")
  press(box, "a-right") check_eq(at(box), "1:10")
  press(box, "c-right") check_eq(at(box), "1:11")
  press(box, "c-left c-left") check_eq(at(box), "1:5")
  press(box, "end right right") check_eq(at(box), "3:1")
  press(box, "left left") check_eq(at(box), "1:16")
  press(box, "down down") check_eq(at(box), "3:5", "the column is remembered")
  press(box, "up up") check_eq(at(box), "1:16")
  press(box, "up") check_eq(at(box), "1:1")
  press(box, "c-end down") check_eq(at(box), "3:5")
  press(box, "c-w") check_eq(box:text(), "one two_3, four\n\n")
  press(box, "up up c-e c-backspace c-u") check_eq(box:text(), "\n\n")
  press(box, "c-delete") check_eq(box:text(), "\n")
  local single = tui.textbox("ab")
  check_eq(single:handle_key("up"), false, "the app can use the arrows")
  check_eq(select(2, single:handle_key("enter")), true)
  check_eq(select(2, single:handle_key("return")), true)
  check_eq(select(2, box:handle_key("enter", { ctrl = true })), true)
  check_eq(select(2, box:handle_key("enter")), nil)
  check_eq(box:text(), "\n\n")
end

tests["selecting"] = function()
  local box = tui.textbox({ multiline = true, text = "abc\ndef" })
  check_eq(box:selected_text(), nil)
  press(box, "s-left s-left") check_eq(box:selected_text(), "ef")
  press(box, "s-up") check_eq(box:selected_text(), "bc\ndef")
  press(box, "left") check_eq(at(box), "1:2")
  press(box, "s-down right") check_eq(at(box), "2:2", "right goes to the end of the selection")
  press(box, "cs-home x") check_eq(box:text(), "xef")
  press(box, "c-a") check_eq(box:selected_text(), "xef")
  press(box, "enter") check_eq(box:text(), "\n")
  box:set_text("abc"):set_cursor(1, 2)
  press(box, "s-end delete") check_eq(box:text(), "a")
  box:set_text("abc"):select_all():insert("z") check_eq(box:text(), "z")
end

tests["copy_cut_and_paste"] = function()
  local box, secret = tui.textbox("hello"), tui.textbox({ text = "secret", password = true })
  check_eq(box:copy(), false)
  press(box, "c-a c-x") check_eq(box:text(), "")
  press(box, "c-v c-v") check_eq(box:text(), "hellohello")
  press(secret, "c-a c-c c-x")
  check_eq(secret:text(), "secret", "a password is not cut")
  press(secret, "c-v") check_eq(secret:text(), "hello", "and was not copied")
  local out = play({ draw = function() tui.graphics.draw(box, 1, 1, 9, 1) end, ctrl_c_quits = false },
    { false, "\1", "\3" })
  check(out:find("\27]52;c;aGVsbG9oZWxsbw==\27\\", 1, true), "the terminal gets a copy")
end

tests["undo_and_redo"] = function()
  local box = tui.textbox({ multiline = true })
  for char in ("one two"):gmatch(".") do box:handle_key(char) end
  press(box, "c-z") check_eq(box:text(), "one", "a word at a time")
  press(box, "c-z") check_eq(box:text(), "")
  check_eq(box:undo(), false)
  press(box, "c-y") check_eq(box:text(), "one")
  press(box, "cs-z") check_eq(box:text(), "one two")
  check_eq(box:redo(), false)
  press(box, "c-a") box:handle_paste("x\ny\nz")
  press(box, "up backspace") check_eq(box:text(), "x\n\nz")
  press(box, "c-z c-z") check_eq(box:text(), "one two")
  check_eq(box:selected_text(), "one two", "the selection comes back")
  press(box, "c-y c-y") check_eq(box:text(), "x\n\nz")
  press(box, "c-z q") check_eq(box:redo(), false, "typing ends redo")
  box:set_text("new") check_eq(box:undo(), false)
end

tests["limits"] = function()
  local box = tui.textbox({ max_length = 3, text = "abcdef" })
  check_eq(box:text(), "abc")
  press(box, "d") check_eq(box:text(), "abc")
  box:select_all():insert(CJK .. "\240\159\152\128x") check_eq(box:text(), CJK .. "\240\159\152\128")
  press(box, "backspace") box:handle_paste("xyz") check_eq(box:text(), CJK .. "x")
  check_eq(tui.textbox({ max_length = 0, text = "a" }):text(), "")
  local fixed = tui.textbox({ text = "abc", read_only = true })
  press(fixed, "x backspace c-a c-x c-k c-z") check_eq(fixed:text(), "abc")
  check_eq(fixed:handle_paste("x"), false)
  check_eq(fixed:set_read_only(false):is_read_only(), false)
  check_eq(tui.textbox("a\nb\27[1m\0"):text(), "a b[1m")
  check_eq(tui.textbox({ multiline = true, text = "a\r\nb\rc" }):text(), "a\nb\nc")
  check_eq(tui.textbox({ text = "a", multiline = true }):line_count(), 1)
  for _, bad in ipairs({ { max_length = -1 }, { nope = 1 }, { multiline = 1 }, { text = {} },
    { multiline = true, password = true }, { style = "nope" } }) do
    check_error("tui.textbox", tui.textbox, bad)
  end
end

-- Drawing -----------------------------------------------------------------------------------

tests["a_line_scrolls_sideways"] = function()
  local draw = screen(5, 1)
  local box = tui.textbox("abcdefgh"):set_focused(true)
  local rows, cursor = draw(box)
  check_eq(rows[1], "efgh ") check_eq(cursor, "5,1")
  press(box, "left left left left") rows, cursor = draw(box)
  check_eq(rows[1], "efgh ") check_eq(cursor, "1,1")
  press(box, "left") rows, cursor = draw(box)
  check_eq(rows[1], "defgh") check_eq(cursor, "1,1")
  press(box, "home") check_eq(draw(box)[1], "abcde")
  box:set_text(CJK .. CJK) rows, cursor = draw(box)
  check_eq(rows[1], CJK .. " ") check_eq(cursor, "5,1")
  press(box, "left left left") rows, cursor = draw(box)
  check_eq(rows[1]:gsub("%s+$", ""), CJK:sub(4, 6) .. CJK:sub(1, 3)) check_eq(cursor, "1,1")
  box:set_focused(false) check_eq(select(2, draw(box)), nil)
end

tests["long_lines_wrap"] = function()
  local draw = screen(7, 4)
  local box = tui.textbox({ multiline = true, text = "one two three\nabcdefghij" }):set_focused(true)
  box:set_cursor(1, 1)
  local rows = draw(box)
  check_eq(table.concat(rows, "|"), "one    |two    |three  |abcdef ")
  press(box, "down") check_eq(at(box), "1:5")
  press(box, "end") check_eq(at(box), "1:8", "before the space at the end of the row")
  press(box, "down down down")
  rows = draw(box)
  check_eq(table.concat(rows, "|"), "two    |three  |abcdef |ghij   ")
  press(box, "up up up up") check_eq(draw(box)[1], "one    ")
  local plain = tui.textbox({ multiline = true, wrap = false, text = "one two three\nabc" })
  check_eq(table.concat(draw(plain), "|"), "one two|abc    |       |       ")
  plain:set_cursor(1, 14)
  check_eq(table.concat(draw(plain), "|"), " three |       |       |       ")
end

tests["passwords_and_placeholders"] = function()
  local draw = screen(8, 1)
  local box = tui.textbox({ password = true, placeholder = "secret?" })
  check_eq(draw(box)[1], "secret? ")
  box:set_text("a" .. CJK):set_focused(true)
  local rows, cursor = draw(box)
  check_eq(rows[1], ("\226\128\162"):rep(3) .. "     ") check_eq(cursor, "4,1")
  box:handle_mouse(2, 1, "left") check_eq(at(box), "1:2")
  box:handle_key("left", { ctrl = true }) check_eq(at(box), "1:1", "words are not given away")
  box:set_text(("x"):rep(20)) check_eq(draw(box)[1], ("\226\128\162"):rep(7) .. " ")
end

tests["selections_are_shown"] = function()
  local draw = screen(6, 3)
  local box = tui.textbox({ multiline = true, text = "ab\n\ncd", selection_style = { bg = "blue" } })
  box:select_all()
  draw(box)
  local buffer = tui.Buffer.new(6, 3)
  box:render(tui.Frame.new({ buffer = buffer, area = tui.Rect.new(1, 1, 6, 3) }), tui.Rect.new(1, 1, 6, 3))
  local map = {}
  for y = 1, 3 do for x = 1, 4 do
    map[#map + 1] = buffer:get_cell(x, y).bg ~= 0 and "#" or "."
  end end
  check_eq(table.concat(map), "###.#...##..")
end

tests["the_mouse_places_the_cursor"] = function()
  local draw = screen(12, 5)
  local box = tui.textbox({ multiline = true, title = "T", text = "one two\n" .. CJK .. "\n3\n4\n5\n6" })
  box:set_cursor(1, 1)
  draw(box)
  box:handle_mouse(4, 2, "left") check_eq(at(box), "1:3")
  box:handle_drag(4, 3) check_eq(box:selected_text(), "e two\n" .. CJK:sub(1, 3))
  box:handle_mouse(11, 3, 1) check_eq(at(box), "2:3") check_eq(box:selected_text(), nil)
  box:handle_mouse(7, 2, "left") box:handle_mouse(7, 2, "left") check_eq(box:selected_text(), "two")
  box:handle_mouse(7, 2, "left") check_eq(box:selected_text(), "one two")
  check_eq(box:handle_mouse(4, 2, "right"), false)
  box:handle_mouse(3, 4, "left")
  for _ = 1, 9 do box:handle_drag(3, 9) draw(box) end
  check_eq(box:selected_text(), "\n4\n5\n6", "dragging below the box scrolls")
  check_eq(box:handle_wheel(0, 1), true)
  check(draw(box)[2]:find("one two", 1, true), "the wheel moves away from the cursor")
  check_eq(box:handle_wheel(0, 1), false)
  check_eq(box:handle_wheel(0, -1), true)
  check(draw(box)[4]:find("6", 1, true), "up to the last line")
  check_eq(box:handle_wheel(0, -1), false)
  check_eq(box:handle_drag(0 / 0, 1), false)
  check_eq(box:handle_mouse(0 / 0, 1), false)
  check_eq(box:handle_wheel(0, 0 / 0), false)
end

tests["the_gui_runs_a_form"] = function()
  local name, notes, done = tui.textbox(), tui.textbox({ multiline = true }), nil
  function name.activated(self) done = self:text() end
  play({ draw = function()
    tui.graphics.draw(name, 1, 1, 10, 1)
    tui.graphics.draw(notes, tui.panel({ x = 1, y = 2, width = 20, height = 5 }, "Notes"))
  end }, { false, "Bo b\r", "\27[<0;5;4M\27[<0;5;4m", "hi\rthere", "\27[D\27[1;2D" })
  check_eq(done, "Bo b")
  check_eq(notes:text(), "hi\nthere")
  check_eq(notes:selected_text(), "r")
end

-- Robustness --------------------------------------------------------------------------------

-- Compares random edits with the same edits of a plain string.
tests["random_edits_match_a_plain_string"] = function()
  math.randomseed(7)
  local pieces = { "a", "bc ", "\n", "\228\184\173", "e\204\129", "\t", "x\ny\n\nz", "  ", "word, " }
  local moves = { "left", "right", "up", "down", "home", "end", "pageup", "pagedown" }
  for round = 1, 12 do
    local width, height = math.random(1, 12), math.random(1, 6)
    local draw = screen(width, height)
    local box = tui.textbox({ multiline = true, wrap = round % 3 ~= 0 }):set_focused(true)
    local history = { "" }
    for step = 1, 250 do
      local pick = math.random(10)
      local before, selected = box:text(), box:selected_text()
      if pick <= 4 then
        local piece = pieces[math.random(#pieces)]
        box:insert(piece)
        check_eq(#box:text(), #before - #(selected or "") + #piece, "inserted")
      elseif pick == 5 then press(box, "backspace")
      elseif pick == 6 then press(box, "c-delete")
      elseif pick == 7 then
        box:handle_mouse(math.random(-1, width + 2), math.random(-1, height + 2), "left")
      elseif pick == 8 then box:handle_wheel(0, math.random(-1, 1))
      else
        box:handle_key(moves[math.random(#moves)], { shift = math.random(2) == 1,
          ctrl = math.random(3) == 1 })
      end
      local text = box:text()
      if text ~= history[#history] then history[#history + 1] = text end
      check_eq(box:length(), select(2, text:gsub("[^\128-\191]", "")), "length")
      check_eq(box:line_count(), select(2, text:gsub("\n", "")) + 1, "lines")
      local _, cursor = draw(box)
      if pick <= 6 then check(cursor, "the cursor is in view") end
    end
    while box:undo() do end
    check_eq(box:text(), "", "everything can be undone")
    while box:redo() do end
    check_eq(box:text(), history[#history], "and done again")
  end
end

tests["any_size_can_be_drawn"] = function()
  local text = "some words " .. CJK .. "\ttab\n\n" .. ("long"):rep(20) .. "\n" .. CJK:rep(9)
  for _, options in ipairs({ { multiline = true }, { multiline = true, wrap = false }, {},
    { password = true }, { multiline = true, title = "T" } }) do
    options.text = text
    local box = tui.textbox(options):set_focused(true):select_all()
    for width = 0, 9 do
      for height = 0, 4 do
        local draw = screen(math.max(width, 1), math.max(height, 1))
        for x = -2, 3 do draw(box, { x = x, y = x, width = width, height = height }) end
        press(box, "up s-down pageup left")
      end
    end
  end
end

tests["a_large_text_is_fast"] = function()
  local box = tui.textbox({ multiline = true }):set_focused(true)
  local lines = {}
  for i = 1, 200000 do lines[i] = "line " .. i .. " with some words in it" end
  local draw = screen(20, 10)
  local start = os.clock()
  box:handle_paste(table.concat(lines, "\n"))
  check_eq(box:line_count(), 200000)
  draw(box)
  for _ = 1, 200 do
    press(box, "x up")
    draw(box)
  end
  box:handle_paste(("one line "):rep(20000))
  draw(box)
  press(box, "up up down c-home c-end")
  draw(box)
  check(os.clock() - start < 5, "took " .. os.clock() - start .. " seconds")
end

tests["drawing_does_not_allocate"] = function()
  local box = tui.textbox({ multiline = true, title = "Notes",
    text = ("words and " .. CJK .. " more\n"):rep(50) }):set_focused(true)
  press(box, "s-up s-up")
  local buffer = tui.Buffer.new(40, 12)
  local frame = tui.Frame.new({ buffer = buffer, area = tui.Rect.new(1, 1, 40, 12) })
  local kb = support.allocated_kb(function()
    for _ = 1, 3000 do box:render(frame, frame.area) end
  end)
  check(kb < 32, "allocated " .. kb .. " KB")
end

support.run_tests("tests/test_textbox.lua", tests)
return true
