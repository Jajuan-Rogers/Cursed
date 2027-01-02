--@ size: 60x8
--@ play: 0.4 right 0.5 right 0.5 right 0.5 left 0.8
--@ fps: 15
local tui = require("cursed")

local tabs = { "Inbox", "Drafts", "Sent", "Trash" }
local selected, marker = 1, 1

function tui.keypressed(key)
  if key == "right" then selected = tui.math.wrap(selected + 1, 1, #tabs) end
  if key == "left" then selected = tui.math.wrap(selected - 1, 1, #tabs) end
end

function tui.update(dt)
  marker = tui.math.damp(marker, selected, 12, dt) -- glides there
end

function tui.draw()
  for i, name in ipairs(tabs) do
    tui.setColor(i == selected and "white" or "gray")
    tui.printf(name, i * 13 - 9, 3, 12, "center")
  end
  tui.setColor("hot_pink")
  tui.rectangle("fill", marker * 13 - 9, 4, 12, 1)
end

tui.run()
