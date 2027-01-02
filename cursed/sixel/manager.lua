-- Takes the place of the KGP ImageManager when the terminal draws sixel images. Widgets use
-- both in the same way: they upload pixels and place them in every frame.
--
-- A sixel image is not an object that the terminal keeps, but paint on its cells. So an image
-- is only drawn when it changed or something was drawn over it, and the cells below must not be
-- written again, as that would erase it. `emit` runs before the cells of a frame are compared
-- with the last one. It draws the images, and then adjusts the last frame so that exactly the
-- cells are written that belong in front of an image or that were uncovered.
local ffi = require("ffi")
local bit = require("bit")
local Encoder = require("cursed.sixel.encoder")
local ImageManager = require("cursed.kgp.manager")
local OutBuf = require("cursed.core.outbuf")
local scale = require("cursed.sixel.scale")

ffi.cdef([[int memcmp(const void *, const void *, size_t);]])

local band = bit.band
local floor, min, max = math.floor, math.min, math.max

---@class Cursed.SixelManager
local SixelManager = setmetatable({}, { __index = ImageManager })
SixelManager.__index = SixelManager

local WORDS = 5
-- No cell looks like this, so a cell of the last frame with it is written again.
local STALE = 0xFFFFFFFF
local SPACE = 32
local RGB = 0x02000000
-- Images with a lower z are also behind the backgrounds of cells, as in Kitty.
local UNDER_BACKGROUND = -1073741824
local MAX_PIXELS = 16777216
local PIXELS = ffi.typeof("uint32_t[?]")
local NO_LIMIT = 1e9
-- So many slots that are not in use keep their buffers.
local MAX_SPARE = 4

function SixelManager.new(opts)
  local self = setmetatable(ImageManager.new(opts), SixelManager)
  self.is_sixel = true
  -- What is on the screen, and the slots for the next frame. Each has the pixels as they were
  -- sent, in the size of the screen.
  self.shown, self.next_shown, self.slot_pool = {}, {}, {}
  self.pixels, self.pixel_cap = nil, 0
  -- Counts changes of all images, so that each version of each image has its own number.
  self.version = 0
  return self
end

-- Images --------------------------------------------------------------------------------

