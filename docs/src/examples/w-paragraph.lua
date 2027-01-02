--@ size: 56x10
--@ explore: up down
local tui = require("cursed")

local help = tui.paragraph({
  title = " Help ",
  border = "rounded",
  wrap = true,
  text = {
    { { text = "Moving  ", style = { fg = "cyan", attrs = "bold" } },
      "Use the arrow keys." },
    "",
    "Every line is a string, or a list of pieces with their own"
      .. " style. Long lines are wrapped between words.",
    "",
    { text = "The end.", style = { fg = "gray", attrs = "italic" } },
  },
})

function tui.keypressed(key)
  if key == "down" then help.scroll_y = math.min(help.scroll_y + 1, 3) end
  if key == "up" then help.scroll_y = math.max(0, help.scroll_y - 1) end
end

function tui.draw() tui.graphics.draw(help, 1, 1, 56, 8) end

tui.run()
