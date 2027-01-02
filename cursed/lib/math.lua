local app_error = require("cursed.core.app_error")

---Helpers for numbers.
---@class Cursed.MathModule
local Math = {}

local floor, abs, exp, sqrt = math.floor, math.abs, math.exp, math.sqrt

local function check(name, a, b, c, d, e)
  -- Comparing is all that valid numbers cost.
  if type(a) ~= "number" or type(b or 0) ~= "number" or type(c or 0) ~= "number"
    or type(d or 0) ~= "number" or type(e or 0) ~= "number" then
    app_error("tui.math." .. name .. ": expected numbers")
  end
end

local function check_list(name, list)
  if type(list) ~= "table" then app_error("tui.math." .. name .. ": expected an array, got " .. type(list)) end
  for i = 1, #list do
    if type(list[i]) ~= "number" then
      app_error("tui.math." .. name .. ": value " .. i .. " is not a number")
    end
  end
  return #list
end

---Limits a number to a range.
---
---```lua
---health = tui.math.clamp(health - damage, 0, 100)
---```
---@param value number
---@param min number
---@param max number
---@return number
---@nodiscard
function Math.clamp(value, min, max)
  check("clamp", value, min, max)
  if min == nil or max == nil then app_error("tui.math.clamp: expected a number, min and max") end
  if value < min then return min end
  if value > max then return max end
  return value
end

---Rounds to the nearest whole number, or to `digits` after the point.
---
---```lua
---tui.math.round(2.5)       --> 3
---tui.math.round(3.14159, 2)  --> 3.14
---tui.math.round(1234, -2)    --> 1200
---```
---@param value number
---@param digits? integer
---@return number
---@nodiscard
function Math.round(value, digits)
  check("round", value, digits)
  if value - value ~= 0 then return value end
  local scale = digits and 10 ^ digits or 1
  local scaled = value * scale
  if scaled - scaled ~= 0 or scale == 0 then return value end
  return (value < 0 and -floor(-scaled + 0.5) or floor(scaled + 0.5)) / scale
end

---Returns `-1`, `0` or `1`, depending on the sign.
---@param value number
---@return integer
---@nodiscard
function Math.sign(value)
  check("sign", value)
  return value > 0 and 1 or value < 0 and -1 or 0
end

---Returns the number that is the share `t` of the way from `from` to `to`.
---
---```lua
---tui.math.lerp(10, 20, 0.5)  --> 15
---```
---@param from number
---@param to number
---@param t number `0` gives `from` and `1` gives `to`.
---@return number
---@nodiscard
function Math.lerp(from, to, t)
  check("lerp", from, to, t)
  return from * (1 - t) + to * t
end

---Moves a number from one range to the same place in another.
---
---```lua
---local column = tui.math.map(temperature, -20, 40, 1, tui.getWidth())
---```
---@param value number
---@param from_min number
---@param from_max number
---@param to_min number
---@param to_max number
---@return number # `to_min` if the first range is empty.
---@nodiscard
function Math.map(value, from_min, from_max, to_min, to_max)
  check("map", value, from_min, from_max, to_min, to_max)
  if from_max == from_min then return to_min end
  return to_min + (value - from_min) / (from_max - from_min) * (to_max - to_min)
end

---Brings a number back into a range by starting over at the other end.
---
---For whole numbers, `max` is included. So it suits rows and columns:
---
---```lua
---selected = tui.math.wrap(selected + 1, 1, #items)
---```
---@param value integer
---@param min integer
---@param max integer
---@return integer
---@nodiscard
function Math.wrap(value, min, max)
  check("wrap", value, min, max)
  local size = max - min + 1
  if size < 1 then return min end
  return (value - min) % size + min
end

---Moves a number towards a target by at most `step`, without going past it.
---
---```lua
---function tui.update(dt) x = tui.math.approach(x, target_x, 30 * dt) end
---```
---@param value number
---@param target number
---@param step number From `0`.
---@return number
---@nodiscard
function Math.approach(value, target, step)
  check("approach", value, target, step)
  if abs(target - value) <= step then return target end
  return value < target and value + step or value - step
