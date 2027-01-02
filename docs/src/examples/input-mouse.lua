--@ size: 60x12
--@ play: 0.3 glide(8,3,30,8,0.8) drag(12,4,48,9,1.2) 0.4 click(50,3) 0.3 wheel(50,3,2) 0.8
local tui = require("cursed")

local dots, size = {}, 1

function tui.mousepressed(x, y, button)
  dots[#dots + 1] = { x, y, size }
end

function tui.mousemoved(x, y)
  if tui.mouse.isDown(1) then dots[#dots + 1] = { x, y, size } end
end

function tui.wheelmoved(_, dy) size = tui.math.clamp(size + dy, 1, 6) end

function tui.draw()
  tui.setColor("cyan")
  for _, dot in ipairs(dots) do tui.circle("fill", dot[1], dot[2], dot[3]) end

  local x, y = tui.mouse.getPosition()
  tui.setColor("hot_pink")
  tui.circle("line", x, y, size + 1)
  tui.print(("mouse %d,%d"):format(x, y), 2, 12)
end

tui.run()
