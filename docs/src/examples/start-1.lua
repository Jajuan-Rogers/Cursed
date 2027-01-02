--@ size: 60x10
local tui = require("cursed")

function tui.draw()
  tui.print("Watchlist", 2, 1)
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

tui.run()
