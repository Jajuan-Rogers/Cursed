--@ size: 60x7
--@ play: 5
local tui = require("cursed")

local count, status = 5, ""

tui.timer.every(0.8, function() count = count - 1 end, 5)
tui.timer.after(4, function() status = "Lift-off!" end)

function tui.draw()
  tui.setColor("gold")
  tui.print("T minus " .. count, 3, 3)
  tui.setColor("hot_pink")
  tui.print(status, 3, 5)
end

tui.run()
