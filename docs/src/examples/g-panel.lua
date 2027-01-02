--@ size: 34x6
--@ wrap: draw
tui.setLineStyle("rounded")
tui.setColor("sky_blue")
local inside = tui.panel(tui.rows("*"), " Status ")
tui.setColor("white")
tui.printf("All systems go.", inside)
