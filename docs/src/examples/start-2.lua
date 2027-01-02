--@ size: 60x12
local tui = require("cursed")

function tui.draw()
  local body, footer = tui.rows("*", 1)

  tui.setColor("hot_pink")
  tui.setLineStyle("rounded")
  local inside = tui.panel(body, " Watchlist ")

  tui.setColor("white")
  tui.printf("Nothing to watch yet.", inside, "center")

  tui.setColor("gray")
  tui.print("Esc quits", footer.x + 1, footer.y)
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

tui.run()
