--@ size: 50x9
--@ explore: left right
local tui = require("cursed")

local volume = 0.6
local gauge = tui.gauge({
  title = " Volume ",
  border = "rounded",
  gauge_style = "#c2347b",
  style = { bg = "#241a33", fg = "white" },
})

function tui.keypressed(key)
  local step = (key == "right" and 0.1) or (key == "left" and -0.1) or 0
  volume = tui.math.clamp(volume + step, 0, 1)
end

function tui.draw()
  gauge:set_ratio(volume)
  gauge.label = tui.math.round(volume * 100) .. "%"
  tui.graphics.draw(gauge, 5, 3, 40, 3)
end

tui.run()
