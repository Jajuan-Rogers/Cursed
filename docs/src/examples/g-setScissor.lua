--@ size: 34x6
--@ wrap: draw
tui.setColor("#33384f")
tui.rectangle("line", 5, 2, 18, 4)
tui.setScissor(6, 3, 16, 2)
tui.setColor("cyan")
for y = 1, 6 do
  tui.print("only what is inside is drawn", 1, y)
end
tui.setScissor()
