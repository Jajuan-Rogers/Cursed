--@ size: 56x12
--@ play: 0.5 enter 0.5 "Level 2" 0.5 enter 1 enter 0.8 escape 0.8
local tui = require("cursed")

local levels = tui.list({ items = { "Level 1" }, selected = 1 })
local name = tui.textbox({ border = "rounded", placeholder = "Name" })
local dialog = tui.modal({ title = " New level ", width = 32, height = 7 })

function levels.activated()
  name:clear()
  dialog:open()
end

function name.activated(self)
  local items = tui.tbl.concat(levels.items, { self:text() })
  levels:set_items(items):select(#items)
  dialog:close()
end

function tui.draw()
  tui.graphics.draw(levels, 3, 2, 30, 8)
  tui.graphics.modal(dialog, function(area)
    tui.graphics.draw(name, area.x, area.y, area.width, 3)
    tui.setColor("gray")
    tui.print("Enter saves, Esc cancels", area.x + 1, area.y + 4)
  end)
end

tui.run()
