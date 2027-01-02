--@ size: 40x8
--@ wrap: draw
tui.setColor("tomato")             -- a name
tui.print("tomato", 2, 1)
tui.setColor("#4fe0f0")            -- a hex string
tui.print("#4fe0f0", 2, 2)
tui.setColor(1, 0.8, 0.2)          -- numbers from 0 to 1
tui.print("1, 0.8, 0.2", 2, 3)
tui.setColor("black", "gold")      -- text and background
tui.print(" black on gold ", 2, 5)
tui.setColor()                     -- the terminal's own
tui.print("default again", 2, 7)
