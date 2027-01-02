--@ size: 34x6
--@ wrap: draw
tui.setBackgroundColor("midnight_blue")
tui.setColor("white")
tui.rectangle("fill", 2, 2, 14, 3)
tui.setColor(tui.getBackgroundColor())
tui.print("like a hole", 4, 3)
