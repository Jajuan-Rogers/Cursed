-- A pooled offscreen buffer that stands in for `frame.buffer` while the content of a
-- modal or a scroll area is drawn. Only the visible part is copied back, so content
-- cannot write outside of it. Cells are only allocated when a larger size is needed.
local bit = require("bit")
local band, rshift = bit.band, bit.rshift

local Buffer = require("cursed.core.buffer")
local cell = require("cursed.core.cell")
local Guard = require("cursed.core.jit_guard")
local Rect = require("cursed.layout.rect")

local CELL_WORDS = cell.CELL_SIZE / 4
local MAX_CELLS = 4194304

local Scratch = {}
Scratch.__index = Scratch

-- The innermost scratch that is being drawn to; `below` links to the enclosing ones.
local active = nil

Scratch.MAX_CELLS = MAX_CELLS

function Scratch.new()
  return setmetatable({
    buffer = Buffer.new(0, 0),
    cap = 0,
    frame = nil,
    target = nil,
    manager = nil,
    blitter = nil,
    frame_area = nil,
    area = Rect.new(1, 1, 0, 0),
    below = nil,
    -- How many placements existed when the clip began. `before` is the same count as
    -- of the last completed drop_images, which numbers the placements it looks at.
    images = 0,
    before = 0,
    -- The visible part: its place in the target and in the scratch buffer.
    x = 0, y = 0, width = 0, height = 0, src_x = 0, src_y = 0,
  }, Scratch)
end

-- Calls fn(a, b, c) for the drawing between a begin and its finish, and returns like
-- pcall. A trace that starts in a function called by pcall directly is aborted when it
-- returns ("NYI: return to lower frame"), so there is a frame in between. That one must
-- not be compiled itself, which would only move the problem.
local function call(fn, a, b, c) fn(a, b, c) end
Guard.off(call)

function Scratch.protected_call(fn, a, b, c)
  return pcall(call, fn, a, b, c)
end

local function set_size(self, width, height)
  local buffer, needed = self.buffer, width * height
  if needed > MAX_CELLS then error("offscreen content exceeds the cell cap", 0) end
  if needed > self.cap then
    local rows = math.ceil(self.cap * 1.5 / width)
    local max_rows = math.floor(MAX_CELLS / width)
    if rows > max_rows then rows = max_rows end
    if rows < height then rows = height end
    buffer:resize(width, rows)
    self.cap = width * rows
  end
  buffer.width, buffer.height, buffer.count = width, height, needed
end

local function copy_cells(dst, src, dx, dy, sx, sy, width, height)
  local to, from = dst._u32, src._u32
  local to_stride, from_stride = dst.width * CELL_WORDS, src.width * CELL_WORDS
  local words = width * CELL_WORDS
  local first = (dy - 1) * to_stride + (dx - 1) * CELL_WORDS
  local origin = (sy - 1) * from_stride + (sx - 1) * CELL_WORDS
  for _ = 1, height do
    local delta = origin - first
    for i = first, first + words - 1 do to[i] = from[i + delta] end
    first, origin = first + to_stride, origin + from_stride
  end
end

local function cell_width(buffer, x, y)
  local at = ((y - 1) * buffer.width + x - 1) * CELL_WORDS
  return band(rshift(buffer._u32[at + 2], 8), 0xFF)
end

local function blank(buffer, x, y)
  local at = ((y - 1) * buffer.width + x - 1) * CELL_WORDS
  local u32 = buffer._u32
  buffer:_blank_at(x, y, u32[at + 3], u32[at + 4], rshift(u32[at + 2], 16))
end

-- Blanks the halves of wide glyphs that the copied region cut in two.
local function repair_edges(buffer, x, y, width, height)
  local right = x + width - 1
  for row = y, y + height - 1 do
    if x > 1 and cell_width(buffer, x - 1, row) == 2 then blank(buffer, x - 1, row) end
    if cell_width(buffer, x, row) == 0 then blank(buffer, x, row) end
    if cell_width(buffer, right, row) == 2 then blank(buffer, right, row) end
    if right < buffer.width and cell_width(buffer, right + 1, row) == 0 then
      blank(buffer, right + 1, row)
    end
  end
end

-- Takes back the images placed since placement `first` that overlap the given cells,
-- or with `outside` those that are not entirely within them. Images are drawn by the
-- terminal on top of the cells, so the cell copy does not clip them.
function Scratch.drop_images(manager, first, x, y, width, height, outside)
  if type(manager) ~= "table" then return end
  local list, index = manager.curr_placements, manager.curr_index
  local pool = manager.placement_pool
  if list == nil or index == nil or pool == nil then return end
  local count, kept = #list, first - 1
  for i = first, count do
    local p = list[i]
    local drop
    if outside then
      drop = p.x < x or p.y < y or p.x + p.cols > x + width or p.y + p.rows > y + height
    else
      drop = p.x < x + width and p.x + p.cols > x and p.y < y + height and p.y + p.rows > y
    end
    if drop then
      -- Enclosing clips count the placements made before they began.
      local clip = active
      while clip do
        if clip.manager == manager and clip.before >= i then clip.images = clip.images - 1 end
        clip = clip.below
      end
      local by_id = index[p.image_id]
      if by_id and by_id[p.placement_id] == p then by_id[p.placement_id] = nil end
      manager.placement_pool_count = manager.placement_pool_count + 1
      pool[manager.placement_pool_count] = p
    else
      kept = kept + 1
      list[kept] = p
    end
  end
  for i = count, kept + 1, -1 do list[i] = nil end
  local clip = active
  while clip do
    clip.before = clip.images
    clip = clip.below
  end
