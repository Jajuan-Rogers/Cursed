-- The chart widget: its options, series and cursor, and the order in which it is drawn.
-- The rest is in cursed/widgets/chart/. To add a chart type, see kinds.lua there.
local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")
local OutBuf = require("cursed.core.outbuf")
local Canvas = require("cursed.widgets.canvas")
local RasterCanvas = require("cursed.media.raster_canvas")
local Ascii = require("cursed.widgets.chart.ascii")
local Axes = require("cursed.widgets.chart.axes")
local Braille = require("cursed.widgets.chart.braille")
local Colors = require("cursed.widgets.chart.colors")
local Kinds = require("cursed.widgets.chart.kinds")
local Labels = require("cursed.widgets.chart.labels")
local Raster = require("cursed.widgets.chart.raster")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local Heatmap, Histogram = Kinds.all.heatmap, Kinds.all.histogram
local clamp, finite = Scale.clamp, Scale.finite
local nice_step, compute_ticks = Scale.nice_step, Scale.compute_ticks
local normalize_bounds = Scale.normalize_bounds
local series_xy_info, point_at = Series.xy_info, Series.point_at
local finite_count, parse_xy_args = Series.finite_count, Series.parse_xy_args
local apply_series_opts = Series.apply_opts
local normalize_style = Colors.normalize_style
local kind_of = Kinds.of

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

local Chart = {}
Chart.__index = Chart

Chart.colormaps = RasterCanvas.colormaps

function Chart.nice_step(a, b, c)
  if c ~= nil then
    return nice_step((tonumber(b) or 0) - (tonumber(a) or 0), c)
  end
  return nice_step(a, b)
end
Chart.compute_ticks = compute_ticks

function Chart.nice_ticks(min_v, max_v, target, out)
  if type(out) ~= "table" then out = {} end
  local count, step = compute_ticks(min_v, max_v, target, out)
  return out, step, count
end

function Chart.new(a, b)
  local opts
  if type(a) == "table" and a.series == nil and a.data == nil
    and a[1] ~= nil then
    opts = { series = a }
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local series = opts.series
  if series == nil then
    if opts.data ~= nil then
      series = { {
        type = opts.type or opts.plot_type,
        x = opts.x, y = opts.y, xs = opts.xs, ys = opts.ys,
        points = opts.points, data = opts.data,
        values = opts.values, matrix = opts.matrix,
        width = opts.width_data, cols = opts.cols, height = opts.rows,
        colormap = opts.colormap, colormap_steps = opts.colormap_steps,
        color = opts.color, name = opts.name,
      } }
    else
      series = {}
    end
  elseif type(series) == "table" and series[1] == nil
    and (series.x ~= nil or series.y ~= nil or series.xs ~= nil
      or series.ys ~= nil or series.points ~= nil or series.data ~= nil) then
    series = { series }
  end

  local xb_min, xb_max, x_explicit = normalize_bounds(opts.x_bounds, 0, 1)
  local yb_min, yb_max, y_explicit = normalize_bounds(opts.y_bounds, 0, 1)

  local self = setmetatable({
    series = series,
    series_count = #series,
    _series_pool = {},
    backend = opts.backend or opts.plot_backend or "auto",
    title = opts.title,
    block = as_block(opts.block),
    z = opts.z,
    x_bounds = { xb_min, xb_max, min = xb_min, max = xb_max },
    y_bounds = { yb_min, yb_max, min = yb_min, max = yb_max },
    x_min = xb_min,
    x_max = xb_max,
    y_min = yb_min,
    y_max = yb_max,
    _x_explicit = x_explicit,
    _y_explicit = y_explicit,
    x_label = opts.x_label,
    y_label = opts.y_label,
    show_axes = opts.show_axes ~= false and opts.axes ~= false,
    show_grid = opts.grid ~= false and opts.show_grid ~= false,
    show_legend = opts.legend ~= false and opts.show_legend ~= false,
    cursor_x = opts.cursor_x,
    cursor_y = opts.cursor_y,
    colormap = opts.colormap or "viridis",
    colormap_steps = opts.colormap_steps,
    baseline = opts.baseline,
    style = normalize_style(opts.style),
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
    _plot_rect = { x = 0, y = 0, width = 0, height = 0 },
    _blit_opts = { blitter = "sextant", z = opts.z },
    _fmt_buf = OutBuf.new(64),
    _readout_buf = OutBuf.new(128),
    _readout_text = nil,
    _readout_key_x = nil,
    _readout_key_y = nil,
    _readout_key_s = nil,
    _readout_key_i = nil,
    _x_tick_vals = {},
    _x_tick_labels = {},
    _x_tick_count = 0,
    _x_tick_step = 1,
    _x_tick_decimals = -1,
    _y_tick_vals = {},
    _y_tick_labels = {},
    _y_tick_count = 0,
    _y_tick_step = 1,
    _y_tick_decimals = -1,
    _map_x = {},
    _map_y = {},
    _raster = nil,
    _revision = 0,
    _raster_sig = {},
    _raster_sig_len = 0,
    _raster_valid = false,
    _braille_canvas = Canvas.new(),
    _braille_paint = nil,
    _plot_x = 1,
    _plot_y = 1,
    _plot_w = 0,
    _plot_h = 0,
    _raster_scale_x = 0,
    _raster_scale_y = 0,
    _raster_xmin = 0,
    _raster_ymax = 0,
    _raster_rw = 0,
    _raster_rh = 0,
    _raster_cr = 0,
    _raster_cg = 0,
    _raster_cb = 0,
    _raster_ca = 255,
    snapped_x = nil,
    snapped_y = nil,
    snapped_series = nil,
    snapped_index = nil,
    _has_cursor = false,
    _active_cx = nil,
    _active_cy = nil,
    _ascii_scale_x = 0,
    _ascii_scale_y = 0,
    _ascii_pen = { buffer = nil, x0 = 1, y0 = 1, bg = 0, attrs = 0 },
    _cursor_pixels = false,
    _cursor_mx = 0,
    _cursor_my = 0,
    _line_x = 0,
    _line_y = 0,
    _active_backend = nil,
  }, Chart)

  for i = 1, #series do
    local slot = series[i]
    if type(slot) == "table" then
      self._series_pool[i] = slot
      Series.adopt(slot)
    end
  end

  self._braille_paint = function(ctx)
    Braille.paint(self, ctx)
  end
  return self
