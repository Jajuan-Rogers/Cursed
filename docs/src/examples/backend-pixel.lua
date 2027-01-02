--@ size: 44x11
--@ mode: pixels
local tui = require("cursed")

local chart = tui.chart({ backend = "pixel", legend = false,
  series = { { name = "wave", color = "hot_pink" } } })
local values = {}
for i = 1, 90 do values[i] = math.sin(i / 7) * i / 30 end
chart:set("wave", values)

function tui.draw() tui.graphics.draw(chart) end

tui.run()
