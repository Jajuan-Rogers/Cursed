--@ size: 34x6
--@ wrap: draw
local story = "Once upon a time there was a cursor."
tui.printf(story, 1, 1, 15)
tui.setColor("gold")
tui.printf(story, 18, 1, 15, "right")
