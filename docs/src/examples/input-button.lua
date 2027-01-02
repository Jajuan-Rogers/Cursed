--@ size: 44x8
--@ play: 0.5 move(20,4) 0.5 click(20,4) 0.5 click(20,4) 0.5 move(40,7) 0.8
local tui = require("cursed")

local button = { x = 13, y = 3, width = 18, height = 3 }
local clicks = 0

local function hovered()
  local x, y = tui.mouse.getPosition()
  return tui.math.inRect(x, y, button)
end

function tui.mousepressed(x, y)
  if tui.math.inRect(x, y, button) then clicks = clicks + 1 end
end

function tui.draw()
  tui.setColor(hovered() and "#ff5ca8" or "#7a2f58")
  tui.rectangle("fill", button)
  tui.setColor("white")
  tui.setStyle("bold")
  tui.printf("clicked " .. clicks, button.x, 4, button.width, "center")
end

tui.run()
