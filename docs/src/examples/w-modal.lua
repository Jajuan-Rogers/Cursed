--@ size: 56x12
--@ explore: d y escape
local tui = require("cursed")

local status = "Press d to delete the file"
local confirm = tui.modal({
  title = " Delete ",
  width = 36,
  height = 6,
  border_style = "tomato",
})

function confirm.keypressed(self, key)
  if key == "y" then
    status = "Deleted. Press d to delete it again"
    self:close()
  end
end

function tui.keypressed(key)
  if key == "d" then confirm:open() end
end

function tui.draw()
  tui.print(status, 3, 2)
  tui.print("save.dat   12 KB", 3, 4)
  tui.graphics.modal(confirm, function(area)
    tui.printf("Really delete save.dat?\n\ny: yes   Esc: no",
      area, "center")
  end)
end

tui.run()
