--@ size: 34x6
--@ wrap: draw
tui.setColor("cyan")
tui.line(2, 1, 32, 1)              -- box characters
tui.setColor("hot_pink")
tui.line(2, 6, 12, 3, 22, 6, 32, 3) -- dots
