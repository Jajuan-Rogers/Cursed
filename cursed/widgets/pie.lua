-- Pie and donut chart. Raster backends share one RasterCanvas; braille and ascii
-- share a cached cell mask. Both are only rebuilt when something changed.
local ffi = require("ffi")
local bit = require("bit")
local band, bor = bit.band, bit.bor
local floor, sin, cos, atan2, pi = math.floor, math.sin, math.cos, math.atan2, math.pi

local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local OutBuf = require("cursed.core.outbuf")
local cell = require("cursed.core.cell")
local Scratch = require("cursed.core.scratch")
local RasterCanvas = require("cursed.media.raster_canvas")

local Color, Style = cell.Color, cell.Style
local BOLD, DIM = Style.BOLD, Style.DIM
local REVERSE = Style.REVERSE or Style.INVERSE or 0

local WHERE = "tui.pie"
local MAX_SLICES = 64
local TWO_PI = 2 * pi
local KEYS = Options.set_of("slices inner_radius backend show_legend show_labels "
  .. "show_percent style title border border_style")
local BACKENDS = Options.set_of("auto pixel octant sextant halfblock braille ascii")
local ENTRY_KEYS = { name = true, value = true, color = true }

local PALETTE = {
  Color.rgb(78, 121, 167), Color.rgb(242, 142, 43), Color.rgb(225, 87, 89),
  Color.rgb(118, 183, 178), Color.rgb(89, 161, 79), Color.rgb(237, 201, 72),
  Color.rgb(176, 122, 161), Color.rgb(255, 157, 167), Color.rgb(156, 117, 95),
  Color.rgb(186, 176, 172),
}
local BLACK = Color.rgb(0, 0, 0)
local LETTERS = { "#", "*", "+", "o", "%", "@", "=", "x" }
local BRAILLE = {}
for mask = 0, 255 do
  BRAILLE[mask] = string.char(0xE2, 0xA0 + floor(mask / 64), 0x80 + mask % 64)
end
-- Dot bits indexed by row * 2 + column.
local DOTS = ffi.new("uint8_t[8]", { 0x01, 0x08, 0x02, 0x10, 0x04, 0x20, 0x40, 0x80 })

local Pie = {}
Pie.__index = Pie

local function fail(message)
  error(WHERE .. ": " .. message, 0)
end

local function components(color)
  if Color.is_rgb(color) then return Color.components(color) end
  local r, g, b = Color.ansi256_rgb(band(color, 0xFF))
  if g == nil then
    if type(r) == "table" then return r[1], r[2], r[3] end
    return Color.components(r)
  end
  return r, g, b
end

local function check_value(v)
  if type(v) ~= "number" or not Options.is_finite(v) or v < 0 then
    fail("value must be a finite number >= 0")
  end
end

-- Shares, slice end angles (as turns) and rounded percentages. No allocation.
local function recompute(self)
  local n, values = self._n, self._values
  local total, last = 0, 0
  for i = 1, n do
    total = total + values[i]
    if values[i] > 0 then last = i end
  end
  self._total, self._last = total, last
  local sum = 0
  for i = 1, n do
    sum = sum + values[i]
    local finish, share = 0, 0
    if total > 0 then
      share = values[i] / total
      finish = sum / total
      if i >= last then finish = 1 end
    end
    self._ends[i] = finish
    self._pct[i] = floor(share * 100 + 0.5)
  end
  self._raster_dirty, self._cells_dirty = true, true
end