end

Chart.Plot = Chart

-- Forces pixel, octant, sextant and halfblock charts to be rasterized (and re-uploaded)
-- on the next render. Sample edits, including in-place ones, are detected
-- automatically; call this after mutating anything else a series refers to,
-- such as the bytes of a custom colormap.
function Chart:mark_dirty()
  self._revision = self._revision + 1
  return self
end

function Chart:_next_series(plot_type)
  self:mark_dirty()
  self.series_count = self.series_count + 1
  local idx = self.series_count
  local series = self._series_pool[idx]
  if not series then
    series = {}
    self._series_pool[idx] = series
  end
  Series.reset(series, plot_type)
  self.series[idx] = series
  return series
end

function Chart:_add_xy_series(plot_type, xs, ys, opts, count)
  local series = self:_next_series(plot_type)
  if type(ys) ~= "table" and type(ys) ~= "cdata" then ys = {} end
  local n = finite_count(count or (opts and (opts.count or opts.n)))
  if xs ~= nil and type(xs) ~= "table" and type(xs) ~= "cdata" then
    xs = nil
  end
  if n == nil then
    if type(ys) == "table" then n = #ys else n = 0 end
  end
  if type(ys) == "table" then
    local ny = #ys
    if n > ny then n = ny end
  end
  if type(xs) == "table" then
    local nx = #xs
    if n > nx then n = nx end
  end
  series.x = xs
  series.xs = xs
  series.y = ys
  series.ys = ys
  series.count = n
  series.n = n
  apply_series_opts(series, opts)
  return self
end

function Chart:line(a, b, c)
  local xs, ys, o, count = parse_xy_args(a, b, c)
  return self:_add_xy_series("line", xs, ys, o, count)
end

function Chart:area(a, b, c)
  local xs, ys, o, count = parse_xy_args(a, b, c)
  return self:_add_xy_series("area", xs, ys, o, count)
end

function Chart:scatter(a, b, c)
  local xs, ys, o, count = parse_xy_args(a, b, c)
  return self:_add_xy_series("scatter", xs, ys, o, count)
end

function Chart:step(a, b, c)
  local xs, ys, o, count = parse_xy_args(a, b, c)
  return self:_add_xy_series("step", xs, ys, o, count)
end

