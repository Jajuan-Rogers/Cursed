local ChartApi = require("cursed.chart_api")
local raw = require("cursed.raw")
local Session = require("cursed.session")

local TUI = { raw = raw }

-- Every cursed.raw export stays available here until 1.0, except that `run` also
-- accepts a single Layer 1 table.
for name, value in pairs(raw) do TUI[name] = value end

TUI.run = Session.dispatch
TUI.quit = Session.quit
TUI.redraw = Session.redraw
TUI.time = Session.time
TUI.sleep = Session.sleep

TUI.chart = ChartApi.new

return TUI
