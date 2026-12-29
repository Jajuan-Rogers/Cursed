-- The `g` table passed to a Layer 1 draw callback. Everything is created once per
-- session and reused, so drawing does not allocate.
local bit = require("bit")
local bor = bit.bor

local Block = require("cursed.widgets.block")
local Layout = require("cursed.layout.layout")
local Options = require("cursed.core.options")
local OutBuf = require("cursed.core.outbuf")
local Rect = require("cursed.layout.rect")
local Scratch = require("cursed.core.scratch")
local palette = require("cursed.core.palette")

local DrawContext = {}

local INITIAL_RECTS = 64
local MAX_RECTS = 4096
local MAX_PARTS = 8
local MAX_CACHED_SIZES = 256
local DEFAULT_DECIMALS = 2
-- Keeps coordinate sums within the 32-bit integers used by Layout.
local MAX_COORD = 1e9
local NO_SPACING = { spacing = 0 }

local function is_finite(value)
  return type(value) == "number" and value - value == 0
end

local function to_coord(value)
  if value > MAX_COORD then return MAX_COORD end
  if value < -MAX_COORD then return -MAX_COORD end
  return math.floor(value)
end

local function read_rect(rect)
  if type(rect) ~= "table" then
    error("expected a rect, got " .. type(rect), 3)
  end
  local x, y, w, h = rect.x, rect.y, rect.width, rect.height
  if not (is_finite(x) and is_finite(y) and is_finite(w) and is_finite(h)) then
    error("rect fields x, y, width and height must be finite numbers", 3)
  end
  x, y, w, h = to_coord(x), to_coord(y), to_coord(w), to_coord(h)
  if w < 0 then w = 0 end
  if h < 0 then h = 0 end
  return x, y, w, h
end

local function resolve_color(color)
  if color == nil then return 0 end
  local packed = palette.resolve(color)
  if packed == nil then error("unknown color: " .. tostring(color), 3) end
  return packed
end

