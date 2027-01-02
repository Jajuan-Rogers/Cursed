--@ size: 40x6
--@ wrap: draw
local width = tui.getWidth()
for x = 1, width do
  local t = x / width
  tui.setColor(1 - t * 0.7, 0.3 + t * 0.5, 0.6 + t * 0.3)
  tui.rectangle("fill", x, 2, 1, 4)
end
