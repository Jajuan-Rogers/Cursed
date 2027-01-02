local ffi = require("ffi")
local bit = require("bit")
local bor, lshift, rshift, band = bit.bor, bit.lshift, bit.rshift, bit.band

local Blitter = require("cursed.media.blitter")

local canvas_counter = 0

local RasterCanvas = {}
RasterCanvas.__index = RasterCanvas

local function finite_number(value)
  local n = tonumber(value)
  if n == nil then return nil end
  if n ~= n or n == math.huge or n == -math.huge then return nil end
  return n
end

-- Large enough to lie far outside any raster, small enough that differences and
-- products of two clamped coordinates stay finite and precise.
local COORD_LIMIT = 1e9

local function clamp_coord(n)
  if n > COORD_LIMIT then return COORD_LIMIT end
  if n < -COORD_LIMIT then return -COORD_LIMIT end
  return n
end

local function finite_coord(value)
  local n = finite_number(value)
  if n == nil then return nil end
  return clamp_coord(n)
end

local function clamp_channel(value)
  local n = tonumber(value)
  if n == nil or n ~= n then return 0 end
  if n <= 0 then return 0 end
  if n >= 255 then return 255 end
  return math.floor(n)
end

local function pack_rgba(r, g, b, a)
  local rr = clamp_channel(r)
  local gg = clamp_channel(g)
  local bb = clamp_channel(b)
  local aa = clamp_channel(a)
  return bor(rr, lshift(gg, 8), lshift(bb, 16), lshift(aa, 24))
end

local FLAG_256 = 0x01000000
local FLAG_RGB = 0x02000000
local ANSI_R = { 0, 128, 0, 128, 0, 128, 0, 192, 128, 255, 0, 255, 0, 255, 0, 255 }
local ANSI_G = { 0, 0, 128, 128, 0, 0, 128, 192, 128, 0, 255, 255, 0, 0, 255, 255 }
local ANSI_B = { 0, 0, 0, 0, 128, 128, 128, 192, 128, 0, 0, 0, 255, 255, 255, 255 }
local CUBE = { 0, 95, 135, 175, 215, 255 }

local function unpack_packed(color)
  local c = tonumber(color) or 0
  if c == 0 then return 0, 0, 0, 0 end
  if band(c, FLAG_RGB) ~= 0 then
    return band(rshift(c, 16), 0xFF), band(rshift(c, 8), 0xFF),
      band(c, 0xFF), 255
  end
  if band(c, FLAG_256) ~= 0 then
    local idx = band(c, 0xFF)
    if idx < 16 then
      return ANSI_R[idx + 1], ANSI_G[idx + 1], ANSI_B[idx + 1], 255
    elseif idx < 232 then
      local n = idx - 16
      local ri = math.floor(n / 36)
      local gi = math.floor((n - ri * 36) / 6)
      local bi = n - ri * 36 - gi * 6
      return CUBE[ri + 1], CUBE[gi + 1], CUBE[bi + 1], 255
    else
      local g = 8 + (idx - 232) * 10
      if g > 255 then g = 255 end
      return g, g, g, 255
    end
  end
  return 0, 0, 0, 0
end

local function color_args(a1, a2, a3, a4)
  if a1 == nil and a2 == nil and a3 == nil and a4 == nil then
    return 0, 0, 0, 255
  end
  if a2 == nil and a3 == nil and a4 == nil then
    return unpack_packed(a1)
  end
  if a3 == nil and a4 == nil and type(a2) == "number"
    and (band(tonumber(a1) or 0, 0x0F000000) ~= 0 or tonumber(a1) == 0) then
    local r, g, b = unpack_packed(a1)
    return r, g, b, clamp_channel(a2)
  end
  local alpha = a4
  if alpha == nil then alpha = 255 end
  return clamp_channel(a1), clamp_channel(a2), clamp_channel(a3),
    clamp_channel(alpha)
end

local function parse_color_flag(a1, a2, a3, a4, a5)
  local flag = a5
  if type(a2) == "boolean" and a3 == nil and a4 == nil and flag == nil then
    local r, g, b, a = unpack_packed(a1)
    return r, g, b, a, a2 == true
  end
  if type(a5) == "boolean" then flag = a5 end
  if type(a4) == "boolean" and flag == nil then flag = a4; a4 = nil end
  if flag == nil and type(a3) == "boolean" and a2 ~= nil and a4 == nil
    and (band(tonumber(a1) or 0, 0x0F000000) ~= 0 or tonumber(a1) == 0) then
    flag = a3
    a3 = nil
  end
  local r, g, b, a = color_args(a1, a2, a3, a4)
  return r, g, b, a, flag == true
end

local function build_lut_bytes(points)
  local lut = ffi.new("uint8_t[256][4]")
  local n = #points
  for i = 0, 255 do
    local t = i / 255
    local a = points[1]
    local b = points[n]
    for k = 1, n - 1 do
      if t >= points[k][1] and t <= points[k + 1][1] then
        a = points[k]
        b = points[k + 1]
        break
      end
    end
    local span = b[1] - a[1]
    local f = span > 0 and (t - a[1]) / span or 0
    local r = math.floor(a[2] + (b[2] - a[2]) * f + 0.5)
    local g = math.floor(a[3] + (b[3] - a[3]) * f + 0.5)
    local bl = math.floor(a[4] + (b[4] - a[4]) * f + 0.5)
    local row = lut[i]
    row[0] = r
    row[1] = g
    row[2] = bl
    row[3] = 255
  end
  return lut
end

