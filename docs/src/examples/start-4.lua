--@ size: 60x14
--@ play: 0.8 "Akira" 0.5 enter 0.7 "Solaris" 0.5 enter 0.7 tab 0.5 down 0.3 down 0.3 down 1.2
local tui = require("cursed")

local titles = { "Alien", "Blade Runner", "Tron" }
local films = tui.list({
  items = titles,
  selected = 1,
  highlight_style = { fg = "white", bg = "#5b2a86" },
})
local entry = tui.textbox({
  placeholder = "Add a film and press Enter",
  border = "rounded",
})

function entry.activated(self)
  if tui.str.isBlank(self:text()) then return end
  table.insert(titles, self:text())
  films:set_items(titles):select(#titles)
  self:clear()
end

function tui.draw()
  local top, body, footer = tui.rows(3, "*", 1)
  tui.graphics.draw(entry, top)

  tui.setColor("hot_pink")
  tui.setLineStyle("rounded")
  tui.graphics.draw(films, tui.panel(body, " Watchlist "))

  tui.setColor("gray")
  tui.print("Tab switches, Esc quits", footer.x + 1, footer.y)
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

tui.run()
