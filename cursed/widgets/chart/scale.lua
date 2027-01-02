-- Numbers of a chart: checked input, axis ranges and tick positions.
local Scale = {}

local MAX_TICKS = 32

local function finite(value)
  if value == nil then return nil end
  local n = tonumber(value)
  if n == nil then return nil end
  if n ~= n or n == math.huge or n == -math.huge then return nil end
  return n
end

local function clamp(value, lo, hi)
  if value < lo then return lo end
  if value > hi then return hi end
  return value
end

local function nice_step(range, target)
  local r = finite(range)
  if not r or r <= 0 then return 1 end
  local t = finite(target) or 5
  if t < 1 then t = 1 end
  local raw = r / t
  if raw <= 0 then return 1 end
  local exp = math.floor(math.log(raw) / math.log(10))
  local base = 10 ^ exp
  if base <= 0 or base == math.huge then return raw end
  local fraction = raw / base
  local nice
  if fraction <= 1 then
    nice = 1
  elseif fraction <= 2 then
    nice = 2
  elseif fraction <= 5 then
    nice = 5
  else
    nice = 10
  end
  return nice * base
end

local function compute_ticks(min_v, max_v, target, out)
  if not finite(min_v) or not finite(max_v) then return 0, 1 end
  if min_v > max_v then min_v, max_v = max_v, min_v end
  if min_v == max_v then max_v = min_v + 1 end
  local want = finite(target) or 5
  want = math.floor(want)
  if want < 2 then want = 2 elseif want > 24 then want = 24 end
  local step = nice_step(max_v - min_v, want)
  if not finite(step) or step <= 0 then return 0, 1 end
  local first = math.ceil(min_v / step - 1e-10) * step
  local count = 0
  local v = first
  local limit = max_v + step * 1e-9
  while v <= limit and count < MAX_TICKS do
    count = count + 1
    out[count] = v
    v = v + step
  end
  return count, step
end

local function tick_decimals(step)
  local decimals = 0
  if step > 0 and step < 1 then
    local s = step
    while s < 0.999999 and decimals < 6 do
      s = s * 10
      decimals = decimals + 1
    end
  end
  return decimals
end

local function normalize_bounds(bounds, default_min, default_max)
  if type(bounds) == "table" then
    local a = finite(bounds.min or bounds[1])
    local b = finite(bounds.max or bounds[2])
    if a and b then
      if a > b then a, b = b, a end
      if a == b then
        local pad = a == 0 and 1 or math.abs(a) * 0.1
        a, b = a - pad, b + pad
      end
      return a, b, true
    end
  end
  return default_min, default_max, false
end

-- A quarter of DBL_MAX: spans between clamped bounds, and offsets from them to
-- samples of similar magnitude, stay finite.
local BOUND_LIMIT = 4e307

local function safe_range(lo, hi)
  lo = clamp(lo, -BOUND_LIMIT, BOUND_LIMIT)
  hi = clamp(hi, -BOUND_LIMIT, BOUND_LIMIT)
  if not (hi > lo) then hi = lo + math.max(1, math.abs(lo) * 0.1) end
  return lo, hi
end

Scale.finite = finite
Scale.clamp = clamp
Scale.nice_step = nice_step
Scale.compute_ticks = compute_ticks
Scale.tick_decimals = tick_decimals
Scale.normalize_bounds = normalize_bounds
Scale.safe_range = safe_range

return Scale