local LUTS = {
  viridis = build_lut_bytes({
    { 0.0, 68, 1, 84 },
    { 0.25, 59, 82, 139 },
    { 0.5, 33, 145, 140 },
    { 0.75, 94, 201, 98 },
    { 1.0, 253, 231, 37 },
  }),
  magma = build_lut_bytes({
    { 0.0, 0, 0, 4 },
    { 0.25, 81, 18, 124 },
    { 0.5, 183, 55, 121 },
    { 0.75, 252, 137, 97 },
    { 1.0, 252, 253, 191 },
  }),
  plasma = build_lut_bytes({
    { 0.0, 13, 8, 135 },
    { 0.25, 84, 2, 163 },
    { 0.5, 188, 55, 84 },
    { 0.75, 246, 126, 54 },
    { 1.0, 240, 249, 33 },
  }),
  inferno = build_lut_bytes({
    { 0.0, 0, 0, 4 },
    { 0.25, 87, 15, 109 },
    { 0.5, 187, 55, 84 },
    { 0.75, 249, 142, 9 },
    { 1.0, 252, 255, 164 },
  }),
  grayscale = build_lut_bytes({
    { 0.0, 0, 0, 0 },
    { 1.0, 255, 255, 255 },
  }),
}

local LUT_ENTRY_BYTES = 4
local FULL_LUT_STEPS = 256

local POINTER_BYTES = ffi.sizeof("void *")

local function is_pointer(value)
  if ffi.sizeof(value) ~= POINTER_BYTES then return false end
  return ffi.istype("const uint8_t *", value)
    or ffi.istype("const uint32_t *", value)
    or string.find(tostring(ffi.typeof(value)), "*", 1, true) ~= nil
end

-- Returns the LUT and the number of RGBA entries that may be read from it, or
-- nil and an error. Arrays carry their own size, which also caps an oversized
-- `steps`. A bare pointer has no size, so it is rejected without `steps`.
local function resolve_lut(lut, steps)
  if type(lut) == "string" then
    return LUTS[lut] or LUTS.viridis, FULL_LUT_STEPS
  end
  if type(lut) == "table" then
    if steps == nil then
      steps = lut.steps or lut.count or lut.length
    end
    lut = lut.ptr
  end
  if type(lut) ~= "cdata" then return LUTS.viridis, FULL_LUT_STEPS end
  local n
  if steps ~= nil then
    n = math.floor(finite_number(steps) or 0)
  end
  if not is_pointer(lut) then
    local capacity = math.floor(ffi.sizeof(lut) / LUT_ENTRY_BYTES)
    if n == nil or n > capacity then n = capacity end
  elseif n == nil then
    return nil, "colormap pointer requires an explicit step count"
  end
  if n < 1 then return nil, "colormap has no entries" end
  return lut, n
end

local function clip_segment(x1, y1, x2, y2, max_x, max_y)
  local dx = x2 - x1
  local dy = y2 - y1
  local t0, t1 = 0.0, 1.0
  if dx == 0 then
    if x1 < 0 or x1 > max_x then return nil end
  else
    local ta = (0 - x1) / dx
    local tb = (max_x - x1) / dx
    if ta > tb then local tmp = ta; ta = tb; tb = tmp end
    if ta > t0 then t0 = ta end
    if tb < t1 then t1 = tb end
    if t0 > t1 then return nil end
  end
  if dy == 0 then
    if y1 < 0 or y1 > max_y then return nil end
  else
    local ta = (0 - y1) / dy
    local tb = (max_y - y1) / dy
    if ta > tb then local tmp = ta; ta = tb; tb = tmp end
    if ta > t0 then t0 = ta end
    if tb < t1 then t1 = tb end
    if t0 > t1 then return nil end
  end
  local cx1 = x1 + dx * t0
  local cy1 = y1 + dy * t0
  local cx2 = x1 + dx * t1
  local cy2 = y1 + dy * t1
  if cx1 ~= cx1 or cy1 ~= cy1 or cx2 ~= cx2 or cy2 ~= cy2 then return nil end
  if cx1 < 0 then cx1 = 0 elseif cx1 > max_x then cx1 = max_x end
  if cy1 < 0 then cy1 = 0 elseif cy1 > max_y then cy1 = max_y end
  if cx2 < 0 then cx2 = 0 elseif cx2 > max_x then cx2 = max_x end
  if cy2 < 0 then cy2 = 0 elseif cy2 > max_y then cy2 = max_y end
  return cx1, cy1, cx2, cy2
end

local function next_capacity(current, needed)
  local cap = current
  if cap < 256 then cap = 256 end
  while cap < needed do cap = cap * 2 end
  return cap
end

function RasterCanvas.new(a, b)
  local w, h
  local opts
  if type(a) == "table" then
    opts = a
    w = finite_number(opts.width or opts.w) or 0
    h = finite_number(opts.height or opts.h) or 0
  else
    w = finite_number(a) or 0
    h = finite_number(b) or 0
    opts = {}
  end
  w = math.floor(w)
  h = math.floor(h)
  if w < 0 then w = 0 end
  if h < 0 then h = 0 end
  local needed = w * h * 4
  if not finite_number(needed) or needed < 0 then
    w, h, needed = 0, 0, 0
  end
  local cap = next_capacity(256, needed)
  canvas_counter = canvas_counter + 1
  local self = setmetatable({
    width = w,
    height = h,
    cap = cap,
    cap_bytes = cap,
    buf = ffi.new("uint8_t[?]", cap),
    ptr = nil,
    u32 = nil,
    block = opts.block,
    _placement_id = opts.placement_id or opts.pid or canvas_counter,
    _placement_opts = {
      placement_id = opts.placement_id or opts.pid or canvas_counter,
      z = opts.z,
    },
    _blit_opts = {
      fit = "stretch",
      cell_px = nil,
      cell_w = 1,
      cell_h = 2,
    },
    _kgp_image_id = nil,
    _kgp_manager = nil,
    _kgp_width = nil,
    _kgp_height = nil,
    _kgp_cols = nil,
    _kgp_rows = nil,
    _dirty = true,
    _area_cap = 0,
    _area_min_y = nil,
    _area_max_y = nil,
    _area_seen = nil,
  }, RasterCanvas)
  self.ptr = ffi.cast("uint8_t *", self.buf)
  self.u32 = ffi.cast("uint32_t *", self.buf)
  return self
