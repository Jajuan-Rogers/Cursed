--@ size: 40x9
--@ wrap: draw
tui.print("Plain text at column 2, row 1", 2, 1)
tui.print("Two\nlines", 2, 3)
tui.print({ "red", "Error: ", "white", "disk full" }, 12, 3)
tui.print(3.14159, 12, 4)

tui.setColor("light_gray")
tui.printf("This text is wrapped to 24 columns and centered.",
  8, 6, 24, "center")
