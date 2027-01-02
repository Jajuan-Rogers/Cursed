--@ size: 56x10
--@ play: 0.5 rightclick(20,3) 0.7 down 0.4 down 0.5 enter 1 rightclick(36,5) 0.8 escape 0.8
local tui = require("cursed")

local status = "Right click anywhere"
local popup = tui.menu({ mode = "popup", border = "rounded",
  items = { "Copy", "Rename", "Delete" } })

function popup.activated(self, item) status = item end

function tui.mousepressed(x, y, button)
  if button == 2 then popup:open(x, y) end
end

function tui.draw()
  tui.setColor("gray")
  tui.print(status, 2, 1)
  tui.graphics.draw(popup)
end

tui.run()
