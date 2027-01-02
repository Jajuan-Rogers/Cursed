-- A marker at each sample.
local Pen = require("cursed.widgets.chart.ascii_pen")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local ascii_put = Pen.put
local finite = Scale.finite
local point_at = Series.point_at
local DEFAULT_MARKER = Series.DEFAULT_MARKER

local Scatter = {
  options = "color alpha marker size",
  -- * + x # o #, by marker.
  glyphs = { 42, 43, 120, 35, 111, 35 },
}

function Scatter.raster(chart, raster, series, n)
  local map_x = chart._map_x
  local map_y = chart._map_y
  local r, g, b = chart._raster_cr, chart._raster_cg, chart._raster_cb
  local alpha = chart._raster_ca
  local mk = series.marker_kind or DEFAULT_MARKER
  local size = math.floor(finite(series.point_radius) or 2)
  if size < 0 then size = 0 end
  if mk == 1 then
    for i = 1, n do
      local px = map_x[i]
      local py = map_y[i]
      if px == px and py == py then
        raster:pixel(px, py, r, g, b, alpha)
      end
    end
    return
  elseif mk == 5 then
    for i = 1, n do
      local px = map_x[i]
      local py = map_y[i]
      if px == px and py == py then
        raster:circle(px, py, size, r, g, b, alpha, true)
      end
    end
    return
  end
  for i = 1, n do
    local px = map_x[i]
    local py = map_y[i]
    if px == px and py == py then
      raster:marker(px, py, mk, size, r, g, b, alpha)
    end
  end
end

function Scatter.braille(chart, ctx, series, xarr, yarr, data, n, color)
  local mk = series.marker_kind or DEFAULT_MARKER
  local size = finite(series.point_radius)
  if size == nil then size = finite(series.size) end
  size = math.max(1, math.floor(size or 2))
  local rx = size * (chart.x_max - chart.x_min) / (math.max(1, chart._plot_w) * 2)
  local ry = size * (chart.y_max - chart.y_min) / (math.max(1, chart._plot_h) * 4)
  for i = 1, n do
    local x, y = point_at(xarr, yarr, data, i)
    local fx, fy = finite(x), finite(y)
    if fx and fy then
      if mk == 1 then
        ctx:point(fx, fy, color)
      elseif mk == 2 then
        ctx:line(fx - rx, fy, fx + rx, fy, color)
        ctx:line(fx, fy - ry, fx, fy + ry, color)
      elseif mk == 3 then
        ctx:line(fx - rx, fy - ry, fx + rx, fy + ry, color)
        ctx:line(fx - rx, fy + ry, fx + rx, fy - ry, color)
      elseif mk == 4 then
        ctx:line(fx - rx, fy, fx, fy - ry, color)
        ctx:line(fx, fy - ry, fx + rx, fy, color)
        ctx:line(fx + rx, fy, fx, fy + ry, color)
        ctx:line(fx, fy + ry, fx - rx, fy, color)
      elseif mk == 5 then
        ctx:circle(fx, fy, math.min(rx, ry), color)
      elseif mk == 6 then
        ctx:line(fx - rx, fy - ry, fx + rx, fy - ry, color)
        ctx:line(fx + rx, fy - ry, fx + rx, fy + ry, color)
        ctx:line(fx + rx, fy + ry, fx - rx, fy + ry, color)
        ctx:line(fx - rx, fy + ry, fx - rx, fy - ry, color)
      else
        ctx:point(fx, fy, color)
      end
    end
  end
end

function Scatter.ascii(chart, pen, _, n, fg, glyph)
  local map_x, map_y = chart._map_x, chart._map_y
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then ascii_put(pen, col, row, glyph, fg) end
  end
end

return Scatter
