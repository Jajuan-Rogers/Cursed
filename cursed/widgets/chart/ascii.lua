-- Draws charts with ASCII characters.
local Common = require("cursed.widgets.common")
local Pen = require("cursed.widgets.chart.ascii_pen")
local Colors = require("cursed.widgets.chart.colors")
local Kinds = require("cursed.widgets.chart.kinds")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local byte = string.byte
local finite = Scale.finite
local ascii_map, ascii_put, ascii_hline, ascii_vline = Pen.map, Pen.put, Pen.hline, Pen.vline
local series_xy_info, point_at = Series.xy_info, Series.point_at
local resolve_series_color = Colors.of_series
local kind_of = Kinds.of
local GAP = Series.GAP

-- * + o #, by the position of the series.
local GLYPHS = { 42, 43, 111, 35 }

local Ascii = {}

-- Fills _map_x/_map_y with 0-based plot columns and rows, or GAP.
local function map_points(self, xarr, yarr, data, n, xmin, ymin, pw, ph)
  local map_x, map_y = self._map_x, self._map_y
  local sx, sy = self._ascii_scale_x, self._ascii_scale_y
  for i = 1, n do
    local x, y = point_at(xarr, yarr, data, i)
    x, y = finite(x), finite(y)
    if x and y then
      map_x[i] = ascii_map(x, xmin, sx, pw)
      map_y[i] = ph - 1 - ascii_map(y, ymin, sy, ph)
    else
      map_x[i] = GAP
      map_y[i] = GAP
    end
  end
end

function Ascii.render(self, frame, xmin, xmax, ymin, ymax, pw, ph)
  local span_x = xmax - xmin
  local span_y = ymax - ymin
  local sx = pw > 1 and (pw - 1) / span_x or 0
  local sy = ph > 1 and (ph - 1) / span_y or 0
  self._ascii_scale_x, self._ascii_scale_y = sx, sy
  local _, base_bg, base_attrs = Common.style_parts(self.style)
  local pen = self._ascii_pen
  pen.buffer = frame.buffer
  pen.x0, pen.y0 = self._plot_x, self._plot_y
  pen.bg, pen.attrs = base_bg, base_attrs

  if self.show_grid then
    for i = 1, self._x_tick_count do
      local v = self._x_tick_vals[i]
      if v >= xmin and v <= xmax then
        local col = ascii_map(v, xmin, sx, pw)
        ascii_vline(pen, col, 0, ph - 1, 46, Colors.GRID)
      end
    end
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then
        local row = ph - 1 - ascii_map(v, ymin, sy, ph)
        ascii_hline(pen, 0, pw - 1, row, 46, Colors.GRID)
      end
    end
  end
  local axis_col, axis_row = nil, nil
  if self.show_axes and xmin <= 0 and xmax >= 0 then
    axis_col = ascii_map(0, xmin, sx, pw)
    ascii_vline(pen, axis_col, 0, ph - 1, 124, Colors.AXIS)
  end
  if self.show_axes and ymin <= 0 and ymax >= 0 then
    axis_row = ph - 1 - ascii_map(0, ymin, sy, ph)
    ascii_hline(pen, 0, pw - 1, axis_row, 45, Colors.AXIS)
  end
  if axis_col and axis_row then
    ascii_put(pen, axis_col, axis_row, 43, Colors.AXIS)
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local kind = kind_of(series)
    if kind.grid then
      kind.ascii(self, pen, series, nil, resolve_series_color(series, si))
    end
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local kind = kind_of(series)
    if not kind.grid then
      local xarr, yarr, data, n = series_xy_info(series)
      if n > 0 then
        local glyph = GLYPHS[(si - 1) % #GLYPHS + 1]
        if kind.glyphs then glyph = kind.glyphs[series.marker_kind] or glyph end
        local marker = series.marker
        if type(marker) == "string" and #marker > 0 then
          local mb = byte(marker, 1)
          if mb < 128 then glyph = mb end
        end
        local base_row = ph - 1 - ascii_map(Series.baseline(self, series), ymin, sy, ph)
        map_points(self, xarr, yarr, data, n, xmin, ymin, pw, ph)
        kind.ascii(self, pen, series, n, resolve_series_color(series, si), glyph, base_row)
      end
    end
  end

  if self._has_cursor then
    local col = ascii_map(self._line_x, xmin, sx, pw)
    local row = ph - 1 - ascii_map(self._line_y, ymin, sy, ph)
    ascii_vline(pen, col, 0, ph - 1, 124, Colors.CROSSHAIR)
    ascii_hline(pen, 0, pw - 1, row, 45, Colors.CROSSHAIR)
    ascii_put(pen, col, row, 43, Colors.CROSSHAIR)
  end
  pen.buffer = nil
  return true
end

return Ascii
