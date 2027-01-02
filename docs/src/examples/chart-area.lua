--@ size: 50x11
--@ mode: pixels
local tui = require("cursed")

local chart = tui.chart({ legend = false, series = {
  { name = "sea", kind = "area", color = "dodger_blue", alpha = 120,
    baseline = 0 } } })
local heights = {}
for i = 1, 80 do heights[i] = 6 + 3 * math.sin(i / 8) + math.sin(i / 3) end
chart:set("sea", heights)

function tui.draw() tui.graphics.draw(chart) end

tui.run()
