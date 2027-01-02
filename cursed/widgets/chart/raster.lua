-- Draws charts as pixels, for the pixel, sextant and halfblock backends.
local ffi = require("ffi")
local bit = require("bit")
local bxor, rol, tobit = bit.bxor, bit.rol, bit.tobit

local RasterCanvas = require("cursed.media.raster_canvas")
local Colors = require("cursed.widgets.chart.colors")
local Kinds = require("cursed.widgets.chart.kinds")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local clamp, finite = Scale.clamp, Scale.finite
local series_xy_info, point_at = Series.xy_info, Series.point_at
local heatmap_info, heat_at = Series.grid_info, Series.grid_at
local resolve_series_color = Colors.of_series
local kind_of = Kinds.of
local GAP = Series.GAP

local Raster = {}

local function map_pixel(v, min_v, scale)
  local px = (v - min_v) * scale
  if px ~= px then return 0 end
  return px
end

local function map_series_points(self, xarr, yarr, data, n)
  local map_x = self._map_x
  local map_y = self._map_y
  local xmin = self._raster_xmin
  local ymax = self._raster_ymax
  local scale_x = self._raster_scale_x
  local scale_y = self._raster_scale_y
  local maxx = tonumber(self._raster_rw) or 0
  if maxx > 0 then maxx = maxx - 1 end
  local maxy = tonumber(self._raster_rh) or 0
  if maxy > 0 then maxy = maxy - 1 end
  local ycdata = type(yarr) == "cdata"
  local xcdata = type(xarr) == "cdata"
  if yarr ~= nil then
    local yoff = ycdata and -1 or 0
    local xoff = xcdata and -1 or 0
    if xarr ~= nil then
      for i = 1, n do
        local x = xarr[i + xoff]
        if type(x) ~= "number" then x = tonumber(x) end
        local y = yarr[i + yoff]
        if type(y) ~= "number" then y = tonumber(y) end
        if x and y and x == x and y == y
          and x ~= math.huge and x ~= -math.huge
          and y ~= math.huge and y ~= -math.huge then
          map_x[i] = (x - xmin) * scale_x
          map_y[i] = (ymax - y) * scale_y
        else
          map_x[i] = GAP
          map_y[i] = GAP
        end
      end
    else
      for i = 1, n do
        local y = yarr[i + yoff]
        if type(y) ~= "number" then y = tonumber(y) end
        if y and y == y and y ~= math.huge and y ~= -math.huge then
          map_x[i] = (i - xmin) * scale_x
          map_y[i] = (ymax - y) * scale_y
        else
          map_x[i] = GAP
          map_y[i] = GAP
        end
      end
    end
    return
  end
  local doff = type(data) == "cdata" and -1 or 0
  for i = 1, n do
    local p = data[i + doff]
    local x, y
    if type(p) == "number" then
      x, y = i, p
    elseif type(p) == "table" then
      x = p.x
      if x == nil then x = p[1] end
      y = p.y
      if y == nil then y = p[2] end
      if y == nil then y = p.value end
    end
    if type(x) ~= "number" then x = tonumber(x) end
    if type(y) ~= "number" then y = tonumber(y) end
    if x and y and x == x and y == y
      and x ~= math.huge and x ~= -math.huge
      and y ~= math.huge and y ~= -math.huge then
      local mx = (x - xmin) * scale_x
      local my = (ymax - y) * scale_y
      if mx < 0 then mx = 0 elseif mx > maxx then mx = maxx end
      if my < 0 then my = 0 elseif my > maxy then my = maxy end
      map_x[i] = mx
      map_y[i] = my
    else
      map_x[i] = GAP
      map_y[i] = GAP
    end
  end
end

-- A union, not a pointer cast: LuaJIT assumes strict aliasing, so compiled code
-- could otherwise read the words before the double is stored.
local HASH_BITS = ffi.new("union { double number; int32_t words[2]; }")

