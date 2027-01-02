-- A to-do list: widgets that handle the keyboard and mouse by themselves.
-- n new, Enter done or not, d delete, Tab next widget, q quits.
--   luajit examples/todo.lua
local tui = require("cursed")

local tasks = {
  { text = "Draw with tui.graphics", done = true },
  { text = "Read keys with tui.keypressed", done = false },
  { text = "Let widgets handle the mouse", done = false },
}
local list = tui.list({ highlight_style = { bg = "#334466" } })
local hide_done = tui.checkbox("Hide what is done")
local confirm = tui.modal({ title = "Delete", width = 40, height = 5 })
local shown = {}
local typing

local function refresh()
  local items = {}
  shown = {}
  for i = 1, #tasks do
    local task = tasks[i]
    if not (task.done and hide_done:is_checked()) then
      shown[#shown + 1] = i
      items[#shown] = { text = (task.done and "✓ " or "○ ") .. task.text,
        style = task.done and "gray" or "white" }
    end
  end
  list:set_items(items)
end

function list.activated(_, row)
  local task = tasks[shown[row]]
  task.done = not task.done
  refresh()
end

function hide_done.changed() refresh() end

function tui.load()
  refresh()
  list:select(1)
  tui.window.setTitle("To do")
end

function tui.textinput(text)
  if typing then
    typing = typing .. text
  elseif text == "n" then
    typing = ""
    tui.gui.setFocus(false)
  end
end

function tui.keypressed(key)
  if typing then
    if key == "return" and typing ~= "" then
      tasks[#tasks + 1] = { text = typing, done = false }
      typing = nil
      refresh()
    elseif key == "escape" then
      typing = nil
    elseif key == "backspace" then
      typing = typing:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
    end
    tui.gui.setFocus(typing == nil and list)
  elseif key == "d" and list:selected() then
    confirm:open()
  elseif key == "q" then
    tui.event.quit()
  end
end

local function draw_question(area)
  tui.printf("Press y to delete this task, Esc to keep it.", area, "center")
end

function confirm.keypressed(_, key)
  if key ~= "y" then return end
  table.remove(tasks, shown[list:selected()])
  confirm:close()
  refresh()
end

function tui.draw()
  local body, options, footer = tui.rows("*", 1, 1)
  tui.setColor("#8899cc")
  tui.setLineStyle("rounded")
  local inside = tui.panel(body, " To do ")
  if typing then
    tui.setColor("white")
    tui.print({ "orange", "New: ", "white", typing, "orange", "▏" }, inside.x, inside.y)
  else
    tui.graphics.draw(list, inside)
  end
  tui.graphics.draw(hide_done, options)
  tui.setColor("gray")
  tui.print("n new  Enter done  d delete  Tab next  q quit", footer.x, footer.y)
  tui.graphics.modal(confirm, draw_question)
end

tui.run()
