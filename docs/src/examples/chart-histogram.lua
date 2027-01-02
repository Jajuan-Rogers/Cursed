--@ size: 50x11
--@ mode: pixels
local tui = require("cursed")

local counts = tui.tbl.fill(21, 0)
for _ = 1, 4000 do -- throw four dice
  local sum = 0
  for _ = 1, 4 do sum = sum + math.random(6) end
  counts[sum - 3] = counts[sum - 3] + 1
end

local chart = tui.chart({ legend = false,
  x = { label = "sum of four dice" },
  series = { { name = "dice", kind = "histogram", color = "violet",
    bar_width = 0.8 } } })
chart:set("dice", tui.tbl.range(4, 24), counts)

function tui.draw() tui.graphics.draw(chart) end

tui.run()
