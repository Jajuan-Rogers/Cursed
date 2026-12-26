local function load_relative(full_name, alt_name, relative_path)
  local loaded = package.loaded[full_name]
  if loaded and loaded ~= true then return loaded end
  loaded = package.loaded[alt_name]
  if loaded and loaded ~= true then return loaded end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      package.loaded[alt_name] = mod
      return mod
    end
    error(err, 0)
  end
  return require(full_name)
end

local Ease = load_relative("src.anim.easing", "anim.easing", "easing.lua")

local function finite_or(value, default)
  local n = tonumber(value)
  if not n or n ~= n or n == math.huge or n == -math.huge then
    return default
  end
  return n
end

local function sanitize_dt(dt)
  local n = tonumber(dt)
  if not n or n ~= n or n <= 0 then return 0 end
  if n > 0.1 then return 0.1 end
  return n
end

local function frame_delay_ms(target_fps)
  local fps = tonumber(target_fps)
  if not fps or fps ~= fps or fps <= 0 or fps == math.huge then
    fps = 60
  end
  local ms = 1000 / fps
  if ms < 1 then ms = 1 end
  return math.ceil(ms)
end

local Tween = {}
Tween.__index = Tween

function Tween.new(from, to, duration, ease_fn)
  local f = finite_or(from, 0)
  local t = finite_or(to, 0)
  local d
  if duration == nil then
    d = 0.25
  else
    d = finite_or(duration, 0.25)
    if d < 0 then d = 0 end
  end
  if type(ease_fn) ~= "function" then ease_fn = Ease.out_cubic end
  local self = setmetatable({
    from = f,
    to = t,
    duration = d,
    elapsed = 0,
    current = f,
    ease_fn = ease_fn,
    settled = false,
  }, Tween)
  if d <= 0 then
    self.duration = 0
    self.elapsed = 0
    self.current = t
    self.settled = true
  end
  return self
end

function Tween:step(dt)
  if self.settled then return self.current end
  local d = sanitize_dt(dt)
  if d <= 0 then return self.current end
  if self.duration <= 0 then
    self.current = self.to
    self.elapsed = 0
    self.settled = true
    return self.current
  end
  local elapsed = self.elapsed + d
  if elapsed >= self.duration then
    self.elapsed = self.duration
    self.current = self.to
    self.settled = true
    return self.current
  end
  self.elapsed = elapsed
  local t = elapsed / self.duration
  local k = self.ease_fn(t)
  if not k or k ~= k or k == math.huge or k == -math.huge then k = t end
  local v = self.from + (self.to - self.from) * k
  if not v or v ~= v or v == math.huge or v == -math.huge then
    v = self.from + (self.to - self.from) * t
  end
  self.current = v
  return v
end

function Tween:value()
  return self.current
end

function Tween:retarget(new_to, duration)
  local target = finite_or(new_to, self.to)
  local d
  if duration == nil then
    d = self.duration
  else
    d = finite_or(duration, 0)
    if d < 0 then d = 0 end
  end
  self.from = self.current
  self.to = target
  self.duration = d
  self.elapsed = 0
  if d <= 0 then
    self.duration = 0
    self.elapsed = 0
    self.current = target
    self.settled = true
  else
    self.settled = false
  end
  return self
end

function Tween:reset(from, to, duration)
  local f = finite_or(from, self.from)
  local t = finite_or(to, self.to)
  local d
  if duration == nil then
    d = self.duration
  else
    d = finite_or(duration, 0)
    if d < 0 then d = 0 end
  end
  self.from = f
  self.to = t
  self.duration = d
  self.elapsed = 0
  self.current = f
  if d <= 0 then
    self.duration = 0
    self.elapsed = 0
    self.current = t
    self.settled = true
  else
    self.settled = false
  end
  return self
end

function Tween:is_settled()
  return self.settled == true
end

function Tween:next_timeout_ms(target_fps)
  if self.settled then return nil end
  return frame_delay_ms(target_fps)
end

setmetatable(Tween, {
  __call = function(_, ...) return Tween.new(...) end,
})

local Spring = {}
Spring.__index = Spring

