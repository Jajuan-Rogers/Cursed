--@ size: 60x10
--@ play: 0.6 "help" 0.3 enter 0.8 "add 3 4" 0.3 enter 0.8 "fly" 0.3 enter 1
local tui = require("cursed")

local commands = {
  help = function() return "Commands: help, add A B" end,
  add = function(a, b) return tonumber(a) + tonumber(b) end,
}

local console = tui.repl({
  mode = "custom",
  prompt = "game> ",
  eval = function(line)
    local words = tui.str.split(line)
    local command = commands[words[1]]
    if not command then error("unknown command: " .. line, 0) end
    return command(words[2], words[3])
  end,
})

function tui.draw() tui.graphics.draw(console, 1, 1, 60, 10) end

tui.run()