end

local function redirect(self, frame)
  self.frame, self.target = frame, frame.buffer
  self.manager, self.blitter = frame.image_manager, frame.blitter
  self.frame_area = frame.area
  self.below, active = active, self
  frame.buffer = self.buffer
end

-- Images that the terminal draws cannot be clipped or blended.
local function use_cell_blitter(self, frame)
  local blitter = self.blitter
  if blitter ~= "octant" and blitter ~= "sextant" and blitter ~= "halfblock" then
    local caps = frame.caps
    frame.blitter = caps ~= nil and caps.octant and "octant" or "halfblock"
  end
end

-- Limits drawing to a rect of the current buffer, with unchanged coordinates. The
-- content starts out with the cells that are already there. Returns false, without
-- redirecting anything, if no cell of the rect is visible.
function Scratch:begin_clip(frame, x, y, width, height)
  if self.frame then error("the widget is already being drawn", 0) end
  local target = frame.buffer
  if x < 1 then width, x = width + x - 1, 1 end
  if y < 1 then height, y = height + y - 1, 1 end
  if x + width - 1 > target.width then width = target.width - x + 1 end
  if y + height - 1 > target.height then height = target.height - y + 1 end
  if width <= 0 or height <= 0 then return false end
  set_size(self, target.width, target.height)
  self.buffer.see_through = target.see_through
  copy_cells(self.buffer, target, x, y, x, y, width, height)
  self.x, self.y, self.width, self.height = x, y, width, height
  self.src_x, self.src_y = x, y
  redirect(self, frame)
  local manager = self.manager
  self.images = manager and manager.curr_placements and #manager.curr_placements or 0
  self.before = self.images
  return true
end

-- Redirects drawing to a virtual area of content_width x content_height cells whose
-- top-left cell is 1, 1. Its cells from offset_x + 1, offset_y + 1 on are shown in the
-- given rect of the current buffer. The content must be at least as large as the rect.
-- Images are drawn with cells here, because the terminal could not clip them.
function Scratch:begin_scroll(frame, x, y, width, height, content_width, content_height,
  offset_x, offset_y, fg, bg, attrs)
  if self.frame then error("the widget is already being drawn", 0) end
  local target = frame.buffer
  local src_x, src_y = offset_x + 1, offset_y + 1
  if x < 1 then width, src_x, x = width + x - 1, src_x + 1 - x, 1 end
  if y < 1 then height, src_y, y = height + y - 1, src_y + 1 - y, 1 end
  if x + width - 1 > target.width then width = target.width - x + 1 end
  if y + height - 1 > target.height then height = target.height - y + 1 end
  if width <= 0 or height <= 0 then return false end
  if src_x < 1 or src_y < 1 or src_x + width - 1 > content_width
    or src_y + height - 1 > content_height then
    error("the viewport is outside of the content", 0)
  end
  set_size(self, content_width, content_height)
  self.buffer.see_through = false
  self.buffer:fill(src_x, src_y, src_x + width - 1, src_y + height - 1, fg, bg, attrs)
  self.x, self.y, self.width, self.height = x, y, width, height
  self.src_x, self.src_y = src_x, src_y
  redirect(self, frame)
  local area = self.area
  area.width, area.height = content_width, content_height
  frame.area, frame.image_manager = area, nil
  use_cell_blitter(self, frame)
  return true
end

-- Redirects drawing to the buffer of a layer, whose top-left cell is 1, 1. Images are drawn
-- with cells here, so that the layer can be blended.
function Scratch:begin_layer(frame, width, height)
  if self.frame then error("the layer is already being drawn", 0) end
  local buffer = self.buffer
  if buffer.width ~= width or buffer.height ~= height then set_size(self, width, height) end
  -- Cells of this buffer may be transparent, see cursed.core.blend.
  buffer.see_through = true
  redirect(self, frame)
  local area = self.area
  area.width, area.height = width, height
  frame.area, frame.image_manager = area, nil
  use_cell_blitter(self, frame)
end

-- Restores the frame only. Returns its buffer and image manager.
function Scratch:end_layer()
  local frame, target, manager = self.frame, self.target, self.manager
  if frame == nil then return nil end
  active, self.below = self.below, nil
  frame.buffer, frame.area = target, self.frame_area
  frame.image_manager, frame.blitter = manager, self.blitter
  self.frame, self.target, self.manager, self.frame_area = nil, nil, nil, nil
  return target, manager
end

-- Restores the frame and copies the visible cells to its buffer. Must follow every
-- successful begin, also when drawing the content failed. Otherwise a no-op.
function Scratch:finish()
  local frame, target = self.frame, self.target
  if frame == nil then return end
  active, self.below = self.below, nil
  if frame.image_manager ~= nil then
    Scratch.drop_images(frame.image_manager, self.images + 1,
      self.x, self.y, self.width, self.height, true)
  end
  frame.buffer, frame.area = target, self.frame_area
  frame.image_manager, frame.blitter = self.manager, self.blitter
  self.frame, self.target, self.manager, self.frame_area = nil, nil, nil, nil
  copy_cells(target, self.buffer, self.x, self.y, self.src_x, self.src_y,
    self.width, self.height)
  repair_edges(target, self.x, self.y, self.width, self.height)
end

return Scratch
