local function clamp01(t)
  local v = tonumber(t)
  if not v or v ~= v then return 0 end
  if v <= 0 then return 0 end
  if v >= 1 then return 1 end
  return v
end

local Ease = {}

function Ease.linear(t)
  return clamp01(t)
end

function Ease.in_quad(t)
  t = clamp01(t)
  return t * t
end

function Ease.out_quad(t)
  t = clamp01(t)
  local u = 1 - t
  return 1 - u * u
end

function Ease.in_out_quad(t)
  t = clamp01(t)
  if t < 0.5 then return 2 * t * t end
  local u = -2 * t + 2
  return 1 - (u * u) / 2
end

function Ease.in_cubic(t)
  t = clamp01(t)
  return t * t * t
end

function Ease.out_cubic(t)
  t = clamp01(t)
  local u = 1 - t
  return 1 - u * u * u
end

function Ease.in_out_cubic(t)
  t = clamp01(t)
  if t < 0.5 then return 4 * t * t * t end
  local u = -2 * t + 2
  return 1 - (u * u * u) / 2
end

function Ease.out_expo(t)
  t = clamp01(t)
  if t <= 0 then return 0 end
  if t >= 1 then return 1 end
  return 1 - 2 ^ (-10 * t)
end

function Ease.in_out_expo(t)
  t = clamp01(t)
  if t <= 0 then return 0 end
  if t >= 1 then return 1 end
  if t < 0.5 then return (2 ^ (20 * t - 10)) / 2 end
  return (2 - 2 ^ (-20 * t + 10)) / 2
end

function Ease.out_back(t)
  t = clamp01(t)
  if t <= 0 then return 0 end
  if t >= 1 then return 1 end
  local c1 = 1.70158
  local c3 = c1 + 1
  local u = t - 1
  return 1 + c3 * u * u * u + c1 * u * u
end

local BOUNCE_N1 = 7.5625
local BOUNCE_D1 = 2.75

function Ease.out_bounce(t)
  t = clamp01(t)
  if t <= 0 then return 0 end
  if t >= 1 then return 1 end
  if t < 1 / BOUNCE_D1 then
    return BOUNCE_N1 * t * t
  elseif t < 2 / BOUNCE_D1 then
    local u = t - 1.5 / BOUNCE_D1
    return BOUNCE_N1 * u * u + 0.75
  elseif t < 2.5 / BOUNCE_D1 then
    local u = t - 2.25 / BOUNCE_D1
    return BOUNCE_N1 * u * u + 0.9375
  else
    local u = t - 2.625 / BOUNCE_D1
    return BOUNCE_N1 * u * u + 0.984375
  end
end

return Ease
