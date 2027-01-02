--@ coarse: yes
--@ size: 56x12
--@ mode: octant
--@ play: 0.4 glide(8,3,24,3,0.8) 0.5 glide(24,3,24,10,0.6) 0.5 glide(24,10,8,9,0.8) 0.5
local tui = require("cursed")

local votes = tui.pie({ show_legend = false, show_labels = false,
  slices = { { "Lua", 52 }, { "C", 31 }, { "Zig", 17 } } })

function tui.draw()
  tui.graphics.draw(votes, 1, 1, 32, 12)
  local name, value, percent = votes:hover(tui.mouse.getPosition())
  tui.setColor("white")
  tui.print(name and ("%s: %d votes"):format(name, value)
    or "Point at a slice", 35, 5)
  if percent then
    tui.setColor("gray")
    tui.print(tui.math.round(percent) .. " percent", 35, 6)
  end
end

tui.run()
