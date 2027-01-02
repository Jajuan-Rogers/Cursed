--@ size: 46x12
--@ play: 0.6 "ma" 0.9 "in" 0.9 backspace 0.2 backspace 0.2 backspace 0.2 backspace 0.5 "rdm" 1.2
local tui = require("cursed")

local files = { "src/main.lua", "src/map.lua", "src/player.lua",
  "README.md", "Makefile", "docs/manual.md", "conf.lua" }

local search = tui.textbox({ placeholder = "Type to filter" })
local results = tui.list({ items = files, selected = 1 })

function search.changed(self, text)
  results:set_items(tui.str.fuzzyFilter(files, text)):select(1)
end

function tui.draw()
  tui.graphics.draw(search, 2, 2, 42, 1)
  tui.graphics.draw(results, 2, 4, 42, 8)
end

tui.run()