local function parse_slices(slices)
  if slices == nil then slices = {} end
  if type(slices) ~= "table" then fail("slices must be an array") end
  local count, top = 0, 0
  for k in pairs(slices) do
    if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then fail("slices must be an array") end
    count = count + 1
    if k > top then top = k end
  end
  if count ~= top then fail("slices must be an array") end
  if count > MAX_SLICES then fail("at most 64 slices are allowed") end

  local data = {
    n = count, names = {}, widths = {}, values = {}, colors = {}, hi = {},
    pix = {}, pix_hi = {}, index = {}, ends = {}, pct = {},
  }
  local total = 0
  for i = 1, count do
    local entry = slices[i]
    if type(entry) ~= "table" then fail("each slice must be a table") end
    local positional = entry[1] ~= nil or entry[2] ~= nil or entry[3] ~= nil
    for k in pairs(entry) do
      local known
      if positional then
        known = k == 1 or k == 2 or k == 3
      else
        known = ENTRY_KEYS[k]
      end
      if not known then fail("unknown or mixed slice keys") end
    end
    local name, value, color
    if positional then
      name, value, color = entry[1], entry[2], entry[3]
    else
      name, value, color = entry.name, entry.value, entry.color
    end
    name = Options.text(WHERE, "name", name)
    if name == nil or name == "" then fail("name is required") end
    if data.index[name] then fail("duplicate slice name") end
    check_value(value)
    total = total + value
    color = Options.color(WHERE, "color", color) or PALETTE[(i - 1) % #PALETTE + 1]
    local r, g, b = components(color)
    local lr = floor(r + (255 - r) * 0.35)
    local lg = floor(g + (255 - g) * 0.35)
    local lb = floor(b + (255 - b) * 0.35)
    data.index[name] = i
    data.names[i], data.widths[i] = name, Common.text_width(name)
    data.values[i], data.colors[i] = value, color
    data.hi[i] = Color.rgb(lr, lg, lb)
    data.pix[i] = RasterCanvas.pack_rgba(r, g, b, 255)
    data.pix_hi[i] = RasterCanvas.pack_rgba(lr, lg, lb, 255)
    data.ends[i], data.pct[i] = 0, 0
  end
  if not Options.is_finite(total) then fail("the total of the values must be finite") end
  return data
end

local function assign_slices(self, data)
  local max_width = 0
  for i = 1, data.n do
    if data.widths[i] > max_width then max_width = data.widths[i] end
  end
  self._n, self._name_width = data.n, max_width
  self._names, self._widths, self._values = data.names, data.widths, data.values
  self._colors, self._hi, self._pix, self._pix_hi = data.colors, data.hi, data.pix, data.pix_hi
  self._index, self._ends, self._pct = data.index, data.ends, data.pct
  self._hover = nil
  recompute(self)
end

-- `block` is a Block, or a function(where, opts) that makes one from the options.
-- `class` is the metatable of the result, for wrappers that extend Pie.
function Pie.new(opts, block, class)
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  if type(block) == "function" then block = block(WHERE, opts) end
  if block ~= nil and type(block) ~= "table" then fail("block must be a Block") end
  local self = setmetatable({}, class or Pie)
  self._block = block

  local inner = opts.inner_radius
  Options.number(WHERE, "inner_radius", inner, 0, 0.95)
  self._inner_radius = inner or 0
  local backend = opts.backend
  if backend == nil then backend = "auto" end
  Options.choice(WHERE, "backend", backend, BACKENDS)
  self._backend = backend
  self._show_legend = Options.boolean(WHERE, "show_legend", opts.show_legend, true)
  self._show_labels = Options.boolean(WHERE, "show_labels", opts.show_labels, true)
  self._show_percent = Options.boolean(WHERE, "show_percent", opts.show_percent, true)
  self._fg, self._bg, self._attrs = Common.style_parts(Options.style(WHERE, "style", opts.style))

  self._out = OutBuf.new(32)
  self._area = { x = 1, y = 1, width = 0, height = 0 }
  self._inner = { x = 1, y = 1, width = 0, height = 0 }
  self._plot = { x = 1, y = 1, width = 0, height = 0 }
  self._blit = { blitter = "halfblock" }
  self._counts = ffi.new("int32_t[?]", MAX_SLICES + 1)
  self._cap = 0
  self._valid = false
  self._cw, self._ch = 8, 16
  assign_slices(self, parse_slices(opts.slices))
  return self
end
Pie.new = Options.guard(Pie.new)

Pie.set_slices = Options.guard(function(self, slices)
  assign_slices(self, parse_slices(slices))
  return self
end)

-- May run every frame, so it does without Options.guard: a trace cannot return through
-- its pcall.
function Pie:set_value(name, v)
  local i = self._index[name]
  if i == nil then
    if type(name) == "string" then i = self._index[Options.text(WHERE, "name", name)] end
    if i == nil then error(WHERE .. ": unknown slice name", 2) end
  end
  if not Options.is_finite(v) or v < 0 then
    error(WHERE .. ": value must be a finite number >= 0", 2)
  end
  local values = self._values
  local old = values[i]
  if old == v then return self end
  values[i] = v
  local total = 0
  for k = 1, self._n do total = total + values[k] end
  if not Options.is_finite(total) then
    values[i] = old
    error(WHERE .. ": the total of the values must be finite", 2)
  end
  recompute(self)
  return self
end

Pie.set_inner_radius = Options.guard(function(self, r)
  if r == nil then r = 0 end
  Options.number(WHERE, "inner_radius", r, 0, 0.95)
  if r ~= self._inner_radius then
    self._inner_radius = r
    self._raster_dirty, self._cells_dirty = true, true
  end
  return self
end)

Pie.set_backend = Options.guard(function(self, mode)
  Options.choice(WHERE, "backend", mode, BACKENDS)
  self._backend = mode
  return self
end)

function Pie:active_backend()
  return self._active
end

function Pie:hovered()
  return self._hover
end

local function set_hover(self, i)
  if self._hover ~= i then
    self._hover = i
    self._raster_dirty = true
  end
end

local function slice_of(ends, n, last, dx, dy)
  local turn = atan2(dx, -dy) / TWO_PI
  if turn < 0 then turn = turn + 1 end
  for i = 1, n do
    if turn < ends[i] then return i end
  end
  return last
end

function Pie:hover(x, y)
  local plot = self._plot
  if not self._valid or self._total <= 0 or type(x) ~= "number" or type(y) ~= "number"
    or not Options.is_finite(x) or not Options.is_finite(y) then
    set_hover(self, nil)
    return nil
  end
  x, y = floor(x), floor(y)
  if x < plot.x or y < plot.y or x >= plot.x + plot.width or y >= plot.y + plot.height then
    set_hover(self, nil)
    return nil
  end
  local wide, high = plot.width * self._cw, plot.height * self._ch
  local radius = (wide < high and wide or high) / 2
  local hole = radius * self._inner_radius
  local dx = (x - plot.x + 0.5) * self._cw - wide / 2
  local dy = (y - plot.y + 0.5) * self._ch - high / 2
  local d2 = dx * dx + dy * dy
  if d2 > radius * radius or d2 < hole * hole then
    set_hover(self, nil)
    return nil
  end
  local i = slice_of(self._ends, self._n, self._last, dx, dy)
  set_hover(self, i)
  return self._names[i], self._values[i], self._values[i] / self._total * 100, i
end

local function release_raster(self, manager)
  local raster = self._raster
  if raster then
    self._raster = nil
    raster:close(manager or self._manager)
  end
  self._manager = nil
  self._raster_dirty = true
end

-- Frees the terminal image. The next render creates it again.
function Pie:close(manager)
  release_raster(self, manager)
  return self
end

local function resolve_backend(self, frame)
  local mode = self._backend
  if mode == "auto" then
    local caps = frame.caps
    mode = frame.blitter or (caps and caps.blitter)
    if not mode then mode = (caps and caps.kgp) and "kgp" or "braille" end
    if mode == "kgp" then mode = "pixel" end
    if not BACKENDS[mode] or mode == "auto" then mode = "braille" end
  end
  if mode == "pixel" and not frame.image_manager then mode = "braille" end
  return mode
end

local function metric(v, default)
  if type(v) ~= "number" or not Options.is_finite(v) then return default end
  if v < 1 then return 1 end
  if v > 1024 then return 1024 end
  return v
end

-- Fills the raster and places it. Returns false if it could not be drawn.
local function draw_raster(self, frame, mode)
  local plot = self._plot
  local blitter = mode == "pixel" and "kgp" or mode
  local pw, ph = RasterCanvas.native_size(plot.width, plot.height, blitter, frame.cell_px)
  if not pw or pw < 1 or ph < 1 then return false end
  local raster = self._raster
  if not raster then
    raster = RasterCanvas.new(pw, ph)
    self._raster = raster
    self._raster_dirty = true
  elseif raster.width ~= pw or raster.height ~= ph then
    raster:resize(pw, ph)
    self._raster_dirty = true
  end
  self._manager = frame.image_manager

  local cw, ch = self._cw, self._ch
  if self._raster_dirty or self._rcols ~= plot.width or self._rrows ~= plot.height
    or self._rcw ~= cw or self._rch ~= ch then
    local u32 = raster.u32
    local ends, n, last, hover = self._ends, self._n, self._last, self._hover
    local pix, pix_hi = self._pix, self._pix_hi
    local wide, high = plot.width * cw, plot.height * ch
    local radius = (wide < high and wide or high) / 2
    local outer2 = radius * radius
    local hole2 = (radius * self._inner_radius) ^ 2
    local step_x, step_y = wide / pw, high / ph
    local cx, cy = wide / 2, high / 2
    for py = 0, ph - 1 do
      local dy = (py + 0.5) * step_y - cy
      local row = py * pw
      for px = 0, pw - 1 do
        local dx = (px + 0.5) * step_x - cx
        local d2 = dx * dx + dy * dy
        local value = 0
        if d2 <= outer2 and d2 >= hole2 then
          local i = slice_of(ends, n, last, dx, dy)
          if i == hover then value = pix_hi[i] else value = pix[i] end
        end
        u32[row + px] = value
      end
    end
    raster._dirty = true
    self._raster_dirty = false
    self._rcols, self._rrows, self._rcw, self._rch = plot.width, plot.height, cw, ch
  end

  self._blit.blitter = blitter
  return raster:blit_to_frame(frame, plot, self._blit) and true or false
end

local function build_cells(self, mode)
  local plot = self._plot
  local cols, rows, cw, ch = plot.width, plot.height, self._cw, self._ch
  if not self._cells_dirty and self._ccols == cols and self._crows == rows
    and self._ccw == cw and self._cch == ch and self._cmode == mode then
    return
  end
  local need = cols * rows
  if need > self._cap then
    local cap = floor(self._cap * 1.5)
    if cap < need then cap = need end
    self._mask = ffi.new("uint8_t[?]", cap)
    self._owner = ffi.new("uint8_t[?]", cap)
    self._cap = cap
  end
  local mask_of, owner_of, counts = self._mask, self._owner, self._counts
  local ends, n, last = self._ends, self._n, self._last
  local sub_x, sub_y = 1, 1
  if mode == "braille" then sub_x, sub_y = 2, 4 end
  local wide, high = cols * cw, rows * ch
  local radius = (wide < high and wide or high) / 2
  local outer2 = radius * radius
  local hole2 = (radius * self._inner_radius) ^ 2
  local step_x, step_y = cw / sub_x, ch / sub_y
  local cx, cy = wide / 2, high / 2
  for row = 0, rows - 1 do
    for col = 0, cols - 1 do
      ffi.fill(counts, (MAX_SLICES + 1) * 4)
      local mask, owner, best = 0, 0, 0
      for sy = 0, sub_y - 1 do
        local dy = (row * sub_y + sy + 0.5) * step_y - cy
        for sx = 0, sub_x - 1 do
          local dx = (col * sub_x + sx + 0.5) * step_x - cx
          local d2 = dx * dx + dy * dy
          if d2 <= outer2 and d2 >= hole2 then
            local i = slice_of(ends, n, last, dx, dy)
            mask = bor(mask, DOTS[sy * 2 + sx])
            counts[i] = counts[i] + 1
            if counts[i] > best then best, owner = counts[i], i end
          end
        end
      end
      mask_of[row * cols + col] = mask
      owner_of[row * cols + col] = owner
    end
  end
  self._cells_dirty = false
  self._ccols, self._crows, self._ccw, self._cch, self._cmode = cols, rows, cw, ch, mode
end

local function draw_cells(self, buffer, mode)
  build_cells(self, mode)
  local plot = self._plot
  local mask_of, owner_of = self._mask, self._owner
  local ascii, hover = mode == "ascii", self._hover
  local bg, attrs = self._bg, self._attrs
  for row = 0, plot.height - 1 do
    for col = 0, plot.width - 1 do
      local k = row * plot.width + col
      local mask = mask_of[k]
      if mask ~= 0 then
        local i = owner_of[k]
        local color, style = self._colors[i], attrs
        if i == hover then
          color = self._hi[i]
          if ascii then style = bor(attrs or 0, REVERSE) end
        end
        local glyph
        if ascii then glyph = LETTERS[(i - 1) % #LETTERS + 1] else glyph = BRAILLE[mask] end
        buffer:set_cell(plot.x + col, plot.y + row, glyph, color, bg, style, 1)
      end
    end
  end
end

local function percent_text(self, i)
  local out = self._out
  out:reset()
  out:append_int(self._pct[i])
  out:append_text("%")
  return out
end

local function draw_labels(self, buffer)
  local plot = self._plot
  local cw, ch = self._cw, self._ch
  local wide, high = plot.width * cw, plot.height * ch
  local radius = (wide < high and wide or high) / 2
  local hole = radius * self._inner_radius
  local start = 0
  for i = 1, self._n do
    local finish = self._ends[i]
    if self._values[i] / self._total >= 0.08 then
      local angle = (start + finish) * pi
      local middle = (radius + hole) / 2
      if hole == 0 and finish - start >= 1 then middle = 0 end
      local col = floor((wide / 2 + sin(angle) * middle) / cw)
      local row = floor((high / 2 - cos(angle) * middle) / ch)
      local width, out = self._widths[i], nil
      if self._show_percent then
        out = percent_text(self, i)
        width = out.pos
      end
      local left = col - floor((width - 1) / 2)
      if left >= 0 and left + width <= plot.width and row >= 0 and row < plot.height then
        local color, style = self._colors[i], self._attrs
        if i == self._hover then
          color, style = self._hi[i], bor(style or 0, BOLD)
        end
        if out then
          buffer:set_bytes(plot.x + left, plot.y + row, out.buf, out.pos,
            BLACK, color, style, width)
        else
          buffer:set_string(plot.x + left, plot.y + row, self._names[i],
            BLACK, color, style, width)
        end
      end
    end
    start = finish
  end
end

local function draw_legend(self, buffer, x, y, width, height, mode)
  local pct_room = self._show_percent and 5 or 0
  local name_room = width - 2 - pct_room
  local rows = self._n < height and self._n or height
  for i = 1, rows do
    local row = y + i - 1
    local color, style = self._colors[i], self._attrs
    if i == self._hover then
      color, style = self._hi[i], bor(style or 0, BOLD)
    end
    local marker = "■"
    if mode == "ascii" then marker = LETTERS[(i - 1) % #LETTERS + 1] end
    buffer:set_cell(x, row, marker, color, self._bg, style, 1)
    buffer:set_string(x + 2, row, self._names[i], self._fg, self._bg, style, name_room)
    if self._show_percent then
      local out = percent_text(self, i)
      buffer:set_bytes(x + width - out.pos, row, out.buf, out.pos,
        self._fg, self._bg, style, out.pos)
    end
  end
end

function Pie:render(frame, rect)
  local mode = resolve_backend(self, frame)
  if mode ~= self._mode then
    -- Leaving a raster backend frees its terminal image.
    release_raster(self, frame.image_manager)
    self._mode = mode
  end
  self._active = mode
  self._valid = false

  local buffer = frame.buffer
  local x, y, width, height = Common.clip_rect(rect, buffer)
  if width <= 0 or height <= 0 then return self end
  buffer:fill(x, y, x + width - 1, y + height - 1, self._fg, self._bg, self._attrs)
  Scratch.drop_images(frame.image_manager, 1, x, y, width, height)

  if self._block then
    local area, inner = self._area, self._inner
    area.x, area.y, area.width, area.height = x, y, width, height
    self._block:render(frame, area)
    self._block:inner(area, inner)
    x, y, width, height = inner.x, inner.y, inner.width, inner.height
    if width <= 0 or height <= 0 then return self end
  end

  local has_data = self._total > 0
  local plot_width = width
  if self._show_legend and has_data and width >= 24 then
    local extra = self._show_percent and 5 or 0
    local legend = 2 + self._name_width + extra
    local most = floor(width * 0.4)
    if legend > most then legend = most end
    if legend >= 3 + extra then
      plot_width = width - legend - 1
      draw_legend(self, buffer, x + width - legend, y, legend, height, mode)
    end
  end

  local plot = self._plot
  plot.x, plot.y, plot.width, plot.height = x, y, plot_width, height
  if not has_data then
    local left = floor((plot_width - 7) / 2)
    if left < 0 then left = 0 end
    buffer:set_string(x + left, y + floor((height - 1) / 2), "No data",
      self._fg, self._bg, bor(self._attrs or 0, DIM), plot_width - left)
    return self
  end

  local px = frame.cell_px
  self._cw = metric(px and px.w, 8)
  self._ch = metric(px and px.h, 16)
  self._valid = true

  if mode == "braille" or mode == "ascii" then
    draw_cells(self, buffer, mode)
  elseif not draw_raster(self, frame, mode) then
    -- The raster is kept, so a failing blit does not reallocate every frame.
    self._active = "braille"
    draw_cells(self, buffer, "braille")
  end

  if self._show_labels and self._active ~= "pixel" then draw_labels(self, buffer) end
  return self
end

return Pie
