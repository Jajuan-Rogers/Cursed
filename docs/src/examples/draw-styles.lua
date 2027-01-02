--@ size: 40x9
--@ wrap: draw
local styles = { "bold", "dim", "italic", "underline",
  "reverse", "strike" }
for i, name in ipairs(styles) do
  tui.setStyle(name)
  tui.print(name, 3, i + 1)
end
tui.setStyle("bold", "underline")
tui.setColor("hot_pink")
tui.print("bold and underline", 18, 4)
