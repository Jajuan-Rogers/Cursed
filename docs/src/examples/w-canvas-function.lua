--@ size: 56x12
local tui = require("cursed")

local xs, ys = {}, {}
for i = 0, 200 do
  local x = -10 + i / 10
  xs[i + 1], ys[i + 1] = x, x == 0 and 1 or math.sin(x) / x
end

local plot = tui.canvas({
  x = { min = -10, max = 10 },
  y = { min = -0.4, max = 1.1 },
  draw = function(painter)
    painter:line(-10, 0, 10, 0, "#555b78")
    painter:line(0, -0.4, 0, 1.1, "#555b78")
    painter:polyline(xs, ys, nil, "cyan")
    painter:label(4, 0.7, "sin(x) / x", "white")
  end,
})

function tui.draw() tui.graphics.draw(plot) end

tui.run()