end

RasterCanvas.pack_rgba = pack_rgba

function RasterCanvas:resize(w, h)
  local nw = finite_number(w)
  local nh = finite_number(h)
  if not nw or not nh then return false end
  nw = math.floor(nw)
  nh = math.floor(nh)
  if nw < 0 then nw = 0 end
  if nh < 0 then nh = 0 end
  if nw == self.width and nh == self.height then return true end
  if nw == 0 or nh == 0 then
    self.width = 0
    self.height = 0
    self._dirty = true
    if self._kgp_image_id then self:_release_kgp() end
    return true
  end
  local needed = nw * nh * 4
  if not finite_number(needed) or needed < 0 then return false end
  if needed > self.cap then
    local new_cap = next_capacity(self.cap, needed)
    local new_buf = ffi.new("uint8_t[?]", new_cap)
    self.buf = new_buf
    self.ptr = ffi.cast("uint8_t *", new_buf)
    self.u32 = ffi.cast("uint32_t *", new_buf)
    self.cap = new_cap
    self.cap_bytes = new_cap
  end
  self.width = nw
  self.height = nh
  ffi.fill(self.buf, needed, 0)
  self._dirty = true
  return true
end

RasterCanvas.ensure_size = RasterCanvas.resize

function RasterCanvas:clear(a1, a2, a3, a4)
  local count = self.width * self.height
  if count <= 0 then return true end
  local rr, gg, bb, aa
  if a1 == nil then
    rr, gg, bb, aa = 0, 0, 0, 0
  elseif a2 == nil and a3 == nil and a4 == nil
    and type(a1) == "number"
    and (band(a1, 0x0F000000) ~= 0 or a1 == 0) then
    rr, gg, bb, aa = unpack_packed(a1)
  elseif a2 ~= nil and a3 == nil and a4 == nil
    and type(a1) == "number"
    and band(a1, 0x0F000000) ~= 0 then
    rr, gg, bb = unpack_packed(a1)
    aa = clamp_channel(a2)
  else
    rr = clamp_channel(a1 or 0)
    gg = clamp_channel(a2 or 0)
    bb = clamp_channel(a3 or 0)
    aa = clamp_channel(a4 == nil and 255 or a4)
  end
  local word = bor(rr, lshift(gg, 8), lshift(bb, 16), lshift(aa, 24))
  if word == 0 then
    ffi.fill(self.buf, count * 4, 0)
    self._dirty = true
    return true
  end
  local u32 = self.u32
  for i = 0, count - 1 do
    u32[i] = word
  end
  self._dirty = true
  return true
end

function RasterCanvas:get_pixel(x, y)
  local px = finite_number(x)
  local py = finite_number(y)
  if not px or not py then return nil end
  px = math.floor(px)
  py = math.floor(py)
  if px < 0 or py < 0 or px >= self.width or py >= self.height then return nil end
  local off = (py * self.width + px) * 4
  local buf = self.buf
  return tonumber(buf[off]), tonumber(buf[off + 1]),
    tonumber(buf[off + 2]), tonumber(buf[off + 3])
end

function RasterCanvas:pixel(x, y, r, g, b, a)
  local px = finite_number(x)
  local py = finite_number(y)
  if not px or not py then return false end
  px = math.floor(px)
  py = math.floor(py)
  if px < 0 or py < 0 or px >= self.width or py >= self.height then return false end
  local rr, gg, bb, aa = color_args(r, g, b, a)
  local off = (py * self.width + px) * 4
  local buf = self.buf
  buf[off] = rr
  buf[off + 1] = gg
  buf[off + 2] = bb
  buf[off + 3] = aa
  self._dirty = true
  return true
end

function RasterCanvas:blend_pixel(x, y, r, g, b, a)
  local px = finite_number(x)
  local py = finite_number(y)
  if not px or not py then return false end
  px = math.floor(px)
  py = math.floor(py)
  if px < 0 or py < 0 or px >= self.width or py >= self.height then return false end
  local sr, sg, sb, sa = color_args(r, g, b, a)
  if sa == 0 then return true end
  local off = (py * self.width + px) * 4
  local buf = self.buf
  if sa == 255 then
    buf[off] = sr
    buf[off + 1] = sg
    buf[off + 2] = sb
    buf[off + 3] = 255
    self._dirty = true
    return true
  end
  local da = tonumber(buf[off + 3])
  if da == 0 then
    buf[off] = sr
    buf[off + 1] = sg
    buf[off + 2] = sb
    buf[off + 3] = sa
    self._dirty = true
    return true
  end
  local dr = tonumber(buf[off])
  local dg = tonumber(buf[off + 1])
  local db = tonumber(buf[off + 2])
  if da == 255 then
    buf[off] = math.floor((sr * sa + dr * (255 - sa) + 127) / 255)
    buf[off + 1] = math.floor((sg * sa + dg * (255 - sa) + 127) / 255)
    buf[off + 2] = math.floor((sb * sa + db * (255 - sa) + 127) / 255)
    buf[off + 3] = 255
    self._dirty = true
    return true
  end
  local inv = 255 - sa
  local factor_d = math.floor((da * inv + 127) / 255)
  local out_a = sa + factor_d
  if out_a > 255 then out_a = 255 end
  if out_a <= 0 then return true end
  local half = math.floor(out_a / 2)
  buf[off] = math.floor((sr * sa + dr * factor_d + half) / out_a)
  buf[off + 1] = math.floor((sg * sa + dg * factor_d + half) / out_a)
  buf[off + 2] = math.floor((sb * sa + db * factor_d + half) / out_a)
  buf[off + 3] = out_a
  self._dirty = true
  return true
