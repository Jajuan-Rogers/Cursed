--@ size: 34x6
--@ explore: up down
local tui = require("cursed")

local files = tui.list({ "a.lua", "b.lua", "c.lua" }):select(1)

function tui.draw()
  tui.graphics.draw(files, 3, 2, 20, 4)
end

tui.run()
