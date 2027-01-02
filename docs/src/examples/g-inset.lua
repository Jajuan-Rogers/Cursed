--@ size: 34x6
--@ wrap: draw
local outside = { x = 2, y = 1, width = 24, height = 6 }
tui.setColor("#24507a")
tui.rectangle("fill", outside)
tui.setColor("hot_pink")
tui.rectangle("fill", tui.inset(outside, 2))
