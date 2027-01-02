---@meta _
-- Layer 2: values that change over time.

---Easing curves. They take and return a number from `0` to `1`.
---@class Cursed.Raw.Ease
local Ease = {}

---Constant speed.
---@param t number
---@return number
function Ease.linear(t) end

---Starts slowly.
---@param t number
---@return number
function Ease.in_quad(t) end

---Ends slowly.
---@param t number
---@return number
function Ease.out_quad(t) end

---Starts and ends slowly.
---@param t number
---@return number
function Ease.in_out_quad(t) end

---Starts more slowly than `in_quad`.
---@param t number
---@return number
function Ease.in_cubic(t) end

---Ends more slowly than `out_quad`.
---@param t number
---@return number
function Ease.out_cubic(t) end

---Starts and ends more slowly than `in_out_quad`.
---@param t number
---@return number
function Ease.in_out_cubic(t) end

---Starts very fast and ends very slowly.
---@param t number
---@return number
function Ease.out_expo(t) end

---Very fast in the middle.
---@param t number
---@return number
function Ease.in_out_expo(t) end

---Goes past the end and comes back.
---@param t number
---@return number
function Ease.out_back(t) end

---Bounces at the end.
---@param t number
---@return number
function Ease.out_bounce(t) end

---Moves a number to another one in a fixed time.
---
---```lua
---local x = tui.Tween.new(1, 40, 0.5, tui.Ease.out_cubic)
---function tui.update(dt) x:step(dt) end
---function tui.draw() tui.print("@", x:value(), 3) end
---```
---@class Cursed.Raw.Tween
local Tween = {}

---Makes a tween that takes `duration` seconds.
---
---Default: `Ease.linear`.
---@param from number
---@param to number
---@param duration number
---@param ease? fun(t: number): number
---@return Cursed.Raw.Tween
function Tween.new(from, to, duration, ease) end

---Moves on by `dt` seconds.
---@param dt number
---@return number value
function Tween:step(dt) end

---Returns the current value.
---@return number
function Tween:value() end

---Goes to another value, from where it is now.
---@param to number
---@param duration? number
---@return Cursed.Raw.Tween self
function Tween:retarget(to, duration) end

---Starts over, with new values if given.
---@param from? number
---@param to? number
---@param duration? number
---@return Cursed.Raw.Tween self
function Tween:reset(from, to, duration) end

---Returns whether it has arrived.
---@return boolean
function Tween:is_settled() end

---Returns how long a loop may wait.
---
---`nil` once it has arrived.
---@param fps? number
---@return number? ms
function Tween:next_timeout_ms(fps) end

---Pulls a number to a target like a spring. The target can change at any time.
---@class Cursed.Raw.Spring
---@field target number Where it goes.
---@field velocity number Units per second.
local Spring = {}

---Makes a spring.
---
---Defaults: `stiffness` `180`, `damping` `24`, `mass` `1`.
---@param initial number
---@param options? {target?: number, stiffness?: number, damping?: number, mass?: number, velocity?: number, epsilon?: number}
---@return Cursed.Raw.Spring
function Spring.new(initial, options) end

---Moves on by `dt` seconds.
---@param dt number
---@return number value
function Spring:step(dt) end

---Sets where it goes.
---@param target number
---@return Cursed.Raw.Spring self
function Spring:set_target(target) end

---Jumps to a value and stops there.
---@param value number
---@return Cursed.Raw.Spring self
function Spring:snap(value) end

---Returns the current value.
---@return number
function Spring:value() end

---Returns whether it has come to rest.
---@return boolean
function Spring:is_settled() end

---Returns how long a loop may wait.
---
---`nil` once it is at rest.
---@param fps? number
---@return number? ms
function Spring:next_timeout_ms(fps) end

---Steps several tweens and springs at once.
---@class Cursed.Raw.AnimGroup
local AnimGroup = {}

---Makes a group.
---@param items? (Cursed.Raw.Tween|Cursed.Raw.Spring)[]
---@return Cursed.Raw.AnimGroup
function AnimGroup.new(items) end

---Adds one.
---@param item Cursed.Raw.Tween|Cursed.Raw.Spring
---@return Cursed.Raw.AnimGroup self
function AnimGroup:add(item) end

---Moves all of them on.
---
---Returns whether any still moves.
---@param dt number
---@return boolean moving
function AnimGroup:step(dt) end

---Returns whether all of them are done.
---@return boolean
function AnimGroup:is_settled() end

---Returns the shortest wait of all.
---
---`nil` if all are done.
---@param fps? number
---@return number? ms
function AnimGroup:next_timeout_ms(fps) end
