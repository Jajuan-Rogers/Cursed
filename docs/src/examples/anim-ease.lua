--@ size: 60x12
--@ play: 2.6
--@ fps: 15
local tui = require("cursed")

local names = { "linear", "out_quad", "in_out_cubic", "out_expo",
  "out_back", "out_bounce" }
local tweens = {}
for i, name in ipairs(names) do
  tweens[i] = tui.Tween.new(18, 54, 1.8, tui.Ease[name])
end

function tui.update(dt)
  for _, tween in ipairs(tweens) do tween:step(dt) end
end

function tui.draw()
  for i, name in ipairs(names) do
    tui.setColor("gray")
    tui.print(name, 2, i * 2 - 1)
    tui.setColor("hot_pink")
    tui.rectangle("fill", tweens[i]:value(), i * 2 - 1, 3, 1)
  end
end

tui.run()