function Chart:histogram(values_or_bins, opts)
  if type(opts) ~= "table" then opts = {} end
  local values = values_or_bins
  if type(values) ~= "table" and type(values) ~= "cdata" then values = {} end
  local bins = tonumber(opts.bins)
  if bins ~= nil and bins == bins then
    bins = math.floor(bins)
    if bins < 1 then bins = 1 end
    if bins > 1024 then bins = 1024 end
    local counts, min_v, max_v = Histogram.bin(values, bins, opts)
    local series = self:_next_series("histogram")
    series.y = counts
    series.ys = counts
    series.count = bins
    series.n = bins
    apply_series_opts(series, opts)
    series.baseline = opts.baseline == nil and 0 or opts.baseline
    series.bins = bins
    series.bin_edges = { min_v, max_v }
    return self
  end
  return self:_add_xy_series("histogram", nil, values, opts, opts.count or opts.n)
end

function Chart:heatmap(grid, opts)
  if type(opts) ~= "table" then opts = {} end
  local series = self:_next_series("heatmap")
  Heatmap.assign(series, grid, opts)
  apply_series_opts(series, opts)
  if series.colormap == nil then
    series.colormap = self.colormap
    series.colormap_steps = self.colormap_steps
  end
  return self
end

function Chart:clear_series()
  local count = self.series_count
  for i = 1, count do
    if self._series_pool[i] then self.series[i] = nil end
  end
  self.series_count = 0
  return self:mark_dirty()
end

function Chart:update_series(idx, xs_or_nil, ys, count)
  local nidx = tonumber(idx)
  if not nidx then return false end
  nidx = math.floor(nidx)
  if nidx < 1 or nidx > self.series_count then return false end
  local series = self.series[nidx]
  if type(series) ~= "table" then return false end
  self:mark_dirty()
  if type(ys) == "number" and count == nil then
    count = ys
    ys = xs_or_nil
    xs_or_nil = nil
  elseif ys == nil and count == nil and xs_or_nil ~= nil then
    ys = xs_or_nil
    xs_or_nil = nil
  end
  if kind_of(series).grid then
    if ys ~= nil then
      series.values = ys
      series.data = ys
      series.heatmap = nil
    end
    local n = finite_count(count)
    if n ~= nil then
      series.count = n
      series.n = n
    elseif ys ~= nil and type(ys) == "table" then
      series.count = #ys
      series.n = #ys
    end
    return self
  end
  if xs_or_nil ~= nil then
    if type(xs_or_nil) ~= "table" and type(xs_or_nil) ~= "cdata" then
      return false
    end
    series.x = xs_or_nil
    series.xs = xs_or_nil
  end
  if ys ~= nil then
    if type(ys) ~= "table" and type(ys) ~= "cdata" then return false end
    series.y = ys
    series.ys = ys
  end
  local x = series.x
  local y = series.y
  local n = finite_count(count)
  if n == nil then
    if type(y) == "table" then
      n = #y
      if type(x) == "table" and #x < n then n = #x end
    else
      n = tonumber(series.count or series.n) or 0
    end
  end
  if type(y) == "table" then
    local ny = #y
    if n > ny then n = ny end
  end
  if type(x) == "table" then
    local nx = #x
    if n > nx then n = nx end
  end
  series.count = n
  series.n = n
  return self
end

