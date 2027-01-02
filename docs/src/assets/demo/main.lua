-- The entry point.
local tui = require("cursed")

function tui.draw()
  tui.print("Hi!", 1, 1)
end

tui.run()
