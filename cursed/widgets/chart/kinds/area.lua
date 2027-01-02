-- A line, filled down or up to the baseline.
local Pen = require("cursed.widgets.chart.ascii_pen")
local Colors = require("cursed.widgets.chart.colors")
local Line = require("cursed.widgets.chart.kinds.line")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local ascii_line, ascii_put, ascii_vline = Pen.line, Pen.put, Pen.vline
local finite = Scale.finite
local point_at = Series.point_at
local GAP = Series.GAP

local Area = { options = "color alpha baseline", includes_zero = true }

function Area.raster(chart, raster, series, n)
  local by = (chart._raster_ymax - Series.baseline(chart, series)) * chart._raster_scale_y
  raster:area_fill(chart._map_x, chart._map_y, n, by,
    chart._raster_cr, chart._raster_cg, chart._raster_cb,
    math.floor(chart._raster_ca * 0.4 + 0.5))
  Line.raster(chart, raster, series, n)
end

function Area.braille(chart, ctx, series, xarr, yarr, data, n, color)
  local baseline = Series.baseline(chart, series)
  local fill_color = Colors.dimmed(color)
  local prev = false
  local px1, py1
  for i = 1, n do
    local x, y = point_at(xarr, yarr, data, i)
    local fx, fy = finite(x), finite(y)
    if fx and fy then
      ctx:line(fx, fy, fx, baseline, fill_color)
      if prev then ctx:line(px1, py1, fx, fy, color)
      else ctx:point(fx, fy, color) end
      px1, py1, prev = fx, fy, true
    else
      prev = false
    end
  end
end

function Area.ascii(chart, pen, _, n, fg, glyph, base_row)
  local map_x, map_y = chart._map_x, chart._map_y
  local prev_c, prev_r = GAP, GAP
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then
      ascii_vline(pen, col, row, base_row, 58, fg)
      if prev_c == prev_c then
        ascii_line(pen, prev_c, prev_r, col, row, glyph, fg)
      else
        ascii_put(pen, col, row, glyph, fg)
      end
    end
    prev_c, prev_r = col, row
  end
end

return Area
