--@ size: 50x13
--@ mode: pixels
local tui = require("cursed")

local rows = {}
for y = 1, 24 do
  rows[y] = {}
  for x = 1, 48 do
    rows[y][x] = math.sin(x / 6) * math.cos(y / 5) + x / 48
  end
end

local chart = tui.chart({ legend = false, grid = false, series = {
  { name = "heat", kind = "heatmap", colormap = "magma" } } })
chart:set_cells("heat", rows)

function tui.draw() tui.graphics.draw(chart) end

tui.run()
