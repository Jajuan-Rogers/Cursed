--@ size: 46x9
--@ explore: up down left right
local tui = require("cursed")

local sheet = tui.table({
  selection = "cell",
  selected = 1,
  selected_column = 2,
  header = { "", "Mon", "Tue", "Wed" },
  rows = {
    { "Ada", "8", "7", "6" },
    { "Bob", "4", "8", "8" },
    { "Cy", "0", "5", "9" },
  },
  highlight_style = { fg = "black", bg = "hot_pink" },
  row_highlight_style = { bg = "#2a2036" },
  column_highlight_style = { bg = "#2a2036" },
})

function tui.draw()
  tui.graphics.draw(sheet, 2, 2, 42, 5)
  local row, column, cell = sheet:selected_cell()
  tui.setColor("gray")
  tui.print(("row %d, column %d: %s"):format(row, column, cell), 2, 8)
end

tui.run()
