--@ size: 66x12
--@ mode: shell
--@ play: 0.7 down 0.4 down 0.6 enter 1
--@ command: luajit pick.lua
local tui = require("cursed")

local branches = tui.list({ items = { "main", "devel", "fix-crash" },
  selected = 1, highlight_symbol = "❯ ", highlight_style = "hot_pink" })
local chosen

function branches.activated(self, row)
  chosen = self.items[row]
  tui.event.quit()
end

function tui.draw()
  tui.print("Which branch?", 1, 1)
  tui.graphics.draw(branches, 1, 2, 30, 3)
end

tui.run({ inline = 4, inline_clear = true, exit = false })

print("You chose " .. tostring(chosen))
