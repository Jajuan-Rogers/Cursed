--@ size: 60x8
--@ play: 3
local tui = require("cursed")

local x = 1

function tui.update(dt)          -- 1. change the state
  x = x + 20 * dt
  if x > tui.window.getDimensions() then x = 1 end
end

function tui.draw()              -- 2. draw all of it
  tui.setColor("cyan")
  tui.print("●", x, 3)
  tui.setColor("gray")
  tui.print("x = " .. math.floor(x), 2, 6)
end

tui.run()
