--@ size: 60x8
local tui = require("cursed")

function tui.draw()
  tui.setColor("hot_pink")
  tui.print("Hello from Cursed!", 3, 2)
  tui.setColor("gray")
  tui.print("Press Esc to quit.", 3, 4)
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

tui.run()