end

function RasterCanvas:line(x1, y1, x2, y2, r, g, b, a)
  if self.width <= 0 or self.height <= 0 then return false end
  local ax = finite_coord(x1)
  local ay = finite_coord(y1)
  local bx = finite_coord(x2)
  local by = finite_coord(y2)
  if not ax or not ay or not bx or not by then return false end
  ax = math.floor(ax)
  ay = math.floor(ay)
  bx = math.floor(bx)
  by = math.floor(by)
  local cx1, cy1, cx2, cy2 = clip_segment(
    ax, ay, bx, by, self.width - 1, self.height - 1
  )
  if not cx1 then return false end
  cx1 = math.floor(cx1 + 0.5)
  cy1 = math.floor(cy1 + 0.5)
  cx2 = math.floor(cx2 + 0.5)
  cy2 = math.floor(cy2 + 0.5)
  if cx1 < 0 then cx1 = 0 elseif cx1 >= self.width then cx1 = self.width - 1 end
  if cx2 < 0 then cx2 = 0 elseif cx2 >= self.width then cx2 = self.width - 1 end
  if cy1 < 0 then cy1 = 0 elseif cy1 >= self.height then cy1 = self.height - 1 end
  if cy2 < 0 then cy2 = 0 elseif cy2 >= self.height then cy2 = self.height - 1 end
  local rr, gg, bb, aa = color_args(r, g, b, a)
  local dx = math.abs(cx2 - cx1)
  local sx = cx1 < cx2 and 1 or -1
  local dy = -math.abs(cy2 - cy1)
  local sy = cy1 < cy2 and 1 or -1
  local err = dx + dy
  local buf = self.buf
  local width = self.width
  for _ = 1, dx - dy + 1 do
    local off = (cy1 * width + cx1) * 4
    buf[off] = rr
    buf[off + 1] = gg
    buf[off + 2] = bb
    buf[off + 3] = aa
    if cx1 == cx2 and cy1 == cy2 then break end
    local e2 = 2 * err
    if e2 >= dy then
      err = err + dy
      cx1 = cx1 + sx
    end
    if e2 <= dx then
      err = err + dx
      cy1 = cy1 + sy
    end
  end
  self._dirty = true
  return true
end

local function wu_fpart(x)
  return x - math.floor(x)
end

local function wu_rfpart(x)
  return 1 - (x - math.floor(x))
end

local function plot_wu_pixel(self, px, py, coverage)
  if coverage <= 0 then return end
  local sa = math.floor(self._wu_alpha * coverage + 0.5)
  if sa <= 0 then return end
  local x, y = px, py
  if self._wu_steep then x, y = py, px end
  if not (x >= 0 and y >= 0 and x < self.width and y < self.height) then return end
  local off = (y * self.width + x) * 4
  local buf = self.buf
  local da = buf[off + 3]
  local inv = 255 - sa
  local fd = math.floor((da * inv + 127) / 255)
  local out_a = sa + fd
  if out_a > 255 then out_a = 255 end
  if out_a <= 0 then return end
  local half = math.floor(out_a / 2)
  buf[off] = math.floor((self._wu_r * sa + buf[off] * fd + half) / out_a)
  buf[off + 1] = math.floor((self._wu_g * sa + buf[off + 1] * fd + half) / out_a)
  buf[off + 2] = math.floor((self._wu_b * sa + buf[off + 2] * fd + half) / out_a)
  buf[off + 3] = out_a
end

local function plot_wu_column(self, x, fy)
  local iy = math.floor(fy)
  local frac = fy - iy
  plot_wu_pixel(self, x, iy, 1 - frac)
  plot_wu_pixel(self, x, iy + 1, frac)
end

-- Dense series draw thousands of segments of one or two columns. LuaJIT cannot compile a
-- loop that ends while it is being recorded: after a few attempts it blacklists the loop
-- for good, and with it every loop around it. So such short runs must not reach the loop.
-- The same goes for every other drawing loop that is called in a loop.
local function aa_line_loop(self, ax, ay, slope, x_start, x_end)
  if x_end - x_start < 2 then
    plot_wu_column(self, x_start, ay + slope * (x_start - ax))
    if x_end > x_start then plot_wu_column(self, x_end, ay + slope * (x_end - ax)) end
    return
  end
  for x = x_start, x_end do
    plot_wu_column(self, x, ay + slope * (x - ax))
  end
end

function RasterCanvas:aa_line(x1, y1, x2, y2, r, g, b, a)
  if self.width <= 0 or self.height <= 0 then return false end
  local ax = finite_coord(x1)
  local ay = finite_coord(y1)
  local bx = finite_coord(x2)
  local by = finite_coord(y2)
  if not ax or not ay or not bx or not by then return false end
  local cx1, cy1, cx2, cy2 = clip_segment(
    ax, ay, bx, by, self.width - 1, self.height - 1
  )
  if not cx1 then return false end
  ax, ay, bx, by = cx1, cy1, cx2, cy2
  local rr, gg, bb, alpha = color_args(r, g, b, a)
  if alpha == 0 then return true end
  local steep = math.abs(by - ay) > math.abs(bx - ax)
  if steep then
    local tmp = ax; ax = ay; ay = tmp
    tmp = bx; bx = by; by = tmp
  end
  if ax > bx then
    local tmp = ax; ax = bx; bx = tmp
    tmp = ay; ay = by; by = tmp
  end
  local dx = bx - ax
  local slope = 0
  if dx ~= 0 then slope = (by - ay) / dx end
  self._wu_r = rr
  self._wu_g = gg
  self._wu_b = bb
  self._wu_alpha = alpha
  self._wu_steep = steep
  local x_start = math.floor(ax + 0.5)
  local x_end = math.floor(bx + 0.5)
  if x_end < x_start then x_end = x_start end
  aa_line_loop(self, ax, ay, slope, x_start, x_end)
  self._dirty = true
  return true
