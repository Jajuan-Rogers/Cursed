local Sanitize = require("cursed.core.sanitize")
local Session = require("cursed.session")

---The terminal window.
---@class Cursed.Window
local Window = {}

---Sets the title of the window or tab. The old one returns when the app ends, if the
---terminal supports that.
---@param title string
function Window.setTitle(title)
  local session = Session.current()
  if session == nil or session.renderer == nil then
    error("tui.window.setTitle can only be used while the app is running", 2)
  end
  if type(title) ~= "string" and type(title) ~= "number" then
    error("tui.window.setTitle expects text", 2)
  end
  session.renderer:set_title(Sanitize.text(title))
end

---Returns the size of the app in cells: that of the terminal, or fewer rows in inline mode.
---Works everywhere, also in `tui.load`.
---@return integer width
---@return integer height
---@nodiscard
function Window.getDimensions()
  local session = Session.current()
  if session == nil then return 80, 24 end
  return session.size.cols, session.size.rows
end

---Prints a line above an app that runs in inline mode. It scrolls away like normal output and
---is still there when the app has ended.
---
---Takes any values, like Lua's `print`. A table is colored text, as in LÖVE:
---`{ color, text, color, text, ... }`.
---
---In inline mode, `print` does the same, but without colors.
---
---```lua
---tui.window.printAbove({ "green", "done ", "gray", file })
---```
---@param ... any
function Window.printAbove(...)
  local session = Session.current()
  if session == nil or session.renderer == nil or not session.inline_rows then
    error("tui.window.printAbove can only be used while an inline app is running", 2)
  end
  for i = 1, select("#", ...) do
    local problem = Session.check_colored((select(i, ...)))
    if problem then error("tui.window.printAbove: " .. problem, 2) end
  end
  session:print_above(true, ...)
end

---Changes how many rows an app in inline mode has. The next frame has the new height.
---
---It gets fewer rows if the terminal is smaller, see `tui.getHeight`.
---@param rows integer From `1`.
function Window.setInlineHeight(rows)
  local session = Session.current()
  if session == nil or not session.inline_rows then
    error("tui.window.setInlineHeight can only be used while an inline app is running", 2)
  end
  if type(rows) ~= "number" or not (rows >= 1 and rows < math.huge) then
    error("tui.window.setInlineHeight expects a number of rows from 1", 2)
  end
  session.inline_rows = math.floor(rows)
  session.dirty = true
end

---Returns whether the terminal window has the keyboard focus, as far as is known.
---@return boolean
---@nodiscard
function Window.hasFocus()
  local session = Session.current()
  return session ~= nil and session.has_focus ~= false
end

return Window
