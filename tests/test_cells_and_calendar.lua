-- Marked rows of lists, cells and columns of tables, and the calendar.
package.path = "./?.lua;./?/init.lua;" .. package.path

local ffi = require("ffi")
local bit = require("bit")
local tui = require("cursed")
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Cell = require("cursed.core.cell")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local draw_ok = support.draw_ok

local REVERSE, UNDERLINE = Cell.ATTR_REVERSE, Cell.ATTR_UNDERLINE
local SHIFT, CTRL = { shift = true }, { ctrl = true }

local tests = {}

-- Draws a widget. Returns its rows without spaces at the end, and a map of an attribute.
local function draw(widget, width, height, attr, rect)
  local buffer = Buffer.new(width, height)
  widget:render(Frame.new({ buffer = buffer }),
    rect or { x = 1, y = 1, width = width, height = height })
  local lines, map = {}, {}
  for y = 1, height do
    local text, marks = {}, {}
    for x = 1, width do
      local c = buffer:get_cell(x, y)
      text[x] = ffi.string(c.ch, c.ch_len)
      marks[x] = bit.band(c.attrs, attr or REVERSE) ~= 0 and "#" or "."
    end
    lines[y] = table.concat(text):gsub(" +$", "")
    map[y] = table.concat(marks)
  end
  return lines, map, buffer
end

local function press(widget, keys, mods)
  for key in keys:gmatch("%S+") do widget:handle_key(key, mods) end
end

local function rows(list) return table.concat((list:marked()), ",") end

-- Lists --------------------------------------------------------------------------------------

local function fruit(opts)
  opts = opts or {}
  opts.items, opts.multi_select = { "apple", "banana", "cherry", "date", "elder" }, true
  return tui.list(opts)
end

tests["list: marks are drawn"] = function()
  local list = fruit({ marked = { 2 }, selected = 1, marked_style = { attrs = "underline" } })
  local lines, map = draw(list, 12, 5)
  check_eq(lines[1], "[ ] apple")
  check_eq(lines[2], "[x] banana")
  check_eq(map[1], "#########...")
  check_eq(map[2], "............")
  _, map = draw(list, 12, 5, UNDERLINE)
  check_eq(map[2], "##########..", "marked_style")
  list = fruit({ marked = { 1 }, marked_symbol = "\226\151\143", unmarked_symbol = "\226\151\139 ",
    highlight_symbol = "> ", selected = 2 })
  lines = draw(list, 12, 3)
  check_eq(lines[1], "  \226\151\143 apple", "the wider symbol makes the room")
  check_eq(lines[2], "> \226\151\139 banana")
  for width = 0, 8 do
    for height = 0, 2 do draw(list, width + 1, height + 1, nil,
      { x = 1, y = 1, width = width, height = height }) end
  end
end

tests["list: marks with keys"] = function()
  local list = fruit()
  draw(list, 12, 5)
  check_eq(list:handle_key(" ", {}), false, "no row yet")
  press(list, "down space")
  check_eq(rows(list), "1")
  press(list, "down down space")
  check_eq(rows(list), "1,3")
  press(list, "space")
  check_eq(rows(list), "1")
  press(list, "home")
  press(list, "down down down", SHIFT)
  check_eq(rows(list), "1,2,3,4", "Shift marks what it passes")
  press(list, "up up", SHIFT)
  check_eq(rows(list), "1,2", "going back unmarks")
  press(list, "down")
  press(list, "end", SHIFT)
  check_eq(rows(list), "1,2,3,4,5", "a new start")
  press(list, "a", CTRL)
  check_eq(rows(list), "", "all rows were marked, so now none")
  press(list, "a", CTRL)
  check_eq(list:marked_count(), 5)
  check_eq(list:handle_key("x", {}), false)
  local _, activated = list:handle_key("enter", {})
  check_eq(activated, 5, "enter still activates")
end

