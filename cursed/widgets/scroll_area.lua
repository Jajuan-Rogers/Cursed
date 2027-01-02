-- A scrollable viewport. begin redirects drawing to a pooled offscreen buffer,
-- finish restores the frame and draws the (optional) scrollbars.
local app_error = require("cursed.core.app_error")
local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local Scratch = require("cursed.core.scratch")
local Scrollbar = require("cursed.widgets.scrollbar")
local Keys = require("cursed.core.keys")

local from_love = Keys.from_love
local button_name = Keys.button_name

local WHERE = "tui.scroll_area"
local MAX_SIZE = 2147483648
local MAX_CELLS = Scratch.MAX_CELLS
local BAR_MODES = Options.set_of("auto always never")

local KEYS = Options.set_of(
  "content_width content_height show_v_bar show_h_bar wheel_step "
  .. "track_style thumb_style style title border border_style")

local ScrollArea = {}
ScrollArea.__index = ScrollArea

local function integer(where, name, value, min, max)
  Options.number(where, name, value, min, max)
  if value ~= nil and value ~= math.floor(value) then
    error(where .. ": " .. name .. " must be an integer", 0)
  end
  return value
end

-- `block` is a Block, or a function(where, opts) that makes one from the options.
function ScrollArea.new(opts, block)
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  if type(block) == "function" then block = block(WHERE, opts) end

  local cw = integer(WHERE, "content_width", opts.content_width, 0, MAX_SIZE)
  local ch = integer(WHERE, "content_height", opts.content_height, 0, MAX_SIZE)
  if cw ~= nil and cw > 0 and ch ~= nil and ch > 0 and cw * ch > MAX_CELLS then
    error(WHERE .. ": content_width and content_height exceed the cell cap", 0)
  end

  local self = setmetatable({}, ScrollArea)
  self._content_width = cw
  self._content_height = ch
  self._offset_x = 0
  self._offset_y = 0
  self._show_v_bar = Options.choice(WHERE, "show_v_bar", opts.show_v_bar or "auto", BAR_MODES)
  self._show_h_bar = Options.choice(WHERE, "show_h_bar", opts.show_h_bar or "auto", BAR_MODES)

  local step = Options.number(WHERE, "wheel_step", opts.wheel_step, 1, 1000)
  if step == nil then step = 3 end
  if step ~= math.floor(step) then
    error(WHERE .. ": wheel_step must be an integer", 0)
  end
  self._wheel_step = step

  self._style = Options.style(WHERE, "style", opts.style)
  self._block = block

  self._scratch = Scratch.new()
  self._outer = { x = 1, y = 1, width = 0, height = 0 }
  self._inner = { x = 1, y = 1, width = 0, height = 0 }
  self._virtual = { x = 1, y = 1, width = 0, height = 0 }
  self._v_rect = { x = 1, y = 1, width = 1, height = 0 }
  self._h_rect = { x = 1, y = 1, width = 0, height = 1 }
  self._empty = { x = 1, y = 1, width = 0, height = 0 }

  self._viewport_width = 0
  self._viewport_height = 0
  self._vx = 1
  self._vy = 1
  self._v_shown = false
  self._h_shown = false
  self._frame = nil

  self._v_bar = Scrollbar.new({
    orientation = "vertical",
    track_style = opts.track_style,
    thumb_style = opts.thumb_style,
  })
  self._h_bar = Scrollbar.new({
    orientation = "horizontal",
    track_style = opts.track_style,
    thumb_style = opts.thumb_style,
  })
  return self
end
ScrollArea.new = Options.guard(ScrollArea.new)

ScrollArea.ScrollArea = ScrollArea

function ScrollArea:content_size()
  return self._content_width, self._content_height
end

function ScrollArea:offset()
  return self._offset_x, self._offset_y
end

