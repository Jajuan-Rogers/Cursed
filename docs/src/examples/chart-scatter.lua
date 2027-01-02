--@ size: 50x13
--@ mode: pixels
local tui = require("cursed")

local chart = tui.chart({ series = {
  { name = "cats", kind = "scatter", color = "hot_pink",
    marker = "circle", size = 4 },
  { name = "dogs", kind = "scatter", color = "cyan",
    marker = "diamond", size = 5 } } })

local function cloud(name, cx, cy)
  local xs, ys = {}, {}
  for i = 1, 40 do
    xs[i] = cx + (math.random() + math.random() - 1) * 3
    ys[i] = cy + (math.random() + math.random() - 1) * 3
  end
  chart:set(name, xs, ys)
end
cloud("cats", 4, 4)
cloud("dogs", 7, 6)

function tui.draw() tui.graphics.draw(chart) end

tui.run()