function Chart:_update_snap(cx, cy)
  self._active_cx = cx
  self._active_cy = cy
  local has_x = finite(cx)
  local has_y = finite(cy)
  if not has_x and not has_y then
    self._has_cursor = false
    self.snapped_x = nil
    self.snapped_y = nil
    self.snapped_series = nil
    self.snapped_index = nil
    return false
  end
  local best_dist = math.huge
  local best_series, best_index, best_x, best_y = nil, nil, nil, nil
  for si = 1, self.series_count do
    local series = self.series[si]
    if not kind_of(series).grid then
      local xarr, yarr, data, n = series_xy_info(series)
      for j = 1, n do
        local x, y = point_at(xarr, yarr, data, j)
        local fx, fy = finite(x), finite(y)
        if fx and fy then
          local dx = has_x and (fx - cx) or 0
          local dy = has_y and (fy - cy) or 0
          local dist = dx * dx + dy * dy
          if dist < best_dist then
            best_dist = dist
            best_series, best_index, best_x, best_y = si, j, fx, fy
          end
        end
      end
    end
  end
  if best_index == nil then
    self._has_cursor = false
    self.snapped_x = nil
    self.snapped_y = nil
    self.snapped_series = nil
    self.snapped_index = nil
    return false
  end
  self._has_cursor = true
  self.snapped_x, self.snapped_y = best_x, best_y
  self.snapped_series, self.snapped_index = best_series, best_index
  if self._readout_key_x ~= best_x or self._readout_key_y ~= best_y
    or self._readout_key_s ~= best_series or self._readout_key_i ~= best_index
    or self._readout_text == nil then
    self._readout_buf:reset()
    self._readout_buf:append_literal("x=")
    self._readout_buf:append_fixed(best_x, 2)
    self._readout_buf:append_literal(" y=")
    self._readout_buf:append_fixed(best_y, 2)
    local series = self.series[best_series]
    if series and type(series.name) == "string" and #series.name > 0 then
      self._readout_buf:append_byte(32)
      self._readout_buf:append_literal(series.name)
    end
    self._readout_text = self._readout_buf:get_string()
    self._readout_key_x = best_x
    self._readout_key_y = best_y
    self._readout_key_s = best_series
    self._readout_key_i = best_index
  end
  return true
end

function Chart:snap_cursor(x, y)
  local cx = x
  local cy = y
  if cx == nil then cx = self.cursor_x end
  if cy == nil then cy = self.cursor_y end
  self:_update_snap(cx, cy)
  return self.snapped_x, self.snapped_y, self.snapped_series, self.snapped_index
end

function Chart:mouse_to_data(mx, my)
  local pw, ph = self._plot_w, self._plot_h
  if pw <= 0 or ph <= 0 then return nil, nil end
  local px = tonumber(mx)
  local py = tonumber(my)
  if not finite(px) or not finite(py) then return nil, nil end
  local xmin, xmax = self.x_min, self.x_max
  local ymin, ymax = self.y_min, self.y_max
  local x = xmin + (px - self._plot_x) / (pw > 1 and (pw - 1) or 1) * (xmax - xmin)
  local y = ymax - (py - self._plot_y) / (ph > 1 and (ph - 1) or 1) * (ymax - ymin)
  return x, y
end

function Chart:set_title(title)
  self.title = title
  return self
end

function Chart:set_backend(mode)
  self.backend = mode or "auto"
  return self
end

function Chart:set_block(block)
  self.block = as_block(block)
  return self
end

function Chart:set_grid(enabled)
  self.show_grid = enabled ~= false
  return self
end

function Chart:set_legend(enabled)
  self.show_legend = enabled ~= false
  return self
end

function Chart:set_axes(enabled)
  self.show_axes = enabled ~= false
  return self
end

-- `steps` is the number of RGBA entries behind a raw LUT pointer, and is required
-- for one: render() returns nil and an error otherwise. Gradient objects and
-- cdata arrays carry their own length.
function Chart:set_colormap(name, steps)
  self.colormap = name or "viridis"
  self.colormap_steps = steps
  return self
end

function Chart:set_style(style)
  self.style = normalize_style(style)
  return self
end

function Chart:set_x_label(label)
  self.x_label = label
  return self
end

function Chart:set_y_label(label)
  self.y_label = label
  return self
end

function Chart:set_labels(x_label, y_label)
  self.x_label = x_label
  self.y_label = y_label
  return self
end

function Chart:set_x_bounds(min_v, max_v)
  if type(min_v) == "table" then
    local a, b = normalize_bounds(min_v, 0, 1)
    self.x_bounds[1], self.x_bounds[2] = a, b
    self.x_bounds.min, self.x_bounds.max = a, b
    self._x_explicit = true
  elseif min_v == nil and max_v == nil then
    self._x_explicit = false
  else
    local a, b = normalize_bounds({ min_v, max_v }, 0, 1)
    self.x_bounds[1], self.x_bounds[2] = a, b
    self.x_bounds.min, self.x_bounds.max = a, b
    self._x_explicit = true
  end
  return self
end

