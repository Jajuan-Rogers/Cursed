--@ size: 60x7
--@ play: 0.7 paste(first line\nsecond line\nthird line) 1.5
local tui = require("cursed")

local lines = {}

function tui.pasted(text) lines = tui.str.lines(text) end

function tui.draw()
  tui.setColor("gray")
  tui.print("Paste something. Lines: " .. #lines, 2, 1)
  tui.setColor("light_green")
  for i, line in ipairs(lines) do tui.print(i .. "  " .. line, 2, i + 2) end
end

tui.run()
