--@ coarse: yes
--@ size: 60x12
--@ play: 4
--@ fps: 10
--@ mode: octant
local tui = require("cursed")

local xs, ys, time = {}, {}, 0
local chart = tui.chart({
  x = { min = 0, max = 10 },
  y = { min = -1.2, max = 1.2 },
  legend = false,
  series = { { name = "wave", kind = "area", color = "#4fe0f0",
    baseline = 0 } },
})

function tui.update(dt)
  time = time + dt
  for i = 1, 100 do
    xs[i] = i / 10
    ys[i] = math.sin(xs[i] * 1.5 + time * 2) * math.cos(xs[i] / 3 + time)
  end
  chart:set("wave", xs, ys)
end

function tui.draw() tui.graphics.draw(chart) end

tui.run()
