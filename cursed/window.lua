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

---Returns the size of the terminal in cells. Works everywhere, also in `tui.load`.
---@return integer width
---@return integer height
---@nodiscard
function Window.getDimensions()
  local session = Session.current()
  if session == nil then return 80, 24 end
  return session.size.cols, session.size.rows
end

---Returns whether the terminal window has the keyboard focus, as far as is known.
---@return boolean
---@nodiscard
function Window.hasFocus()
  local session = Session.current()
  return session ~= nil and session.has_focus ~= false
end

return Window
