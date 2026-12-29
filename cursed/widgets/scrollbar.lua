-- A one-cell-thick scrollbar drawn into the first column (vertical) or first
-- row (horizontal) of its rect. The track, thumb and optional arrows are drawn
-- every frame and hit tested in handle_mouse / handle_drag.
local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")

local WHERE = "tui.scrollbar"
local MAX_SIZE = 2147483648
local ORIENTATIONS = Options.set_of("vertical horizontal")
local KEYS = Options.set_of(
  "orientation content_size viewport_size offset track_style thumb_style show_arrows")

local Scrollbar = {}
Scrollbar.__index = Scrollbar

local function integer(where, name, value, min, max)
  Options.number(where, name, value, min, max)
  if value ~= nil and value ~= math.floor(value) then
    error(where .. ": " .. name .. " must be an integer", 0)
  end
  return value
end

function Scrollbar.new(opts)
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  local self = setmetatable({}, Scrollbar)
  self._orientation = Options.choice(WHERE, "orientation",
    opts.orientation or "vertical", ORIENTATIONS)
  self._content = integer(WHERE, "content_size", opts.content_size, 0, MAX_SIZE) or 0
  self._viewport = integer(WHERE, "viewport_size", opts.viewport_size, 0, MAX_SIZE) or 0
  local offset = integer(WHERE, "offset", opts.offset, 0, MAX_SIZE) or 0
  local max = self._content - self._viewport
  if max < 0 then max = 0 end
  if offset > max then offset = max end
  self._offset = offset
  self._show_arrows = Options.boolean(WHERE, "show_arrows", opts.show_arrows, false)
  self._track_style = Options.style(WHERE, "track_style", opts.track_style)
    or Options.style(WHERE, "track_style", { attrs = "dim" })
  self._thumb_style = Options.style(WHERE, "thumb_style", opts.thumb_style)
  -- Hit-testing state, filled by render and reset when nothing is visible.
  self._cross = 0
  self._start = 0
  self._bar_len = 0
  self._arrows = false
  self._track_start = 0
  self._track_len = 0
  self._thumb_pos = 0
  self._thumb_len = 0
  self._dragging = false
  self._drag_grab = 0
  return self
end
Scrollbar.new = Options.guard(Scrollbar.new)

Scrollbar.Scrollbar = Scrollbar

function Scrollbar:offset()
  return self._offset
end

function Scrollbar:max_offset()
  local max = self._content - self._viewport
  if max < 0 then max = 0 end
  return max
end

-- For setters that may run every frame. Options.guard is not suitable there: a trace
-- cannot return through its pcall. Must be called by the setter itself.
local function check_integer(name, value, min, max)
  if not Options.is_finite(value) or value ~= math.floor(value)
    or (min and value < min) or (max and value > max) then
    error(WHERE .. ": " .. name .. " must be a finite integer"
      .. (min and " from " .. min .. " to " .. max or ""), 3)
  end
end

function Scrollbar:set_metrics(content, viewport)
  check_integer("content_size", content, 0, MAX_SIZE)
  check_integer("viewport_size", viewport, 0, MAX_SIZE)
  return self:_update(content, viewport, self._offset)
end

function Scrollbar:set_offset(offset)
  check_integer("offset", offset)
  return self:_update(self._content, self._viewport, offset)
end

function Scrollbar:scroll_by(delta)
  check_integer("delta", delta)
  return self:_update(self._content, self._viewport, self._offset + delta)
end

function Scrollbar:scroll_to_ratio(ratio)
  if not Options.is_finite(ratio) then
    error(WHERE .. ": ratio must be a finite number", 2)
  end
  if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
  local offset = math.floor(ratio * self:max_offset() + 0.5)
  return self:_update(self._content, self._viewport, offset)
end

-- Unvalidated, allocation-free variant for the scroll area.
function Scrollbar:_update(content, viewport, offset)
  self._content = content
  self._viewport = viewport
  local max = content - viewport
  if max < 0 then max = 0 end
  local o = offset
  if o < 0 then o = 0 elseif o > max then o = max end
  self._offset = o
  return self
end

function Scrollbar:is_dragging()
  return self._dragging
end

function Scrollbar:handle_release()
  local was = self._dragging
  self._dragging = false
  self._drag_grab = 0
  return was
end

function Scrollbar:_reset_hit()
  self._bar_len = 0
  self._dragging = false
  self._drag_grab = 0
end

local function compute_thumb(L, content, viewport)
  if content <= viewport then return L end
  local thumb = math.floor(L * viewport / content + 0.5)
  if thumb < 1 then thumb = 1 end
  if thumb > L then thumb = L end
  return thumb
end

local function compute_pos(L, thumb, offset, max_offset)
  local span = L - thumb
  if span <= 0 or max_offset <= 0 then return 0 end
  local pos = math.floor(span * offset / max_offset + 0.5)
  if span >= 2 then
    if offset > 0 and pos < 1 then pos = 1 end
    if offset < max_offset and pos > span - 1 then pos = span - 1 end
  end
  if pos < 0 then pos = 0 end
  if pos > span then pos = span end
  return pos
end

