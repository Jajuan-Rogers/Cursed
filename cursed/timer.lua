local Session = require("cursed.session")

---Time and frame rate.
---@class Cursed.Timer
local Timer = {}

---Returns the seconds between the last two frames, the same as `tui.update` gets.
---@return number seconds
---@nodiscard
function Timer.getDelta()
  local session = Session.current()
  return session and session.dt or 0
end

---Returns the frames per second, averaged over the last second.
---@return integer fps
---@nodiscard
function Timer.getFPS()
  local session = Session.current()
  return session and session.fps or 0
end

---Returns a time in seconds. Only the difference between two calls means something.
---@return number seconds
---@nodiscard
function Timer.getTime() return Session.time() end

---Does nothing for a while. The app is frozen in the meantime.
---@param seconds number
function Timer.sleep(seconds) return Session.sleep(seconds) end

return Timer
