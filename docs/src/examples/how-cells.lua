--@ size: 32x8
--@ wrap: draw
for y = 1, 8 do
  for x = 1, 32 do
    local even = (x + y) % 2 == 0
    tui.setColor(even and "#1c2030" or "#12141f")
    tui.rectangle("fill", x, y, 1, 1)
  end
end
tui.setColor("hot_pink")
tui.print("1,1", 1, 1)
tui.setColor("cyan")
tui.print("x=10, y=4", 10, 4)
tui.setColor("yellow")
tui.print("32,8", 29, 8)
