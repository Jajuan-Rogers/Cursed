local ffi = require("ffi")

local function load_rect()
  for _, name in ipairs({ "src.layout.rect", "layout.rect" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/rect.lua")
    if loader then
      local mod = loader()
      package.loaded["src.layout.rect"] = mod
      package.loaded["layout.rect"] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.layout.rect")
end

local Rect = load_rect()

local MAX_CONSTRAINTS = 512
local scratch_sizes = ffi.new("int[?]", MAX_CONSTRAINTS + 1)
local scratch_weights = ffi.new("double[?]", MAX_CONSTRAINTS + 1)
local scratch_fracs = ffi.new("double[?]", MAX_CONSTRAINTS + 1)
local scratch_used = ffi.new("int[?]", MAX_CONSTRAINTS + 1)
local scratch_kind = ffi.new("uint8_t[?]", MAX_CONSTRAINTS + 1)
local scratch_cap = ffi.new("int[?]", MAX_CONSTRAINTS + 1)

local KIND_FIXED = 0
local KIND_FILL = 1
local KIND_MIN = 2
local KIND_MAX = 3

local function is_finite(value)
  return value ~= nil and value == value
    and value ~= math.huge and value ~= -math.huge
end

local function to_int(value, default)
  local number = tonumber(value)
  if not is_finite(number) then return default or 0 end
  return math.floor(number)
end

local function to_number(value, default)
  local number = tonumber(value)
  if not is_finite(number) then return default or 0 end
  return number
end

local function clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

local Constraint = {}

function Constraint.length(n)
  local value = to_int(n, 0)
  return { kind = "length", type = "length", value = value }
end

function Constraint.percentage(p)
  local value = to_number(p, 0)
  return { kind = "percentage", type = "percentage", value = value }
end

function Constraint.min(n)
  local value = to_int(n, 0)
  return { kind = "min", type = "min", value = value }
end

function Constraint.max(n)
  local value = to_int(n, 0)
  return { kind = "max", type = "max", value = value }
end

function Constraint.ratio(num, den)
  local numerator = to_number(num, 0)
  local denominator = to_number(den, 1)
  return {
    kind = "ratio",
    type = "ratio",
    num = numerator,
    den = denominator,
    value = numerator,
  }
end

function Constraint.fill(weight)
  local w = to_number(weight, 1)
  return { kind = "fill", type = "fill", weight = w, value = w }
end

local function constraint_kind(c)
  if type(c) ~= "table" then return "fill" end
  local kind = c.kind or c.type
  if kind == nil then return "fill" end
  return kind
end

local function margin_values(margin)
  if type(margin) == "number" then
    local value = to_int(margin, 0)
    if value < 0 then value = 0 end
    return value, value, value, value
  elseif type(margin) == "table" then
    local top = to_int(margin.top, 0)
    local right = to_int(margin.right, 0)
    local bottom = to_int(margin.bottom, 0)
    local left = to_int(margin.left, 0)
    local horizontal = to_int(margin.horizontal, 0)
    local vertical = to_int(margin.vertical, 0)
    top = top + vertical
    bottom = bottom + vertical
    left = left + horizontal
    right = right + horizontal
    if top < 0 then top = 0 end
    if right < 0 then right = 0 end
    if bottom < 0 then bottom = 0 end
    if left < 0 then left = 0 end
    return top, right, bottom, left
  end
  return 0, 0, 0, 0
end

local Layout = {}
Layout.Rect = Rect
Layout.Constraint = Constraint

function Layout.split(rect, direction, constraints, opts, out_rects, extra)
  if rect == Layout then
    rect, direction, constraints, opts, out_rects =
      direction, constraints, opts, out_rects, extra
  end

  if type(opts) == "table" and out_rects == nil
    and opts.margin == nil and opts.spacing == nil and opts.gap == nil then
    out_rects = opts
    opts = nil
  end

  if type(out_rects) ~= "table" then
    out_rects = {}
  end

  local old_len = #out_rects
  local count = 0
  if type(constraints) == "table" then
    count = #constraints
  end
  if count > MAX_CONSTRAINTS then
    count = MAX_CONSTRAINTS
  end

  if count <= 0 then
    for i = old_len, 1, -1 do
      out_rects[i] = nil
    end
    return out_rects, 0
  end

  local rx, ry, rw, rh = 0, 0, 0, 0
  if type(rect) == "table" then
    rx = to_int(rect.x, 0)
    ry = to_int(rect.y, 0)
    rw = to_int(rect.width, 0)
    rh = to_int(rect.height, 0)
  end
  if rw < 0 then rw = 0 end
  if rh < 0 then rh = 0 end

  local margin = nil
  local spacing = 0
  if type(opts) == "table" then
    margin = opts.margin
    spacing = to_int(opts.spacing or opts.gap, 0)
  end
  if spacing < 0 then spacing = 0 end

  local mt, mr, mb, ml = margin_values(margin)
  local inner_x = rx + ml
  local inner_y = ry + mt
  local inner_w = rw - ml - mr
  local inner_h = rh - mt - mb
  if inner_w < 0 then inner_w = 0 end
  if inner_h < 0 then inner_h = 0 end

  local vertical = direction == "vertical" or direction == "Vertical"
    or direction == "v"
  local axis_len = vertical and inner_h or inner_w
  local cross_len = vertical and inner_w or inner_h

  if count > 1 then
    local max_gap = math.floor(axis_len / (count - 1))
    if spacing > max_gap then spacing = max_gap end
  end
  local gaps = count > 1 and spacing * (count - 1) or 0
  local available = axis_len - gaps
  if available < 0 then available = 0 end

  local total_weight = 0.0
  local has_fill = false
  local min_count = 0
  local max_count = 0
  local sum_base = 0

  for i = 1, count do
    local c = constraints[i]
    local kind = constraint_kind(c)
    local base = 0
    local weight = -1.0
    local k = KIND_FIXED
    local cap = 0
    scratch_fracs[i] = -1.0

    if kind == "length" then
      local value = to_int(c.value or c.n or 0, 0)
      if value < 0 then value = 0 end
      if value > available then value = available end
      base = value
    elseif kind == "percentage" then
      local p = to_number(c.value or c.p or c.percent or 0, 0)
      if p < 0 then p = 0 end
      if p > 100 then p = 100 end
      local ideal = available * p / 100.0
      base = math.floor(ideal)
      base = clamp(base, 0, available)
      scratch_fracs[i] = ideal - base
    elseif kind == "ratio" then
      local num = to_number(c.num or c.numerator or c.value or 0, 0)
      local den = to_number(c.den or c.denominator or 1, 1)
      if den > 0 and num > 0 then
        local ratio = num / den
        if not is_finite(ratio) or ratio > 1 then ratio = 1 end
        local ideal = available * ratio
        base = math.floor(ideal)
        base = clamp(base, 0, available)
        scratch_fracs[i] = ideal - base
      end
    elseif kind == "min" then
      local value = to_int(c.value or c.n or 0, 0)
      if value < 0 then value = 0 end
      if value > available then value = available end
      base = value
      k = KIND_MIN
      min_count = min_count + 1
    elseif kind == "max" then
      local value = to_int(c.value or c.n or 0, 0)
      if value < 0 then value = 0 end
      if value > available then value = available end
      base = 0
      cap = value
      k = KIND_MAX
      max_count = max_count + 1
    elseif kind == "fill" then
      has_fill = true
      local w = to_number(c.weight or c.value or 1, 1)
      if w < 0 then w = 0 end
      weight = w
      base = 0
      k = KIND_FILL
    else
      base = 0
    end

    scratch_sizes[i] = base
    scratch_weights[i] = weight
    scratch_kind[i] = k
    scratch_cap[i] = cap
    sum_base = sum_base + base

    if weight >= 0 then
      total_weight = total_weight + weight
    end
  end

  if has_fill and (total_weight <= 0 or not is_finite(total_weight)) then
    total_weight = 0.0
    for i = 1, count do
      if scratch_weights[i] >= 0 then
        scratch_weights[i] = 1.0
        total_weight = total_weight + 1.0
      end
    end
  end

  if sum_base > available then
    local excess = sum_base - available
    for i = count, 1, -1 do
      if excess <= 0 then break end
      local size = scratch_sizes[i]
      if size > 0 then
        local cut = size < excess and size or excess
        scratch_sizes[i] = size - cut
        excess = excess - cut
      end
    end
    sum_base = available
  end

  local remaining = available - sum_base
  if remaining > 0 and max_count > 0 then
    local active_max = max_count
    for i = 1, count do
      scratch_used[i] = scratch_kind[i] == KIND_MAX and 0 or 1
    end
    while remaining > 0 and active_max > 0 do
      local share = math.floor(remaining / active_max)
      if share <= 0 then
        for i = 1, count do
          if remaining <= 0 then break end
          if scratch_used[i] == 0 and scratch_sizes[i] < scratch_cap[i] then
            scratch_sizes[i] = scratch_sizes[i] + 1
            remaining = remaining - 1
          end
        end
        break
      end
      local progressed = false
      for i = 1, count do
        if scratch_used[i] == 0 then
          local room = scratch_cap[i] - scratch_sizes[i]
          if room <= 0 then
            scratch_used[i] = 1
            active_max = active_max - 1
          elseif room <= share then
            scratch_sizes[i] = scratch_sizes[i] + room
            remaining = remaining - room
            scratch_used[i] = 1
            active_max = active_max - 1
            progressed = true
          else
            scratch_sizes[i] = scratch_sizes[i] + share
            remaining = remaining - share
            progressed = true
          end
        end
      end
      if not progressed then break end
    end
  end

  if remaining > 0 and not has_fill and min_count > 0 then
    total_weight = 0.0
    for i = 1, count do
      if scratch_kind[i] == KIND_MIN then
        scratch_weights[i] = 1.0
        total_weight = total_weight + 1.0
      else
        scratch_weights[i] = -1.0
      end
    end
  end

  if remaining > 0 and total_weight > 0 then
    local sum_floors = 0
    for i = 1, count do
      local weight = scratch_weights[i]
      if weight >= 0 then
        local share
        if weight == total_weight then
          share = remaining
        else
          share = remaining * weight / total_weight
        end
        local floor_share = math.floor(share)
        if floor_share < 0 then floor_share = 0 end
        scratch_sizes[i] = scratch_sizes[i] + floor_share
        scratch_fracs[i] = share - floor_share
        scratch_used[i] = 0
        sum_floors = sum_floors + floor_share
      else
        scratch_fracs[i] = 0.0
        scratch_used[i] = 1
      end
    end

    local remainder = remaining - sum_floors
    if remainder > 0 then
      for _ = 1, remainder do
        local best_index = 0
        local best_frac = -1.0
        for i = 1, count do
          if scratch_weights[i] >= 0 and scratch_used[i] == 0 then
            local frac = scratch_fracs[i]
            if frac > best_frac + 1e-12 then
              best_frac = frac
              best_index = i
            end
          end
        end
        if best_index == 0 then break end
        scratch_sizes[best_index] = scratch_sizes[best_index] + 1
        scratch_used[best_index] = 1
      end
    end
  end

  if remaining > 0 and not has_fill and min_count == 0 then
    -- No fill/min absorbed the leftover: distribute the integer truncation
    -- remainder to percentage/ratio constraints via largest-remainder so the
    -- sizes sum exactly to the available span (no trailing 1-cell gap).
    for i = 1, count do
      scratch_used[i] = scratch_fracs[i] >= 0 and 0 or 1
    end
    local r = remaining
    while r > 0 do
      local best_index = 0
      local best_frac = -1.0
      for i = 1, count do
        if scratch_used[i] == 0 and scratch_fracs[i] > best_frac + 1e-12 then
          best_frac = scratch_fracs[i]
          best_index = i
        end
      end
      if best_index == 0 then break end
      scratch_sizes[best_index] = scratch_sizes[best_index] + 1
      scratch_used[best_index] = 1
      r = r - 1
    end
  end

  local pos = vertical and inner_y or inner_x
  local cross_origin = vertical and inner_x or inner_y

  for i = 1, count do
    local slot = out_rects[i]
    if type(slot) ~= "table" then
      slot = Rect.new(0, 0, 0, 0)
      out_rects[i] = slot
    end
    local size = scratch_sizes[i]
    if size < 0 then size = 0 end

    if vertical then
      slot.x = inner_x
      slot.y = pos
      slot.width = cross_len
      slot.height = size
    else
      slot.x = pos
      slot.y = inner_y
      slot.width = size
      slot.height = cross_len
    end

    pos = pos + size
    if i < count then
      pos = pos + spacing
    end
  end

  for i = old_len, count + 1, -1 do
    out_rects[i] = nil
  end

  return out_rects, count
end

function Layout.horizontal(rect, constraints, opts, out_rects)
  return Layout.split(rect, "horizontal", constraints, opts, out_rects)
end

function Layout.vertical(rect, constraints, opts, out_rects)
  return Layout.split(rect, "vertical", constraints, opts, out_rects)
end

return Layout
