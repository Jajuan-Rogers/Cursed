--@ size: 50x10
--@ play: 0.6 wheel(20,5,-3) 0.6 drag(50,4,50,9,0.8) 0.6 drag(50,9,50,1,0.8) 0.6
local tui = require("cursed")

local bar = tui.scrollbar({ content_size = 100, viewport_size = 10,
  show_arrows = true, thumb_style = "cyan" })

function tui.wheelmoved(_, dy) bar:scroll_by(-3 * dy) end

function tui.draw()
  for row = 1, 10 do
    tui.print("row " .. bar:offset() + row, 2, row)
  end
  tui.graphics.draw(bar, 50, 1, 1, 10)
end

tui.run()
