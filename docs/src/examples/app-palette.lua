--@ size: 64x14
--@ play: 0.6 ctrl+p 0.7 "th" 0.7 down 0.4 enter 1 ctrl+p 0.5 "qu" 0.8 escape 0.8
local tui = require("cursed")

local status, background = "Ctrl+P opens the commands", "#0e101a"
local commands = {
  { name = "Theme: Ink", run = function() background = "#0e101a" end },
  { name = "Theme: Plum", run = function() background = "#2a1230" end },
  { name = "Theme: Sea", run = function() background = "#0c2730" end },
  { name = "File: Save", run = function() status = "Saved" end },
  { name = "App: Quit", run = function() tui.event.quit() end },
}

local palette = tui.modal({ width = 40, height = 9, title = " Commands " })
local input = tui.textbox({ placeholder = "Type a command" })
local results = tui.list({ highlight_style = { bg = "#5b2a86" } })
local matches

local function search()
  matches = tui.str.fuzzyFilter(commands, input:text(), "name")
  results:set_items(tui.tbl.map(matches, "name")):select(1)
end

local function run_selected()
  local command = matches[results:selected()]
  if not command then return end
  palette:close()
  status = command.name
  command.run()
end

input.changed = search
input.activated = run_selected
results.activated = run_selected

function palette.keypressed(_, key) -- arrows while typing
  if key == "up" or key == "down" then results:handle_key(key) end
end

function tui.keypressed(key, mods)
  if key == "p" and mods.ctrl then
    input:clear()
    search()
    palette:open()
    tui.gui.setFocus(input)
  end
end

function tui.draw()
  tui.setBackgroundColor(background)
  tui.print(status, 3, 2)
  tui.graphics.modal(palette, function(area)
    tui.graphics.draw(input, area.x, area.y, area.width, 1)
    tui.graphics.draw(results, area.x, area.y + 2, area.width,
      area.height - 2)
  end)
end

tui.run()
