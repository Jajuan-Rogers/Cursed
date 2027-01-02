--@ size: 46x8
local tui = require("cursed")

local builds = tui.list({
  items = {
    { text = "✓ build 128   passed", style = "light_green" },
    { text = "✗ build 127   failed",
      style = { fg = "tomato", attrs = "bold" } },
    { text = "● build 126   running", style = "gold" },
    { text = "  build 125   canceled",
      style = { fg = "gray", attrs = "strike" } },
  },
})

function tui.draw() tui.graphics.draw(builds, 3, 2, 40, 5) end

tui.run()
