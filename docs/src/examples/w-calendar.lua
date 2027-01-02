--@ size: 40x10
--@ explore: left right up down
--@ states: 60
local tui = require("cursed")

local calendar = tui.calendar({
  selected = "2027-01-15",
  week_numbers = true,
  border = "rounded",
  marks = { "2027-01-06", ["2027-01-29"] = { fg = "tomato" } },
  highlight_style = { fg = "black", bg = "hot_pink" },
})

function tui.draw() tui.graphics.draw(calendar, 2, 1, 25, 10) end

tui.run()