-- Mixes one value into a 64-bit state. Each step is a bijection of the state for
-- a fixed value and of the value for a fixed state, so changing any single
-- sample always changes the result.
local function hash_value(h1, h2, value)
  if type(value) ~= "number" then value = tonumber(value) or GAP end
  HASH_BITS.number = value
  h1 = tobit(rol(bxor(h1, HASH_BITS.words[0]), 13) + h2)
  h2 = tobit(rol(bxor(h2, HASH_BITS.words[1]), 17) + h1)
  return h1, h2
end

local function hash_points(xarr, yarr, data, n)
  local h1, h2 = 0, 0
  for i = 1, n do
    local x, y = point_at(xarr, yarr, data, i)
    h1, h2 = hash_value(h1, h2, x)
    h1, h2 = hash_value(h1, h2, y)
  end
  return h1, h2
end

local function hash_heatmap(data, cols, rows, is_matrix)
  local h1, h2 = 0, 0
  for r = 1, rows do
    for c = 1, cols do
      h1, h2 = hash_value(h1, h2, heat_at(data, cols, rows, is_matrix, r, c))
    end
  end
  return h1, h2
end

-- rawequal, because comparing cdata with other types through `~=` can throw.
local function sig_put(self, value)
  local index = self._raster_sig_len + 1
  self._raster_sig_len = index
  if value == nil then value = false end
  local sig = self._raster_sig
  if not rawequal(sig[index], value) then
    sig[index] = value
    self._raster_valid = false
  end
end

-- Records everything the raster depends on and clears `_raster_valid` when any
-- of it differs from the previous frame. Screen position is deliberately
-- absent: moving a chart only changes its placement.
local function update_signature(self, backend, rw, rh, xmin, xmax, ymin, ymax, pw, ph)
  local prev_len = self._raster_sig_len
  self._raster_sig_len = 0
  sig_put(self, self._revision)
  sig_put(self, backend)
  sig_put(self, rw)
  sig_put(self, rh)
  sig_put(self, pw)
  sig_put(self, ph)
  sig_put(self, xmin)
  sig_put(self, xmax)
  sig_put(self, ymin)
  sig_put(self, ymax)
  sig_put(self, self.show_grid)
  sig_put(self, self.show_axes)
  sig_put(self, self.baseline)
  sig_put(self, self._has_cursor and self._line_x)
  sig_put(self, self._has_cursor and self._line_y)
  sig_put(self, self.series_count)
  for i = 1, self.series_count do
    local series = self.series[i]
    local st = series.type or "line"
    sig_put(self, st)
    local h1, h2
    if kind_of(series).grid then
      local data, cols, rows, is_matrix = heatmap_info(series)
      h1, h2 = hash_heatmap(data, cols, rows, is_matrix)
      local lut, lut_count = series.colormap, series.colormap_steps
      if lut == nil then lut, lut_count = self.colormap, self.colormap_steps end
      sig_put(self, cols)
      sig_put(self, rows)
      sig_put(self, lut)
      sig_put(self, lut_count)
      sig_put(self, series.min_v or series.min)
      sig_put(self, series.max_v or series.max)
    else
      local xarr, yarr, data, n = series_xy_info(series)
      h1, h2 = hash_points(xarr, yarr, data, n)
      sig_put(self, n)
      sig_put(self, resolve_series_color(series, i))
      sig_put(self, series.alpha)
      sig_put(self, series.baseline)
      sig_put(self, series.point_radius)
      sig_put(self, series.marker_kind)
      sig_put(self, series.bar_width)
    end
    sig_put(self, h1)
    sig_put(self, h2)
  end
  local sig = self._raster_sig
  for i = self._raster_sig_len + 1, prev_len do sig[i] = nil end
end

