--@ size: 46x10
--@ explore: up down space ctrl+a shift+down
--@ states: 140
local tui = require("cursed")

local status = "nothing marked"
local files = tui.list({
  items = { "main.lua", "conf.lua", "player.lua", "level.lua" },
  selected = 1,
  multi_select = true,
  marked_style = "light_green",
})

function files.marked_changed(self, rows)
  local _, names = self:marked()
  status = #rows .. " marked: " .. table.concat(names, " ")
end

function tui.draw()
  tui.graphics.draw(files, 2, 2, 42, 4)
  tui.setColor("gray")
  tui.printf(status, 2, 8, 44)
end

tui.run()
