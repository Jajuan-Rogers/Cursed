--@ size: 64x19
local tui = require("cursed")

local y = 0
local texts = {}
for i, mode in ipairs({ "ascii", "halfblock", "sextant", "octant" }) do
  texts[i] = tui.big_text({ text = "Abc 123", mode = mode, color = "cyan" })
end

function tui.draw()
  local row = 1
  for _, text in ipairs(texts) do
    local _, height = text:measure()
    tui.setColor("gray")
    tui.print(text.mode, 1, row)
    tui.graphics.draw(text, 12, row, 52, height)
    row = row + height + 1
  end
end

tui.run()
