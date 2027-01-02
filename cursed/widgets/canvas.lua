local ffi = require("ffi")
local bit = require("bit")
local band = bit.band
local bor = bit.bor
local lshift = bit.lshift
local rshift = bit.rshift
local arshift = bit.arshift

local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")

local GLYPHS = ffi.new("uint8_t[256][3]")
for mask = 0, 255 do
  local cp = 0x2800 + mask
  local row = GLYPHS[mask]
  row[0] = bor(0xE0, rshift(cp, 12))
  row[1] = bor(0x80, band(rshift(cp, 6), 0x3F))
  row[2] = bor(0x80, band(cp, 0x3F))
end

local DOT_BITS = { 0x01, 0x02, 0x04, 0x40, 0x08, 0x10, 0x20, 0x80 }

local SEG_CAP = 1024
local SEG_FIELDS = 5
local TINY = 1e-300

local function finite_number(value)
  local n = tonumber(value)
  if n == nil or n ~= n or n == math.huge or n == -math.huge then return nil end
  return n
end

local PAINTER = {}
PAINTER.__index = PAINTER

function PAINTER:_plot(sx, sy, fg)
  local sub_w = self._sub_w
  local sub_h = self._sub_h
  -- Written as a negated range test so NaN is rejected too.
  if not (sx >= 0 and sx < sub_w and sy >= 0 and sy < sub_h) then
    return false
  end
  local cell_x = rshift(sx, 1)
  local cell_y = rshift(sy, 2)
  local local_x = band(sx, 1)
  local local_y = band(sy, 3)
  local dot = DOT_BITS[local_x * 4 + local_y + 1]
  local idx = cell_y * self._cols + cell_x
  local bits = self._bits
  bits[idx] = bor(bits[idx], dot)
  if fg ~= nil then
    self._colors[idx] = fg
  end
  return true
end

function PAINTER:_map_x(x)
  local span = self._xmax - self._xmin
  if span <= 0 then return 0 end
  local v = (x - self._xmin) * self._scale_x
  return math.floor(v + 0.5)
end

function PAINTER:_map_y(y)
  local span = self._ymax - self._ymin
  if span <= 0 then return 0 end
  local v = (self._ymax - y) * self._scale_y
  return math.floor(v + 0.5)
end

local function clip_segment(x1, y1, x2, y2, max_x, max_y)
  local dx = x2 - x1
  local dy = y2 - y1
  local t0, t1 = 0.0, 1.0

  -- Entry/exit t values for each slab are ordered with fmin/fmax instead of a
  -- swap branch, and clamped with min/max, so the hot path has no data-dependent
  -- branches whose side traces would inherit the caller's many live registers.
  -- That includes dx == 0 and dy == 0: TINY only changes a numerator of zero, so
  -- the division gives an infinity of the right sign and never 0/0.
  local ta = (0.0 - x1 - TINY) / dx
  local tb = (max_x - x1 + TINY) / dx
  t0 = math.max(t0, math.min(ta, tb))
  t1 = math.min(t1, math.max(ta, tb))

  ta = (0.0 - y1 - TINY) / dy
  tb = (max_y - y1 + TINY) / dy
  t0 = math.max(t0, math.min(ta, tb))
  t1 = math.min(t1, math.max(ta, tb))

  if t0 > t1 then return nil end

  local cx1 = math.floor(x1 + dx * t0 + 0.5)
  local cy1 = math.floor(y1 + dy * t0 + 0.5)
  local cx2 = math.floor(x1 + dx * t1 + 0.5)
  local cy2 = math.floor(y1 + dy * t1 + 0.5)
  if cx1 ~= cx1 or cy1 ~= cy1 or cx2 ~= cx2 or cy2 ~= cy2 then return nil end
  cx1 = math.max(0, math.min(cx1, max_x))
  cy1 = math.max(0, math.min(cy1, max_y))
  cx2 = math.max(0, math.min(cx2, max_x))
  cy2 = math.max(0, math.min(cy2, max_y))
  return cx1, cy1, cx2, cy2
end

