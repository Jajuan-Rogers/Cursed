--@ size: 50x9
--@ wrap: draw
local x = 2
for _, style in ipairs({ "plain", "rounded", "double", "thick" }) do
  tui.setLineStyle(style)
  tui.setColor("sky_blue")
  tui.rectangle("line", x, 2, 11, 5)
  tui.setColor("white")
  tui.print(style, x + 2, 4)
  x = x + 12
end
