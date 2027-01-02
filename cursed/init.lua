local ChartApi = require("cursed.chart_api")
local Console = require("cursed.core.console")
local Event = require("cursed.event")
local Graphics = require("cursed.graphics")
local GuiApi = require("cursed.gui_api")
local Keyboard = require("cursed.keyboard")
local MediaApi = require("cursed.media_api")
local Mouse = require("cursed.mouse")
local Timer = require("cursed.timer")
local WidgetsApi = require("cursed.widgets_api")
local Window = require("cursed.window")
local raw = require("cursed.raw")
local Session = require("cursed.session")

---@class Cursed
local TUI = { raw = raw }

-- Every cursed.raw export stays available here until 1.0, except that `run` also
-- accepts a single Layer 1 table.
for name, value in pairs(raw) do TUI[name] = value end

TUI.graphics = Graphics
TUI.keyboard = Keyboard
TUI.mouse = Mouse
TUI.timer = Timer
TUI.event = Event
TUI.window = Window
TUI.gui = GuiApi

-- Shorthands. There is none for tui.graphics.draw, because tui.draw is the callback.
TUI.print = Graphics.print
TUI.printf = Graphics.printf
TUI.line = Graphics.line
TUI.rectangle = Graphics.rectangle
TUI.circle = Graphics.circle
TUI.ellipse = Graphics.ellipse
TUI.polygon = Graphics.polygon
TUI.points = Graphics.points
TUI.clear = Graphics.clear
TUI.setColor = Graphics.setColor
TUI.getColor = Graphics.getColor
TUI.setBackgroundColor = Graphics.setBackgroundColor
TUI.getBackgroundColor = Graphics.getBackgroundColor
TUI.setStyle = Graphics.setStyle
TUI.setLineStyle = Graphics.setLineStyle
TUI.setDecimals = Graphics.setDecimals
TUI.setScissor = Graphics.setScissor
TUI.push = Graphics.push
TUI.pop = Graphics.pop
TUI.translate = Graphics.translate
TUI.origin = Graphics.origin
TUI.getWidth = Graphics.getWidth
TUI.getHeight = Graphics.getHeight
TUI.getDimensions = Graphics.getDimensions
TUI.getTextWidth = Graphics.getTextWidth
TUI.rows = Graphics.rows
TUI.columns = Graphics.columns
TUI.inset = Graphics.inset
TUI.panel = Graphics.panel
Session.set_library(TUI)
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
-- Interactive widgets. Types are in cursed/types/cursed.lua.
TUI.checkbox = WidgetsApi.checkbox
TUI.textbox = WidgetsApi.textbox
TUI.big_text = WidgetsApi.big_text
TUI.scrollbar = WidgetsApi.scrollbar
TUI.scroll_area = WidgetsApi.scroll_area
TUI.tree = WidgetsApi.tree
TUI.menu = WidgetsApi.menu
TUI.modal = WidgetsApi.modal
TUI.layer = WidgetsApi.layer
TUI.pie = WidgetsApi.pie
TUI.terminal = WidgetsApi.terminal
TUI.repl = WidgetsApi.repl
TUI.image = MediaApi.image
TUI.video = MediaApi.video

-- tui.console already is the cursed.raw console that prints to stdout. Calling it
-- makes a log pane for g.draw.
Console.__call = function(_, opts) return WidgetsApi.console(opts) end

return TUI
