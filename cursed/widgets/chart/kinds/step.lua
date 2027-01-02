-- Samples joined by horizontal, then vertical lines.
local Pen = require("cursed.widgets.chart.ascii_pen")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local ascii_line, ascii_put = Pen.line, Pen.put
local finite = Scale.finite
local point_at = Series.point_at
local GAP = Series.GAP

local Step = { options = "color alpha" }

function Step.raster(chart, raster, _, n)
  local map_x = chart._map_x
  local map_y = chart._map_y
  local r, g, b = chart._raster_cr, chart._raster_cg, chart._raster_cb
  local alpha = chart._raster_ca
  local prev = false
  local px1, py1
  for i = 1, n do
    local px = map_x[i]
    local py = map_y[i]
    if px == px and py == py then
      if prev then
        raster:aa_line_state(px1, py1, px, py1)
        raster:aa_line_state(px, py1, px, py)
      else
        raster:pixel(px, py, r, g, b, alpha)
        raster:pixel(px + 1, py, r, g, b, alpha)
        raster:pixel(px, py + 1, r, g, b, alpha)
        raster:pixel(px + 1, py + 1, r, g, b, alpha)
      end
      px1, py1 = px, py
      prev = true
    else
      prev = false
    end
  end
end

function Step.braille(_, ctx, _, xarr, yarr, data, n, color)
  local prev = false
  local px1, py1
  for i = 1, n do
    local x, y = point_at(xarr, yarr, data, i)
    local fx, fy = finite(x), finite(y)
    if fx and fy then
      if prev then
        ctx:line(px1, py1, fx, py1, color)
        ctx:line(fx, py1, fx, fy, color)
      else
        ctx:point(fx, fy, color)
      end
      px1, py1, prev = fx, fy, true
    else
      prev = false
    end
  end
end

function Step.ascii(chart, pen, _, n, fg, glyph)
  local map_x, map_y = chart._map_x, chart._map_y
  local prev_c, prev_r = GAP, GAP
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then
      if prev_c == prev_c then
        ascii_line(pen, prev_c, prev_r, col, prev_r, glyph, fg)
        ascii_line(pen, col, prev_r, col, row, glyph, fg)
      else
        ascii_put(pen, col, row, glyph, fg)
      end
    end
    prev_c, prev_r = col, row
  end
end

return Step
