--@ size: 40x10
--@ wrap: draw
local function house()
  tui.setColor("tomato")
  tui.polygon("fill", 5, 1, 9, 3, 1, 3)
  tui.setColor("wheat")
  tui.rectangle("fill", 2, 4, 7, 3)
end

house()
tui.push()
tui.translate(13, 2)               -- everything moves
house()
tui.translate(13, 1)               -- and moves again
house()
tui.pop()                          -- back to the start
