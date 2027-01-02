--@ size: 34x6
--@ wrap: draw
tui.setStyle("bold")
tui.print("bold", 2, 1)
tui.setStyle("italic", "underline")
tui.print("italic and underline", 2, 3)
tui.setStyle()
tui.print("plain", 2, 5)