-- Keeps a copy of the pixels, since the caller may use its buffer for something else, and the
-- size on the screen is not known yet.
function SixelManager:_queue_pixels(is_update, id, data, width, height, format, opts)
  local size = width * height * (format == 24 and 3 or 4)
  if width * height > MAX_PIXELS then return nil, "the image is too large" end
  local given = opts.byte_size or opts.len or opts.data_len
  if type(data) == "string" then given = min(given or #data, #data) end
  if given ~= nil and given < size then return nil, "the image has too few bytes" end

  local pixels = self.sources
  if pixels == nil then
    pixels = {}
    self.sources = pixels
  end
  local image = pixels[id]
  if image == nil or image.width ~= width or image.height ~= height then
    image = { width = width, height = height, data = PIXELS(width * height), still = true, version = 0 }
    pixels[id] = image
  elseif format ~= 24 and ffi.C.memcmp(image.data, data, size) == 0 then
    return "sixel"
  end
  if is_update then image.still = false end
  if format == 24 then
    local bytes, out = ffi.cast("const uint8_t *", data), image.data
    for i = 0, width * height - 1 do
      out[i] = 0xFF000000 + bytes[i * 3 + 2] * 65536 + bytes[i * 3 + 1] * 256 + bytes[i * 3]
    end
  else
    ffi.copy(image.data, data, size)
  end
  self.version = self.version + 1
  image.version = self.version
  return "sixel"
end

function SixelManager:free_image(image_id)
  if self.sources then self.sources[image_id] = nil end
  local tx = self._tx.pos
  local ok, err = ImageManager.free_image(self, image_id)
  -- There is nothing to tell the terminal.
  self._tx.pos = tx
  self:_clear_pending()
  return ok, err
end

-- The renderer says when the screen has to be drawn again.
function SixelManager:invalidate() return true end

function SixelManager:diff_and_emit()
  self._uncommitted = true
  return 0
end

function SixelManager:cleanup()
  self:_recycle_placements(self.prev_placements, self.prev_index)
  self:_recycle_placements(self.curr_placements, self.curr_index)
  self._auto_claim_cursor, self.images, self.freed, self.sources = {}, {}, {}, nil
  self.shown, self.next_shown, self.slot_pool = {}, {}, {}
  self._uncommitted = false
  return ""
end

-- Cells ----------------------------------------------------------------------------------

local function mark_stale(buffer, x, y, cols, rows)
  local words, width = buffer._u32, buffer.width
  local left, right = max(1, x), min(width, x + cols - 1)
  for row = max(1, y), min(buffer.height, y + rows - 1) do
    local first = ((row - 1) * width + left - 1) * WORDS
    for u = first, first + (right - left) * WORDS, WORDS do words[u] = STALE end
  end
end

-- Whether a cell is in front of an image with this z.
local function is_front(words, u, z)
  if z == nil or z >= 0 then return false end
  if words[u] ~= SPACE or words[u + 1] ~= 0 then return true end
  return z < UNDER_BACKGROUND and words[u + 4] ~= 0
end

-- Whether the image has to be drawn because of its cells: one was uncovered, or the
-- background that shows through it has changed.
local function is_disturbed(slot, curr, prev)
  local now, before, width = curr._u32, prev._u32, curr.width
  local z, covers = slot.z, slot.solid and not slot.cut
  local left = slot.x
  local right = min(width, left + slot.cols - 1)
  local x, row = left, slot.y
  local u = ((row - 1) * width + left - 1) * WORDS
  local cells = (right - left + 1) * (min(curr.height, row + slot.rows - 1) - row + 1)
  for _ = 1, cells do
    if before[u] == STALE then return true end
    if not is_front(now, u, z) and (is_front(before, u, z)
      or not covers and now[u + 4] ~= before[u + 4]) then
      return true
    end
    x, u = x + 1, u + WORDS
    if x > right then x, u = left, u + (width - right + left - 1) * WORDS end
  end
  return false
end

-- Has the cells in front of the image written after it, if it was drawn in the rows from
-- `first` to `last`, and the ones behind it not at all.
local function settle_cells(slot, curr, prev, first, last)
  local now, before, width = curr._u32, prev._u32, curr.width
  local z, left = slot.z, slot.x
  local right = min(width, left + slot.cols - 1)
  local x, row = left, slot.y
  local u = ((row - 1) * width + left - 1) * WORDS
  local cells = (right - left + 1) * (min(curr.height, row + slot.rows - 1) - row + 1)
  for _ = 1, cells do
    if is_front(now, u, z) then
      if row >= first and row <= last then before[u] = STALE end
    else
      before[u], before[u + 1], before[u + 2] = now[u], now[u + 1], now[u + 2]
      before[u + 3], before[u + 4] = now[u + 3], now[u + 4]
    end
    x, u = x + 1, u + WORDS
    if x > right then x, row, u = left, row + 1, u + (width - right + left - 1) * WORDS end
  end
end

-- Drawing ---------------------------------------------------------------------------------

-- 0xRRGGBB for what is behind the image.
local function background_of(slot, curr, caps)
  local color = curr._u32[((slot.y - 1) * curr.width + slot.x - 1) * WORDS + 4]
  if band(color, RGB) ~= 0 then return band(color, 0xFFFFFF) end
  return caps and caps.default_bg or 0
end

-- Empties the cells behind an image with holes: they may still have older text or pixels.
local function erase_cells(renderer, pos, slot, curr)
  local words, width = curr._u32, curr.width
  local right = min(width, slot.x + slot.cols - 1)
  for row = slot.y, min(curr.height, slot.y + slot.rows - 1) do
    local base = (row - 1) * width - 1
    local x = slot.x
    while x <= right do
      local color = words[(base + x) * WORDS + 4]
      local from = x
      repeat x = x + 1 until x > right or words[(base + x) * WORDS + 4] ~= color
      pos = renderer:put_erase(pos, from, row, x - from, color)
    end
  end
  return pos
end

local function take_slot(self)
  local pool = self.slot_pool
  local count = #pool
  if count == 0 then return { bytes = OutBuf.new(1024), pixels = nil, cap = 0 } end
  local slot = pool[count]
  pool[count] = nil
  return slot
end

-- The slot in `shown` with this place, else one with the same image in the same size.
local function find_shown(shown, placement, version)
  local moved = nil
  for i = 1, #shown do
    local slot = shown[i]
    if not slot.taken and slot.cols == placement.cols and slot.rows == placement.rows then
      if slot.x == placement.x and slot.y == placement.y then return slot, false end
      if slot.version == version and moved == nil then moved = slot end
    end
  end
  return moved, moved ~= nil
end

-- The first and last row in which two pictures differ, or nil.
local function changed_rows(a, b, width, height)
  local size = width * 4
  local first = 0
  while first < height and ffi.C.memcmp(a + first * width, b + first * width, size) == 0 do
    first = first + 1
  end
  if first == height then return nil end
  local last = height - 1
  while last > first and ffi.C.memcmp(a + last * width, b + last * width, size) == 0 do
    last = last - 1
  end
  return first, last
end

-- Scales the picture of a slot. Returns the rows of pixels that are not on the screen yet, or
-- nil. `fresh` tells that none of them is.
local function update_pixels(self, slot, image, background, fresh)
  local width, height = slot.width, slot.height
  local count = width * height
  if self.pixel_cap < count then
    self.pixels, self.pixel_cap = PIXELS(count), count
  end
  local solid = scale(image.data, image.width, image.height, self.pixels, width, height, background)
  local first, last = 0, height - 1
  if not fresh then
    first, last = changed_rows(self.pixels, slot.pixels, width, slot.visible)
    -- Pixels can't be taken away from an image, so one with holes is drawn anew.
    if first and not (solid and slot.solid) then first, last, fresh = 0, height - 1, true end
  end
  slot.solid = solid
  -- The other buffer has the pixels that were on the screen, and is used for the next ones.
  slot.pixels, self.pixels = self.pixels, slot.pixels
  slot.cap, self.pixel_cap = self.pixel_cap, slot.cap
  return first, last, fresh
end

-- Encodes the rows from `first` to `last` of a slot. Terminals have a maximum for the size of
-- an image, so it may be made of several. `tiles` gets the cell and the end of each.
local function encode(self, slot, still, first, last, caps, cell_w, cell_h)
  local bytes, tiles = slot.bytes:reset(), slot.tiles
  if tiles == nil then
    tiles = {}
    slot.tiles = tiles
  end
  for i = #tiles, 1, -1 do tiles[i] = nil end
  local width, height = slot.visible_width, last - first + 1
  local count = Encoder.prepare(slot.pixels, slot.width, 0, first, width, height,
    caps and caps.sixel_colors, still)
  if count == 0 then return end
  local most_w = max(cell_w, floor((caps and caps.sixel_width or NO_LIMIT) / cell_w) * cell_w)
  -- A multiple of six, too, or else the last band of a tile would reach into the next one.
  local most_h = max(cell_h * 6, floor((caps and caps.sixel_height or NO_LIMIT) / (cell_h * 6)) * cell_h * 6)
  for y = 0, height - 1, most_h do
    for x = 0, width - 1, most_w do
      Encoder.append(bytes, width, x, y, min(most_w, width - x), min(most_h, height - y), count)
      tiles[#tiles + 1] = x / cell_w
      tiles[#tiles + 1] = (first + y) / cell_h
      tiles[#tiles + 1] = bytes.pos
    end
  end
end

local function overlaps(a, b)
  return a.x < b.x + b.cols and b.x < a.x + a.cols and a.y < b.y + b.rows and b.y < a.y + a.rows
end

-- Whether an image below this one has been drawn in this frame.
local function is_drawn_over(slots, count, slot)
  for i = 1, count do
    if slots[i].drawn and overlaps(slots[i], slot) then return true end
  end
  return false
end

-- From the lowest image to the topmost.
local function sort_placements(list)
  for i = 2, #list do
    local placement = list[i]
    local z = placement.z or 0
    local at = i
    while at > 1 and (list[at - 1].z or 0) > z do
      list[at] = list[at - 1]
      at = at - 1
    end
    list[at] = placement
  end
end

-- Draws one image. Returns the position in the output.
local function draw_slot(self, renderer, pos, slot, image, count, fresh, moved)
  local curr, prev, caps = renderer.curr, renderer.prev, renderer.caps
  local cell_px = renderer.frame.cell_px
  local cell_w, cell_h = cell_px.w, cell_px.h
  local width, height = slot.cols * cell_w, slot.rows * cell_h
  if width * height > MAX_PIXELS then
    slot.version = -1
    return pos
  end
  -- What is beyond the edges must not be sent, since it makes the terminal scroll.
  local visible_width = min(slot.cols, curr.width - slot.x + 1) * cell_w
  local visible = height
  if slot.y + slot.rows - 1 >= curr.height then
    local rows = curr.height - slot.y + 1
    -- Some terminals even scroll when an image is in the last row.
    if caps and caps.sixel_scrolls then rows = rows - 1 end
    visible = rows * cell_h
    -- All of the last band counts, even if it is not full.
    visible = visible - visible % 6
  end
  -- Then some of its cells show through as well.
  slot.cut = visible % cell_h ~= 0
  if visible ~= slot.visible or visible_width ~= slot.visible_width then
    slot.visible, slot.visible_width, slot.encoded, moved = visible, visible_width, false, true
  end
  if visible < 1 then return pos end

  local background = background_of(slot, curr, caps)
  local first, last
  if slot.width ~= width or slot.height ~= height or slot.version ~= image.version
    or slot.background ~= background then
    local redraw = fresh or moved or slot.width ~= width or slot.height ~= height
    slot.width, slot.height = width, height
    first, last, fresh = update_pixels(self, slot, image, background, redraw)
    slot.version, slot.background = image.version, background
    slot.encoded = false
  end
  if fresh or moved or is_drawn_over(self.next_shown, count, slot)
    or is_disturbed(slot, curr, prev) then
    first, last, fresh = 0, visible - 1, true
  end
  if first == nil then
    settle_cells(slot, curr, prev, 1, 0)
    return pos
  end

  -- Whole rows of cells, so that the part has its place.
  first = first - first % cell_h
  last = min(visible - 1, last - last % cell_h + cell_h - 1)
  local complete = first == 0 and last == visible - 1
  if not (complete and slot.encoded) then
    encode(self, slot, image.still, first, last, caps, cell_w, cell_h)
    slot.encoded = complete
  end
  if not slot.solid or slot.cut and fresh then pos = erase_cells(renderer, pos, slot, curr) end
  local tiles, from = slot.tiles, 0
  for i = 1, #tiles, 3 do
    local till = tiles[i + 2]
    pos = renderer:put_image(pos, slot.x + tiles[i], slot.y + tiles[i + 1], slot.bytes.buf + from, till - from)
    from = till
  end
  slot.drawn = true
  settle_cells(slot, curr, prev, slot.y + floor(first / cell_h), slot.y + floor(last / cell_h))
  return pos
end

-- Whether `emit` has something to do.
function SixelManager:is_active()
  return #self.curr_placements > 0 or #self.shown > 0
end

-- Writes the images of this frame to the output of `renderer`, from `pos` on, and returns the
-- new position. `force` tells that nothing of the last frame is left.
function SixelManager:emit(renderer, pos, force)
  local curr, prev = renderer.curr, renderer.prev
  local placements, shown, slots = self.curr_placements, self.shown, self.next_shown
  if force then mark_stale(prev, 1, 1, prev.width, prev.height) end
  sort_placements(placements)

  -- First find out which images are gone: an image may be drawn where another one was.
  local count = 0
  for i = 1, #placements do
    local placement = placements[i]
    local image = self.sources and self.sources[placement.image_id]
    if image and placement.x <= curr.width and placement.y <= curr.height then
      local slot, moved = find_shown(shown, placement, image.version)
      local fresh = slot == nil or force
      if slot == nil then
        slot = take_slot(self)
        slot.version, slot.width, slot.encoded = -1, 0, false
      elseif moved then
        mark_stale(prev, slot.x, slot.y, slot.cols, slot.rows)
      end
      slot.taken, slot.drawn = true, false
      slot.fresh, slot.moved, slot.image = fresh, moved, image
      slot.x, slot.y, slot.z = placement.x, placement.y, placement.z
      slot.cols, slot.rows = placement.cols, placement.rows
      count = count + 1
      slots[count] = slot
    end
  end
  for i = #shown, 1, -1 do
    local slot = shown[i]
    shown[i] = nil
    if not slot.taken then
      mark_stale(prev, slot.x, slot.y, slot.cols, slot.rows)
      if #self.slot_pool < MAX_SPARE then self.slot_pool[#self.slot_pool + 1] = slot end
    end
  end

  for i = 1, count do
    local slot = slots[i]
    local image = slot.image
    slot.image, slot.taken = nil, false
    pos = draw_slot(self, renderer, pos, slot, image, i - 1, slot.fresh, slot.moved)
  end
  self.shown, self.next_shown = slots, shown
  return pos
end

return SixelManager