function ScrollArea:max_offset()
  local cw = self._content_width
  local ch = self._content_height
  local vw = self._viewport_width
  local vh = self._viewport_height
  local mx = (cw ~= nil and cw > 0) and (cw - vw) or 0
  local my = (ch ~= nil and ch > 0) and (ch - vh) or 0
  if mx < 0 then mx = 0 end
  if my < 0 then my = 0 end
  return mx, my
end

function ScrollArea:viewport()
  return self._viewport_width, self._viewport_height
end

-- For setters that may run every frame. Options.guard is not suitable there: a trace
-- cannot return through its pcall. Must be called by the setter itself.
local function check_integer(name, value)
  if value ~= nil and (not Options.is_finite(value) or value ~= math.floor(value)) then
    error(WHERE .. ": " .. name .. " must be a finite integer", 3)
  end
end

function ScrollArea:set_content_size(w, h)
  check_integer("content_width", w)
  check_integer("content_height", h)
  local cw, ch = w or 0, h or 0
  if cw < 0 or ch < 0 or cw > MAX_SIZE or ch > MAX_SIZE or cw * ch > MAX_CELLS then
    error(WHERE .. ": the content size is negative or exceeds the cell cap", 2)
  end
  self._content_width = cw
  self._content_height = ch
  self:_clamp_offsets()
  return self
end

function ScrollArea:scroll_to(x, y)
  check_integer("x", x)
  check_integer("y", y)
  if x ~= nil then self._offset_x = x end
  if y ~= nil then self._offset_y = y end
  self:_clamp_offsets()
  return self
end

function ScrollArea:scroll_by(dx, dy)
  check_integer("dx", dx)
  check_integer("dy", dy)
  if dx ~= nil then self._offset_x = self._offset_x + dx end
  if dy ~= nil then self._offset_y = self._offset_y + dy end
  self:_clamp_offsets()
  return self
end

function ScrollArea:_clamp_offsets()
  local vw = self._viewport_width
  local vh = self._viewport_height
  local cw = self._content_width
  local ch = self._content_height
  if vw > 0 then
    local mx = (cw ~= nil and cw > 0) and (cw - vw) or 0
    if mx < 0 then mx = 0 end
    if self._offset_x > mx then self._offset_x = mx end
  end
  if vh > 0 then
    local my = (ch ~= nil and ch > 0) and (ch - vh) or 0
    if my < 0 then my = 0 end
    if self._offset_y > my then self._offset_y = my end
  end
  if self._offset_x < 0 then self._offset_x = 0 end
  if self._offset_y < 0 then self._offset_y = 0 end
end

function ScrollArea:ensure_visible(x, y, w, h)
  local cx = Common.to_int(x, 1)
  local cy = Common.to_int(y, 1)
  local cw = Common.non_negative(w)
  local chh = Common.non_negative(h)
  if cw < 1 then cw = 1 end
  if chh < 1 then chh = 1 end
  local vw = self._viewport_width
  local vh = self._viewport_height
  if vw <= 0 or vh <= 0 then return self end
  local ox = self._offset_x
  local oy = self._offset_y
  if cx < ox + 1 then ox = cx - 1 end
  if cx + cw - 1 > ox + vw then ox = cx + cw - 1 - vw end
  if cy < oy + 1 then oy = cy - 1 end
  if cy + chh - 1 > oy + vh then oy = cy + chh - 1 - vh end
  self._offset_x = ox
  self._offset_y = oy
  self:_clamp_offsets()
  return self
end

function ScrollArea:to_content(x, y)
  local vx = self._vx
  local vy = self._vy
  local vw = self._viewport_width
  local vh = self._viewport_height
  if vw <= 0 or vh <= 0 then return nil end
  local xi = Common.to_int(x, 0)
  local yi = Common.to_int(y, 0)
  if xi < vx or xi >= vx + vw or yi < vy or yi >= vy + vh then return nil end
  return xi - vx + 1 + self._offset_x, yi - vy + 1 + self._offset_y
end

