-- The `g` table passed to a Layer 1 draw callback. Everything is created once per
-- session and reused, so drawing does not allocate.
local bit = require("bit")
local bor = bit.bor

local Block = require("cursed.widgets.block")
local Layout = require("cursed.layout.layout")
local app_error = require("cursed.core.app_error")
local Options = require("cursed.core.options")
local Rect = require("cursed.layout.rect")
local Scratch = require("cursed.core.scratch")
local S = require("cursed.core.draw_state")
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
    app_error("expected a rect, got " .. type(rect))
  end
  local x, y, w, h = rect.x, rect.y, rect.width, rect.height
  if not (is_finite(x) and is_finite(y) and is_finite(w) and is_finite(h)) then
    app_error("rect fields x, y, width and height must be finite numbers")
  end
  x, y, w, h = to_coord(x), to_coord(y), to_coord(w), to_coord(h)
  if w < 0 then w = 0 end
  if h < 0 then h = 0 end
  return x, y, w, h
end

local function resolve_color(color)
  if color == nil then return 0 end
  local packed = palette.resolve(color)
  if packed == nil then app_error("unknown color: " .. tostring(color)) end
  return packed
end

function DrawContext.new()
  ---@class Cursed.DrawContext
  local g = { width = 0, height = 0, area = Rect.new(1, 1, 0, 0) }
  local out = S.out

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
    if S.frame == nil then app_error("g can only be used while draw(g) is running") end
  end

  local function take_rect(x, y, w, h)
    if rect_used >= rect_cap then
      if rect_cap >= MAX_RECTS then
        app_error("draw used more than " .. MAX_RECTS .. " rects in one frame")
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
    S.fg, S.bg = resolve_color(new_fg), resolve_color(new_bg)
  end

  -- Attributes accumulate. g.attr() or g.attr("none") clears them.
  --- Adds a text attribute. Attributes accumulate; no argument or "none" clears them.
  ---@param name? Cursed.Attr|"none"
  function g.attr(name)
    check_live()
    if name == nil or name == "none" then
      S.attrs = 0
      return
    end
    local flag = Options.ATTRS[name]
    if flag == nil then app_error("unknown attr: " .. tostring(name)) end
    S.attrs = bor(S.attrs, flag)
  end

  -- Digits after the point for non-integer numbers.
  ---@param n integer From 0 to 6, default 2.
  function g.decimals(n)
    check_live()
    if type(n) ~= "number" or not (n >= 0 and n <= 6) or n ~= math.floor(n) then
      app_error("g.decimals expects an integer from 0 to 6")
    end
    S.decimals = n
  end

  -- Layout --------------------------------------------------------------------

  local function apply_size(slot, size)
    if type(size) == "number" then
      if not is_finite(size) or size < 0 then
        app_error("a size must be a finite number of cells from 0, got " .. tostring(size))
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
      app_error("invalid size: " .. tostring(size)
        .. " (expected a number of cells, \"*\", \"2*\" or \"30%\")")
    end
    slot.kind = parsed.kind
    slot.value = parsed.value
    slot.weight = parsed.value
  end

  local function split(direction, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
    if S.frame == nil then app_error("g can only be used while draw(g) is running") end
    local rect = g.area
    if type(a1) == "table" then
      rect = a1
      a1, a2, a3, a4, a5, a6, a7, a8, a9 = a2, a3, a4, a5, a6, a7, a8, a9, a10
    end
    local n
    if a1 == nil then app_error("expected at least one size")
    elseif a2 == nil then n = 1
    elseif a3 == nil then n = 2
    elseif a4 == nil then n = 3
    elseif a5 == nil then n = 4
    elseif a6 == nil then n = 5
    elseif a7 == nil then n = 6
    elseif a8 == nil then n = 7
    elseif a9 == nil then n = 8
    else app_error("expected at most 8 sizes") end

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
      app_error("the margin must be a finite number from 0")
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
        out:append_float(value, S.decimals)
      end
    elseif kind == "boolean" then
      out:append_text(value and "true" or "false")
    else
      app_error("cannot draw a " .. kind .. " value as text")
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
    local buffer, fg, bg, attrs = S.buffer, S.fg, S.bg, S.attrs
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
    S.buffer:fill(x, y, x + w - 1, y + h - 1, S.fg, S.bg, S.attrs)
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
      app_error("g.print expects finite coordinates")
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
    S.buffer:fill(x, y, x + w - 1, y + h - 1, S.fg, S.bg, S.attrs)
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
    local fg, bg, attrs = S.fg, S.bg, S.attrs
    box_style.fg, box_style.bg, box_style.attrs = fg, bg, attrs
    box:render(S.frame, scratch)
    if w > 2 and h > 0 then
      S.buffer:set_bytes(x + 1, y, out.buf, out.pos, fg, bg, attrs, w - 2)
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
      app_error("g.draw expects a widget, such as one made by tui.list, got "
        .. (kind == "table" and "another table" or kind))
    end
    local x, y, w, h = read_rect(rect)
    local right, bottom = x + w, y + h
    if x < 1 then x = 1 end
    if y < 1 then y = 1 end
    local buffer, frame = S.buffer, S.frame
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
  -- `extra` is passed on to body.
  local function draw_inside(widget, body, x, y, w, h, extra)
    local frame = S.frame
    scratch.x, scratch.y, scratch.width, scratch.height = x, y, w, h
    local content = widget:begin(frame, scratch)
    if content == nil then
      widget:finish()
      return false
    end
    local old_area, old_width, old_height = g.area, g.width, g.height
    local old_fg, old_bg, old_attrs, old_decimals = S.fg, S.bg, S.attrs, S.decimals
    local old_buffer, old_scissor, old_tx, old_ty = S.buffer, S.scissor, S.tx, S.ty
    local area = take_rect(content.x, content.y, content.width, content.height)
    g.area, g.width, g.height = area, area.width, area.height
    S.fg, S.bg, S.attrs, S.decimals = 0, 0, 0, DEFAULT_DECIMALS
    S.buffer, S.scissor, S.tx, S.ty = frame.buffer, nil, 0, 0
    local ok, err = Scratch.protected_call(body, g, area, extra)
    S.end_scissor()
    g.area, g.width, g.height = old_area, old_width, old_height
    S.fg, S.bg, S.attrs, S.decimals = old_fg, old_bg, old_attrs, old_decimals
    S.buffer, S.scissor, S.tx, S.ty = old_buffer, old_scissor, old_tx, old_ty
    widget:finish()
    if not ok then error(err, 0) end
    return true
  end

  local function check_host(widget, body, name)
    if type(widget) ~= "table" or type(widget.begin) ~= "function"
      or type(widget.finish) ~= "function" then
      app_error("g." .. name .. " expects a tui." .. name)
    end
    if type(body) ~= "function" then
      app_error("g." .. name .. " expects a function that draws the content")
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

  --- Draws on a layer with body(g, area), in front of what is drawn so far. Cell 1, 1 is the
  --- top-left one of the layer. Without body it shows again what was drawn last.
  ---@param layer Cursed.Layer
  ---@param body? fun(g: Cursed.DrawContext, area: Cursed.Rect)
  ---@return boolean drawn Whether something was drawn.
  function g.layer(layer, body)
    check_live()
    if type(layer) ~= "table" or type(layer.covers) ~= "function" then
      app_error("g.layer expects a tui.layer")
    end
    local x, y = layer:position()
    if body == nil then return layer:_show(S.frame, x, y) end
    check_host(layer, body, "layer")
    local width, height = layer:size()
    return draw_inside(layer, body, x, y, width or g.width, height or g.height)
  end

  -- Session side --------------------------------------------------------------

  local context = { g = g, draw_inside = draw_inside }

  function context.begin_frame(new_frame)
    local buffer = new_frame.buffer
    S.reset(new_frame, context)
    rect_used = 0
    local width, height = buffer.width, buffer.height
    g.width, g.height = width, height
    local area = g.area
    area.x, area.y, area.width, area.height = 1, 1, width, height
    return g
  end

  function context.end_frame()
    S.finish()
  end

  return context
end

return DrawContext
