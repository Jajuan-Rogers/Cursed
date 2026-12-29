local ChartApi = require("cursed.chart_api")
local Console = require("cursed.core.console")
local MediaApi = require("cursed.media_api")
local WidgetsApi = require("cursed.widgets_api")
local raw = require("cursed.raw")
local Session = require("cursed.session")

---@class Cursed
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
TUI.list = WidgetsApi.list
TUI.table = WidgetsApi.table
TUI.tabs = WidgetsApi.tabs
TUI.paragraph = WidgetsApi.paragraph
TUI.gauge = WidgetsApi.gauge
TUI.sparkline = WidgetsApi.sparkline
TUI.barchart = WidgetsApi.barchart
TUI.canvas = WidgetsApi.canvas
TUI.progress = WidgetsApi.progress
--- Interactive widgets. Types are in types/cursed.lua.
TUI.checkbox = WidgetsApi.checkbox
TUI.big_text = WidgetsApi.big_text
TUI.scrollbar = WidgetsApi.scrollbar
TUI.scroll_area = WidgetsApi.scroll_area
TUI.tree = WidgetsApi.tree
TUI.menu = WidgetsApi.menu
TUI.modal = WidgetsApi.modal
TUI.pie = WidgetsApi.pie
TUI.terminal = WidgetsApi.terminal
TUI.repl = WidgetsApi.repl
TUI.image = MediaApi.image
TUI.video = MediaApi.video

-- tui.console already is the cursed.raw console that prints to stdout. Calling it
-- makes a log pane for g.draw.
Console.__call = function(_, opts) return WidgetsApi.console(opts) end

return TUI
