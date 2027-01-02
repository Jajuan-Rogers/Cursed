--@ size: 64x15
--@ mode: pixels
local tui = require("cursed")

local chart = tui.chart({
  title = "Response time in ms",
  x = { label = "minute" },
  y = { min = 0, max = 120 },
  series = {
    { name = "api", color = "cyan" },
    { name = "web", color = "hot_pink" },
  },
})

local api, web = {}, {}
for i = 1, 60 do
  api[i] = 45 + 25 * math.sin(i / 7) + math.random(-4, 4)
  web[i] = 60 + 20 * math.cos(i / 9) + math.random(-4, 4)
end
chart:set("api", api)
chart:set("web", web)

function tui.draw() tui.graphics.draw(chart) end

tui.run()
