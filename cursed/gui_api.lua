local Session = require("cursed.session")

---Widgets and the keyboard focus.
---
---A widget that is drawn with `tui.graphics.draw` handles input by itself:
---
---- A click or Tab gives it the focus. Keys go to the widget with the focus.
---- The first widget has the focus until another one is chosen.
---- Input that a widget uses does not reach `tui.keypressed`, `tui.mousepressed` or
---  `tui.wheelmoved`.
---- `widget.changed` and `widget.activated` are called, if you set them.
---- `widget.interactive = false` keeps input away from a widget.
---
---```lua
---local files = tui.list({ "a.lua", "b.lua" })
---function files.activated(list, row) open(row) end
---```
---@class Cursed.GuiModule
local GuiApi = {}

local function current_gui(name)
  local session = Session.current()
  if session == nil then
    error("tui.gui." .. name .. " can only be used while the app is running", 3)
  end
  return session.gui
end

---Gives a widget the keyboard focus, as of the next frame in which it is drawn.
---
---`nil` returns to the first widget. `false` takes the focus from all of them.
---@param widget? Cursed.Widget|false
function GuiApi.setFocus(widget) current_gui("setFocus").chosen = widget end

---Returns the widget that gets the keys.
---@return Cursed.Widget? widget
---@nodiscard
function GuiApi.getFocus() return current_gui("getFocus").focused end

---Moves the focus to the next widget, like Tab.
---@param backwards? boolean Like Shift+Tab.
function GuiApi.focusNext(backwards) current_gui("focusNext"):move_focus(backwards and -1 or 1) end

return GuiApi
