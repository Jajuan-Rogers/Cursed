--@ size: 56x11
--@ play: 0.5 "Dear Ada," 0.2 enter 0.2 enter 0.2 "the terminal is a fine place to write letters." 0.6 shift+up 0.4 shift+home 0.9 left 0.8
local tui = require("cursed")

local letter = tui.textbox({
  multiline = true,
  title = " Letter ",
  border = "rounded",
  selection_style = { bg = "#5b2a86" },
})

function tui.draw()
  tui.graphics.draw(letter, 1, 1, 56, 9)
  local line, column = letter:cursor()
  tui.setColor("gray")
  tui.print(("line %d, column %d of %d lines"):format(
    line, column, letter:line_count()), 2, 11)
end

tui.run()
