--@ size: 56x12
--@ play: 4
--@ fps: 12
local tui = require("cursed")

local time = 0
local card = tui.layer({ width = 26, height = 7, opacity = 0.85 })

function tui.update(dt)
  time = time + dt
  card:set_position(16 + 12 * math.sin(time * math.pi / 2), 3)
end

local function draw_card(area)
  tui.clear("#1b1030")
  tui.setColor("hot_pink")
  tui.rectangle("line", area)
  tui.setColor("white")
  tui.printf("This layer moves.\nThe text below\nshines through.",
    1, 3, area.width, "center")
end

function tui.draw()
  tui.setColor("#3fc1d6")
  for y = 1, 12 do
    tui.print(("cursed "):rep(8), 1 + y % 3, y)
  end
  tui.graphics.layer(card, draw_card)
end

tui.run()