function Scrollbar:render(frame, rect)
  if not frame or not frame.buffer or type(rect) ~= "table" then
    self:_reset_hit()
    return false
  end
  local buffer = frame.buffer
  local vertical = self._orientation == "vertical"

  local bx = Common.to_int(rect.x, 1)
  local by = Common.to_int(rect.y, 1)
  local bw = Common.non_negative(rect.width)
  local bh = Common.non_negative(rect.height)

  local cross, start, bar_len
  if vertical then
    cross = bx
    if cross < 1 or cross > buffer.width then
      self:_reset_hit()
      return false
    end
    local y1 = by
    local y2 = by + bh - 1
    if y1 < 1 then y1 = 1 end
    if y2 > buffer.height then y2 = buffer.height end
    if y2 < y1 then
      self:_reset_hit()
      return false
    end
    start = y1
    bar_len = y2 - y1 + 1
  else
    cross = by
    if cross < 1 or cross > buffer.height then
      self:_reset_hit()
      return false
    end
    local x1 = bx
    local x2 = bx + bw - 1
    if x1 < 1 then x1 = 1 end
    if x2 > buffer.width then x2 = buffer.width end
    if x2 < x1 then
      self:_reset_hit()
      return false
    end
    start = x1
    bar_len = x2 - x1 + 1
  end

  local arrows = self._show_arrows and bar_len >= 3
  local L = arrows and (bar_len - 2) or bar_len

  local content = self._content
  local viewport = self._viewport
  if content < 0 then content = 0 end
  if viewport < 0 then viewport = 0 end
  local thumb = compute_thumb(L, content, viewport)

  local max_offset = content - viewport
  if max_offset < 0 then max_offset = 0 end
  local offset = self._offset
  if offset < 0 then offset = 0 elseif offset > max_offset then offset = max_offset end
  self._offset = offset

  local pos = compute_pos(L, thumb, offset, max_offset)

  self._cross = cross
  self._start = start
  self._bar_len = bar_len
  self._arrows = arrows
  self._track_start = start + (arrows and 1 or 0)
  self._track_len = L
  self._thumb_pos = pos
  self._thumb_len = thumb

  local track_g, thumb_g, a1, a2
  if vertical then
    track_g, thumb_g, a1, a2 = "│", "█", "▲", "▼"
  else
    track_g, thumb_g, a1, a2 = "─", "█", "◀", "▶"
  end

  local tf, tb, ta = Common.style_parts(self._track_style)
  local hf, hb, ha = Common.style_parts(self._thumb_style)

  if arrows then
    if vertical then
      buffer:set_cell(cross, start, a1, tf, tb, ta, 1)
      buffer:set_cell(cross, start + bar_len - 1, a2, tf, tb, ta, 1)
    else
      buffer:set_cell(start, cross, a1, tf, tb, ta, 1)
      buffer:set_cell(start + bar_len - 1, cross, a2, tf, tb, ta, 1)
    end
  end

  local tstart = self._track_start
  for i = 0, L - 1 do
    local is_thumb = i >= pos and i < pos + thumb
    local c = tstart + i
    if vertical then
      if is_thumb then
        buffer:set_cell(cross, c, thumb_g, hf, hb, ha, 1)
      else
        buffer:set_cell(cross, c, track_g, tf, tb, ta, 1)
      end
    else
      if is_thumb then
        buffer:set_cell(c, cross, thumb_g, hf, hb, ha, 1)
      else
        buffer:set_cell(c, cross, track_g, tf, tb, ta, 1)
      end
    end
  end

  return true
end

function Scrollbar:handle_mouse(x, y, button)
  if button ~= nil and button ~= "left" then return false end
  if self._bar_len <= 0 then return false end
  local xi = Common.to_int(x, 0)
  local yi = Common.to_int(y, 0)
  local vertical = self._orientation == "vertical"
  local i
  if vertical then
    if xi ~= self._cross then return false end
    i = yi - self._start
  else
    if yi ~= self._cross then return false end
    i = xi - self._start
  end
  if i < 0 or i >= self._bar_len then return false end

  if self._arrows then
    if i == 0 then
      self:scroll_by(-1)
      return true
    end
    if i == self._bar_len - 1 then
      self:scroll_by(1)
      return true
    end
  end

  local track_index = i - (self._arrows and 1 or 0)
  if track_index < 0 then track_index = 0 end
  if track_index >= self._track_len then track_index = self._track_len - 1 end

  local pos = self._thumb_pos
  local thumb = self._thumb_len
  if track_index >= pos and track_index < pos + thumb then
    self._dragging = true
    self._drag_grab = track_index - pos
    return true
  end

  if track_index < pos then
    self:scroll_by(-self._viewport)
  else
    self:scroll_by(self._viewport)
  end
  return true
end

function Scrollbar:handle_drag(x, y)
  if not self._dragging then return false end
  local vertical = self._orientation == "vertical"
  local xi = Common.to_int(x, 0)
  local yi = Common.to_int(y, 0)
  local i
  if vertical then i = yi - self._start else i = xi - self._start end
  local track_index = i - (self._arrows and 1 or 0)
  if track_index < 0 then track_index = 0 end
  if track_index >= self._track_len then track_index = self._track_len - 1 end
  local span = self._track_len - self._thumb_len
  if span <= 0 then return true end
  local pos = track_index - self._drag_grab
  if pos < 0 then pos = 0 end
  if pos > span then pos = span end
  local max_offset = self._content - self._viewport
  if max_offset < 0 then max_offset = 0 end
  local offset = math.floor(pos * max_offset / span + 0.5)
  if offset < 0 then offset = 0 end
  if offset > max_offset then offset = max_offset end
  self._offset = offset
  return true
end

return Scrollbar
