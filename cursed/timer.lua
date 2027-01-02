local Schedule = require("cursed.core.schedule")
local Session = require("cursed.session")
local app_error = require("cursed.core.app_error")

---Something that `tui.timer.after` or `tui.timer.every` started, for `tui.timer.cancel`.
---@class Cursed.TimerHandle

---Time, frame rate, and calling functions later.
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

local function check(name, seconds, fn, least)
  if type(seconds) ~= "number" or not (seconds >= least and seconds < math.huge) then
    app_error("tui.timer." .. name .. ": expected a finite number of seconds"
      .. (least > 0 and ", more than 0" or " from 0"))
  end
  if type(fn) ~= "function" then
    app_error("tui.timer." .. name .. ": expected a function, got " .. type(fn))
  end
end

local function now()
  local session = Session.current()
  return session and session.now
end

---Calls a function once, after some seconds. The app goes on in the meantime.
---
---```lua
---status = "Saved"
---tui.timer.after(2, function() status = "" end)
---```
---
---It is called before `tui.update`, and only while the app is running. With a wait from before
---`tui.run`, the time starts with the first frame.
---@param seconds number From `0`, which means the next frame.
---@param fn fun()
---@return Cursed.TimerHandle handle For `tui.timer.cancel`.
function Timer.after(seconds, fn)
  check("after", seconds, fn, 0)
  return Schedule:add(now(), seconds, fn)
end

---Calls a function again and again, with some seconds in between.
---
---```lua
---tui.timer.every(5, function() processes:set_rows(read_processes()) end)
---```
---
---At most once per frame: what was missed is not made up for.
---@param seconds number More than `0`.
---@param fn fun()
---@param times? integer Stop after so many calls. Default: never.
---@return Cursed.TimerHandle handle For `tui.timer.cancel`.
function Timer.every(seconds, fn, times)
  check("every", seconds, fn, 1e-6)
  if times ~= nil and (type(times) ~= "number" or not (times >= 1)) then
    app_error("tui.timer.every: times must be a number from 1")
  end
  return Schedule:add(now(), seconds, fn, seconds, times and math.floor(times))
end

---Stops what `after` or `every` started.
---@param handle? Cursed.TimerHandle `nil` is fine, and so is one that is over.
---@return boolean canceled Whether it was still waiting.
function Timer.cancel(handle)
  if handle == nil then return false end
  if type(handle) ~= "table" or handle.fn == nil then
    app_error("tui.timer.cancel: expected what tui.timer.after or every returned")
  end
  return Schedule:cancel(handle)
end

return Timer
