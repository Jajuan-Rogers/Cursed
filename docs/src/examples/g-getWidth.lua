--@ size: 34x6
--@ wrap: draw
local text = "on the right"
tui.print(text, tui.getWidth() - #text + 1, 2)
