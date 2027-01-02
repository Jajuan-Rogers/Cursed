-- Draws charts as braille dots.
local Colors = require("cursed.widgets.chart.colors")
local Kinds = require("cursed.widgets.chart.kinds")
local Series = require("cursed.widgets.chart.series")

local series_xy_info = Series.xy_info
local resolve_series_color = Colors.of_series
local kind_of = Kinds.of

local Braille = {}

-- Called by the canvas of the chart, through chart._braille_paint.
function Braille.paint(self, ctx)
  local xmin, xmax = self.x_min, self.x_max
  local ymin, ymax = self.y_min, self.y_max
  if self.show_grid then
    for i = 1, self._x_tick_count do
      local v = self._x_tick_vals[i]
      if v >= xmin and v <= xmax then ctx:line(v, ymin, v, ymax, Colors.GRID) end
    end
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then ctx:line(xmin, v, xmax, v, Colors.GRID) end
    end
  end
  if self.show_axes and xmin <= 0 and xmax >= 0 then
    ctx:line(0, ymin, 0, ymax, Colors.AXIS)
  end
  if self.show_axes and ymin <= 0 and ymax >= 0 then
    ctx:line(xmin, 0, xmax, 0, Colors.AXIS)
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local kind = kind_of(series)
    if kind.grid then kind.braille(self, ctx, series) end
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local kind = kind_of(series)
    if not kind.grid then
      local xarr, yarr, data, n = series_xy_info(series)
      if n > 0 then
        kind.braille(self, ctx, series, xarr, yarr, data, n,
          resolve_series_color(series, si))
      end
    end
  end

  if self._has_cursor then
    local lx, ly = self._line_x, self._line_y
    ctx:line(lx, ymin, lx, ymax, Colors.CROSSHAIR)
    ctx:line(xmin, ly, xmax, ly, Colors.CROSSHAIR)
    ctx:point(lx, ly, Colors.CROSSHAIR)
  end
end

function Braille.render(self, frame, xmin, xmax, ymin, ymax, pw, ph)
  local canvas = self._braille_canvas
  canvas._xmin, canvas._xmax = xmin, xmax
  canvas._ymin, canvas._ymax = ymin, ymax
  local xb, yb = canvas.x_bounds, canvas.y_bounds
  xb[1], xb[2] = xmin, xmax
  yb[1], yb[2] = ymin, ymax
  local pr = self._plot_rect
  pr.x, pr.y, pr.width, pr.height = self._plot_x, self._plot_y, pw, ph
  return canvas:render(frame, pr, self._braille_paint)
end

return Braille
