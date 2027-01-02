--@ size: 60x10
--@ explore: tab shift+tab up down space
local tui = require("cursed")

local fruit = tui.list({ items = { "Apple", "Fig", "Plum" }, selected = 1,
  title = "Fruit", border = "rounded" })
local cheese = tui.list({ items = { "Brie", "Feta", "Gouda" }, selected = 1,
  title = "Cheese", border = "rounded" })
local bread = tui.checkbox("With bread")

local function draw(widget, rect)
  tui.graphics.draw(widget, rect)
  if tui.gui.getFocus() == widget then
    tui.setColor("hot_pink")
    tui.print("●", rect.x + rect.width - 3, rect.y)
  end
end

function tui.draw()
  local top, bottom = tui.rows("*", 2)
  local left, right = tui.columns(top, "*", "*")
  draw(fruit, left)
  draw(cheese, right)
  tui.graphics.draw(bread, 2, bottom.y + 1, 20, 1)
end

tui.run()
