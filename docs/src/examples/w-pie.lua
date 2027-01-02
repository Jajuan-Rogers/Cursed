--@ size: 56x13
--@ mode: pixels
local tui = require("cursed")

local disk = tui.pie({
  slices = {
    { "music", 120, "hot_pink" },
    { "photos", 90, "cyan" },
    { "games", 60, "gold" },
    { "free", 40, "#3a4060" },
  },
  inner_radius = 0.55, -- a hole makes it a donut
})

function tui.draw() tui.graphics.draw(disk) end

tui.run()
