--@ size: 34x6
--@ wrap: draw
local function with_red(text, x, y)
  local color, background = tui.getColor()
  tui.setColor("red")
  tui.print(text, x, y)
  tui.setColor(color, background) -- as it was
end

tui.setColor("cyan")
with_red("red", 2, 2)
tui.print("cyan again", 2, 3)