function ScrollArea:handle_key(key, mods)
  key = from_love(key)
  if type(mods) == "table" then
    if mods.ctrl or mods.alt or mods.super or mods.meta then return false end
  end
  local ox = self._offset_x
  local oy = self._offset_y
  local vh = self._viewport_height
  local page = vh - 1
  if page < 1 then page = 1 end
  if key == "up" then self:scroll_by(0, -1)
  elseif key == "down" then self:scroll_by(0, 1)
  elseif key == "left" then self:scroll_by(-1, 0)
  elseif key == "right" then self:scroll_by(1, 0)
  elseif key == "pageup" then self:scroll_by(0, -page)
  elseif key == "pagedown" then self:scroll_by(0, page)
  elseif key == "home" then self:scroll_to(nil, 0)
  elseif key == "end" then
    local _, my = self:max_offset()
    self:scroll_to(nil, my)
  else
    return false
  end
  return self._offset_x ~= ox or self._offset_y ~= oy
end

function ScrollArea:handle_wheel(dx, dy)
  local ox = self._offset_x
  local oy = self._offset_y
  local step = self._wheel_step
  if Options.is_finite(dx) then self._offset_x = ox + math.floor(dx * step) end
  if Options.is_finite(dy) then self._offset_y = oy - math.floor(dy * step) end
  self:_clamp_offsets()
  return self._offset_x ~= ox or self._offset_y ~= oy
end

-- The offsets may have changed since the bars were drawn.
local function sync_bars(self)
  local v_bar, h_bar = self._v_bar, self._h_bar
  v_bar:_update(v_bar._content, v_bar._viewport, self._offset_y)
  h_bar:_update(h_bar._content, h_bar._viewport, self._offset_x)
end

function ScrollArea:handle_mouse(x, y, button)
  button = button_name(button)
  sync_bars(self)
  if self._v_shown then
    if self._v_bar:handle_mouse(x, y, button) then
      self._offset_y = self._v_bar:offset()
      return true
    end
  end
  if self._h_shown then
    if self._h_bar:handle_mouse(x, y, button) then
      self._offset_x = self._h_bar:offset()
      return true
    end
  end
  return false
end

function ScrollArea:handle_drag(x, y)
  if self._v_bar:is_dragging() then
    self._v_bar:handle_drag(x, y)
    self._offset_y = self._v_bar:offset()
    return true
  end
  if self._h_bar:is_dragging() then
    self._h_bar:handle_drag(x, y)
    self._offset_x = self._h_bar:offset()
    return true
  end
  return false
end

function ScrollArea:handle_release()
  local a = self._v_bar:handle_release()
  local b = self._h_bar:handle_release()
  return a or b
end

function ScrollArea:_reset_view()
  self._frame = nil
  self._viewport_width = 0
  self._viewport_height = 0
  self._v_shown = false
  self._h_shown = false
  self._v_bar:render(nil, self._empty)
  self._h_bar:render(nil, self._empty)
end

