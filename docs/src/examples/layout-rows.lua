--@ size: 44x12
--@ wrap: draw
local header, body, footer = tui.rows(1, "*", 1)
local side, main = tui.columns(body, 14, "*")

tui.setColor("hot_pink")
tui.rectangle("fill", header)
tui.setColor("black")
tui.print(" My app", header.x, header.y)

tui.setColor("sky_blue")
tui.printf("14 columns", tui.panel(side, " side "))
tui.printf('"*" takes what is left',
  tui.panel(main, " main "))

tui.setColor("gray")
tui.print("footer: 1 row", footer.x, footer.y)
