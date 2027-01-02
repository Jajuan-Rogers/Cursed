--@ size: 56x10
--@ play: 0.5 "unsaved text" 0.5 escape 1 n 0.8 escape 0.8
local tui = require("cursed")

local editor = tui.textbox({ multiline = true, border = "rounded",
  title = " Draft " })
local changed = false
local ask = tui.modal({ title = " Quit ", width = 34, height = 5,
  close_on_esc = false })

function editor.changed() changed = true end

function ask.keypressed(self, key)
  if key == "y" then
    changed = false
    tui.event.quit()
  elseif key == "n" or key == "escape" then
    self:close()
  end
end

function tui.quit()             -- asked before the app ends
  if changed then
    ask:open()
    return true                 -- stay
  end
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

function tui.draw()
  tui.graphics.draw(editor)
  tui.graphics.modal(ask, function(area)
    tui.printf("Quit without saving?\ny: yes   n: no", area, "center")
  end)
end

tui.run()
