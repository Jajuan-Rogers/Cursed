local Session = require("cursed.session")

---The state of the keyboard, for `tui.update`.
---@class Cursed.Keyboard
local Keyboard = {}

local ALIASES = { lshift = "shift", rshift = "shift", lctrl = "ctrl", rctrl = "ctrl",
  lalt = "alt", ralt = "alt", lgui = "super", rgui = "super", esc = "escape", enter = "return",
  [" "] = "space" }

---Returns whether any of these keys is held down.
---
---Exact in terminals with the Kitty keyboard protocol, such as kitty, Ghostty, WezTerm and
---foot. Others only repeat a held key, so a key seems to be down for up to half a second
---longer, and only one key at a time. `hasKeyRelease` tells which one you have.
---
---`"shift"`, `"ctrl"` and `"alt"` are as of the last key or mouse event.
---
---```lua
---function tui.update(dt)
---  if tui.keyboard.isDown("right", "d") then player.x = player.x + 20 * dt end
---end
---```
---@param key Cursed.KeyConstant
---@param ... Cursed.KeyConstant
---@return boolean down
---@nodiscard
function Keyboard.isDown(key, ...)
  local session = Session.current()
  if session == nil then return false end
  if type(key) ~= "string" then error("tui.keyboard.isDown expects a key name", 2) end
  if session:is_key_down(ALIASES[key] or key) then return true end
  if select("#", ...) == 0 then return false end
  return Keyboard.isDown(...)
end

---Returns whether the terminal reports when a key is released.
---
---Without it, `tui.keyreleased` is never called.
---@return boolean
---@nodiscard
function Keyboard.hasKeyRelease()
  local session = Session.current()
  return session ~= nil and session.has_releases
end

return Keyboard
