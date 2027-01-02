-- A centered dialog box with an optional backdrop. The body is drawn between
-- `begin` and `finish`, clipped to the interior of the box.
local bit = require("bit")
local bor, lshift = bit.bor, bit.lshift
local floor = math.floor

local app_error = require("cursed.core.app_error")
local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")
local Scratch = require("cursed.core.scratch")
local cell = require("cursed.core.cell")
local Keys = require("cursed.core.keys")

local from_love = Keys.from_love
local button_name = Keys.button_name

local WHERE = "tui.modal"
local CELL_WORDS = cell.CELL_SIZE / 4
local DIM_WORD = lshift(cell.Style.DIM, 16)
local KEYS = Options.set_of("title width height min_width min_height max_width max_height "
  .. "backdrop backdrop_dim border border_style style close_on_esc close_on_backdrop open on_close")
local BORDERS = Options.set_of("plain rounded double thick")

local Modal = {}
Modal.__index = Modal

local function fail(message)
  error(WHERE .. ": " .. message, 0)
end

-- A size is `mult` cells when `div` is 0, else the part mult/div of the viewport.
local function parse_dim(name, v)
  if type(v) == "string" then
    local size = Options.parse_size(v)
    if size and size.kind == "percentage" and size.value > 0 and size.value <= 100 then
      return size.value, 100
    end
  elseif type(v) == "number" and Options.is_finite(v) and v > 0 then
    if v < 1 then return v, 1 end
    if v % 1 == 0 then return v, 0 end
  end
  fail(name .. " must be a cell count >= 1, a fraction between 0 and 1 or a percentage")
end

local function limit(name, v)
  Options.number(WHERE, name, v, 1)
  if v ~= nil and v % 1 ~= 0 then fail(name .. " must be an integer") end
  return v
end

local function make_block(self, title)
  if not self._border then return nil end
  return Block.new({
    title = title,
    borders = "all",
    border_type = self._border,
    border_style = self._border_style,
  })
end

local function zero(rect)
  rect.x, rect.y, rect.width, rect.height = 1, 1, 0, 0
end

function Modal.new(opts)
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  local self = setmetatable({}, Modal)

  local width, height = opts.width, opts.height
  if width == nil then width = "60%" end
  if height == nil then height = "50%" end
  self._wmult, self._wdiv = parse_dim("width", width)
  self._hmult, self._hdiv = parse_dim("height", height)

  self._min_w = limit("min_width", opts.min_width)
  self._min_h = limit("min_height", opts.min_height)
  self._max_w = limit("max_width", opts.max_width)
  self._max_h = limit("max_height", opts.max_height)
  if self._min_w and self._max_w and self._min_w > self._max_w then
    fail("min_width exceeds max_width")
  end
  if self._min_h and self._max_h and self._min_h > self._max_h then
    fail("min_height exceeds max_height")
  end

  local border = opts.border
  if border == nil then
    border = "rounded"
  elseif border == true then
    border = "plain"
  end
  if border then Options.choice(WHERE, "border", border, BORDERS) end
  self._border = border

  self._backdrop = Options.boolean(WHERE, "backdrop", opts.backdrop, true)
  self._backdrop_dim = Options.boolean(WHERE, "backdrop_dim", opts.backdrop_dim, true)
  self._close_on_esc = Options.boolean(WHERE, "close_on_esc", opts.close_on_esc, true)
  self._close_on_backdrop = Options.boolean(WHERE, "close_on_backdrop",
    opts.close_on_backdrop, false)
  self._open = Options.boolean(WHERE, "open", opts.open, false)
  if opts.on_close ~= nil and type(opts.on_close) ~= "function" then
    fail("on_close must be a function")
  end
  self._on_close = opts.on_close

  self._fg, self._bg, self._attrs = Common.style_parts(Options.style(WHERE, "style", opts.style))
  self._blank_fg, self._blank_bg, self._blank_attrs = Common.style_parts(nil)
  self._border_style = Options.style(WHERE, "border_style", opts.border_style)
    or Options.style(WHERE, "style", opts.style)

  self._title = Options.text(WHERE, "title", opts.title)
  self._block = make_block(self, self._title)
  self._scratch = Scratch.new()
  self._outer = { x = 1, y = 1, width = 0, height = 0 }
  self._content = { x = 1, y = 1, width = 0, height = 0 }
  return self
end
Modal.new = Options.guard(Modal.new)

function Modal:open()
  if not self._open then
    self._open = true
    zero(self._outer)
    zero(self._content)
  end
  return self
end

function Modal:close()
  if self._open then
    self._open = false
    if self._on_close then self._on_close(self) end
  end
  return self
