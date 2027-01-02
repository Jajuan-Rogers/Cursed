--@ size: 64x12
--@ play: 0.5 drag(24,6,42,6,0.9) 0.3 drag(42,6,14,6,1.2) 0.6
local tui = require("cursed")

local split, dragging = 24, false

function tui.mousepressed(x) dragging = math.abs(x - split) <= 1 end
function tui.mousereleased() dragging = false end
function tui.mousemoved(x)
  if not dragging then return end
  local width = tui.window.getDimensions()
  split = tui.math.clamp(x, 12, width - 12)
end

function tui.draw()
  local left, bar, right = tui.columns(split - 1, 1, "*")
  tui.setColor("sky_blue")
  tui.printf("Drag the bar.", tui.panel(left, " left "))
  tui.setColor("gold")
  tui.printf(right.width .. " columns", tui.panel(right, " right "))
  tui.setColor(dragging and "hot_pink" or "#3a4060")
  tui.rectangle("fill", bar)
end

tui.run()
