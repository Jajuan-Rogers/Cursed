--@ size: 44x10
--@ wrap: draw
local card = { x = 3, y = 2, width = 38, height = 8 }
tui.setColor("#1d2236")
tui.rectangle("fill", card)
tui.setColor("sky_blue")
local inside = tui.panel(card, " a rect ")
local padded = tui.inset(inside, 1)

tui.setColor("white")
tui.printf("x " .. padded.x .. "  y " .. padded.y
  .. "  width " .. padded.width
  .. "  height " .. padded.height, padded)
tui.setColor("gold")
tui.print("right edge: " .. padded.x + padded.width - 1,
  padded.x, padded.y + 2)