tests["list: marks with the mouse"] = function()
  local list = fruit({ highlight_symbol = "> ", title = "Fruit", border = true })
  draw(list, 20, 7)
  -- Border, two columns for the symbol of the selected row, then the marks.
  for x, expected in pairs({ [3] = "", [4] = "2", [7] = "2", [8] = "" }) do
    list:mark_all(false)
    check(list:handle_mouse(x, 3, "left"))
    check_eq(rows(list), expected, "column " .. x)
    check_eq((list:selected()), 2)
  end
  check_eq(list:handle_mouse(4, 1, "left"), false, "the border")
  check_eq(list:handle_mouse(4, 3, "right"), false)
  check_eq(list:handle_mouse(0 / 0, 3, "left"), false)
end

tests["list: mark methods"] = function()
  local list = fruit({ marked = { 2, 4 } })
  local numbers, items = list:marked()
  check_eq(table.concat(numbers, ","), "2,4")
  check_eq(table.concat(items, ","), "banana,date")
  check(list:is_marked(2) and not list:is_marked(1) and not list:is_marked(99))
  check(list:mark(1):mark(2, false) == list)
  check_eq(rows(list), "1,4")
  list:mark(1)
  check_eq(list:marked_count(), 2, "twice counts once")
  check_error("from 1 to 5", list.mark, list, 6)
  check_error("from 1 to 5", list.mark, list, 1.5)
  list:set_items({ "x" })
  check_eq(list:marked_count(), 0, "new items have no marks")
  check_eq(list:mark_all():marked_count(), 1)
  check_error("no row 9", fruit, { marked = { 9 } })
  check_error("needs multi_select", tui.list, { items = { "a" }, marked = { 1 } })
  local plain = tui.list({ "a" })
  check_error("without multi_select", plain.mark, plain, 1)
  check_error("without multi_select", plain.mark_all, plain)
  check(plain:marked_count() == 0 and #plain:marked() == 0 and not plain:is_marked(1))
  plain:set_items({ "b" })
  check_eq(plain:handle_key(" ", {}), false)
  check_eq(draw(plain, 5, 1)[1], "b", "no symbols")
  local empty = tui.list({ multi_select = true })
  draw(empty, 5, 2)
  press(empty, "down space a")
  press(empty, "a down", CTRL)
  press(empty, "down", SHIFT)
  check_eq(empty:marked_count(), 0)
end

-- Random keys against a plain model of the marks.
tests["list: random input keeps the count right"] = function()
  math.randomseed(11)
  local list = fruit()
  draw(list, 12, 3)
  local keys = { "up", "down", "home", "end", "space", "a", "pagedown" }
  for _ = 1, 3000 do
    if math.random(6) == 1 then
      list:handle_mouse(math.random(0, 12), math.random(0, 4), "left")
    else
      list:handle_key(keys[math.random(#keys)], ({ {}, SHIFT, CTRL })[math.random(3)])
    end
    check_eq(list:marked_count(), #list:marked())
  end
end

-- Tables ------------------------------------------------------------------------------------

local function sheet(opts)
  opts.header = { "a", "b", "c" }
  opts.rows = { { "1", "2", "3" }, { "4", "", "6" }, { "7", "8" } }
  opts.widths = { 3, 3, 3 }
  return tui.table(opts)
end

tests["table: cells"] = function()
  local cells = sheet({ selection = "cell" })
  local lines, map = draw(cells, 12, 4)
  check_eq(lines[1], "a   b   c")
  check_eq(lines[2], "1   2   3")
  check_eq(map[2], "............", "nothing is selected")
  check_eq(cells:selected_cell(), nil)
  press(cells, "down")
  local row, column, cell = cells:selected_cell()
  check(row == 1 and column == 1 and cell == "1")
  press(cells, "down right")
  lines, map = draw(cells, 12, 4)
  check_eq(map[3], "....###.....", "an empty cell is visible")
  check_eq(map[2] .. map[4], ("."):rep(24))
  press(cells, "right right right down")
  row, column, cell = cells:selected_cell()
  check(row == 3 and column == 3 and cell == nil, "a row that is too short")
  press(cells, "home")
  check_eq(select(2, cells:selected_cell()), 1)
  press(cells, "end")
  check_eq(select(2, cells:selected_cell()), 3)
  press(cells, "home", CTRL)
  row, column = cells:selected_cell()
  check(row == 1 and column == 3, "Ctrl+Home goes to the first row")
  press(cells, "left end", CTRL)
  check_eq((cells:selected_cell()), 3)
  local used, a, b = cells:handle_key("enter", {})
  check(used and a == 3 and b == 3, "enter")
  check_eq(cells:handle_key("x", {}), false)
  check_eq(cells:handle_key("left", { alt = true }), false)
  check_eq(cells:select_cell(99, 99), cells)
  row, column = cells:selected_cell()
  check(row == 3 and column == 3, "limited")
  cells:select_cell()
  check_eq(cells:selected_cell(), nil)
  check_error("from 1", cells.select_cell, cells, 0, 1)
  press(cells, "left")
  row, column = cells:selected_cell()
  check(row == 1 and column == 1)
end

tests["table: styles of the row and the column"] = function()
  local cells = sheet({ selection = "cell", selected = 2, selected_column = 2,
    highlight_style = {}, row_highlight_style = { attrs = "reverse" },
    column_highlight_style = { attrs = "underline" } })
  local _, map = draw(cells, 12, 4)
  check_eq(table.concat(map, "|"), ("............|............|###.....###.|............"))
  _, map = draw(cells, 12, 4, UNDERLINE)
  check_eq(table.concat(map, "|"), ("............|....###.....|............|....###....."))
end

tests["table: columns"] = function()
  local columns = sheet({ selection = "column", selected_column = 2 })
  local _, map = draw(columns, 12, 3)
  check_eq(table.concat(map, "|"), "....###.....|....###.....|....###.....", "the header too")
  local row, column = columns:selected_cell()
  check(row == nil and column == 2)
  press(columns, "down down down")
  check_eq(draw(columns, 12, 3)[3], "7   8", "down scrolls")
  press(columns, "up")
  check_eq(draw(columns, 12, 3)[2], "1   2   3")
  local used, a, b = columns:handle_key("enter", {})
  check(used and a == nil and b == 2)
  check(columns:handle_mouse(9, 1, "left"), "the header can be clicked")
  check_eq(select(2, columns:selected_cell()), 3)
  check_eq(columns:handle_mouse(9, 4, "left"), false, "below")
end

tests["table: the mouse"] = function()
  local cells = sheet({ selection = "cell", border = true })
  draw(cells, 16, 6)
  check(cells:handle_mouse(7, 4, "left"))
  local row, column = cells:selected_cell()
  check(row == 2 and column == 2)
  local used, a, b = cells:handle_mouse(7, 4, "left")
  check(used and a == 2 and b == 2, "a second click activates")
  check_eq(cells:column_at(2), 1)
  check_eq(cells:column_at(5), 1, "the space after a column")
  check_eq(cells:column_at(6), 2)
  check_eq(cells:column_at(1), nil)
  check_eq(cells:column_at(15), nil)
  check_eq(cells:handle_mouse(7, 2, "left"), false, "the header")
  check_eq(cells:handle_mouse(1, 3, "left"), false, "the border")
  check_eq(cells:handle_mouse(7, 0 / 0, "left"), false)
  check_eq(sheet({ selection = "cell" }):handle_mouse(1, 2, "left"), false, "not drawn yet")
end

tests["table: options and small sizes"] = function()
  check_error("unknown selection: nope", tui.table, { selection = "nope" })
  check_error('needs selection = "cell"', tui.table, { selected_column = 1 })
  check_error('need selection = "cell"', tui.table, { selection = "column", row_highlight_style = {} })
  check_error("no selected row", tui.table, { selection = "column", selected = 1 })
  local plain = sheet({ selected = 1 })
  check_error("needs a table", plain.select_cell, plain, 1, 1)
  local row, column = plain:selected_cell()
  check(row == 1 and column == nil)
  check_eq(plain:handle_key("left", {}), false, "rows do not use left and right")
  for _, selection in ipairs({ "cell", "column" }) do
    local full, empty = sheet({ selection = selection, selected_column = 9 }),
      tui.table({ selection = selection })
    for _, widget in ipairs({ full, empty }) do
      for width = 0, 12, 3 do
        for height = 0, 4 do
          draw(widget, 13, 5, nil, { x = 1, y = 1, width = width, height = height })
          press(widget, "left right up down home end pageup pagedown enter")
          widget:handle_mouse(1, 2, "left")
          widget:handle_wheel(0, 1)
        end
      end
    end
    press(full, "end")
    check_eq(select(2, full:selected_cell()), 3)
    full:set_rows({})
    draw(full, 12, 3)
    check_eq((full:selected_cell()), nil, "no rows are left")
  end
end

-- The calendar ------------------------------------------------------------------------------

tests["calendar: a month"] = function()
  local calendar = tui.calendar({ selected = "2027-02-10" })
  local lines, map = draw(calendar, 20, 8)
  check_eq(table.concat(lines, "\n"), table.concat({
    "<  February 2027   >",
    "Mo Tu We Th Fr Sa Su",
    " 1  2  3  4  5  6  7",
    " 8  9 10 11 12 13 14",
    "15 16 17 18 19 20 21",
    "22 23 24 25 26 27 28",
    " 1  2  3  4  5  6  7",
    " 8  9 10 11 12 13 14",
  }, "\n"))
  check_eq(map[4], "......##............")
  calendar = tui.calendar({ month = "2027-01", week_start = "sunday", week_numbers = true })
  lines = draw(calendar, 23, 8)
  check_eq(lines[2], "   Su Mo Tu We Th Fr Sa")
  check_eq(lines[3], "53 27 28 29 30 31  1  2")
  check_eq(lines[4], " 1  3  4  5  6  7  8  9")
end

-- Every month of 30 years, against the C library.
tests["calendar: the right days and weeks"] = function()
  for _, start in ipairs({ "monday", "sunday" }) do
    local calendar = tui.calendar({ week_start = start, week_numbers = true })
    for year = 2010, 2039 do
      for month = 1, 12 do
        calendar:show_month(year, month)
        local lines = draw(calendar, 23, 8)
        for row = 3, 8 do
          for column = 0, 6 do
            local day = tonumber(lines[row]:sub(4 + column * 3, 5 + column * 3))
            -- Where that should be: count from the first of the month.
            local first = os.date("*t", os.time({ year = year, month = month, day = 1, hour = 12 }))
            local lead = start == "monday" and (first.wday + 5) % 7 or first.wday - 1
            local time = os.time({ year = year, month = month, hour = 12,
              day = 1 - lead + (row - 3) * 7 + column })
            check_eq(day, tonumber(os.date("%d", time)), year .. "-" .. month)
            if column == (start == "monday" and 3 or 4) then
              check_eq(tonumber(lines[row]:sub(1, 2)), tonumber(os.date("%V", time)), "week")
            end
          end
        end
      end
    end
  end
end

tests["calendar: keys"] = function()
  local calendar = tui.calendar("2027-01-31")
  local function go(keys, mods, expected)
    press(calendar, keys, mods)
    check_eq(calendar:selected(), expected, keys)
  end
  go("right", {}, "2027-02-01")
  go("left", {}, "2027-01-31")
  go("pagedown", {}, "2027-02-28")
  go("up", {}, "2027-02-21")
  go("home", {}, "2027-02-01")
  go("end", {}, "2027-02-28")
  go("pageup", SHIFT, "2026-02-28")
  go("pageup pageup", {}, "2025-12-28")
  go("down", {}, "2026-01-04")
  local year, month = calendar:month()
  check(year == 2026 and month == 1, "the month follows")
  local used, activated = calendar:handle_key("enter", {})
  check(used and activated == "2026-01-04")
  check_eq(calendar:handle_key("left", CTRL), false)
  check_eq(calendar:handle_key("x", {}), false)
  calendar = tui.calendar({ month = "2027-05" })
  check_eq(calendar:selected(), nil)
  check_eq(calendar:handle_key("enter", {}), false)
  check(calendar:handle_key("right", {}))
  check_eq(calendar:selected(), "2027-05-01", "the first key shows the selection")
  calendar = tui.calendar({})
  press(calendar, "right")
  check_eq(calendar:selected(), tui.date.today())
end

tests["calendar: limits"] = function()
  local calendar = tui.calendar({ selected = "2027-01-10", min = "2027-01-05", max = "2027-02-03" })
  press(calendar, "up up")
  check_eq(calendar:selected(), "2027-01-05")
  press(calendar, "pagedown pagedown pagedown")
  check_eq(calendar:selected(), "2027-02-03")
  draw(calendar, 20, 8)
  check_eq(calendar:handle_mouse(10, 3, "left"), false, "after the last day")
  check_eq(calendar:select("2030-01-01"):selected(), "2027-02-03")
  check_error("min must not", tui.calendar, { min = "2027-02-01", max = "2027-01-01" })
  calendar = tui.calendar("0001-01-01")
  press(calendar, "left up pageup")
  press(calendar, "pageup", SHIFT)
  check_eq(calendar:selected(), "0001-01-01")
  draw(calendar, 20, 8)
  calendar:select("9999-12-31")
  press(calendar, "right down pagedown end")
  check_eq(calendar:selected(), "9999-12-31")
  draw(calendar, 20, 8)
  calendar:show_month(99999, 1)
  check_eq(calendar:month(), 9999)
  calendar:show_month(2027, 14)
  check_eq(table.concat({ calendar:month() }, "-"), "2028-2")
end

tests["calendar: the mouse"] = function()
  local calendar = tui.calendar({ selected = "2027-02-10", border = true, week_numbers = true })
  draw(calendar, 25, 10)
  check(calendar:handle_mouse(5, 4, "left"), "the first day")
  check_eq(calendar:selected(), "2027-02-01")
  local used, activated = calendar:handle_mouse(6, 4, "left")
  check(used and activated == "2027-02-01", "a second click activates")
  check_eq(calendar:handle_mouse(3, 4, "left"), false, "the number of a week")
  check(calendar:handle_mouse(5, 9, "left"))
  check_eq(calendar:selected(), "2027-03-08", "a day of the next month")
  check(calendar:handle_mouse(2, 2, "left"))
  check_eq(select(2, calendar:month()), 2, "the arrow goes back")
  check(calendar:handle_mouse(24, 2, "left"))
  check_eq(select(2, calendar:month()), 3)
  check_eq(calendar:selected(), "2027-03-08", "the arrows do not select")
  check(calendar:handle_wheel(0, -1))
  check_eq(select(2, calendar:month()), 4)
  check_eq(calendar:handle_mouse(10, 2, "left"), false, "the title")
  check_eq(calendar:handle_mouse(10, 3, "left"), false, "the names of the days")
  check_eq(calendar:handle_mouse(0 / 0, 3, "left"), false)
  check_eq(calendar:handle_wheel(0, 0 / 0), false)
end

tests["calendar: marks and names"] = function()
  local calendar = tui.calendar({ month = "2027-02", marked_style = { attrs = "reverse" },
    marks = { "2027-02-01", ["2027-02-03"] = { attrs = "underline" } },
    month_names = { "J", "Februar", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D" },
    day_names = { "M\195\182", "Di", "Mi", "Do", "Fr", "Sa", "\230\151\165" } })
  local lines, map = draw(calendar, 20, 8)
  check_eq(lines[1], "<   Februar 2027   >")
  check_eq(lines[2]:sub(1, 6), "M\195\182 Di")
  check_eq(map[3], "##..................")
  check_eq(select(2, draw(calendar, 20, 8, UNDERLINE))[3], "......##............")
  calendar:mark("2027-02-01", false):mark("2027-02-02")
  check_eq(select(2, draw(calendar, 20, 8))[3], "...##...............")
  calendar:clear_marks()
  check_eq(select(2, draw(calendar, 20, 8))[3], "....................")
  check_error("12 names", tui.calendar, { month_names = { "a" } })
  check_error("marks must be a date", tui.calendar, { marks = { "x" } })
  check_error("selected must be a date", tui.calendar, { selected = "2027-02-30" })
  check_error("month must be text", tui.calendar, { month = "2027-13" })
  check_error("week_start", tui.calendar, { week_start = "friday" })
  check_error("nope", tui.calendar, { nope = 1 })
  check_error("select must be a date", calendar.select, calendar, "tomorrow")
  check_error("expects a date", calendar.mark, calendar)
  check_error("a year and a month", calendar.show_month, calendar, 0 / 0, 1)
end

tests["calendar: today"] = function()
  local calendar = tui.calendar({ highlight_style = {} })
  local _, map = draw(calendar, 20, 8, UNDERLINE)
  check_eq(select(2, table.concat(map):gsub("#+", "")), 1, "exactly one day")
end

tests["calendar: any size"] = function()
  local calendar = tui.calendar({ selected = "2027-02-10", week_numbers = true })
  for width = 0, 25 do
    for height = 0, 9 do
      local _, _, buffer = draw(calendar, 27, 11, nil, { x = 2, y = 2, width = width, height = height })
      for y = 1, 11 do
        for x = 1, 27 do
          local inside = x >= 2 and x < 2 + width and y >= 2 and y < 2 + height
          check(inside or buffer:get_cell(x, y).ch[0] == 32, "drew outside at " .. width .. "x" .. height)
        end
      end
      calendar:handle_mouse(width + 1, height + 1, "left")
      calendar:select("2027-02-10")
    end
  end
end

-- Together with tui.gui -----------------------------------------------------------------------

tests["the gui reports changes"] = function()
  local log = {}
  local function add(name) return function(_, ...)
    local parts = { name }
    for i = 1, select("#", ...) do
      local value = select(i, ...)
      parts[#parts + 1] = type(value) == "table" and "{" .. table.concat(value, ",") .. "}"
        or tostring(value)
    end
    log[#log + 1] = table.concat(parts, " ")
  end end
  local list, cells, calendar = fruit(), sheet({ selection = "cell" }), tui.calendar("2027-02-10")
  for name, widget in pairs({ list = list, cells = cells, calendar = calendar }) do
    widget.changed, widget.activated = add(name .. " changed"), add(name .. " activated")
  end
  list.marked_changed = add("marked")
  support.run({ draw = function()
    tui.graphics.draw(list, 1, 1, 12, 5)
    tui.graphics.draw(cells, 1, 6, 12, 4)
    tui.graphics.draw(calendar, 1, 10, 20, 8)
  end }, { false, "\27[B", " ", "\27[1;2B", "\1", "\27[<0;5;8M\27[<0;5;8m", "\27[C", "\r",
    "\27[<0;1;12M\27[<0;1;12m", "\r" }, 24, 20)
  check_eq(table.concat(log, "; "), table.concat({
    "list changed 1 nil", "marked {1}", "list changed 2 nil", "marked {1,2}", "marked {1,2,3,4,5}",
    "cells changed 2 2", "cells changed 2 3", "cells activated 2 3",
    "calendar changed 2027-02-01 nil", "calendar activated 2027-02-01 nil" }, "; "))
end

tests["drawing allocates nothing"] = function()
  local items = {}
  for i = 1, 30 do items[i] = "item " .. i end
  local data = {}
  for i = 1, 30 do data[i] = { "a" .. i, "b", "c" } end
  local widgets = {
    tui.list({ items = items, multi_select = true, marked = { 2, 3 }, selected = 4 }),
    tui.table({ rows = data, selection = "cell", selected = 2, selected_column = 2,
      row_highlight_style = { bg = "blue" } }),
    tui.table({ rows = data, selection = "column", selected_column = 2 }),
    tui.calendar({ selected = "2027-02-10", week_numbers = true, marks = { "2027-02-01" } }),
  }
  local frame = Frame.new({ buffer = Buffer.new(40, 20) })
  local rect = { x = 1, y = 1, width = 40, height = 20 }
  for i, widget in ipairs(widgets) do
    local kb = support.allocated_kb(function() for _ = 1, 500 do widget:render(frame, rect) end end)
    check(kb < 2, "widget " .. i .. " allocates " .. kb .. " KB in 500 frames")
  end
end

tests["they are drawn by g.draw"] = function()
  local lines = draw_ok(function(g)
    g.draw(tui.calendar("2027-02-10"), { x = 1, y = 1, width = 20, height = 8 })
  end, 20, 8)
  check_eq(lines[2], "Mo Tu We Th Fr Sa Su")
end

support.run_tests("test_cells_and_calendar.lua", tests)
