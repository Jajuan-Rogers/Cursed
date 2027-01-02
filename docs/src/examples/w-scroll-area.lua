--@ size: 50x10
--@ explore: up down pageup pagedown home end
--@ states: 60
local tui = require("cursed")

local lines = {}
for i = 1, 30 do lines[i] = "Line " .. i .. " of a long text" end

local area = tui.scroll_area({
  title = " Log ",
  border = "rounded",
  content_height = #lines,
  thumb_style = "hot_pink",
})

function tui.draw()
  tui.graphics.scrollArea(area, { x = 1, y = 1, width = 50, height = 10 },
    function()
      for i, line in ipairs(lines) do
        tui.setColor(i % 5 == 0 and "gold" or "light_gray")
        tui.print(line, 2, i)
      end
    end)
end

tui.run()
