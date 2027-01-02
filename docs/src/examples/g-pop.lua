--@ size: 34x6
--@ wrap: draw
for i = 1, 4 do
  tui.push()
  tui.translate(i * 7 - 6, i)
  tui.rectangle("line", 1, 1, 8, 3)
  tui.pop() -- each turn starts at 1, 1 again
end