end

function RasterCanvas:aa_line_state(x1, y1, x2, y2)
  if self.width <= 0 or self.height <= 0 then return false end
  local ax = finite_coord(x1)
  local ay = finite_coord(y1)
  local bx = finite_coord(x2)
  local by = finite_coord(y2)
  if not ax or not ay or not bx or not by then return false end
  local cx1, cy1, cx2, cy2 = clip_segment(
    ax, ay, bx, by, self.width - 1, self.height - 1
  )
  if not cx1 then return false end
  ax, ay, bx, by = cx1, cy1, cx2, cy2
  local steep = math.abs(by - ay) > math.abs(bx - ax)
  if steep then
    ax, ay = ay, ax
    bx, by = by, bx
  end
  if ax > bx then
    ax, bx = bx, ax
    ay, by = by, ay
  end
  local dx = bx - ax
  local slope = 0
  if dx ~= 0 then slope = (by - ay) / dx end
  self._wu_steep = steep
  local x_start = math.floor(ax + 0.5)
  local x_end = math.floor(bx + 0.5)
  if x_end < x_start then x_end = x_start end
  aa_line_loop(self, ax, ay, slope, x_start, x_end)
  self._dirty = true
  return true
end

function RasterCanvas:rect(x, y, w, h, r, g, b, a, filled)
  local rr, gg, bb, aa, is_filled = parse_color_flag(r, g, b, a, filled)
  if self.width <= 0 or self.height <= 0 then return false end
  local px = finite_number(x)
  local py = finite_number(y)
  local pw = finite_number(w)
  local ph = finite_number(h)
  if not px or not py or not pw or not ph then return false end
  px = math.floor(px)
  py = math.floor(py)
  pw = math.floor(pw)
  ph = math.floor(ph)
  if pw < 0 then px = px + pw; pw = -pw end
  if ph < 0 then py = py + ph; ph = -ph end
  if pw <= 0 or ph <= 0 then return false end
  local x2 = clamp_coord(px + pw - 1)
  local y2 = clamp_coord(py + ph - 1)
  px = clamp_coord(px)
  py = clamp_coord(py)
  if x2 < 0 or y2 < 0 or px >= self.width or py >= self.height then
    return false
  end
  if is_filled then
    local x0 = px < 0 and 0 or px
    local y0 = py < 0 and 0 or py
    local x1 = x2
    if x1 >= self.width then x1 = self.width - 1 end
    local y1 = y2
    if y1 >= self.height then y1 = self.height - 1 end
    local buf = self.buf
    local width = self.width
    for row = y0, y1 do
      local base = row * width
      for col = x0, x1 do
        local off = (base + col) * 4
        buf[off] = rr
        buf[off + 1] = gg
        buf[off + 2] = bb
        buf[off + 3] = aa
      end
    end
    self._dirty = true
    return true
  end
  self:line(px, py, x2, py, rr, gg, bb, aa)
  self:line(x2, py, x2, y2, rr, gg, bb, aa)
  self:line(x2, y2, px, y2, rr, gg, bb, aa)
  self:line(px, y2, px, py, rr, gg, bb, aa)
  return true
end

function RasterCanvas:circle(cx, cy, radius, cr, cg, cb, ca, filled)
  local rr, gg, bb, aa, is_filled = parse_color_flag(cr, cg, cb, ca, filled)
  if self.width <= 0 or self.height <= 0 then return false end
  local pcx = finite_coord(cx)
  local pcy = finite_coord(cy)
  local pr = finite_number(radius)
  if not pcx or not pcy or not pr then return false end
  if pr < 0 then return false end
  pcx = math.floor(pcx)
  pcy = math.floor(pcy)
  pr = math.floor(pr + 0.5)
  if pr == 0 then
    return self:pixel(pcx, pcy, rr, gg, bb, aa)
  end
  if pr > 100000 then return false end
  if is_filled then
    local buf = self.buf
    local width = self.width
    local height = self.height
    local drew = false
    local r2 = pr * pr
    local y0 = pcy - pr
    if y0 < 0 then y0 = 0 end
    local y1 = pcy + pr
    if y1 >= height then y1 = height - 1 end
    for py = y0, y1 do
      local dy = py - pcy
      local inside = r2 - dy * dy
      if inside >= 0 then
        local dx = math.floor(math.sqrt(inside) + 0.5)
        local sx = pcx - dx
        local ex = pcx + dx
        if sx < 0 then sx = 0 end
        if ex >= width then ex = width - 1 end
        if sx <= ex then
          drew = true
          local base = py * width
          for px = sx, ex do
            local off = (base + px) * 4
            buf[off] = rr
            buf[off + 1] = gg
            buf[off + 2] = bb
            buf[off + 3] = aa
          end
        end
      end
    end
    if drew then self._dirty = true end
    return drew
  end
  local x = pr
  local y = 0
  local err = 0
  local drew = false
  while x >= y do
    if self:pixel(pcx + x, pcy + y, rr, gg, bb, aa) then drew = true end
    if self:pixel(pcx + y, pcy + x, rr, gg, bb, aa) then drew = true end
    if self:pixel(pcx - y, pcy + x, rr, gg, bb, aa) then drew = true end
    if self:pixel(pcx - x, pcy + y, rr, gg, bb, aa) then drew = true end
    if self:pixel(pcx - x, pcy - y, rr, gg, bb, aa) then drew = true end
    if self:pixel(pcx - y, pcy - x, rr, gg, bb, aa) then drew = true end
    if self:pixel(pcx + y, pcy - x, rr, gg, bb, aa) then drew = true end
    if self:pixel(pcx + x, pcy - y, rr, gg, bb, aa) then drew = true end
    y = y + 1
    if err <= 0 then
      err = err + 2 * y + 1
    else
      x = x - 1
      err = err + 2 * (y - x) + 1
    end
  end
  return drew
