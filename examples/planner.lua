-- A calendar, a list with several marked rows, and a table with selectable cells.
-- Tasks are saved as JSON with Ctrl+S.
--   luajit examples/planner.lua
local tui = require("cursed")
local date, fs, json, tbl = tui.date, tui.fs, tui.json, tui.tbl

local path = fs.join(fs.dataDirectory("cursed-planner"), "tasks.json")
local today = date.today()

-- Tasks by day, as in { ["2027-01-31"] = { { text = "Call Ada", done = true } } }.
local saved = fs.read(path)
local days = saved and json.decode(saved) or {
  [today] = { { text = "Mark a task with Space", done = true }, { text = "Select several with Shift" },
    { text = "Ctrl+A marks all" } },
  [date.add(today, 2)] = { { text = "Call Ada" }, { text = "Send the report" } },
}

local calendar = tui.calendar({ selected = today, week_numbers = true, border = "rounded" })
local tasks = tui.list({ multi_select = true, title = "Tasks", border = "rounded",
  marked_symbol = "✔ ", unmarked_symbol = "· ", marked_style = { fg = "green", attrs = "dim" } })
local entry = tui.textbox({ title = "New task", border = "rounded", placeholder = "Enter adds it" })
local week = tui.table({ title = "Week", border = "rounded", selection = "cell",
  header = { "", "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" },
  widths = { 5, "*", "*", "*", "*", "*", "*", "*" },
  column_highlight_style = { bg = "#1e293b" }, row_highlight_style = { bg = "#1e293b" } })
local status = ""

local function say(text)
  status = text
  tui.timer.after(3, function() if status == text then status = "" end end)
end

local function monday() return date.add(calendar:selected(), 1 - date.weekday(calendar:selected())) end

local function show_week()
  local open, done = { "open" }, { "done" }
  for i = 0, 6 do
    local list = days[date.add(monday(), i)] or {}
    local finished = #tbl.filter(list, function(task) return task.done end)
    open[i + 2], done[i + 2] = tostring(#list - finished), tostring(finished)
  end
  week:set_rows({ open, done })
end

local function show_day()
  local list = days[calendar:selected()] or {}
  tasks:set_items(tbl.map(list, "text"))
  for row, task in ipairs(list) do tasks:mark(row, task.done == true) end
  calendar:clear_marks()
  for day, entries in pairs(days) do
    if #entries > 0 then calendar:mark(day) end
  end
  show_week()
end

calendar.changed = show_day

function tasks.marked_changed(_, rows)
  for row, task in ipairs(days[calendar:selected()]) do task.done = tbl.contains(rows, row) end
  show_week()
end

function week.activated(_, _, column)
  if column > 1 then
    calendar:select(date.add(monday(), column - 2))
    show_day()
  end
end

function entry.activated(self)
  if tui.str.isBlank(self:text()) then return end
  local day = calendar:selected()
  days[day] = days[day] or {}
  table.insert(days[day], { text = self:text() })
  self:clear()
  show_day()
end

function tui.load() show_day() end

function tui.draw()
  local top, middle, bottom = tui.rows(10, "*", 1)
  local left, right = tui.columns(top, 25, "*")
  local hours, list = tui.rows(right, 5, "*")
  tui.graphics.draw(calendar, left)
  tui.graphics.draw(week, hours)
  tui.graphics.draw(entry, list)
  tui.graphics.draw(tasks, middle)
  tui.setColor("gray")
  tui.print(status ~= "" and status or date.format(calendar:selected(), "%A, %e %B %Y")
    .. ".  Tab: next, Ctrl+S: save, Esc: quit", bottom.x + 1, bottom.y)
end

function tui.keypressed(key, mods)
  if key == "escape" then tui.event.quit() end
  if key == "s" and mods.ctrl then
    local ok, err = fs.write(path, json.encode(days, true))
    say(ok and "Saved to " .. path or err)
  end
end

tui.run()
