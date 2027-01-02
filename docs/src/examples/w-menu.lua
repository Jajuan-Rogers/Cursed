--@ size: 56x12
--@ explore: left right up down enter click(1,1,6,1) click(8,1,6,1) click(15,1,6,1)
--@ states: 120
local tui = require("cursed")

local status = "Pick something"
local menu = tui.menu({
  items = {
    { label = "File", items = {
      { label = "New", shortcut = "Ctrl+N" },
      { label = "Recent", items = { "pong.lua", "todo.lua" } },
      "-",
      { label = "Quit", action = function() tui.event.quit() end },
    } },
    { label = "Edit", items = { "Cut", "Copy",
      { label = "Paste", disabled = true } } },
    { label = "Help", items = { "About" } },
  },
  selected_style = { fg = "black", bg = "gold" },
})

function menu.activated(self, item)
  status = "picked: " .. (type(item) == "table" and item.label or item)
end

function tui.draw()
  tui.setColor("gray")
  tui.print(status, 3, 11)
  tui.graphics.draw(menu, 1, 1, 56, 1) -- last, so it is on top
end

tui.run()