local function draw_raster(self, raster, xmin, xmax, ymin, ymax, rw, rh)
  raster:clear(0, 0, 0, 0)
  local span_x = xmax - xmin
  local span_y = ymax - ymin
  local scale_x = rw > 1 and (rw - 1) / span_x or 0
  local scale_y = rh > 1 and (rh - 1) / span_y or 0
  self._raster_scale_x = scale_x
  self._raster_scale_y = scale_y
  self._raster_xmin = xmin
  self._raster_ymax = ymax
  self._raster_rw = rw
  self._raster_rh = rh

  if self.show_grid then
    for i = 1, self._x_tick_count do
      local v = self._x_tick_vals[i]
      if v >= xmin and v <= xmax then
        local gx = map_pixel(v, xmin, scale_x)
        raster:line(gx, 0, gx, rh - 1, 56, 62, 74, 255)
      end
    end
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then
        local gy = rh - 1 - map_pixel(v, ymin, scale_y)
        raster:line(0, gy, rw - 1, gy, 56, 62, 74, 255)
      end
    end
  end
  if self.show_axes and xmin <= 0 and xmax >= 0 then
    local ax = map_pixel(0, xmin, scale_x)
    raster:line(ax, 0, ax, rh - 1, 110, 120, 136, 255)
  end
  if self.show_axes and ymin <= 0 and ymax >= 0 then
    local ay = rh - 1 - map_pixel(0, ymin, scale_y)
    raster:line(0, ay, rw - 1, ay, 110, 120, 136, 255)
  end

  -- Grids are a background: all of them go down before any other series.
  for si = 1, self.series_count do
    local series = self.series[si]
    local kind = kind_of(series)
    if kind.grid then kind.raster(self, raster, series) end
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local kind = kind_of(series)
    if not kind.grid then
      local xarr, yarr, data, n = series_xy_info(series)
      if n > 0 then
        map_series_points(self, xarr, yarr, data, n)
        local r, g, b = Colors.rgb(resolve_series_color(series, si))
        local alpha = clamp(math.floor(finite(series.alpha) or 255), 0, 255)
        self._raster_cr, self._raster_cg, self._raster_cb = r, g, b
        self._raster_ca = alpha
        raster._wu_r, raster._wu_g, raster._wu_b = r, g, b
        raster._wu_alpha = alpha
        kind.raster(self, raster, series, n)
      end
    end
  end

  if self._has_cursor then
    local cx = (self._line_x - xmin) * scale_x
    local cy = (ymax - self._line_y) * scale_y
    raster:line(cx, 0, cx, rh - 1, 255, 255, 255, 210)
    raster:line(0, cy, rw - 1, cy, 255, 255, 255, 210)
    raster:circle(cx, cy, 2.5, 255, 255, 255, 255, true)
  end
end

function Raster.render(self, frame, backend, xmin, xmax, ymin, ymax, pw, ph)
  if not self._raster then self._raster = RasterCanvas.new() end
  local raster = self._raster
  local cell_px = frame.cell_px
  local rw, rh
  if backend == "pixel" then
    rw, rh = RasterCanvas.native_size(pw, ph, "kgp", cell_px)
  elseif backend == "sextant" then
    rw, rh = RasterCanvas.native_size(pw, ph, "sextant", cell_px)
  else
    rw, rh = RasterCanvas.native_size(pw, ph, "halfblock", cell_px)
  end
  if raster.width ~= rw or raster.height ~= rh then
    raster:resize(rw, rh)
    self._raster_valid = false
  end
  update_signature(self, backend, rw, rh, xmin, xmax, ymin, ymax, pw, ph)
  if not self._raster_valid then
    draw_raster(self, raster, xmin, xmax, ymin, ymax, rw, rh)
    self._raster_valid = true
  end

  local pr = self._plot_rect
  pr.x, pr.y, pr.width, pr.height = self._plot_x, self._plot_y, pw, ph
  local bopts = self._blit_opts
  bopts.blitter = backend == "pixel" and "kgp" or backend
  -- Below the text, or else the image would hide the names of the legend.
  bopts.z = self.z or -1
  return raster:blit_to_frame(frame, pr, bopts)
end

return Raster
