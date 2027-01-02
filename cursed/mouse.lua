local Keys = require("cursed.core.keys")
local Session = require("cursed.session")

---The state of the mouse, for `tui.update` and `tui.draw`.
---@class Cursed.Mouse
local Mouse = {}

---Returns the cell under the mouse. `1, 1` is the top-left one.
---
---It is `1, 1` until the mouse moved for the first time.
---@return integer x
---@return integer y
---@nodiscard
function Mouse.getPosition()
  local session = Session.current()
  if session == nil then return 1, 1 end
  session:want_motion()
  return session.mouse_x or 1, session.mouse_y or 1
end

---Returns the column under the mouse.
---@return integer x
---@nodiscard
function Mouse.getX() return (Mouse.getPosition()) end

---Returns the row under the mouse.
---@return integer y
---@nodiscard
function Mouse.getY()
  local _, y = Mouse.getPosition()
  return y
end

---Returns whether any of these buttons is held down. `1` is left, `2` right, `3` middle.
---
---```lua
---if tui.mouse.isDown(1) then paint(tui.mouse.getPosition()) end
---```
---@param button integer
---@param ... integer
---@return boolean down
---@nodiscard
function Mouse.isDown(button, ...)
  local session = Session.current()
  if session == nil then return false end
  if type(button) ~= "number" then error("tui.mouse.isDown expects a button number", 2) end
  if session.buttons_down[Keys.button_name(button)] then return true end
  if select("#", ...) == 0 then return false end
  return Mouse.isDown(...)
end

return Mouse
