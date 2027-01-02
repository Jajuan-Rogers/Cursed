-- Finds files below the current folder by a few letters of their name, without taking the whole
-- screen. Prints the chosen ones.
--   luajit examples/find_file.lua
local tui = require("cursed")

local files = assert(tui.fs.walk(".", { limit = 20000 }))
local query = tui.textbox({ placeholder = "Type to search, Space marks, Enter takes" })
local found = tui.list({ multi_select = true, highlight_symbol = "> ", marked_style = "yellow" })
local chosen, result = {}, {}

local function search()
  found:set_items(tui.tbl.slice(tui.str.fuzzyFilter(files, query:text()), 1, 200)):select(1)
  for row, name in ipairs(found.items) do found:mark(row, chosen[name] == true) end
end

query.changed = search

function found.marked_changed()
  for row, name in ipairs(found.items) do chosen[name] = found:is_marked(row) or nil end
end

local function finish()
  result = tui.tbl.keys(chosen)
  if #result == 0 then result = { (select(2, found:selected())) } end
  tui.event.quit()
end

query.activated, found.activated = finish, finish

function tui.load() search() end

function tui.draw()
  local line, list, bottom = tui.rows(1, "*", 1)
  tui.graphics.draw(query, line)
  tui.graphics.draw(found, list)
  tui.setColor("gray")
  tui.print(#files .. " files, " .. tui.tbl.count(chosen) .. " marked. Tab: list, Esc: quit",
    bottom.x, bottom.y)
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
  -- The arrow keys work while typing, too.
  if key == "up" or key == "down" then found:handle_key(key) end
end

tui.run({ inline = 12, exit = false })
for _, name in ipairs(result) do print(name) end
