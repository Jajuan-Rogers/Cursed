--@ coarse: yes
--@ size: 60x8
--@ play: 3
--@ fps: 12
local tui = require("cursed")

local time = 0
function tui.update(dt) time = time + dt end

function tui.draw()
  for i = 0, 11 do
    local y = 4.5 + 2.5 * math.sin(time * 3 + i * 0.5)
    tui.setColor(i % 2 == 0 and "hot_pink" or "cyan")
    tui.circle("fill", 5 + i * 4.6, y, 1.4)
  end
end

tui.run()