function Chart:set_y_bounds(min_v, max_v)
  if type(min_v) == "table" then
    local a, b = normalize_bounds(min_v, 0, 1)
    self.y_bounds[1], self.y_bounds[2] = a, b
    self.y_bounds.min, self.y_bounds.max = a, b
    self._y_explicit = true
  elseif min_v == nil and max_v == nil then
    self._y_explicit = false
  else
    local a, b = normalize_bounds({ min_v, max_v }, 0, 1)
    self.y_bounds[1], self.y_bounds[2] = a, b
    self.y_bounds.min, self.y_bounds.max = a, b
    self._y_explicit = true
  end
  return self
end

function Chart:set_bounds(x_bounds, y_bounds)
  if x_bounds ~= nil then self:set_x_bounds(x_bounds) end
  if y_bounds ~= nil then self:set_y_bounds(y_bounds) end
  return self
end

function Chart:set_series(series)
  self:mark_dirty()
  self.series = series or {}
  self.series_count = #self.series
  self._series_pool = {}
  for i = 1, self.series_count do
    local slot = self.series[i]
    if type(slot) == "table" then
      self._series_pool[i] = slot
      Series.adopt(slot)
    end
  end
  return self
end

function Chart:set_cursor(x_data, y_data)
  self.cursor_x = x_data
  self.cursor_y = y_data
  self._cursor_pixels = false
  return self
end

function Chart:clear_cursor()
  self.cursor_x = nil
  self.cursor_y = nil
  self._has_cursor = false
  self.snapped_x = nil
  self.snapped_y = nil
  self.snapped_series = nil
  self.snapped_index = nil
  self._readout_text = nil
  self._cursor_pixels = false
  return self
end

function Chart:crosshair(mouse)
  if type(mouse) ~= "table" or type(mouse.x) ~= "number"
    or type(mouse.y) ~= "number" then
    return self:clear_cursor()
  end
  if self._plot_w <= 0 or self._plot_h <= 0 then
    return self:clear_cursor()
  end
  local mx = finite(mouse.x)
  local my = finite(mouse.y)
  if not mx or not my then return self:clear_cursor() end
  local x0 = self._plot_x
  local y0 = self._plot_y
  local x1 = x0 + self._plot_w - 1
  local y1 = y0 + self._plot_h - 1
  if mx < x0 then mx = x0 elseif mx > x1 then mx = x1 end
  if my < y0 then my = y0 elseif my > y1 then my = y1 end
  return self:_set_pointer(mx, my)
end

-- Anchors the cursor to screen cell mx, my. render() derives cursor_x/cursor_y
-- from it again, so changing bounds cannot move it away from the pointer.
function Chart:_set_pointer(mx, my)
  local dx, dy = self:mouse_to_data(mx, my)
  if dx == nil or dy == nil then return self:clear_cursor() end
  self.cursor_x = dx
  self.cursor_y = dy
  self._cursor_mx = mx
  self._cursor_my = my
  self._cursor_pixels = true
  return self
end

Chart.grid = Chart.set_grid
Chart.legend = Chart.set_legend
Chart.axes = Chart.set_axes

-- Drawn as pixels, see chart/raster.lua.
local RASTER = { pixel = true, octant = true, sextant = true, halfblock = true }

local function resolve_backend(self, frame)
  local backend = self.backend or "auto"
  if backend == "auto" then
    local blit = frame.blitter
    if blit == nil and frame.caps then blit = frame.caps.blitter end
    if blit == nil and frame.caps and frame.caps.kgp then blit = "kgp" end
    if blit == nil then blit = "kgp" end
    if blit == "kgp" then
      backend = "pixel"
    elseif blit == "octant" then
      backend = "octant"
    elseif blit == "sextant" then
      backend = "sextant"
    elseif blit == "halfblock" then
      backend = "halfblock"
    elseif blit == "braille" then
      backend = "braille"
    elseif blit == "ascii" then
      backend = "ascii"
    else
      backend = "braille"
    end
  end
  if backend == "pixel" and not frame.image_manager then
    backend = "braille"
  end
  if backend ~= "pixel" and backend ~= "octant" and backend ~= "sextant" and backend ~= "halfblock"
    and backend ~= "braille" and backend ~= "ascii" then
    backend = "braille"
  end
  return backend
end

