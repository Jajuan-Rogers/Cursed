--@ size: 34x6
--@ wrap: draw
local name = "日本 map"
tui.print(name, 2, 2)
tui.setColor("hot_pink")
tui.line(2, 3, 1 + tui.getTextWidth(name), 3)
tui.print(tui.getTextWidth(name) .. " columns", 2, 4)
