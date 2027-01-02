--@ size: 56x7
--@ play: 0.6 "Hello wrold" 0.6 ctrl+left 0.3 ctrl+shift+right 0.6 "world" 0.9 ctrl+z 0.9 ctrl+y 1
local tui = require("cursed")

local name = tui.textbox({
  title = " Message ",
  border = "rounded",
  placeholder = "Say something",
})

function tui.draw()
  tui.graphics.draw(name, 2, 2, 52, 3)
  tui.setColor("gray")
  tui.print(name:length() .. " characters", 3, 6)
end

tui.run()
