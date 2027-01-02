--@ size: 40x7
--@ wrap: draw
local title = "Perfectly centered"
local width, height = tui.getDimensions()
local x = (width - tui.getTextWidth(title)) / 2 + 1
tui.setColor("gold")
tui.print(title, x, height / 2 + 1)
