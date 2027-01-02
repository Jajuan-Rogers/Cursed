--@ size: 60x10
--@ play: 0.3 hold(right,1) 0.1 hold(down,0.25) 0.1 hold(left,0.8) 0.1 hold(up,0.25) 0.5
local tui = require("cursed")

local player = { x = 10, y = 4 }

function tui.update(dt)
  local speed = 30 * dt
  if tui.keyboard.isDown("right", "d") then player.x = player.x + speed end
  if tui.keyboard.isDown("left", "a") then player.x = player.x - speed end
  if tui.keyboard.isDown("down", "s") then player.y = player.y + speed / 2 end
  if tui.keyboard.isDown("up", "w") then player.y = player.y - speed / 2 end
  local width, height = tui.window.getDimensions()
  player.x = tui.math.clamp(player.x, 2, width - 1)
  player.y = tui.math.clamp(player.y, 2, height - 1)
end

function tui.draw()
  tui.setColor("#33384f")
  tui.rectangle("line", 1, 1, tui.getDimensions())
  tui.setColor("hot_pink")
  tui.circle("fill", player.x, player.y, 2)
end

tui.run()
