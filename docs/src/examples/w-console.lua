--@ size: 60x9
--@ play: 4
local tui = require("cursed")

local log = tui.console({ title = " Server ", border = "rounded",
  border_style = "cyan" })
local paths = { "/", "/login", "/api/users", "/style.css" }

tui.timer.every(0.4, function()
  log:print(os.date("%H:%M:%S"), "GET", tui.tbl.pick(paths),
    math.random(2, 90) .. " ms")
end)

function tui.draw() tui.graphics.draw(log) end

tui.run()
