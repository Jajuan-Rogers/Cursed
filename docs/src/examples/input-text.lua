--@ size: 60x6
--@ play: 0.6 "Hello, Wörld" 0.4 backspace 0.15 backspace 0.15 backspace 1
local tui = require("cursed")

local text = ""

function tui.textinput(typed) text = text .. typed end

function tui.keypressed(key)
  if key == "backspace" then text = tui.str.sub(text, 1, -2) end
end

function tui.draw()
  tui.print({ "gray", "> ", "white", text, "hot_pink", "▏" }, 3, 3)
end

tui.run()