end

---Moves a number smoothly towards a target: fast at first, then slower.
---
---The result is the same at any frame rate, unlike with `lerp(value, target, 0.1)`.
---
---```lua
---function tui.update(dt) scroll = tui.math.damp(scroll, target, 12, dt) end
---```
---@param value number
---@param target number
---@param speed number How much of the way it goes: about `5` is slow and `20` is fast.
---@param dt number Seconds since the last call.
---@return number
---@nodiscard
function Math.damp(value, target, speed, dt)
  check("damp", value, target, speed, dt)
  return target + (value - target) * exp(-speed * dt)
end

---Returns `0` below `from`, `1` above `to`, and a smooth curve in between.
---@param value number
---@param from number
---@param to number
---@return number
---@nodiscard
function Math.smoothstep(value, from, to)
  check("smoothstep", value, from, to)
  if value <= from then return 0 end
  if value >= to then return 1 end
  local t = (value - from) / (to - from)
  return t * t * (3 - 2 * t)
end

---Returns the nearest multiple of `step`.
---@param value number
---@param step number
---@return number
---@nodiscard
function Math.snap(value, step)
  check("snap", value, step)
  if step == 0 then return value end
  return floor(value / step + 0.5) * step
end

---Returns the distance between two points.
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@return number
---@nodiscard
function Math.distance(x1, y1, x2, y2)
  check("distance", x1, y1, x2, y2)
  local dx, dy = x2 - x1, y2 - y1
  return sqrt(dx * dx + dy * dy)
end

---Returns whether a cell is in a rect, for clicks on things that you drew yourself.
---
---```lua
---function tui.mousepressed(x, y)
---  if tui.math.inRect(x, y, button) then press() end
---end
---```
---@param x number
---@param y number
---@param rect Cursed.RectLike
---@return boolean
---@nodiscard
function Math.inRect(x, y, rect)
  if type(rect) ~= "table" then app_error("tui.math.inRect: expected x, y and a rect") end
  check("inRect", x, y, rect.x, rect.y)
  check("inRect", rect.width, rect.height)
  return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
end

---Returns the sum of an array of numbers.
---@param list number[]
---@return number
---@nodiscard
function Math.sum(list)
  local total = 0
  for i = 1, check_list("sum", list) do total = total + list[i] end
  return total
end

---Returns the average of an array of numbers, or `nil` if it is empty.
---@param list number[]
---@return number?
---@nodiscard
function Math.mean(list)
  local n = check_list("mean", list)
  if n == 0 then return nil end
  return Math.sum(list) / n
end

---Returns the number that half of the others are below, or `nil` if the array is empty.
---@param list number[]
---@return number?
---@nodiscard
function Math.median(list)
  local n = check_list("median", list)
  if n == 0 then return nil end
  local sorted = {}
  for i = 1, n do sorted[i] = list[i] end
  table.sort(sorted)
  local middle = floor((n + 1) / 2)
  if n % 2 == 1 then return sorted[middle] end
  return (sorted[middle] + sorted[middle + 1]) / 2
end

---Returns the smallest and the largest number of an array, or `nil` if it is empty.
---
---Unlike `math.max(unpack(list))`, it works for arrays of any length.
---@param list number[]
---@return number? min
---@return number? max
---@nodiscard
function Math.range(list)
  local n = check_list("range", list)
  local low, high = list[1], list[1]
  for i = 2, n do
    local value = list[i]
    if value < low then low = value elseif value > high then high = value end
  end
  return low, high
end

---Returns whether two numbers are nearly the same, for the results of calculations.
---@param a number
---@param b number
---@param tolerance? number Default `1e-9`.
---@return boolean
---@nodiscard
function Math.isClose(a, b, tolerance)
  check("isClose", a, b, tolerance)
  return a == b or abs(a - b) <= (tolerance or 1e-9)
end

return Math
