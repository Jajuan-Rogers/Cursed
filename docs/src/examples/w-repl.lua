--@ size: 60x11
--@ play: 0.6 "1 + 1" 0.3 enter 0.7 "name = 'Ada'" 0.3 enter 0.6 "name:upper()" 0.3 enter 0.8 "os.exit()" 0.3 enter 1.2
local tui = require("cursed")

local prompt = tui.repl({ title = " Lua ", border = "rounded",
  prompt = "> ", prompt_style = "hot_pink" })

function tui.draw() tui.graphics.draw(prompt) end

tui.run()
