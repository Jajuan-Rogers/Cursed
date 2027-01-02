--@ size: 50x10
--@ play: 0.5 right 0.15 right 0.15 right 0.15 right 0.15 right 0.15 right 0.3 down 0.15 down 0.15 down 0.15 down 0.3 wheel(10,5,-2) 0.8
local tui = require("cursed")

local map = tui.scroll_area({ content_width = 90, content_height = 30 })

function tui.draw()
  tui.graphics.scrollArea(map, tui.rows("*"), function()
    for y = 1, 30, 3 do
      for x = 1, 90, 10 do
        tui.setColor(x / 90, 0.5, y / 30)
        tui.rectangle("fill", x, y, 9, 2)
        tui.setColor("black")
        tui.print(x .. "," .. y, x + 1, y)
      end
    end
  end)
end

tui.run()
