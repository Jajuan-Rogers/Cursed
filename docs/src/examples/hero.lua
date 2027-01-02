--@ coarse: yes
--@ size: 84x23
--@ play: 6
--@ fps: 10
local tui = require("cursed")

local time = 0
local title = tui.big_text({ text = "CURSED", mode = "halfblock" })
local glass = tui.layer({ x = 20, y = 5, width = 46, height = 13 })
local colors = { "#ff4f9a", "#ff6fae", "#c77dff", "#7aa8ff", "#4fe0f0" }

function tui.update(dt) time = time + dt end

local function wave(y, height, speed, color)
  local points = {}
  for x = 0.5, 84, 0.5 do
    points[#points + 1] = x
    points[#points + 1] = y + height * math.sin(x / 11 + time * speed)
      * math.cos(x / 29 - time * speed / 2)
  end
  tui.setColor(color)
  tui.points(points)
end

local function card(area)
  tui.clear("#0b0c14d8")
  tui.setColor("#8a8fb0")
  tui.setLineStyle("rounded")
  tui.rectangle("line", area)
  for row = 1, 8 do -- one color for each row of the title
    local shade = colors[(math.floor(row / 2 + time * 3) % #colors) + 1]
    tui.setScissor(1, row + 2, area.width, 1)
    tui.graphics.draw(title:set_color(shade), 6, 3, 36, 8)
  end
  tui.setScissor()
  tui.setColor("#c9cde0")
  tui.printf("LÖVE, for the terminal", 1, 9, area.width, "center")
  tui.setColor("#7d839c")
  tui.printf("these pictures are its real output", 1, 11, area.width, "center")
end

function tui.draw()
  tui.setBackgroundColor("#0b0c14")
  for i = 1, 7 do
    wave(3 + i * 3, 4 + i % 3, math.pi / 3 * (1 + i % 2), i % 2 == 0 and "#ff4f9a" or "#37b6d0")
  end
  for i = 1, 3 do
    local angle = time * 1.0472 + i * 2.1
    tui.setColor(colors[i * 2 - 1])
    tui.circle("fill", 42 + 36 * math.cos(angle), 12 + 9 * math.sin(angle), 3)
  end
  tui.graphics.layer(glass, card)
end

tui.run()
