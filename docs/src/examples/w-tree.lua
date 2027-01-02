--@ size: 46x12
--@ explore: up down left right enter click(1,2,46,1) click(1,3,46,1) click(1,4,46,1) click(1,5,46,1)
--@ states: 150
local tui = require("cursed")

local files = tui.tree({
  title = " Project ",
  border = "rounded",
  nodes = {
    { label = "src", expanded = true, children = {
      "main.lua",
      { label = "enemies", children = { "bat.lua", "ghost.lua" } },
    } },
    { label = "assets", children = { "ship.png", "theme.ogg" } },
    "README.md",
  },
  guide_style = "#555b78",
})

function tui.load() files:select(1) end

function tui.draw() tui.graphics.draw(files) end

tui.run()
