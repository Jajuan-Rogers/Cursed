--@ size: 40x9
--@ explore: enter escape
local tui = require("cursed")

local hello = tui.modal({ title = " Hello ", width = 24, height = 5 })

function tui.keypressed(key)
  if key == "return" then hello:open() end
end

function tui.draw()
  tui.print("Enter opens, Esc closes", 2, 1)
  tui.graphics.modal(hello, function(area)
    tui.printf("A dialog.", area, "center")
  end)
end

tui.run()
