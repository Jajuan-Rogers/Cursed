--@ size: 34x6
--@ wrap: draw
tui.print("one line", 2, 1)
tui.print("two\nlines", 2, 3)
tui.print({ "gold", "two ", "cyan", "colors" }, 14, 3)
tui.print(1 / 3, 14, 4)
