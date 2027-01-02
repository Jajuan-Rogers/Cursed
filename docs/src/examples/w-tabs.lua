--@ size: 56x9
--@ explore: left right click(3,2,8,1) click(14,2,8,1) click(25,2,10,1)
local tui = require("cursed")

local pages = tui.tabs({
  titles = { "Home", "Charts", "Settings" },
  padding = 2,
  divider = "",
  style = "gray",
  highlight_style = { fg = "black", bg = "cyan" },
})

local text = {
  "Each page is a branch in tui.draw.",
  "Draw only what the page needs.",
  "Widgets that are not drawn get no input.",
}

function tui.draw()
  tui.graphics.draw(pages, 2, 2, 54, 1)
  tui.setColor("#3a4060")
  tui.line(1, 3, 56, 3)
  tui.setColor("white")
  tui.printf(text[pages.selected], 3, 5, 50)
end

tui.run()
