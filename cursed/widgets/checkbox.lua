local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local Keys = require("cursed.core.keys")

local from_love = Keys.from_love
local button_name = Keys.button_name

local Checkbox = {}
Checkbox.__index = Checkbox

local KEYS = Options.set_of(
  "label checked indeterminate disabled style focused_style disabled_style "
  .. "check_glyph unchecked_glyph indeterminate_glyph"
)

local DEFAULT_FOCUSED = { attrs = Options.ATTRS.reverse }
local DEFAULT_DISABLED = { attrs = Options.ATTRS.dim }

function Checkbox.new(opts)
  if type(opts) == "string" or type(opts) == "number" then
    opts = { label = opts }
  elseif opts == nil then
    opts = {}
  end
  Options.table("tui.checkbox", opts, KEYS)

  local self = setmetatable({
    checked = Options.boolean("tui.checkbox", "checked", opts.checked, false),
    indeterminate = Options.boolean("tui.checkbox", "indeterminate", opts.indeterminate, false),
    disabled = Options.boolean("tui.checkbox", "disabled", opts.disabled, false),
    focused = false,
    label = Options.text("tui.checkbox", "label", opts.label, false) or "",
    style = Options.style("tui.checkbox", "style", opts.style),
    focused_style = Options.style("tui.checkbox", "focused_style", opts.focused_style) or DEFAULT_FOCUSED,
    disabled_style = Options.style("tui.checkbox", "disabled_style", opts.disabled_style) or DEFAULT_DISABLED,
    check_glyph = Options.text("tui.checkbox", "check_glyph", opts.check_glyph, false) or "[x]",
    unchecked_glyph = Options.text("tui.checkbox", "unchecked_glyph", opts.unchecked_glyph, false) or "[ ]",
    indeterminate_glyph = Options.text("tui.checkbox", "indeterminate_glyph", opts.indeterminate_glyph, false) or "[-]",
    _hit_x1 = 0,
    _hit_x2 = 0,
    _hit_y = 0,
  }, Checkbox)
  return self
end
Checkbox.new = Options.guard(Checkbox.new)

function Checkbox:is_checked()
  return self.checked and not self.indeterminate
end

function Checkbox:is_indeterminate()
  return self.indeterminate
end

function Checkbox:is_disabled()
  return self.disabled
end

function Checkbox:is_focused()
  return self.focused
end

-- These setters may run every frame, so they do without Options.guard: a trace cannot
-- return through its pcall.
local function check_bool(name, v)
  if type(v) ~= "boolean" then
    error("tui.checkbox: " .. name .. " must be a boolean", 3)
  end
end

function Checkbox:set_checked(v)
  check_bool("checked", v)
  self.checked, self.indeterminate = v, false
  return self
end

function Checkbox:set_indeterminate(v)
  check_bool("indeterminate", v)
  self.indeterminate = v
  return self
end

function Checkbox:set_disabled(v)
  check_bool("disabled", v)
  self.disabled = v
  return self
end

function Checkbox:set_focused(v)
  check_bool("focused", v)
  self.focused = v
  return self
end

Checkbox.set_label = Options.guard(function(self, v)
  if type(v) ~= "string" and type(v) ~= "number" then
    error("tui.checkbox: label must be text", 0)
  end
  self.label = Options.text("tui.checkbox", "label", v, false) or ""
  return self
end)

function Checkbox:toggle()
  if self.disabled then return self end
  if self.indeterminate then
    self.checked = true
    self.indeterminate = false
  else
    self.checked = not self.checked
  end
  return self
end

function Checkbox:handle_key(key, mods)
  key = from_love(key)
  if self.disabled then return false end
  if key ~= "space" and key ~= " " and key ~= "enter" then return false end
  if type(mods) == "table" and (mods.ctrl or mods.alt or mods.super) then return false end
  self:toggle()
  return true
end

function Checkbox:handle_mouse(x, y, button)
  button = button_name(button)
  if self.disabled then return false end
  if button ~= nil and button ~= "left" then return false end
  if not Options.is_finite(x) or not Options.is_finite(y) then return false end
  x, y = math.floor(x), math.floor(y)
  local hx1, hx2, hy = self._hit_x1, self._hit_x2, self._hit_y
  if hy == 0 then return false end
  if y ~= hy then return false end
  if x < hx1 or x > hx2 then return false end
  self:toggle()
  return true
end

function Checkbox:_value() return self.indeterminate and "mixed" or self.checked end

function Checkbox:render(frame, rect)
  local buffer = frame and frame.buffer
  if not buffer or type(rect) ~= "table" then
    self._hit_x1, self._hit_x2, self._hit_y = 0, 0, 0
    return false
  end

  local rx = Common.to_int(rect.x, 1)
  local ry = Common.to_int(rect.y, 1)
  local rw = Common.non_negative(rect.width)
  local rh = Common.non_negative(rect.height)
  if rw <= 0 or rh <= 0 then
    self._hit_x1, self._hit_x2, self._hit_y = 0, 0, 0
    return false
  end

  local bw = buffer.width
  local bh = buffer.height

  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local overlay = nil
  if self.disabled then
    overlay = self.disabled_style
  elseif self.focused then
    overlay = self.focused_style
  end
  local fg, bg, attrs = Common.resolve_style(overlay, base_fg, base_bg, base_attrs)

  local glyph
  if self.indeterminate then
    glyph = self.indeterminate_glyph
  elseif self.checked then
    glyph = self.check_glyph
  else
    glyph = self.unchecked_glyph
  end

  local glyph_w = Common.text_width(glyph)
  local label = self.label
  local label_w = Common.text_width(label)

  if bg ~= 0 then
    buffer:fill(rx, ry, rx + rw - 1, ry, fg, bg, attrs)
  end

  buffer:set_string(rx, ry, glyph, fg, bg, attrs, rw)
  buffer:set_string(rx + glyph_w, ry, " ", fg, bg, attrs, rw - glyph_w)
  buffer:set_string(rx + glyph_w + 1, ry, label, fg, bg, attrs, rw - glyph_w - 1)

  -- Hit area: first row, clipped to the drawn glyph + space + label columns.
  local content_w = glyph_w + 1 + label_w
  local drawn_w = content_w < rw and content_w or rw
  local hx1 = rx
  if hx1 < 1 then hx1 = 1 end
  local hx2 = rx + drawn_w - 1
  if hx2 > bw then hx2 = bw end
  if ry >= 1 and ry <= bh and hx1 <= hx2 then
    self._hit_x1, self._hit_x2, self._hit_y = hx1, hx2, ry
  else
    self._hit_x1, self._hit_x2, self._hit_y = 0, 0, 0
  end

  return true
end

Checkbox.Checkbox = Checkbox

return Checkbox