end

function RasterCanvas:polyline(xs, ys, count, r, g, b, a)
  if type(xs) ~= "table" or type(ys) ~= "table" then return false end
  local rr, gg, bb, aa = color_args(r, g, b, a)
  local nx, ny = #xs, #ys
  local n
  if count == nil then
    n = nx < ny and nx or ny
  else
    n = finite_number(count)
    if not n then return false end
  end
  n = math.floor(n)
  if n > nx then n = nx end
  if n > ny then n = ny end
  if n < 1 then return false end
  if n == 1 then
    return self:pixel(xs[1], ys[1], rr, gg, bb, aa)
  end
  local drew = false
  for i = 1, n - 1 do
    local ax, ay = finite_number(xs[i]), finite_number(ys[i])
    local bx, by = finite_number(xs[i + 1]), finite_number(ys[i + 1])
    if ax and ay and bx and by then
      if self:line(ax, ay, bx, by, rr, gg, bb, aa) then drew = true end
    end
  end
  return drew
end

function RasterCanvas:area_fill(xs, ys, count, baseline_y, r, g, b, a)
  if type(xs) ~= "table" or type(ys) ~= "table" then return false end
  local rr, gg, bb, aa = color_args(r, g, b, a)
  local n
  if count == nil then
    local nx, ny = #xs, #ys
    n = nx < ny and nx or ny
  else
    -- An explicit count is authoritative: `#` on a table with nil holes may
    -- stop at any hole and drop every sample after it.
    n = finite_number(count)
    if not n then return false end
    n = math.floor(n)
  end
  if n < 1 then return false end
  local base = finite_coord(baseline_y)
  if not base then return false end
  local width = self.width
  local height = self.height
  if width <= 0 or height <= 0 then return false end

  if width > self._area_cap then
    local new_cap = self._area_cap < 64 and 64 or self._area_cap
    while new_cap < width do new_cap = new_cap * 2 end
    self._area_min_y = ffi.new("double[?]", new_cap)
    self._area_max_y = ffi.new("double[?]", new_cap)
    self._area_seen = ffi.new("uint8_t[?]", new_cap)
    self._area_cap = new_cap
  end
  local col_min_y = self._area_min_y
  local col_max_y = self._area_max_y
  local col_seen = self._area_seen

  local prev_x, prev_y = nil, nil
  local have_finite = false
  local min_x, max_x = math.huge, -math.huge
  local min_col, max_col = width, -1
  for i = 1, n do
    local px = finite_coord(xs[i])
    local py = finite_coord(ys[i])
    if px and py then
      have_finite = true
      if px < min_x then min_x = px end
      if px > max_x then max_x = px end
      if aa ~= 0 and prev_x ~= nil and prev_x ~= px then
        local lo, hi = prev_x, px
        if lo > hi then lo, hi = hi, lo end
        local c0 = math.ceil(lo - 0.5)
        local c1 = math.floor(hi - 0.5)
        if c0 < 0 then c0 = 0 end
        if c1 >= width then c1 = width - 1 end
        if c0 <= c1 then
          local slope = (py - prev_y) / (px - prev_x)
          if c0 < min_col then min_col = c0 end
          if c1 > max_col then max_col = c1 end
          for col = c0, c1 do
            local vx = col + 0.5
            if vx >= lo and vx <= hi then
              local y = prev_y + (vx - prev_x) * slope
              if col_seen[col] == 0 then
                col_seen[col] = 1
                col_min_y[col] = y
                col_max_y[col] = y
              else
                if y < col_min_y[col] then col_min_y[col] = y end
                if y > col_max_y[col] then col_max_y[col] = y end
              end
            end
          end
        end
      end
      prev_x, prev_y = px, py
    else
      prev_x, prev_y = nil, nil
    end
  end
  if not have_finite then return false end
  local col0 = math.floor(min_x) - 1
  if col0 < 0 then col0 = 0 end
  local col1 = math.floor(max_x) + 1
  if col1 >= width then col1 = width - 1 end
  if col1 < col0 then return false end
  if aa == 0 then return true end

  local buf = self.buf
  local drew = false
  if max_col >= min_col then
    for px = min_col, max_col do
      if col_seen[px] ~= 0 then
        col_seen[px] = 0
        local top = col_min_y[px]
        if base < top then top = base end
        local bottom = col_max_y[px]
        if base > bottom then bottom = base end
        if bottom < top then top, bottom = bottom, top end
        local y0 = math.floor(top)
        if y0 < 0 then y0 = 0 end
        local y1 = math.floor(bottom + 0.5)
        if y1 >= height then y1 = height - 1 end
        if y1 >= y0 then
          drew = true
          for py = y0, y1 do
            local off = (py * width + px) * 4
            local da = buf[off + 3]
            if da == 0 then
              buf[off] = rr
              buf[off + 1] = gg
              buf[off + 2] = bb
              buf[off + 3] = aa
            elseif aa == 255 then
              buf[off] = rr
              buf[off + 1] = gg
              buf[off + 2] = bb
              buf[off + 3] = 255
            else
              local dr = buf[off]
              local dg = buf[off + 1]
              local db = buf[off + 2]
              buf[off] = math.floor((rr * aa + dr * (255 - aa) + 127) / 255)
              buf[off + 1] = math.floor((gg * aa + dg * (255 - aa) + 127) / 255)
              buf[off + 2] = math.floor((bb * aa + db * (255 - aa) + 127) / 255)
              if da == 255 then
                buf[off + 3] = 255
              else
                local out_a = aa + math.floor((da * (255 - aa) + 127) / 255)
                if out_a > 255 then out_a = 255 end
                buf[off + 3] = out_a
              end
            end
          end
        end
      end
    end
  end
  if drew then self._dirty = true end
  return drew