end

function Modal:is_open()
  return self._open
end

Modal.set_title = Options.guard(function(self, title)
  local text = Options.text(WHERE, "title", title)
  local block = make_block(self, text)
  self._title, self._block = text, block
  return self
end)

-- nil keeps the current value.
Modal.set_size = Options.guard(function(self, width, height)
  local wmult, wdiv, hmult, hdiv = self._wmult, self._wdiv, self._hmult, self._hdiv
  if width ~= nil then wmult, wdiv = parse_dim("width", width) end
  if height ~= nil then hmult, hdiv = parse_dim("height", height) end
  self._wmult, self._wdiv, self._hmult, self._hdiv = wmult, wdiv, hmult, hdiv
  return self
end)

function Modal:content_rect()
  return self._content
end

function Modal:outer_rect()
  return self._outer
end

function Modal:handle_key(key)
  key = from_love(key)
  if not self._open then return false end
  if key == "esc" and self._close_on_esc then self:close() end
  return true
end

local function inside(rect, x, y)
  return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
end

function Modal:handle_mouse(x, y, button)
  button = button_name(button)
  if not self._open then return false, false end
  if type(x) ~= "number" or type(y) ~= "number" or not Options.is_finite(x)
    or not Options.is_finite(y) then
    return true, false
  end
  x, y = floor(x), floor(y)
  local hit = inside(self._content, x, y)
  local outer = self._outer
  -- Without a rendered box there is no backdrop to click on.
  if self._close_on_backdrop and (button == nil or button == "left")
    and outer.width > 0 and not inside(outer, x, y) then
    self:close()
  end
  return true, hit
end

local function dim(buffer, x, y, width, height)
  local u32, stride = buffer._u32, buffer.width
  for row = y - 1, y + height - 2 do
    local at = (row * stride + x - 1) * CELL_WORDS + 2
    for _ = 1, width do
      u32[at] = bor(u32[at], DIM_WORD) % 4294967296
      at = at + CELL_WORDS
    end
  end
end

local function resolve(mult, div, avail, low, high)
  local size = mult
  if div ~= 0 then size = floor(avail * mult / div) end
  if low and size < low then size = low end
  if high and size > high then size = high end
  if size < 1 then size = 1 end
  if size > avail then size = avail end
  return size
end

function Modal:begin(frame, viewport)
  local scratch = self._scratch
  if scratch.frame then app_error("tui.modal: begin called twice without finish") end
  if not self._open then return nil end

  local buffer = frame.buffer
  local outer, content = self._outer, self._content
  local vx, vy, vw, vh = Common.clip_rect(viewport, buffer)
  if vw <= 0 or vh <= 0 then
    zero(outer)
    zero(content)
    return nil
  end

  if self._backdrop then
    if self._backdrop_dim then
      dim(buffer, vx, vy, vw, vh)
    else
      buffer:fill(vx, vy, vx + vw - 1, vy + vh - 1,
        self._blank_fg, self._blank_bg, self._blank_attrs)
    end
    Scratch.drop_images(frame.image_manager, 1, vx, vy, vw, vh)
  end

  local width = resolve(self._wmult, self._wdiv, vw, self._min_w, self._max_w)
  local height = resolve(self._hmult, self._hdiv, vh, self._min_h, self._max_h)
  local x = vx + floor((vw - width) / 2)
  local y = vy + floor((vh - height) / 2)
  outer.x, outer.y, outer.width, outer.height = x, y, width, height
  if not self._backdrop then
    Scratch.drop_images(frame.image_manager, 1, x, y, width, height)
  end
  buffer:fill(x, y, x + width - 1, y + height - 1, self._fg, self._bg, self._attrs)

  local block = self._block
  if block then
    block:render(frame, outer)
    block:inner(outer, content)
  else
    content.x, content.y, content.width, content.height = x, y, width, height
    if self._title then
      buffer:set_string(x, y, self._title, self._fg, self._bg, self._attrs, width)
      content.y, content.height = y + 1, height - 1
    end
  end

  if content.width <= 0 or content.height <= 0 then
    content.width, content.height = 0, 0
    return nil
  end
  if not scratch:begin_clip(frame, content.x, content.y, content.width, content.height) then
    return nil
  end
  return content
end

function Modal:finish()
  self._scratch:finish()
  return self
end

function Modal:render(frame, rect, body)
  local content = self:begin(frame, rect)
  local ok, err = true, nil
  if content and body ~= nil then
    ok, err = Scratch.protected_call(frame.render_widget, frame, body, content)
  end
  self:finish()
  if not ok then error(err, 0) end
  return self
end

return Modal