function Spring.new(initial, opts)
  local start = finite_or(initial, 0)
  if type(opts) ~= "table" then opts = {} end
  local stiffness = finite_or(opts.stiffness, 180)
  if stiffness < 0 then stiffness = 180 end
  local damping = finite_or(opts.damping, 24)
  if damping < 0 then damping = 24 end
  local epsilon = finite_or(opts.epsilon, 1e-3)
  if epsilon <= 0 then epsilon = 1e-3 end
  local mass = finite_or(opts.mass, 1)
  if mass <= 0 then mass = 1 end
  local target = finite_or(opts.target, start)
  local velocity = finite_or(opts.velocity, 0)
  local self = setmetatable({
    _value = start,
    target = target,
    velocity = velocity,
    stiffness = stiffness,
    damping = damping,
    epsilon = epsilon,
    mass = mass,
    settled = false,
  }, Spring)
  if math.abs(start - target) < epsilon and math.abs(velocity) < epsilon then
    self._value = target
    self.velocity = 0
    self.settled = true
  end
  return self
end

function Spring:step(dt)
  if self.settled then return self._value end
  local d = sanitize_dt(dt)
  if d <= 0 then return self._value end
  local value = self._value
  local target = self.target
  local velocity = self.velocity
  local stiffness = self.stiffness
  local damping = self.damping
  local mass = self.mass
  local omega = math.sqrt(stiffness / mass)
  local decay = damping / mass
  local max_rate = omega
  if decay > max_rate then max_rate = decay end
  local h_max = 1 / 120
  if max_rate > 120 then h_max = 1 / (max_rate * 2) end
  local n = math.ceil(d / h_max)
  if n < 1 then n = 1 end
  if n > 480 then n = 480 end
  local h = d / n
  for _ = 1, n do
    local accel = (-stiffness * (value - target) - damping * velocity) / mass
    velocity = velocity + accel * h
    value = value + velocity * h
    if value ~= value or velocity ~= velocity
      or value == math.huge or value == -math.huge
      or velocity == math.huge or velocity == -math.huge
      or value > 1e100 or value < -1e100
      or velocity > 1e100 or velocity < -1e100 then
      value = target
      velocity = 0
      break
    end
  end
  if math.abs(value - target) < self.epsilon
    and math.abs(velocity) < self.epsilon then
    value = target
    velocity = 0
    self.settled = true
  else
    self.settled = false
  end
  self._value = value
  self.velocity = velocity
  return value
end

function Spring:set_target(target)
  local t = finite_or(target, self.target)
  self.target = t
  if math.abs(self._value - t) < self.epsilon
    and math.abs(self.velocity) < self.epsilon then
    self._value = t
    self.velocity = 0
    self.settled = true
  else
    self.settled = false
  end
  return self
end

function Spring:snap(value)
  local v = finite_or(value, self._value)
  self._value = v
  self.target = v
  self.velocity = 0
  self.settled = true
  return self
end

function Spring:value()
  return self._value
end

function Spring:is_settled()
  return self.settled == true
end

function Spring:next_timeout_ms(target_fps)
  if self.settled then return nil end
  return frame_delay_ms(target_fps)
end

setmetatable(Spring, {
  __call = function(_, ...) return Spring.new(...) end,
})

local AnimGroup = {}
AnimGroup.__index = AnimGroup

function AnimGroup.new(items)
  if type(items) ~= "table" then items = {} end
  return setmetatable({ items = items }, AnimGroup)
end

function AnimGroup:add(item)
  self.items[#self.items + 1] = item
  return self
end

function AnimGroup:step(dt)
  local items = self.items
  local any_active = false
  for i = 1, #items do
    local item = items[i]
    if item and type(item.step) == "function" then
      item:step(dt)
      if type(item.is_settled) == "function" and not item:is_settled() then
        any_active = true
      end
    end
  end
  return any_active
end

function AnimGroup:is_settled()
  local items = self.items
  for i = 1, #items do
    local item = items[i]
    if item and type(item.is_settled) == "function"
      and not item:is_settled() then
      return false
    end
  end
  return true
end

function AnimGroup:next_timeout_ms(target_fps)
  local items = self.items
  local any_active = false
  local timeout = nil
  for i = 1, #items do
    local item = items[i]
    if item and type(item.is_settled) == "function"
      and not item:is_settled() then
      any_active = true
      local item_timeout = nil
      if type(item.next_timeout_ms) == "function" then
        item_timeout = item:next_timeout_ms(target_fps)
      end
      if item_timeout == nil then item_timeout = frame_delay_ms(target_fps) end
      if timeout == nil or item_timeout < timeout then timeout = item_timeout end
    end
  end
  if not any_active then return nil end
  if timeout == nil or timeout < 0 then timeout = frame_delay_ms(target_fps) end
  return math.floor(timeout + 0.5)
end

setmetatable(AnimGroup, {
  __call = function(_, ...) return AnimGroup.new(...) end,
})

return {
  Tween = Tween,
  Spring = Spring,
  AnimGroup = AnimGroup,
  Ease = Ease,
}
