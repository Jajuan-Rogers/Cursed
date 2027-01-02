--@ size: 64x12
--@ play: 1.2 resize(36,12) 1.4 resize(64,12) 1
local tui = require("cursed")

local function pane(rect, title, color)
  tui.setColor(color)
  tui.panel(rect, title)
end

function tui.draw()
  local files, preview
  if tui.getWidth() >= 50 then
    files, preview = tui.columns("35%", "*") -- side by side
  else
    files, preview = tui.rows("40%", "*")    -- below each other
  end
  pane(files, " files ", "cyan")
  pane(preview, " preview ", "hot_pink")
end

tui.run()
