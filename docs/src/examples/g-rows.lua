--@ size: 34x6
--@ wrap: draw
local top, middle, bottom = tui.rows(1, "*", 2)
tui.setColor("#a8326e")
tui.rectangle("fill", top)
tui.setColor("#24507a")
tui.rectangle("fill", middle)
tui.setColor("#8a6a10")
tui.rectangle("fill", bottom)
