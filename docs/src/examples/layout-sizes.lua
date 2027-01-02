--@ size: 48x12
--@ wrap: draw
local function show(y, ...)
  local sizes = { ... }
  local rects = { tui.columns({ x = 1, y = y, width = 48, height = 3 }, ...) }
  for i, rect in ipairs(rects) do
    tui.setColor(({ "hot_pink", "cyan", "gold" })[i])
    tui.rectangle("line", rect)
    tui.printf(tostring(sizes[i]), rect.x, rect.y + 1, rect.width, "center")
  end
end

show(1, 10, "*")
show(4, "25%", "*", "25%")
show(7, "*", "2*", "*")
show(10, 8, "*", "30%")
