--@ size: 56x10
--@ explore: "1" "2" "3"
local tui = require("cursed")

local cards, front = {}, 3
for i, color in ipairs({ "#d1306f", "#1a8fa3", "#b88700" }) do
  cards[i] = { color = color, layer = tui.layer({
    x = i * 9 - 4, y = i + 1, width = 24, height = 5 }) }
end

function tui.keypressed(key)
  front = tonumber(key) or front
end

function tui.draw()
  for i, card in ipairs(cards) do
    card.layer:set_z(i == front and 10 or i)
    tui.graphics.layer(card.layer, function(area)
      tui.clear(card.color)
      tui.print(" card " .. i, 1, 1)
    end)
  end
end

tui.run()
