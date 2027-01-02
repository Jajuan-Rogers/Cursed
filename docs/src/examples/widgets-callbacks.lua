--@ size: 60x9
--@ explore: up down enter
local tui = require("cursed")

local status = "nothing happened yet"
local menu = tui.list({ items = { "New game", "Options", "Quit" }, selected = 1 })

function menu.changed(self, row)
  status = "changed: row " .. row
end

function menu.activated(self, row)
  status = "activated: " .. self.items[row]
end

function tui.draw()
  tui.graphics.draw(menu, 3, 2, 20, 3)
  tui.setColor("hot_pink")
  tui.print(status, 3, 7)
end

tui.run()
