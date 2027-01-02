--@ size: 34x6
--@ wrap: draw
local width, height = tui.getDimensions()
tui.print(width .. " x " .. height .. " cells", 2, 2)
tui.setColor("gray")
tui.rectangle("line", 1, 1, width, height)
