--@ size: 60x15
--@ play: 0.4 drag(6,3,28,12,0.9) 0.2 click(14,15) 0.2 drag(30,3,8,12,0.9) 0.2 click(24,15) 0.2 drag(36,8,56,8,0.7) 0.8
local tui = require("cursed")

local colors = { "hot_pink", "cyan", "gold", "light_green", "white" }
local color, strokes = 1, {}

local function paint(x, y)
  if y < 15 then strokes[#strokes + 1] = { x = x, y = y, color = color } end
end

function tui.mousepressed(x, y)
  if y == 15 then color = math.min(#colors, math.floor((x - 1) / 10) + 1) end
  paint(x, y)
end

function tui.mousemoved(x, y)
  if tui.mouse.isDown(1) then paint(x, y) end
end

function tui.keypressed(key)
  if key == "c" then strokes = {} end
  if key == "escape" then tui.event.quit() end
end

function tui.draw()
  for _, dot in ipairs(strokes) do
    tui.setColor(colors[dot.color])
    tui.circle("fill", dot.x, dot.y, 2)
  end
  for i, name in ipairs(colors) do
    tui.setColor(name)
    tui.rectangle("fill", i * 10 - 9, 15, 10, 1)
    if i == color then
      tui.setColor("black")
      tui.print("●", i * 10 - 4, 15)
    end
  end
end

tui.run()
