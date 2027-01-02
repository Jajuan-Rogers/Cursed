--@ size: 34x6
--@ wrap: draw
tui.setColor("gold")
for i = 0, 120 do
  local x = 1 + i / 4
  tui.points(x, 3.5 + 2 * math.sin(x / 3))
end
