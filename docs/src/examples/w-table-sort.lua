--@ size: 46x9
--@ explore: n s
local tui = require("cursed")

local files = { { name = "map.lua", size = 8200 },
  { name = "ai.lua", size = 41000 }, { name = "main.lua", size = 950 } }
local view = tui.table({ header = { "Name", "Size" }, widths = { "*", 10 } })

local function show(key, descending)
  local sorted = tui.tbl.sortBy(files, key, descending)
  view:set_rows(tui.tbl.map(sorted, function(file)
    return { file.name, tui.str.padStart(tui.str.bytes(file.size), 10) }
  end))
end

function tui.load() show("name") end

function tui.keypressed(key)
  if key == "n" then show("name") end
  if key == "s" then show("size", true) end
end

function tui.draw()
  tui.graphics.draw(view, 2, 2, 42, 4)
  tui.setColor("gray")
  tui.print("n: by name   s: biggest first", 2, 8)
end

tui.run()
