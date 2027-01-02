--@ size: 50x11
--@ mode: pixels
local tui = require("cursed")

local chart = tui.chart({ legend = false, series = {
  { name = "users", kind = "step", color = "gold" } } })
chart:set("users", { 2, 2, 5, 5, 3, 8, 8, 9, 4 })

function tui.draw() tui.graphics.draw(chart) end

tui.run()
