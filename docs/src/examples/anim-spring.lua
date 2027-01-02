--@ size: 60x9
--@ play: 0.3 click(50,3) 1.2 click(12,7) 1.2 click(40,5) 1.3
--@ fps: 15
local tui = require("cursed")

local x = tui.Spring.new(10, { stiffness = 120, damping = 9 })
local y = tui.Spring.new(5, { stiffness = 120, damping = 9 })

function tui.mousepressed(column, row)
  x:set_target(column)
  y:set_target(row)
end

function tui.update(dt)
  x:step(dt)
  y:step(dt)
end

function tui.draw()
  tui.setColor("gray")
  tui.print("Click anywhere.", 2, 1)
  tui.setColor("cyan")
  tui.circle("fill", x:value(), y:value(), 2.5)
end

tui.run()