function Chart:render(frame, rect, state)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  for i = 1, self.series_count do
    local series = self.series[i]
    if kind_of(series) == Heatmap then
      local lut, lut_err = Heatmap.resolve_lut(self, series)
      if not lut then return nil, lut_err end
    end
  end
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

  local backend = resolve_backend(self, frame)
  local xmin, xmax, ymin, ymax = Axes.update_bounds(self)
  local margin_left, margin_bottom = 0, 0
  local top_margin = 0
  if type(self.title) == "string" and #self.title > 0 and ih >= 6 then
    top_margin = 1
  end
  if self.show_axes and iw >= 10 and ih >= 4 then
    margin_left = 5
    if type(self.y_label) == "string" and #self.y_label > 0 then
      local yw = Common.text_width(self.y_label) + 1
      if yw > margin_left then margin_left = yw end
      if margin_left > 14 then margin_left = 14 end
    end
    margin_bottom = 1
    if type(self.x_label) == "string" and #self.x_label > 0 and ih >= 5 then
      margin_bottom = 2
    end
    if margin_left > iw - 2 then margin_left = math.floor(iw / 2) end
  end
  local pw = iw - margin_left
  local ph = ih - margin_bottom - top_margin
  if pw < 1 then pw = iw; margin_left = 0 end
  if ph < 1 then
    ph = ih
    margin_bottom = 0
    top_margin = 0
  end
  local px0 = ix + margin_left
  local py0 = iy + top_margin
  self._plot_x, self._plot_y, self._plot_w, self._plot_h = px0, py0, pw, ph
  local pr = self._plot_rect
  pr.x, pr.y, pr.width, pr.height = px0, py0, pw, ph

  Axes.update_ticks(self, xmin, xmax, ymin, ymax, pw, ph)

  local cx, cy = self.cursor_x, self.cursor_y
  if self._cursor_pixels then
    local mx, my = self._cursor_mx, self._cursor_my
    if mx >= px0 and mx < px0 + pw and my >= py0 and my < py0 + ph then
      cx, cy = self:mouse_to_data(mx, my)
      self.cursor_x, self.cursor_y = cx, cy
    else
      -- A resize moved the plot away from the pointer.
      cx, cy = nil, nil
    end
  end
  if type(state) == "table" then
    if state.cursor_x ~= nil then cx = state.cursor_x end
    if state.cursor_y ~= nil then cy = state.cursor_y end
  end
  self:_update_snap(cx, cy)
  if self._has_cursor then
    -- Lines follow the cursor; snapping only feeds the readout. An axis without
    -- a cursor value falls back to the snapped point.
    self._line_x = clamp(finite(cx) or self.snapped_x, xmin, xmax)
    self._line_y = clamp(finite(cy) or self.snapped_y, ymin, ymax)
  end

  self._active_backend = backend
  local ok, err
  if RASTER[backend] then
    ok, err = Raster.render(self, frame, backend, xmin, xmax, ymin, ymax, pw, ph)
  else
    if self._raster and self._raster._kgp_image_id then
      self._raster:_release_kgp()
    end
    if backend == "braille" then
      ok = Braille.render(self, frame, xmin, xmax, ymin, ymax, pw, ph)
    else
      ok = Ascii.render(self, frame, xmin, xmax, ymin, ymax, pw, ph)
    end
  end
  if not ok then
    if RASTER[backend] then
      -- A failed raster blit should not leave the chart blank or break a frame.
      ok = Braille.render(self, frame, xmin, xmax, ymin, ymax, pw, ph)
      self._active_backend = "braille"
    elseif err then
      return nil, err
    else
      return false
    end
  end

  Labels.draw(self, buffer, xmin, xmax, ymin, ymax, pw, ph,
    margin_left, margin_bottom, backend == "ascii")
  if top_margin > 0 then
    local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
    local lw = Common.text_width(self.title)
    local tx = ix + math.floor((iw - lw) / 2)
    if tx < ix then tx = ix end
    Labels.text(buffer, tx, iy, self.title, iw,
      Colors.LABEL, base_bg, base_attrs)
  end

  if self._has_cursor and type(self._readout_text) == "string" and pw >= 6 and ph >= 1 then
    local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
    Labels.text(buffer, px0 + 1, py0, self._readout_text, pw - 2,
      Colors.CROSSHAIR, base_bg, base_attrs)
  end

  return true
end

Chart.render_stateful = Chart.render
Chart.render_widget = Chart.render

function Chart:close(manager)
  if type(manager) == "table" and manager.image_manager then
    manager = manager.image_manager
  end
  if self._raster then
    self._raster:close(manager)
  end
  return true
end

Chart.release = Chart.close

return Chart
