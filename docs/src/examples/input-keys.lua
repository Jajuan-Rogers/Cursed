--@ size: 60x10
--@ play: 0.5 a 0.5 shift+b 0.5 up 0.5 space 0.5 enter 0.5 ctrl+s 0.5 f5 0.5 pagedown 1
local tui = require("cursed")

local log = tui.console({ title = " tui.keypressed ", border = "rounded" })

function tui.keypressed(key, mods)
  local held = (mods.ctrl and "ctrl " or "")
    .. (mods.shift and "shift " or "") .. (mods.alt and "alt " or "")
  log:print(("key = %-12q %s"):format(key, held))
  if key == "escape" then tui.event.quit() end
end

function tui.draw() tui.graphics.draw(log) end

tui.run()
