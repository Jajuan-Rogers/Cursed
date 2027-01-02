--@ size: 60x12
--@ explore: up down home end click(2,2,58,1) click(2,3,58,1) click(2,4,58,1) click(2,5,58,1)
local tui = require("cursed")

local films = tui.list({
  items = { "Alien", "Blade Runner", "Ghost in the Shell", "Tron" },
  selected = 1,
  highlight_style = { fg = "white", bg = "#5b2a86" },
})

function tui.draw()
  local body, footer = tui.rows("*", 1)

  tui.setColor("hot_pink")
  tui.setLineStyle("rounded")
  local inside = tui.panel(body, " Watchlist ")
  tui.graphics.draw(films, inside)

  tui.setColor("gray")
  tui.print("Esc quits", footer.x + 1, footer.y)
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

tui.run()