function ScrollArea:begin(frame, rect)
  local scratch = self._scratch
  if scratch.frame then
    app_error(WHERE .. ": begin called twice without finish")
  end
  if not frame or not frame.buffer or type(rect) ~= "table" then
    self:_reset_view()
    return nil
  end
  local buffer = frame.buffer

  local rx, ry, rw, rh = Common.clip_rect(rect, buffer)
  if rw <= 0 or rh <= 0 then
    self:_reset_view()
    return nil
  end

  local outer = self._outer
  outer.x, outer.y, outer.width, outer.height = rx, ry, rw, rh

  local inner = self._inner
  local block = self._block
  if block then
    block:render(frame, outer)
    block:inner(outer, inner)
  else
    inner.x, inner.y, inner.width, inner.height = rx, ry, rw, rh
  end

  local ix = Common.to_int(inner.x, 1)
  local iy = Common.to_int(inner.y, 1)
  local iw = Common.non_negative(inner.width)
  local ih = Common.non_negative(inner.height)
  if iw <= 0 or ih <= 0 then
    self:_reset_view()
    return nil
  end

  local cw = self._content_width
  local ch = self._content_height
  local fixed_w = cw ~= nil and cw > 0
  local fixed_h = ch ~= nil and ch > 0

  local mode_v = self._show_v_bar
  local mode_h = self._show_h_bar
  local can_v = iw >= 2
  local can_h = ih >= 2

  local v
  if mode_v == "always" then v = can_v
  elseif mode_v == "never" then v = false
  else v = can_v and fixed_h and ch > ih end
  local h
  if mode_h == "always" then h = can_h
  elseif mode_h == "never" then h = false
  else h = can_h and fixed_w and cw > iw end

  local vw = v and (iw - 1) or iw
  local vh = h and (ih - 1) or ih
  if mode_h == "auto" and not h and can_h and fixed_w and cw > vw then h = true end
  if mode_v == "auto" and not v and can_v and fixed_h and ch > vh then v = true end
  vw = v and (iw - 1) or iw
  vh = h and (ih - 1) or ih

  local cwf = fixed_w and cw or vw
  local chf = fixed_h and ch or vh

  -- One dimension can be close to the cap while the other follows the viewport.
  local ecw = cwf < vw and vw or cwf
  local ech = chf < vh and vh or chf
  if ecw * ech > MAX_CELLS then
    ech = math.floor(MAX_CELLS / ecw)
    if ech < vh then ech = vh end
    ecw = math.min(ecw, math.floor(MAX_CELLS / ech))
    if ecw < vw then ecw = vw end
    cwf, chf = math.min(cwf, ecw), math.min(chf, ech)
  end

  local max_x = cwf - vw
  if max_x < 0 then max_x = 0 end
  local max_y = chf - vh
  if max_y < 0 then max_y = 0 end
  local off_x = self._offset_x
  local off_y = self._offset_y
  if off_x < 0 then off_x = 0 elseif off_x > max_x then off_x = max_x end
  if off_y < 0 then off_y = 0 elseif off_y > max_y then off_y = max_y end
  self._offset_x = off_x
  self._offset_y = off_y

  local fg, bg, attrs = Common.style_parts(self._style)
  local ok = scratch:begin_scroll(frame, ix, iy, vw, vh, ecw, ech, off_x, off_y, fg, bg, attrs)
  if not ok then
    self:_reset_view()
    return nil
  end

  self._vx = ix
  self._vy = iy
  self._viewport_width = vw
  self._viewport_height = vh
  self._v_shown = v
  self._h_shown = h
  self._frame = frame

  if v then
    self._v_rect.x = ix + vw
    self._v_rect.y = iy
    self._v_rect.width = 1
    self._v_rect.height = vh
    self._v_bar:_update(chf, vh, off_y)
  else
    self._v_bar:_reset_hit()
  end
  if h then
    self._h_rect.x = ix
    self._h_rect.y = iy + vh
    self._h_rect.width = vw
    self._h_rect.height = 1
    self._h_bar:_update(cwf, vw, off_x)
  else
    self._h_bar:_reset_hit()
  end

  local virtual = self._virtual
  virtual.x, virtual.y = 1, 1
  virtual.width = ecw
  virtual.height = ech
  return virtual
end

function ScrollArea:finish()
  local frame = self._frame
  if frame == nil then
    self._scratch:finish()
    return self
  end
  self._frame = nil
  self._scratch:finish()
  local buffer = frame.buffer
  local v = self._v_shown
  local h = self._h_shown
  if v then self._v_bar:render(frame, self._v_rect) end
  if h then self._h_bar:render(frame, self._h_rect) end
  if v and h then
    local fg, bg, attrs = Common.style_parts(self._style)
    buffer:set_cell(self._v_rect.x, self._h_rect.y, " ", fg, bg, attrs, 1)
  end
  return self
end

function ScrollArea:render(frame, rect, child)
  local virtual = self:begin(frame, rect)
  if virtual ~= nil then
    local ok, err = Scratch.protected_call(frame.render_widget, frame, child, virtual)
    self:finish()
    if not ok then error(err, 0) end
  end
  return self
end

return ScrollArea
