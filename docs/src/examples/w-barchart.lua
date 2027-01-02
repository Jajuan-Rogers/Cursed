--@ size: 56x11
local tui = require("cursed")

local sales = tui.barchart({
  bar_width = 6,
  bar_gap = 2,
  style = "cyan",
  label_style = "gray",
  bars = {
    { label = "Mon", value = 12 },
    { label = "Tue", value = 18 },
    { label = "Wed", value = 9 },
    { label = "Thu", value = 27, style = "hot_pink" },
    { label = "Fri", value = 21 },
  },
})

function tui.draw() tui.graphics.draw(sales, 4, 1, 50, 11) end

tui.run()