-- line() and point() only queue clipped segments; this loop draws them later,
-- in order. Drawing inline would put the caller's loop, the clipping and the dot
-- loop into a single trace, and its side traces would then inherit more live
-- values than LuaJIT can shuffle into registers ("NYI: register coalescing too
-- complex"). The step decisions are sign masks so the loop carries only x, y,
-- err and the segment deltas across the back edge.
local function draw_segments(segs, seg_colors, count, bits, colors, cols)
  for s = 0, count - 1 do
    local seg = s * SEG_FIELDS
    local x, y = segs[seg], segs[seg + 1]
    local dx, dy = segs[seg + 2] - x, segs[seg + 3] - y
    local colored = segs[seg + 4]
    local fg = seg_colors[s]

    local idx = rshift(y, 2) * cols + rshift(x, 1)
    bits[idx] = bor(bits[idx], DOT_BITS[band(x, 1) * 4 + band(y, 3) + 1])
    if colored ~= 0 then colors[idx] = fg end

    -- Dense series are mostly one or two dots, which must not enter the loop: a loop that
    -- usually runs once never compiles, see aa_line_loop in raster_canvas.lua.
    if dx >= -1 and dx <= 1 and dy >= -1 and dy <= 1 then
      local x2, y2 = x + dx, y + dy
      idx = rshift(y2, 2) * cols + rshift(x2, 1)
      bits[idx] = bor(bits[idx], DOT_BITS[band(x2, 1) * 4 + band(y2, 3) + 1])
      if colored ~= 0 then colors[idx] = fg end
    else
      local sx = bor(arshift(dx, 31), 1)
      local sy = bor(arshift(dy, 31), 1)
      -- `0 - dy` and not `-dy`, which leaves the trace when an integer dy is 0.
      dx = dx * sx
      dy = (0 - dy) * sy
      local err = dx + dy
      for _ = 1, math.max(dx, 0 - dy) do
        local step_x = arshift(dy - 2 * err - 1, 31)
        local step_y = arshift(2 * err - dx - 1, 31)
        err = err + band(dy, step_x) + band(dx, step_y)
        x = x + band(sx, step_x)
        y = y + band(sy, step_y)
        idx = rshift(y, 2) * cols + rshift(x, 1)
        bits[idx] = bor(bits[idx], DOT_BITS[band(x, 1) * 4 + band(y, 3) + 1])
        if colored ~= 0 then colors[idx] = fg end
      end
    end
  end
end

function PAINTER:_flush_segments()
  local count = self._seg_count
  if count <= 0 then return end
  self._seg_count = 0
  draw_segments(self._segs, self._seg_colors, count,
    self._bits, self._colors, self._cols)
end

function PAINTER:_push_segment(x1, y1, x2, y2, fg)
  -- Coordinates are clipped to the canvas by clip_segment/point, but guard
  -- against any non-finite value that slipped through mapping of extreme data
  -- (e.g. a denormal span producing Inf/NaN projections).
  if x1 ~= x1 or y1 ~= y1 or x2 ~= x2 or y2 ~= y2 then return end
  if x1 < 0 then x1 = 0 elseif x1 >= self._sub_w then x1 = self._sub_w - 1 end
  if y1 < 0 then y1 = 0 elseif y1 >= self._sub_h then y1 = self._sub_h - 1 end
  if x2 < 0 then x2 = 0 elseif x2 >= self._sub_w then x2 = self._sub_w - 1 end
  if y2 < 0 then y2 = 0 elseif y2 >= self._sub_h then y2 = self._sub_h - 1 end
  if self._seg_count >= SEG_CAP then self:_flush_segments() end
  local count = self._seg_count
  local segs = self._segs
  local seg = count * SEG_FIELDS
  segs[seg] = x1
  segs[seg + 1] = y1
  segs[seg + 2] = x2
  segs[seg + 3] = y2
  if fg ~= nil then
    segs[seg + 4] = 1
    self._seg_colors[count] = fg
  else
    segs[seg + 4] = 0
  end
  self._seg_count = count + 1
end

function PAINTER:point(x, y, fg)
  if self._sub_w <= 0 or self._sub_h <= 0 then return false end
  local px = finite_number(x)
  local py = finite_number(y)
  if not px or not py then return false end
  if px < self._xmin or px > self._xmax then return false end
  if py < self._ymin or py > self._ymax then return false end
  local sx = self:_map_x(px)
  local sy = self:_map_y(py)
  if sx < 0 then sx = 0 elseif sx >= self._sub_w then sx = self._sub_w - 1 end
  if sy < 0 then sy = 0 elseif sy >= self._sub_h then sy = self._sub_h - 1 end
  self:_push_segment(sx, sy, sx, sy, fg)
  return true
end

function PAINTER:line(x1, y1, x2, y2, fg)
  if self._sub_w <= 0 or self._sub_h <= 0 then return false end
  local px1 = finite_number(x1)
  local py1 = finite_number(y1)
  local px2 = finite_number(x2)
  local py2 = finite_number(y2)
  if not px1 or not py1 or not px2 or not py2 then return false end
  local sx1 = finite_number(self:_map_x(px1))
  local sy1 = finite_number(self:_map_y(py1))
  local sx2 = finite_number(self:_map_x(px2))
  local sy2 = finite_number(self:_map_y(py2))
  if not sx1 or not sy1 or not sx2 or not sy2 then return false end
  local cx1, cy1, cx2, cy2 = clip_segment(
    sx1, sy1, sx2, sy2, self._sub_w - 1, self._sub_h - 1
  )
  if not cx1 then return false end

  self:_push_segment(cx1, cy1, cx2, cy2, fg)
  return true
end

function PAINTER:rect(x, y, w, h, fg)
  local px = finite_number(x)
  local py = finite_number(y)
  local pw = finite_number(w)
  local ph = finite_number(h)
  if not px or not py or not pw or not ph then return false end
  if pw < 0 then px = px + pw; pw = -pw end
  if ph < 0 then py = py + ph; ph = -ph end
  local x2 = px + pw
  local y2 = py + ph
  self:line(px, py, x2, py, fg)
  self:line(x2, py, x2, y2, fg)
  self:line(x2, y2, px, y2, fg)
  self:line(px, y2, px, py, fg)
  return true
end

function PAINTER:circle(cx, cy, r, fg)
  if self._sub_w <= 0 or self._sub_h <= 0 then return false end
  local pcx = finite_number(cx)
  local pcy = finite_number(cy)
  local pr = finite_number(r)
  if not pcx or not pcy or not pr then return false end
  if pr < 0 then pr = 0 end

  local ccx = self:_map_x(pcx)
  local ccy = self:_map_y(pcy)
  local radius
  local sx = self._scale_x
  local sy = self._scale_y
  if sx <= 0 or sy <= 0 then
    radius = 0
  else
    local rx = pr * sx
    local ry = pr * sy
    local mr = rx < ry and rx or ry
    radius = math.floor(mr + 0.5)
  end
  if radius < 0 then radius = 0 end
  if radius > 65536 then return false end
  self:_flush_segments()

  local x = radius
  local y = 0
  local err = 0
  while x >= y do
    self:_plot(ccx + x, ccy + y, fg)
    self:_plot(ccx + y, ccy + x, fg)
    self:_plot(ccx - y, ccy + x, fg)
    self:_plot(ccx - x, ccy + y, fg)
    self:_plot(ccx - x, ccy - y, fg)
    self:_plot(ccx - y, ccy - x, fg)
    self:_plot(ccx + y, ccy - x, fg)
    self:_plot(ccx + x, ccy - y, fg)
    y = y + 1
    if err <= 0 then
      err = err + 2 * y + 1
    else
      x = x - 1
      err = err + 2 * (y - x) + 1
    end
  end
  return true
end

function PAINTER:polyline(xs, ys, count, fg)
  if type(xs) ~= "table" or type(ys) ~= "table" then return false end
  local max_x = #xs
  local max_y = #ys
  local n
  if count == nil then
    n = max_x < max_y and max_x or max_y
  else
    n = tonumber(count)
    if not n or n ~= n or n == math.huge or n == -math.huge then
      return false
    end
  end
  n = math.floor(n)
  if n > max_x then n = max_x end
  if n > max_y then n = max_y end
  if n < 1 then return false end
  if n == 1 then
    return self:point(xs[1], ys[1], fg)
  end
  for i = 1, n - 1 do
    self:line(xs[i], ys[i], xs[i + 1], ys[i + 1], fg)
  end
  return true
end

function PAINTER:label(x, y, text, fg, bg, attrs)
  if type(text) ~= "string" or #text == 0 then return false end
  if self._sub_w <= 0 or self._sub_h <= 0 then return false end
  local px = finite_number(x)
  local py = finite_number(y)
  if not px or not py then return false end
  if px < self._xmin or px > self._xmax then return false end
  if py < self._ymin or py > self._ymax then return false end
  local sx = self:_map_x(px)
  local sy = self:_map_y(py)
  if sx < 0 then sx = 0 elseif sx >= self._sub_w then sx = self._sub_w - 1 end
  if sy < 0 then sy = 0 elseif sy >= self._sub_h then sy = self._sub_h - 1 end
  local cell_x = rshift(sx, 1)
  local cell_y = rshift(sy, 2)
  if cell_x < 0 or cell_x >= self._cols or cell_y < 0 or cell_y >= self._rows then
    return false
  end
  local canvas = self._canvas
  local index = canvas._label_count + 1
  canvas._label_count = index
  local record = canvas._labels[index]
  if not record then
    record = {}
    canvas._labels[index] = record
  end
  record.cell_x = cell_x
  record.cell_y = cell_y
  record.text = text
  record.fg = fg
  record.bg = bg
  record.attrs = attrs
  return true
end

local CANVAS = {}
CANVAS.__index = CANVAS

local function as_block(value)
  if value == nil then return nil end
  if type(value) == "table" and type(value.render) == "function" then
    return value
  end
  if type(value) == "table" or type(value) == "string" then
    return Block.new(value)
  end
  return nil
end

local function normalize_bounds(bounds, default_min, default_max)
  local min_v, max_v = default_min, default_max
  if type(bounds) == "table" then
    local a = tonumber(bounds.min or bounds[1])
    local b = tonumber(bounds.max or bounds[2])
    if a and b and a == a and b == b then
      min_v, max_v = a, b
    end
  end
  if min_v == max_v then
    max_v = min_v + 1
  elseif min_v > max_v then
    local tmp = min_v
    min_v = max_v
    max_v = tmp
  end
  return min_v, max_v
end

function CANVAS.new(a, b)
  local opts
  if type(a) == "function" then
    opts = { paint = a }
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local xmin, xmax = normalize_bounds(
    opts.x_bounds or opts.xbounds or opts.x, 0, 1
  )
  local ymin, ymax = normalize_bounds(
    opts.y_bounds or opts.ybounds or opts.y, 0, 1
  )

  local ctx = setmetatable({
    _canvas = nil,
    _buffer = nil,
    _cols = 0,
    _rows = 0,
    _sub_w = 0,
    _sub_h = 0,
    _bits = nil,
    _colors = nil,
    _xmin = xmin,
    _xmax = xmax,
    _ymin = ymin,
    _ymax = ymax,
    _scale_x = 0,
    _scale_y = 0,
    _segs = ffi.new("int32_t[?]", SEG_CAP * SEG_FIELDS),
    _seg_colors = ffi.new("uint32_t[?]", SEG_CAP),
    _seg_count = 0,
  }, PAINTER)

  local paint_fn = opts.paint
  if type(paint_fn) ~= "function" then
    paint_fn = opts.draw_fn or opts.on_paint
  end

  local self = setmetatable({
    x_bounds = opts.x_bounds or { xmin, xmax },
    y_bounds = opts.y_bounds or { ymin, ymax },
    _xmin = xmin,
    _xmax = xmax,
    _ymin = ymin,
    _ymax = ymax,
    style = opts.style,
    block = as_block(opts.block),
    _paint_fn = paint_fn,
    _ctx = ctx,
    _bits = ffi.new("uint8_t[?]", 1),
    _colors = ffi.new("uint32_t[?]", 1),
    _cap_cells = 1,
    _cols = 0,
    _rows = 0,
    _labels = {},
    _label_count = 0,
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, CANVAS)
  ctx._canvas = self
  return self
end

CANVAS.Canvas = CANVAS

function CANVAS:set_paint(fn)
  if type(fn) ~= "function" then
    return nil, "paint callback must be a function"
  end
  self._paint_fn = fn
  return self
end

function CANVAS:paint(fn)
  if fn == nil then return self._paint_fn end
  if type(fn) ~= "function" then
    return nil, "paint callback must be a function"
  end
  self._paint_fn = fn
  return self
end

function CANVAS:render(frame, rect, paint_fn)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  local buffer = frame.buffer
  local inner = rect
  if self.block then
    self.block:render(frame, rect)
    inner = self.block:inner(rect, self._inner_rect)
  end

  local ix = Common.to_int(inner.x, 1)
  local iy = Common.to_int(inner.y, 1)
  local iw = Common.non_negative(inner.width)
  local ih = Common.non_negative(inner.height)
  if iw <= 0 or ih <= 0 then return false end

  local needed = iw * ih
  if needed > self._cap_cells then
    local new_cap = self._cap_cells
    while new_cap < needed do new_cap = new_cap * 2 end
    if new_cap < 64 then new_cap = 64 end
    self._bits = ffi.new("uint8_t[?]", new_cap)
    self._colors = ffi.new("uint32_t[?]", new_cap)
    self._cap_cells = new_cap
  end

  local bits = self._bits
  local colors = self._colors
  ffi.fill(bits, needed, 0)
  ffi.fill(colors, needed * 4, 0)
  self._cols = iw
  self._rows = ih
  self._label_count = 0

  local ctx = self._ctx
  local sub_w = iw * 2
  local sub_h = ih * 4
  local xspan = self._xmax - self._xmin
  local yspan = self._ymax - self._ymin
  ctx._canvas = self
  ctx._buffer = buffer
  ctx._cols = iw
  ctx._rows = ih
  ctx._sub_w = sub_w
  ctx._sub_h = sub_h
  ctx._bits = bits
  ctx._colors = colors
  ctx._seg_count = 0
  ctx._xmin = self._xmin
  ctx._xmax = self._xmax
  ctx._ymin = self._ymin
  ctx._ymax = self._ymax
  if sub_w > 1 and xspan > 0 then
    ctx._scale_x = (sub_w - 1) / xspan
  else
    ctx._scale_x = 0
  end
  if sub_h > 1 and yspan > 0 then
    ctx._scale_y = (sub_h - 1) / yspan
  else
    ctx._scale_y = 0
  end

  local fn = paint_fn
  if type(fn) ~= "function" then fn = self._paint_fn end
  if type(fn) ~= "function" then fn = rawget(self, "paint") end
  if type(fn) == "function" then
    fn(ctx)
    ctx:_flush_segments()
  end

  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local glyphs = GLYPHS
  local cells = buffer.cells
  local bw = buffer.width
  local bh = buffer.height
  local index = 0

  for cy = 0, ih - 1 do
    local by = iy + cy
    if by >= 1 and by <= bh then
      local cell_base = (by - 1) * bw
      for cx = 0, iw - 1 do
        local bx = ix + cx
        if bx >= 1 and bx <= bw then
          local mask = bits[index]
          local glyph = glyphs[mask]
          local idx = cell_base + bx - 1
          local c = cells[idx]
          local old_w = c.width
          if old_w == 2 then
            if bx < bw then
              local right = cells[idx + 1]
              if right.width == 0 then
                for k = 0, 7 do right.ch[k] = 0 end
                right.ch[0] = 32
                right.ch_len = 1
                right.width = 1
                right.fg = 0
                right.bg = 0
                right.attrs = 0
              end
            end
          elseif old_w == 0 then
            if bx > 1 then
              local left = cells[idx - 1]
              if left.width == 2 then
                for k = 0, 7 do left.ch[k] = 0 end
                left.ch[0] = 32
                left.ch_len = 1
                left.width = 1
                left.fg = 0
                left.bg = 0
                left.attrs = 0
              end
            end
          end
          c.ch[0] = glyph[0]
          c.ch[1] = glyph[1]
          c.ch[2] = glyph[2]
          c.ch_len = 3
          c.width = 1
          c.attrs = base_attrs
          local color = colors[index]
          if color ~= 0 then
            c.fg = color
          else
            c.fg = base_fg
          end
          c.bg = base_bg
        end
        index = index + 1
      end
    else
      index = index + iw
    end
  end

  local labels = self._labels
  for i = 1, self._label_count do
    local record = labels[i]
    if record and record.text then
      local bx = ix + record.cell_x
      local by = iy + record.cell_y
      local max_width = iw - record.cell_x
      if max_width > 0 and by >= 1 and by <= bh then
        local fg = record.fg
        if fg == nil then fg = base_fg end
        local bg = record.bg
        if bg == nil then bg = base_bg end
        local attrs = record.attrs
        if attrs == nil then attrs = base_attrs end
        buffer:set_string(bx, by, record.text, fg, bg, attrs, max_width)
      end
    end
  end

  return true
end

return CANVAS
