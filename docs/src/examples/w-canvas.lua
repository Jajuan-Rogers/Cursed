--@ size: 56x14
--@ play: 4
--@ fps: 12
local tui = require("cursed")

local time = 0
function tui.update(dt) time = time + dt end

local radar = tui.canvas({
  title = " Radar ",
  border = "rounded",
  x = { min = -2, max = 2 },
  y = { min = -1, max = 1 }, -- points up, as in math class
  draw = function(painter)
    for radius = 0.3, 0.9, 0.3 do
      painter:circle(0, 0, radius, "dark_green")
    end
    local angle = time * math.pi / 2
    painter:line(0, 0, 0.9 * math.cos(angle), 0.9 * math.sin(angle), "lime")
    painter:point(0.5, 0.4, "red")
    painter:label(0.55, 0.45, "ship", "red")
  end,
})

function tui.draw() tui.graphics.draw(radar) end

tui.run()
