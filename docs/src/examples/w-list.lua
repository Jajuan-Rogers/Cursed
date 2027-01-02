--@ size: 46x9
--@ explore: up down home end click(2,2,44,1) click(2,3,44,1) click(2,4,44,1) click(2,5,44,1) click(2,6,44,1) click(2,7,44,1)
local tui = require("cursed")

local planets = tui.list({
  title = " Planets ",
  border = "rounded",
  items = { "Mercury", "Venus", "Earth", "Mars", "Jupiter",
    "Saturn", "Uranus", "Neptune" },
  selected = 3,
  highlight_symbol = "> ",
  highlight_style = { fg = "black", bg = "gold" },
})

function tui.draw()
  tui.graphics.draw(planets, 1, 1, 46, 9)
end

tui.run()
