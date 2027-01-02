-- A see-through sheet of cells on top of what is drawn below it. begin redirects drawing to
-- the buffer of the layer, finish puts it on the frame, or leaves that to the end of the
-- frame if the layer has a z.
local app_error = require("cursed.core.app_error")
local Blend = require("cursed.core.blend")
local Options = require("cursed.core.options")
local S = require("cursed.core.draw_state")
local Scratch = require("cursed.core.scratch")

local floor = math.floor

local WHERE = "tui.layer"
local KEYS = Options.set_of("x y width height opacity z")
local MAX_COORD = 1e6
local MAX_Z = 1e9
-- Terminals with Kitty graphics draw an image of this z below the cells with a background.
local UNDER_CELLS = -1073741825

---@class Cursed.Layer
local Layer = {}
Layer.__index = Layer

local function coordinate(name, value, default)
  if value == nil then return default end
  return floor(Options.number(WHERE, name, value, -MAX_COORD, MAX_COORD))
end

local function extent(name, value)
  if value == nil then return nil end
  return floor(Options.number(WHERE, name, value, 0, MAX_COORD))
end

local function opacity_of(value)
  return floor((Options.number(WHERE, "opacity", value, 0, 1) or 1) * Blend.OPAQUE + 0.5)
end

local function z_of(value)
  return Options.number(WHERE, "z", value, -MAX_Z, MAX_Z)
end

Layer.new = Options.guard(function(opts)
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  return setmetatable({
    _x = coordinate("x", opts.x, 1),
    _y = coordinate("y", opts.y, 1),
    _width = extent("width", opts.width),
    _height = extent("height", opts.height),
    _opacity = opacity_of(opts.opacity),
    _z = z_of(opts.z),
    _scratch = Scratch.new(),
    _content = { x = 1, y = 1, width = 0, height = 0 },
    -- Where it was drawn last, in the coordinates of what it was drawn to.
    _at_x = 1, _at_y = 1,
    -- Whether the buffer holds a finished drawing.
    _drawn = false,
  }, Layer)
end)

-- The setters are for every frame. Options.guard is not: LuaJIT can't compile the return
-- from a function that it began to compile inside of a pcall.
local function checked(name, value, low, high)
  if type(value) == "number" and value >= low and value <= high then return value end
  local _, problem = pcall(Options.number, WHERE, name, value, low, high)
  return app_error(problem)
end

-- nil keeps the current value.
function Layer:set_position(x, y)
  if x ~= nil then x = floor(checked("x", x, -MAX_COORD, MAX_COORD)) else x = self._x end
  if y ~= nil then y = floor(checked("y", y, -MAX_COORD, MAX_COORD)) else y = self._y end
  self._x, self._y = x, y
  return self
end

-- nil is as large as what the layer is drawn on.
function Layer:set_size(width, height)
  if width ~= nil then width = floor(checked("width", width, 0, MAX_COORD)) end
  if height ~= nil then height = floor(checked("height", height, 0, MAX_COORD)) end
  self._width, self._height = width, height
  return self
end

function Layer:set_opacity(opacity)
  if opacity == nil then opacity = 1 end
  self._opacity = floor(checked("opacity", opacity, 0, 1) * Blend.OPAQUE + 0.5)
  return self
end

function Layer:set_z(z)
  if z ~= nil then z = checked("z", z, -MAX_Z, MAX_Z) end
  self._z = z
  return self
end

function Layer:position() return self._x, self._y end
function Layer:size() return self._width, self._height end
function Layer:opacity() return self._opacity / Blend.OPAQUE end
function Layer:z() return self._z end

-- Lets the images under the layer show through where nothing was drawn to it.
local function lower_images(self, target, manager)
  if type(manager) ~= "table" or manager.curr_placements == nil then return end
  local list, buffer = manager.curr_placements, self._scratch.buffer
  local dx, dy = self._at_x - 1, self._at_y - 1
  for i = 1, #list do
    local p = list[i]
    if p.z ~= UNDER_CELLS and Blend.any_painted(buffer, p.x - dx, p.y - dy,
      p.x + p.cols - 1 - dx, p.y + p.rows - 1 - dy) then
      p.z = UNDER_CELLS
      -- Only cells without a background let it through.
      target:fill(p.x, p.y, p.x + p.cols - 1, p.y + p.rows - 1, 0, 0, 0)
      S.lowered = true
    end
  end
end

-- Puts what was drawn on `target`.
function Layer:_compose(target, manager)
  if not self._drawn or self._opacity <= 0 then return end
  lower_images(self, target, manager)
  Blend.compose(target, self._scratch.buffer, self._at_x, self._at_y, self._opacity)
end

-- `rect` says where to draw and how large an area without a size of its own is.
function Layer:begin(frame, rect)
  local scratch = self._scratch
  if scratch.frame then app_error("tui.layer: the layer is already being drawn") end
  local width, height = self._width or rect.width, self._height or rect.height
  self._at_x, self._at_y, self._drawn = rect.x, rect.y, false
  local content = self._content
  content.width, content.height = width, height
  if width < 1 or height < 1 then return nil end
  if width * height > Scratch.MAX_CELLS then app_error("tui.layer: the layer is too large") end
  scratch:begin_layer(frame, width, height)
  Blend.clear(scratch.buffer)
  return content
end

function Layer:finish()
  local target, manager = self._scratch:end_layer()
  if target == nil then return self end
  self._drawn = true
  if self._z ~= nil then S.defer_layer(self) else self:_compose(target, manager) end
  return self
end

-- Shows again what was drawn last. Returns false if there is nothing to show.
function Layer:_show(frame, x, y)
  if not self._drawn then return false end
  self._at_x, self._at_y = x, y
  if self._z ~= nil then S.defer_layer(self)
  else self:_compose(frame.buffer, frame.image_manager) end
  return true
end

-- For tui.graphics.draw(layer, x, y), like a Canvas of LÖVE.
function Layer:render(frame, rect)
  return self:_show(frame, rect.x, rect.y)
end

-- Input -----------------------------------------------------------------------------------

-- Converts a cell of what the layer was drawn on to one of its own.
function Layer:to_content(x, y)
  return x - self._at_x + 1, y - self._at_y + 1
end

-- Whether the layer hides what is below it from the mouse. Where nothing was drawn, clicks
-- go through.
function Layer:covers(x, y)
  if not self._drawn or self._opacity <= 0 then return false end
  return Blend.is_painted(self._scratch.buffer, self:to_content(x, y))
end

return Layer
