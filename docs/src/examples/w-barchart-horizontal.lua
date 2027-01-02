--@ size: 56x8
local tui = require("cursed")

local languages = tui.barchart({
  direction = "horizontal",
  style = "gold",
  label_style = "white",
  max = 100,
  bars = {
    { label = "Lua", value = 92 },
    { label = "C", value = 61 },
    { label = "Python", value = 35 },
  },
})

function tui.draw() tui.graphics.draw(languages, 2, 2, 52, 6) end

tui.run()
