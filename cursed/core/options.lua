-- Checks for the option tables passed to Layer 1 constructors. `where` names the
-- constructor in error messages, which get their position from Options.guard.
local Sanitize = require("cursed.core.sanitize")
local palette = require("cursed.core.palette")

local Options = {}

function Options.set_of(names)
  local set = {}
  for name in names:gmatch("%S+") do set[name] = true end
  return set
end

-- Wraps a constructor so that its errors point at the caller.
function Options.guard(fn)
  return function(...)
    local ok, result = pcall(fn, ...)
    if not ok then error(result, 2) end
    return result
  end
end

function Options.is_finite(value)
  return type(value) == "number" and value - value == 0
end

function Options.table(where, value, allowed)
  if type(value) ~= "table" then
    error(where .. " expects a table, got " .. type(value), 0)
  end
  for key in pairs(value) do
    if not allowed[key] then
      error(where .. ": unknown option: " .. Sanitize.text(key), 0)
    end
  end
  return value
end

function Options.boolean(where, name, value, default)
  if value == nil then return default end
  if type(value) ~= "boolean" then
    error(where .. ": " .. name .. " must be a boolean", 0)
  end
  return value
end

-- A finite number, limited to min..max when those are given.
function Options.number(where, name, value, min, max)
  if value == nil then return nil end
  if not Options.is_finite(value) then
    error(where .. ": " .. name .. " must be a finite number", 0)
  end
  if (min and value < min) or (max and value > max) then
    error(where .. ": " .. name .. " must be "
      .. (max and "from " .. min .. " to " .. max or "at least " .. min), 0)
  end
  return value
end

function Options.choice(where, name, value, choices)
  if type(value) ~= "string" or choices[value] == nil then
    error(where .. ": unknown " .. name .. ": " .. Sanitize.text(value), 0)
  end
  return value
end

-- Text without escape sequences, controls or malformed UTF-8.
function Options.text(where, name, value, allow_nl_tab)
  if value == nil then return nil end
  if type(value) ~= "string" and type(value) ~= "number" then
    error(where .. ": " .. name .. " must be text, got " .. type(value), 0)
  end
  return Sanitize.text(value, allow_nl_tab)
end

function Options.color(where, name, value)
  if value == nil then return nil end
  local packed = palette.resolve(value)
  if packed == nil then
    error(where .. ": unknown " .. name .. ": " .. Sanitize.text(value), 0)
  end
  return packed
end

-- Both limits or neither.
function Options.bounds(where, min, max)
  if min == nil and max == nil then return nil end
  if not (Options.is_finite(min) and Options.is_finite(max)) then
    error(where .. ": min and max must both be finite numbers", 0)
  end
  if min >= max then error(where .. ": min must be less than max", 0) end
  return min, max
end

return Options
