--@ size: 34x6
--@ wrap: draw
local left, middle, right = tui.columns(8, "*", "2*")
tui.setColor("#a8326e")
tui.rectangle("fill", left)
tui.setColor("#24507a")
tui.rectangle("fill", middle)
tui.setColor("#8a6a10")
tui.rectangle("fill", right)
