--@ size: 60x14
--@ play: 0.8 tab 0.4 space 0.5 down 0.3 space 0.5 down 0.4 delete 0.9 up 0.3 ctrl+s 2.4
local tui = require("cursed")

local path = tui.fs.join(tui.fs.dataDirectory("watchlist"), "films.json")
local text = tui.fs.read(path)       -- nil the first time
local data = text and tui.json.decode(text)
  or { titles = { "Alien", "Blade Runner", "Tron" }, seen = {} }
local status = ""

local films = tui.list({
  items = data.titles,
  selected = 1,
  multi_select = true,
  marked = data.seen,
  marked_symbol = "✓ ",
  unmarked_symbol = "  ",
  marked_style = "gray",
  highlight_style = { fg = "white", bg = "#5b2a86" },
})
local entry = tui.textbox({
  placeholder = "Add a film and press Enter",
  border = "rounded",
})

-- Shows the titles again and keeps the marks.
local function refresh(row)
  films:set_items(data.titles):select(row)
  for _, seen in ipairs(data.seen) do films:mark(seen) end
end

local function save()
  local ok, err = tui.fs.write(path, tui.json.encode(data, true))
  status = ok and "Saved" or err
  tui.timer.after(2, function() status = "" end)
end

function entry.activated(self)
  if tui.str.isBlank(self:text()) then return end
  table.insert(data.titles, self:text())
  refresh(#data.titles)
  self:clear()
end

function films.marked_changed(self, rows) data.seen = rows end

function tui.draw()
  local top, body, footer = tui.rows(3, "*", 1)
  tui.graphics.draw(entry, top)

  tui.setColor("hot_pink")
  tui.setLineStyle("rounded")
  tui.graphics.draw(films, tui.panel(body, " Watchlist "))

  tui.setColor("gray")
  tui.print("Space: seen  Del: remove  Ctrl+S: save  Esc: quit", 2, footer.y)
  tui.setColor("light_green")
  tui.printf(status, footer, "right")
end

function tui.keypressed(key, mods)
  local row = films:selected()
  if key == "escape" then
    tui.event.quit()
  elseif key == "s" and mods.ctrl then
    save()
  elseif key == "delete" and row then
    table.remove(data.titles, row)
    data.seen = {}
    refresh(math.min(row, #data.titles))
  end
end

tui.run()
