-- Checks for the option tables passed to Layer 1 constructors. `where` names the
-- constructor in error messages, which get their position from Options.guard.
local Sanitize = require("cursed.core.sanitize")
local cell = require("cursed.core.cell")
local palette = require("cursed.core.palette")

local bor = require("bit").bor
local Style = cell.Style

local Options = {}

Options.ATTRS = {
  bold = Style.BOLD,
  dim = Style.DIM,
  faint = Style.DIM,
  italic = Style.ITALIC,
  underline = Style.UNDERLINE,
  blink = Style.BLINK,
  reverse = Style.REVERSE,
  inverse = Style.REVERSE,
  strike = Style.STRIKETHROUGH,
  strikethrough = Style.STRIKETHROUGH,
}

function Options.set_of(names)
  local set = {}
  for name in names:gmatch("%S+") do set[name] = true end
  return set
end

-- Wraps a constructor so that its errors point at the caller.
---@generic F: function
---@param fn F
---@return F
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

local function attr_mask(where, name, value)
  if value == nil then return nil end
  if type(value) == "number" then
    if value >= 0 and value <= 0xFFFF and value == math.floor(value) then return value end
  elseif type(value) == "table" then
    local mask = 0
    for i = 1, #value do mask = bor(mask, attr_mask(where, name, value[i])) end
    return mask
  elseif Options.ATTRS[value] then
    return Options.ATTRS[value]
  end
  error(where .. ": unknown " .. name .. " attribute: " .. Sanitize.text(value), 0)
end

local STYLE_KEYS = Options.set_of("fg bg attrs")

-- A foreground color, or { fg = color, bg = color, attrs = "bold" or { "bold", ... } }.
function Options.style(where, name, value)
  if value == nil then return nil end
  if type(value) ~= "table" then return { fg = Options.color(where, name, value) } end
  Options.table(where .. ": " .. name, value, STYLE_KEYS)
  return {
    fg = Options.color(where, name .. " fg", value.fg),
    bg = Options.color(where, name .. " bg", value.bg),
    attrs = attr_mask(where, name, value.attrs),
  }
end

-- "*" (fill), "2*" (weighted fill) or "30%" as a layout constraint, or nil.
function Options.parse_size(text)
  if text == "*" then return { kind = "fill", value = 1 } end
  local digits, unit = text:match("^(%d+%.?%d*)([%*%%])$")
  local value = tonumber(digits)
  if value and Options.is_finite(value) then
    if unit == "%" and value <= 100 then return { kind = "percentage", value = value } end
    if unit == "*" and value > 0 then return { kind = "fill", value = value } end
  end
  return nil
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
