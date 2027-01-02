--@ size: 60x11
--@ explore: up down
local tui = require("cursed")

local files

tui.run({
  load = function()
    files = tui.list({ items = { "main.lua", "conf.lua" }, selected = 1 })
  end,
  draw = function(g)
    local top, bottom = g.split_v("*", 1)
    local left, right = g.split_h(top, 20, "*")
    g.draw(files, g.box(left, "Files"))
    g.text(g.box(right, "Size"), "screen: ", g.width, " x ", g.height)
    g.color("gray")
    g.print(1, bottom.y, "q quits")
  end,
  keypressed = function(key, mods)
    if files:handle_key(key, mods) then return end
    if key == "q" then tui.quit() end
  end,
})
