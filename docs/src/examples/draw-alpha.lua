--@ size: 40x10
--@ wrap: draw
tui.setColor("gold")
tui.rectangle("fill", 3, 2, 18, 6)
tui.setColor("black")
tui.print("text below", 8, 5)

tui.setColor("#ff2e88a0")          -- the last two digits: alpha
tui.rectangle("fill", 10, 4, 18, 6)
tui.setColor(0.2, 0.7, 1, 0.5)     -- or a fourth number
tui.rectangle("fill", 20, 2, 18, 6)