function DrawContext.new()
  ---@class Cursed.DrawContext
  local g = { width = 0, height = 0, area = Rect.new(1, 1, 0, 0) }
  local frame, buffer = nil, nil
  local out = OutBuf.new(1024)
  local fg, bg, attrs, decimals = 0, 0, 0, DEFAULT_DECIMALS

  local rects, rect_cap, rect_used = {}, INITIAL_RECTS, 0
  for i = 1, rect_cap do rects[i] = Rect.new(0, 0, 0, 0) end

  local constraints, outputs, sizes = {}, {}, {}
  for n = 1, MAX_PARTS do
    constraints[n], outputs[n], sizes[n] = {}, {}, 0
    for i = 1, n do
      constraints[n][i] = { kind = "length", value = 0, weight = 0 }
      outputs[n][i] = rects[1]
    end
  end
  local size_cache, size_count = {}, 0

  local box_style = { fg = 0, bg = 0, attrs = 0 }
  local box = Block.new({ border_style = box_style })
  local scratch = Rect.new(0, 0, 0, 0)

  local function check_live()
    if frame == nil then error("g can only be used inside draw(g)", 3) end
  end

  local function take_rect(x, y, w, h)
    if rect_used >= rect_cap then
      if rect_cap >= MAX_RECTS then
        error("draw used more than " .. MAX_RECTS .. " rects in one frame", 3)
      end
      for i = rect_cap + 1, rect_cap * 2 do rects[i] = Rect.new(0, 0, 0, 0) end
      rect_cap = rect_cap * 2
    end
    rect_used = rect_used + 1
    local rect = rects[rect_used]
    rect.x, rect.y, rect.width, rect.height = x, y, w, h
    return rect
  end

  -- Styling -------------------------------------------------------------------

  -- Omitted colors are the terminal defaults.
  --- Sets the colors used by later drawing calls.
  ---@param new_fg? Cursed.Color
  ---@param new_bg? Cursed.Color
  function g.color(new_fg, new_bg)
    check_live()
    fg, bg = resolve_color(new_fg), resolve_color(new_bg)
  end

  -- Attributes accumulate. g.attr() or g.attr("none") clears them.
  --- Adds a text attribute. Attributes accumulate; no argument or "none" clears them.
  ---@param name? Cursed.Attr|"none"
  function g.attr(name)
    check_live()
    if name == nil or name == "none" then
      attrs = 0
      return
    end
    local flag = Options.ATTRS[name]
    if flag == nil then error("unknown attr: " .. tostring(name), 2) end
    attrs = bor(attrs, flag)
  end

  -- Digits after the point for non-integer numbers.
  ---@param n integer From 0 to 6, default 2.
  function g.decimals(n)
    check_live()
    if type(n) ~= "number" or not (n >= 0 and n <= 6) or n ~= math.floor(n) then
      error("g.decimals expects an integer from 0 to 6", 2)
    end
    decimals = n
  end

  -- Layout --------------------------------------------------------------------

  local function apply_size(slot, size)
    if type(size) == "number" then
      if not is_finite(size) or size < 0 then
        error("split sizes must be finite and not negative", 4)
      end
      slot.kind = "length"
      slot.value = to_coord(size)
      return
    end
    local parsed = nil
    if type(size) == "string" then
      parsed = size_cache[size]
      if parsed == nil then
        parsed = Options.parse_size(size)
        if parsed ~= nil and size_count < MAX_CACHED_SIZES then
          size_cache[size] = parsed
          size_count = size_count + 1
        end
      end
    end
    if parsed == nil then
      error("invalid split size: " .. tostring(size)
        .. " (expected a cell count, \"*\", \"2*\" or \"30%\")", 4)
    end
    slot.kind = parsed.kind
    slot.value = parsed.value
    slot.weight = parsed.value
  end

  local function split(direction, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
    if frame == nil then error("g can only be used inside draw(g)", 3) end
    local rect = g.area
    if type(a1) == "table" then
      rect = a1
      a1, a2, a3, a4, a5, a6, a7, a8, a9 = a2, a3, a4, a5, a6, a7, a8, a9, a10
    end
    local n
    if a1 == nil then error("split needs at least one size", 3)
    elseif a2 == nil then n = 1
    elseif a3 == nil then n = 2
    elseif a4 == nil then n = 3
    elseif a5 == nil then n = 4
    elseif a6 == nil then n = 5
    elseif a7 == nil then n = 6
    elseif a8 == nil then n = 7
    elseif a9 == nil then n = 8
    else error("split supports at most 8 parts", 3) end

    local x, y, w, h = read_rect(rect)
    sizes[1], sizes[2], sizes[3], sizes[4] = a1, a2 or 0, a3 or 0, a4 or 0
    sizes[5], sizes[6], sizes[7], sizes[8] = a5 or 0, a6 or 0, a7 or 0, a8 or 0
    local slots, o = constraints[n], outputs[n]
    for i = 1, n do
      apply_size(slots[i], sizes[i])
      o[i] = take_rect(0, 0, 0, 0)
    end
    scratch.x, scratch.y, scratch.width, scratch.height = x, y, w, h
    Layout.split(scratch, direction, slots, NO_SPACING, o)

    if n == 1 then return o[1]
    elseif n == 2 then return o[1], o[2]
    elseif n == 3 then return o[1], o[2], o[3]
    elseif n == 4 then return o[1], o[2], o[3], o[4]
    elseif n == 5 then return o[1], o[2], o[3], o[4], o[5]
    elseif n == 6 then return o[1], o[2], o[3], o[4], o[5], o[6]
    elseif n == 7 then return o[1], o[2], o[3], o[4], o[5], o[6], o[7] end
    return o[1], o[2], o[3], o[4], o[5], o[6], o[7], o[8]
  end

  -- g.split_v([rect,] s1..s8) stacks parts from top to bottom.
  --- Splits `rect` (default: the whole frame) into 1 to 8 rows, top to bottom.
  ---@param a1 Cursed.RectLike|Cursed.Size
  ---@param a2? Cursed.Size
  ---@param a3? Cursed.Size
  ---@param a4? Cursed.Size
  ---@param a5? Cursed.Size
  ---@param a6? Cursed.Size
  ---@param a7? Cursed.Size
  ---@param a8? Cursed.Size
  ---@param a9? Cursed.Size
  ---@param a10? nil
  ---@return Cursed.Rect ...
  ---@overload fun(s1: Cursed.Size): Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size): Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size, s8: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size): Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size): Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size, s8: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  function g.split_v(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
    return split("vertical", a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
  end

  -- g.split_h([rect,] s1..s8) places parts from left to right.
  --- Splits `rect` (default: the whole frame) into 1 to 8 columns, left to right.
  ---@param a1 Cursed.RectLike|Cursed.Size
  ---@param a2? Cursed.Size
  ---@param a3? Cursed.Size
  ---@param a4? Cursed.Size
  ---@param a5? Cursed.Size
  ---@param a6? Cursed.Size
  ---@param a7? Cursed.Size
  ---@param a8? Cursed.Size
  ---@param a9? Cursed.Size
  ---@param a10? nil
  ---@return Cursed.Rect ...
  ---@overload fun(s1: Cursed.Size): Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size): Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size, s8: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size): Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size): Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  ---@overload fun(rect: Cursed.RectLike, s1: Cursed.Size, s2: Cursed.Size, s3: Cursed.Size, s4: Cursed.Size, s5: Cursed.Size, s6: Cursed.Size, s7: Cursed.Size, s8: Cursed.Size): Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect, Cursed.Rect
  function g.split_h(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
    return split("horizontal", a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
  end

  --- Returns `rect` shrunk by `n` cells on every side.
  ---@param rect Cursed.RectLike
  ---@param n number
  ---@return Cursed.Rect
  function g.inset(rect, n)
    check_live()
    local x, y, w, h = read_rect(rect)
    if not is_finite(n) or n < 0 then
      error("g.inset expects a finite margin that is not negative", 2)
    end
    n = to_coord(n)
    w, h = w - 2 * n, h - 2 * n
    return take_rect(x + n, y + n, w > 0 and w or 0, h > 0 and h or 0)
  end

  -- Text ----------------------------------------------------------------------

  local function append_value(value)
    local kind = type(value)
    if kind == "string" then
      out:append_text(value)
    elseif kind == "number" then
      if value == math.floor(value) then
        out:append_int(value)
      else
        out:append_float(value, decimals)
      end
    elseif kind == "boolean" then
      out:append_text(value and "true" or "false")
    else
      error("cannot draw a " .. kind .. " value as text", 4)
    end
  end

  local function format(a1, a2, a3, a4, a5, a6, a7, a8,
    a9, a10, a11, a12, a13, a14, a15, a16)
    out:reset()
    if a1 == nil then return end
    append_value(a1)
    if a2 == nil then return end
    append_value(a2)
    if a3 == nil then return end
    append_value(a3)
    if a4 == nil then return end
    append_value(a4)
    if a5 == nil then return end
    append_value(a5)
    if a6 == nil then return end
    append_value(a6)
    if a7 == nil then return end
    append_value(a7)
    if a8 == nil then return end
    append_value(a8)
    if a9 == nil then return end
    append_value(a9)
    if a10 == nil then return end
    append_value(a10)
    if a11 == nil then return end
    append_value(a11)
    if a12 == nil then return end
    append_value(a12)
    if a13 == nil then return end
    append_value(a13)
    if a14 == nil then return end
    append_value(a14)
    if a15 == nil then return end
    append_value(a15)
    if a16 == nil then return end
    append_value(a16)
  end

  -- Writes the formatted bytes, one row per "\n". Buffer:set_bytes validates the
  -- UTF-8 and drops control characters.
  local function write_rows(x, y, max_width, max_rows)
    local bytes, len = out.buf, out.pos
    local last_row = y + max_rows - 1
    if last_row > buffer.height then last_row = buffer.height end
    local start = 0
    for i = 0, len - 1 do
      if bytes[i] == 10 then
        if y > last_row then return end
        buffer:set_bytes(x, y, bytes, i - start, fg, bg, attrs, max_width, start)
        start = i + 1
        y = y + 1
      end
    end
    if y <= last_row then
      buffer:set_bytes(x, y, bytes, len - start, fg, bg, attrs, max_width, start)
    end
  end

  -- Joins up to 16 values, stopping at the first nil. Clears the rest of `rect`.
  --- Draws up to 16 joined values into `rect`, stopping at the first nil.
  ---@param rect Cursed.RectLike
  ---@param a1? Cursed.Value
  ---@param a2? Cursed.Value
  ---@param a3? Cursed.Value
  ---@param a4? Cursed.Value
  ---@param a5? Cursed.Value
  ---@param a6? Cursed.Value
  ---@param a7? Cursed.Value
  ---@param a8? Cursed.Value
  ---@param a9? Cursed.Value
  ---@param a10? Cursed.Value
  ---@param a11? Cursed.Value
  ---@param a12? Cursed.Value
  ---@param a13? Cursed.Value
  ---@param a14? Cursed.Value
  ---@param a15? Cursed.Value
  ---@param a16? Cursed.Value
  function g.text(rect, a1, a2, a3, a4, a5, a6, a7, a8,
    a9, a10, a11, a12, a13, a14, a15, a16)
    check_live()
    local x, y, w, h = read_rect(rect)
    format(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16)
    if w <= 0 or h <= 0 then return end
    buffer:fill(x, y, x + w - 1, y + h - 1, fg, bg, attrs)
    write_rows(x, y, w, h)
  end

  --- Prints up to 16 joined values at cell x, y (1-indexed), stopping at the first nil.
  ---@param x number
  ---@param y number
  ---@param a1? Cursed.Value
  ---@param a2? Cursed.Value
  ---@param a3? Cursed.Value
  ---@param a4? Cursed.Value
  ---@param a5? Cursed.Value
  ---@param a6? Cursed.Value
  ---@param a7? Cursed.Value
  ---@param a8? Cursed.Value
  ---@param a9? Cursed.Value
  ---@param a10? Cursed.Value
  ---@param a11? Cursed.Value
  ---@param a12? Cursed.Value
  ---@param a13? Cursed.Value
  ---@param a14? Cursed.Value
  ---@param a15? Cursed.Value
  ---@param a16? Cursed.Value
  function g.print(x, y, a1, a2, a3, a4, a5, a6, a7, a8,
    a9, a10, a11, a12, a13, a14, a15, a16)
    check_live()
    if not (is_finite(x) and is_finite(y)) then
      error("g.print expects finite coordinates", 2)
    end
    format(a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16)
    write_rows(to_coord(x), to_coord(y), MAX_COORD, MAX_COORD)
  end

  -- Shapes and widgets --------------------------------------------------------

  --- Fills `rect` with the current colors.
  ---@param rect Cursed.RectLike
  function g.fill(rect)
    check_live()
    local x, y, w, h = read_rect(rect)
    buffer:fill(x, y, x + w - 1, y + h - 1, fg, bg, attrs)
  end

  -- Returns the rect inside the border.
  --- Draws a border with an optional title.
  ---@param rect Cursed.RectLike
  ---@param title? Cursed.Value
  ---@return Cursed.Rect inner
  function g.box(rect, title)
    check_live()
    local x, y, w, h = read_rect(rect)
    out:reset()
    if title ~= nil then append_value(title) end
    scratch.x, scratch.y, scratch.width, scratch.height = x, y, w, h
    box_style.fg, box_style.bg, box_style.attrs = fg, bg, attrs
    box:render(frame, scratch)
    if w > 2 and h > 0 then
      buffer:set_bytes(x + 1, y, out.buf, out.pos, fg, bg, attrs, w - 2)
    end
    return take_rect(x + 1, y + 1, w > 2 and w - 2 or 0, h > 2 and h - 2 or 0)
  end

  -- Renders a widget into the part of `rect` that is inside the frame.
  ---@param widget table|function A widget, chart, image, video or log pane.
  ---@param rect Cursed.RectLike
  ---@param state? Cursed.SelectState|Cursed.LogState|Cursed.ProgressState|any
  function g.draw(widget, rect, state)
    check_live()
    local kind = type(widget)
    if kind ~= "function" and (kind ~= "table" or (type(widget.render) ~= "function"
      and type(widget.render_stateful) ~= "function")) then
      error("g.draw expects a widget", 2)
    end
    local x, y, w, h = read_rect(rect)
    local right, bottom = x + w, y + h
    if x < 1 then x = 1 end
    if y < 1 then y = 1 end
    if right > buffer.width + 1 then right = buffer.width + 1 end
    if bottom > buffer.height + 1 then bottom = buffer.height + 1 end
    if right <= x or bottom <= y then return end
    local target = take_rect(x, y, right - x, bottom - y)
    if state == nil then
      frame:render_widget(widget, target)
    else
      frame:render_stateful_widget(widget, target, state)
    end
  end

  -- Calls body(g, area) between widget:begin and widget:finish. Meanwhile g draws into
  -- the widget's clipped buffer, and g.area, g.width and g.height describe the content.
  -- Colors and the like start out as in a new frame. Everything is restored afterwards.
  local function draw_inside(widget, body, x, y, w, h)
    scratch.x, scratch.y, scratch.width, scratch.height = x, y, w, h
    local content = widget:begin(frame, scratch)
    if content == nil then
      widget:finish()
      return false
    end
    local old_area, old_width, old_height = g.area, g.width, g.height
    local old_fg, old_bg, old_attrs, old_decimals = fg, bg, attrs, decimals
    local old_buffer = buffer
    local area = take_rect(content.x, content.y, content.width, content.height)
    g.area, g.width, g.height = area, area.width, area.height
    fg, bg, attrs, decimals = 0, 0, 0, DEFAULT_DECIMALS
    buffer = frame.buffer
    local ok, err = Scratch.protected_call(body, g, area)
    g.area, g.width, g.height = old_area, old_width, old_height
    fg, bg, attrs, decimals = old_fg, old_bg, old_attrs, old_decimals
    buffer = old_buffer
    widget:finish()
    if not ok then error(err, 0) end
    return true
  end

  local function check_host(widget, body, name)
    if type(widget) ~= "table" or type(widget.begin) ~= "function"
      or type(widget.finish) ~= "function" then
      error("g." .. name .. " expects a tui." .. name, 3)
    end
    if type(body) ~= "function" then
      error("g." .. name .. " expects a function that draws the content", 3)
    end
  end

  --- Draws an open modal over g.area and calls body(g, area) for its content, clipped to
  --- the inside of the box. Does nothing while the modal is closed.
  ---@param modal Cursed.Modal
  ---@param body fun(g: Cursed.DrawContext, area: Cursed.Rect)
  ---@return boolean drawn Whether body was called.
  function g.modal(modal, body)
    check_live()
    check_host(modal, body, "modal")
    local area = g.area
    return draw_inside(modal, body, area.x, area.y, area.width, area.height)
  end

  --- Draws a scroll area and calls body(g, area) for its content. Inside of body the
  --- content starts at cell 1, 1, whatever the scroll offset is.
  ---@param scroll_area Cursed.ScrollArea
  ---@param rect Cursed.RectLike
  ---@param body fun(g: Cursed.DrawContext, area: Cursed.Rect)
  ---@return boolean drawn Whether body was called.
  function g.scroll_area(scroll_area, rect, body)
    check_live()
    check_host(scroll_area, body, "scroll_area")
    return draw_inside(scroll_area, body, read_rect(rect))
  end

  -- Session side --------------------------------------------------------------

  local context = { g = g }

  function context.begin_frame(new_frame)
    frame = new_frame
    buffer = new_frame.buffer
    rect_used = 0
    fg, bg, attrs, decimals = 0, 0, 0, DEFAULT_DECIMALS
    local width, height = buffer.width, buffer.height
    g.width, g.height = width, height
    local area = g.area
    area.x, area.y, area.width, area.height = 1, 1, width, height
    return g
  end

  function context.end_frame()
    frame, buffer = nil, nil
  end

  return context
end

return DrawContext