end

function RasterCanvas:fill_rect_u32(x, y, w, h, rgba_u32)
  if self.width <= 0 or self.height <= 0 then return false end
  local px = finite_number(x)
  local py = finite_number(y)
  local pw = finite_number(w)
  local ph = finite_number(h)
  if not px or not py or not pw or not ph then return false end
  px = math.floor(px)
  py = math.floor(py)
  pw = math.floor(pw)
  ph = math.floor(ph)
  if pw < 0 then px = px + pw; pw = -pw end
  if ph < 0 then py = py + ph; ph = -ph end
  if pw <= 0 or ph <= 0 then return false end
  local x0 = px < 0 and 0 or px
  local y0 = py < 0 and 0 or py
  local x1 = clamp_coord(px + pw - 1)
  if x1 >= self.width then x1 = self.width - 1 end
  local y1 = clamp_coord(py + ph - 1)
  if y1 >= self.height then y1 = self.height - 1 end
  if x1 < x0 or y1 < y0 then return false end
  local word = tonumber(rgba_u32) or 0
  local u32 = self.u32
  local width = self.width
  for row = y0, y1 do
    local base = row * width
    for col = x0, x1 do
      u32[base + col] = word
    end
  end
  self._dirty = true
  return true
end

function RasterCanvas:marker(cx, cy, kind, size, r, g, b, a)
  local px = finite_coord(cx)
  local py = finite_coord(cy)
  if not px or not py then return false end
  if r == nil and type(size) == "number"
    and band(size, 0x0F000000) ~= 0 then
    r = size
    size = nil
  end
  local sval = finite_coord(size)
  local s = math.floor(sval or 3)
  if s < 0 then s = 0 end
  px = math.floor(px)
  py = math.floor(py)
  local rr, gg, bb, aa = color_args(r, g, b, a)
  local kind_id = 1
  if type(kind) == "number" then
    kind_id = math.floor(kind)
  elseif kind == "cross" then
    kind_id = 2
  elseif kind == "x" then
    kind_id = 3
  elseif kind == "diamond" then
    kind_id = 4
  elseif kind == "circle" then
    kind_id = 5
  elseif kind == "square" then
    kind_id = 6
  end
  if kind_id == 2 then
    local d1 = self:line(px - s, py, px + s, py, rr, gg, bb, aa)
    local d2 = self:line(px, py - s, px, py + s, rr, gg, bb, aa)
    return d1 or d2
  elseif kind_id == 3 then
    local d1 = self:line(px - s, py - s, px + s, py + s, rr, gg, bb, aa)
    local d2 = self:line(px - s, py + s, px + s, py - s, rr, gg, bb, aa)
    return d1 or d2
  elseif kind_id == 4 then
    local drew = false
    if self:line(px - s, py, px, py - s, rr, gg, bb, aa) then drew = true end
    if self:line(px, py - s, px + s, py, rr, gg, bb, aa) then drew = true end
    if self:line(px + s, py, px, py + s, rr, gg, bb, aa) then drew = true end
    if self:line(px, py + s, px - s, py, rr, gg, bb, aa) then drew = true end
    if self:pixel(px, py, rr, gg, bb, aa) then drew = true end
    return drew
  elseif kind_id == 5 then
    return self:circle(px, py, s, rr, gg, bb, aa, true)
  elseif kind_id == 6 then
    return self:rect(px - s, py - s, 2 * s + 1, 2 * s + 1, rr, gg, bb, aa, true)
  end
  return self:pixel(px, py, rr, gg, bb, aa)
end

function RasterCanvas:heatmap_tile(x, y, w, h, norm_val, lut_ptr, lut_steps)
  local n = finite_number(norm_val)
  if not n then n = 0 end
  if n < 0 then n = 0 elseif n > 1 then n = 1 end
  local lut, steps = resolve_lut(lut_ptr, lut_steps)
  if not lut then return nil, steps end
  local idx = math.floor(n * (steps - 1) + 0.5)
  local p = ffi.cast("const uint8_t *", lut)
  local off = idx * 4
  local rr = tonumber(p[off]) or 0
  local gg = tonumber(p[off + 1]) or 0
  local bb = tonumber(p[off + 2]) or 0
  local aa = tonumber(p[off + 3]) or 255
  local word = bor(rr, lshift(gg, 8), lshift(bb, 16), lshift(aa, 24))
  return self:fill_rect_u32(x, y, w, h, word)
end

local LUT_NAMES = { "viridis", "magma", "plasma", "inferno", "grayscale" }
RasterCanvas.colormaps = LUTS
RasterCanvas.COLORMAPS = LUTS
RasterCanvas.luts = LUTS
RasterCanvas.LUTS = LUTS
RasterCanvas.LUT_NAMES = LUT_NAMES
RasterCanvas.resolve_lut = resolve_lut
RasterCanvas.get_lut = resolve_lut
RasterCanvas.lut = resolve_lut

