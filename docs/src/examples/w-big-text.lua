--@ size: 60x7
--@ play: 3
local tui = require("cursed")

local clock = tui.big_text({ align = "center", color = "hot_pink" })

function tui.draw()
  clock:set_text(os.date("%H:%M:%S"))
  tui.graphics.draw(clock, 1, 2, tui.getWidth(), 5)
end

tui.run()
