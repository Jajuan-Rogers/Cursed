--@ size: 34x8
local tui = require("cursed")

local sheet = tui.layer({ x = 6, y = 3, width = 22, height = 4,
  opacity = 0.9 })

function tui.draw()
  for y = 1, 8 do tui.print(("below "):rep(6), 1, y) end
  tui.graphics.layer(sheet, function(area)
    tui.clear("purple")
    tui.printf("on the layer", 1, 2, area.width, "center")
  end)
end

tui.run()
