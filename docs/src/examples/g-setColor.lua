--@ size: 34x6
--@ wrap: draw
tui.setColor("orange")
tui.print("by name", 2, 1)
tui.setColor("#4fe0f0")
tui.print("by hex string", 2, 2)
tui.setColor(1, 0.4, 0.7)
tui.print("by numbers", 2, 3)
tui.setColor("black", "gold")
tui.print(" with background ", 2, 5)
