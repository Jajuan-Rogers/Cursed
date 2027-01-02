--@ size: 34x6
--@ wrap: draw
tui.setColor("hot_pink")
tui.push("all")            -- remembers color and place
tui.setColor("cyan")
tui.translate(6, 2)
tui.print("inside", 1, 1)
tui.pop()
tui.print("as before", 1, 1)
