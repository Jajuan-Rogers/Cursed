--@ size: 56x7
--@ play: 5
local tui = require("cursed")

local values = {}
local line = tui.sparkline({ data = values, style = "cyan",
  title = " Requests per second ", border = "rounded" })

tui.timer.every(0.1, function()
  local last = values[#values] or 50
  values[#values + 1] = tui.math.clamp(last + math.random(-15, 15), 5, 100)
  if #values > 54 then table.remove(values, 1) end
end)

function tui.load()
  for i = 1, 40 do values[i] = 50 + 30 * math.sin(i / 4) end
end

function tui.draw() tui.graphics.draw(line) end

tui.run()
