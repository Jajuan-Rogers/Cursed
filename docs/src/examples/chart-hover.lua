--@ coarse: yes
--@ size: 64x13
--@ play: 0.3 glide(10,5,60,8,2.5) 0.4
--@ mode: octant
local tui = require("cursed")

local chart = tui.chart({ series = { { name = "price", color = "gold" } } })
local prices, price = {}, 50
for i = 1, 60 do
  price = price + math.random(-5, 5)
  prices[i] = price
end
chart:set("price", prices)

function tui.draw() tui.graphics.draw(chart) end -- it follows the mouse

tui.run()
