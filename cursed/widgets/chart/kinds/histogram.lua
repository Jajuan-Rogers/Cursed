-- A bar from the baseline to each sample.
local Pen = require("cursed.widgets.chart.ascii_pen")
local Colors = require("cursed.widgets.chart.colors")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local ascii_vline = Pen.vline
local clamp, finite = Scale.clamp, Scale.finite
local point_at = Series.point_at
local finite_count = Series.finite_count

local Histogram = { options = "color alpha baseline bar_width", includes_zero = true }

local MAX_VALUE = 1.7976931348623157e308

-- Counts how many values are in each of `bins` equal ranges. Returns the counts, and
-- where the first range starts and the last one ends.
function Histogram.bin(values, bins, opts)
  local n = finite_count(opts.count or opts.n)
  if n == nil then
    if type(values) == "table" then n = #values else n = 0 end
  elseif type(values) == "table" and n > #values then
    n = #values
  end
  local min_v = finite(opts.min)
  local max_v = finite(opts.max)
  if min_v == nil or max_v == nil then
    for i = 1, n do
      local v
      if type(values) == "cdata" then v = values[i - 1] else v = values[i] end
      v = finite(v)
      if v then
        if min_v == nil or v < min_v then min_v = v end
        if max_v == nil or v > max_v then max_v = v end
      end
    end
  end
  if min_v == nil then min_v = 0 end
  if max_v == nil then max_v = 1 end
  if max_v < min_v then min_v, max_v = max_v, min_v end
  if max_v == min_v then
    -- Far from 0, half of 1 is too little to make a difference.
    local pad = math.max(0.5, math.abs(min_v) * 1e-9)
    min_v = math.max(min_v - pad, -MAX_VALUE)
    max_v = math.min(max_v + pad, MAX_VALUE)
  end
  local counts = {}
  for i = 1, bins do counts[i] = 0 end
  -- The distance between two numbers can be larger than the largest number. Halves fit.
  local low, span, unit = min_v, max_v - min_v, 1
  if span > MAX_VALUE then low, span, unit = min_v / 2, max_v / 2 - min_v / 2, 0.5 end
  for i = 1, n do
    local v
    if type(values) == "cdata" then v = values[i - 1] else v = values[i] end
    v = finite(v)
    if v then
      local bi = math.floor((v * unit - low) / span * bins)
      if bi < 0 then bi = 0 elseif bi >= bins then bi = bins - 1 end
      counts[bi + 1] = counts[bi + 1] + 1
    end
  end
  return counts, min_v, max_v
end

function Histogram.raster(chart, raster, series, n)
  local by = (chart._raster_ymax - Series.baseline(chart, series)) * chart._raster_scale_y
  local base_i = math.floor(by + 0.5)
  local bar_w = finite(series.bar_width)
  if bar_w and bar_w > 0 then
    bar_w = bar_w * chart._raster_scale_x
  else
    bar_w = math.max(1, math.floor(chart._raster_rw / math.max(n, 1) * 0.75))
  end
  bar_w = clamp(math.floor(bar_w + 0.5), 1, 1e9)
  local map_x = chart._map_x
  local map_y = chart._map_y
  local r, g, b = chart._raster_cr, chart._raster_cg, chart._raster_cb
  local alpha = chart._raster_ca
  for i = 1, n do
    local px = map_x[i]
    local py = map_y[i]
    if px == px and py == py then
      local top = math.floor(py + 0.5)
      local bx = math.floor(px + 0.5) - math.floor(bar_w / 2)
      local y0 = top < base_i and top or base_i
      local hh = math.abs(top - base_i)
      if hh < 1 then hh = 1 end
      raster:rect(bx, y0, bar_w, hh, r, g, b, alpha, true)
    end
  end
end

function Histogram.braille(chart, ctx, series, xarr, yarr, data, n, color)
  local baseline = Series.baseline(chart, series)
  local fill_color = Colors.dimmed(color)
  local half_w = n > 1 and (chart.x_max - chart.x_min) / (n * 2.6) or 0
  for i = 1, n do
    local x, y = point_at(xarr, yarr, data, i)
    local fx, fy = finite(x), finite(y)
    if fx and fy then
      ctx:line(fx, baseline, fx, fy, fill_color)
      ctx:line(fx - half_w, fy, fx + half_w, fy, color)
    end
  end
end

function Histogram.ascii(chart, pen, _, n, fg, _, base_row)
  local map_x, map_y = chart._map_x, chart._map_y
  local pw = chart._plot_w
  local half_w = n > 1 and math.max(1, math.floor(pw / n * 0.4)) or 0
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then
      for cc = math.max(0, col - half_w), math.min(pw - 1, col + half_w) do
        ascii_vline(pen, cc, row, base_row, 35, fg)
      end
    end
  end
end

return Histogram
