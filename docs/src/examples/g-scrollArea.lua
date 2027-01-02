--@ size: 34x6
--@ explore: up down home end
local tui = require("cursed")

local area = tui.scroll_area({ content_height = 12 })

function tui.draw()
  tui.graphics.scrollArea(area, tui.rows("*"), function()
    for i = 1, 12 do tui.print("row " .. i, 2, i) end
  end)
end

tui.run()