local function native_size(rect_w, rect_h, backend, cell_px)
  if backend == "kgp" then
    local cw, ch = 8, 16
    if type(cell_px) == "table" then
      cw = tonumber(cell_px.w or cell_px.width) or 8
      ch = tonumber(cell_px.h or cell_px.height) or 16
    end
    if cw < 1 then cw = 1 end
    if ch < 1 then ch = 1 end
    return rect_w * cw, rect_h * ch
  elseif backend == "octant" then
    return rect_w * 2, rect_h * 4
  elseif backend == "sextant" then
    return rect_w * 2, rect_h * 3
  elseif backend == "halfblock" then
    return rect_w, rect_h * 2
  end
  return rect_w, rect_h
end

RasterCanvas.native_size = native_size

local function resolve_backend(frame, opts)
  local backend = opts and (opts.blitter or opts.backend or opts.mode)
  if backend == nil or backend == "auto" then
    backend = frame and (frame.blitter
      or (frame.caps and (frame.caps.blitter or frame.caps.kgp and "kgp")))
  end
  if backend == "auto" or backend == nil then backend = "kgp" end
  if backend == "pixel" then backend = "kgp" end
  if backend ~= "kgp" and backend ~= "octant" and backend ~= "sextant"
    and backend ~= "halfblock" then
    backend = "kgp"
  end
  return backend
end

function RasterCanvas:_release_kgp()
  local id = self._kgp_image_id
  local manager = self._kgp_manager
  self._kgp_image_id = nil
  self._kgp_manager = nil
  self._kgp_width = nil
  self._kgp_height = nil
  self._kgp_cols = nil
  self._kgp_rows = nil
  self._dirty = true
  if id and manager and type(manager.free_image) == "function" then
    pcall(manager.free_image, manager, id)
  end
  return true
end

function RasterCanvas:close(manager)
  if type(manager) == "table" and manager.image_manager then
    manager = manager.image_manager
  end
  if manager and not self._kgp_manager then self._kgp_manager = manager end
  self:_release_kgp()
  return true
end

RasterCanvas.release = RasterCanvas.close
RasterCanvas.destroy = RasterCanvas.close

function RasterCanvas:blit_to_frame(frame, rect, opts)
  if type(frame) ~= "table" or not frame.buffer or type(rect) ~= "table" then
    return false
  end
  local rx = finite_number(rect.x)
  local ry = finite_number(rect.y)
  local rw = finite_number(rect.width)
  local rh = finite_number(rect.height)
  if not rx or not ry or not rw or not rh then return false end
  rx = math.floor(rx)
  ry = math.floor(ry)
  rw = math.floor(rw)
  rh = math.floor(rh)
  if rw <= 0 or rh <= 0 then
    if self._kgp_image_id then self:_release_kgp() end
    return false
  end
  local backend = resolve_backend(frame, opts)
  local cell_px = frame.cell_px
  if type(cell_px) ~= "table" then
    cell_px = { w = frame.cell_w or 8, h = frame.cell_h or 16 }
  end
  local pw, ph = native_size(rw, rh, backend, cell_px)
  if pw <= 0 or ph <= 0 then return false end
  self:resize(pw, ph)

  if backend == "kgp" then
    local manager = frame.image_manager
    if not manager then
      return nil, "kgp backend requires frame.image_manager"
    end
    if self._kgp_image_id and self._kgp_manager
      and (self._kgp_manager ~= manager
        or self._kgp_width ~= pw or self._kgp_height ~= ph
        or self._kgp_cols ~= rw or self._kgp_rows ~= rh) then
      self:_release_kgp()
    end
    if self._kgp_image_id and manager.images
      and not manager.images[self._kgp_image_id] then
      -- The manager dropped the image (e.g. cleanup()), so an unchanged canvas
      -- must be uploaded again rather than placed.
      self._kgp_image_id = nil
    end
    local image_id = self._kgp_image_id
    if not image_id then
      local upload_opts = opts and (opts.image_opts or opts.upload_opts)
      local id, err = manager:upload_rgba(self.buf, pw, ph, upload_opts)
      if not id then return nil, err end
      image_id = id
      self._kgp_image_id = id
      self._kgp_manager = manager
      self._kgp_width = pw
      self._kgp_height = ph
      self._kgp_cols = rw
      self._kgp_rows = rh
      self._dirty = false
    elseif self._dirty then
      local update_opts = opts and (opts.image_opts or opts.update_opts)
      local ok, err = manager:update_rgba(image_id, self.buf, pw, ph, update_opts)
      if not ok then return nil, err end
      self._dirty = false
    end
    self._placement_opts.placement_id = self._placement_id
    if opts and opts.z ~= nil then self._placement_opts.z = opts.z end
    local placement, place_err = manager:place(
      image_id, rx, ry, rw, rh, self._placement_opts
    )
    if not placement then
      self:_release_kgp()
      return nil, place_err
    end
    return true, "kgp", rw, rh
  end

  if self._kgp_image_id then
    self:_release_kgp()
  end
  local blit_opts = self._blit_opts
  blit_opts.fit = "stretch"
  blit_opts.cell_px = cell_px
  blit_opts.cell_w = tonumber(cell_px.w or frame.cell_w) or 8
  blit_opts.cell_h = tonumber(cell_px.h or frame.cell_h) or 16
  local ok, cols, rows = Blitter.blit(
    backend, frame.buffer, rect, self.buf, pw, ph, blit_opts
  )
  if not ok then return false end
  return true, backend, cols or rw, rows or rh
end

function RasterCanvas:render(frame, rect, opts)
  return self:blit_to_frame(frame, rect, opts)
end

RasterCanvas.render_widget = RasterCanvas.render

return RasterCanvas
