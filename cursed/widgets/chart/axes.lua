-- Works out the bounds and ticks of a chart from its series and size.
local Kinds = require("cursed.widgets.chart.kinds")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local finite, safe_range = Scale.finite, Scale.safe_range
local compute_ticks, tick_decimals = Scale.compute_ticks, Scale.tick_decimals
local series_xy_info, point_at = Series.xy_info, Series.point_at
local heatmap_info = Series.grid_info
local kind_of = Kinds.of

local TMP_TICKS = {}

local Axes = {}

function Axes.update_bounds(self)
  if self._x_explicit and self._y_explicit then
    local xmin, xmax = self.x_bounds[1], self.x_bounds[2]
    local ymin, ymax = self.y_bounds[1], self.y_bounds[2]
    xmin, xmax = safe_range(xmin, xmax)
    ymin, ymax = safe_range(ymin, ymax)
    self.x_min, self.x_max = xmin, xmax
    self.y_min, self.y_max = ymin, ymax
    self.x_bounds[1], self.x_bounds[2], self.x_bounds.min, self.x_bounds.max =
      xmin, xmax, xmin, xmax
    self.y_bounds[1], self.y_bounds[2], self.y_bounds.min, self.y_bounds.max =
      ymin, ymax, ymin, ymax
    return xmin, xmax, ymin, ymax
  end
  local xmin, xmax, ymin, ymax
  local have_x, have_y = false, false
  local include_zero_y = false
  local heat_cols, heat_rows = 0, 0

  for i = 1, self.series_count do
    local series = self.series[i]
    local kind = kind_of(series)
    if kind.grid then
      local _, cols, rows = heatmap_info(series)
      if cols > heat_cols then heat_cols = cols end
      if rows > heat_rows then heat_rows = rows end
    else
      if kind.includes_zero then include_zero_y = true end
      local xarr, yarr, data, n = series_xy_info(series)
      for j = 1, n do
        local x, y = point_at(xarr, yarr, data, j)
        local fx, fy = finite(x), finite(y)
        if fx and fy then
          if not have_x then
            xmin, xmax = fx, fx
            have_x = true
          else
            if fx < xmin then xmin = fx end
            if fx > xmax then xmax = fx end
          end
          if not have_y then
            ymin, ymax = fy, fy
            have_y = true
          else
            if fy < ymin then ymin = fy end
            if fy > ymax then ymax = fy end
          end
        end
      end
    end
  end

  if not have_x then
    xmin, xmax = 0, heat_cols > 0 and heat_cols or 1
  elseif xmin == xmax then
    local pad = xmin == 0 and 1 or math.abs(xmin) * 0.1
    xmin, xmax = xmin - pad, xmax + pad
  end
  if not have_y then
    ymin, ymax = 0, heat_rows > 0 and heat_rows or 1
  else
    if include_zero_y then
      if ymin > 0 then ymin = 0 end
      if ymax < 0 then ymax = 0 end
    end
    if ymin == ymax then
      local pad = ymin == 0 and 1 or math.abs(ymin) * 0.1
      ymin, ymax = ymin - pad, ymax + pad
    end
  end

  if self._x_explicit then
    xmin, xmax = self.x_bounds[1], self.x_bounds[2]
  end
  if self._y_explicit then
    ymin, ymax = self.y_bounds[1], self.y_bounds[2]
  end
  xmin, xmax = safe_range(xmin, xmax)
  ymin, ymax = safe_range(ymin, ymax)

  self.x_min, self.x_max = xmin, xmax
  self.y_min, self.y_max = ymin, ymax
  local xb, yb = self.x_bounds, self.y_bounds
  xb[1], xb[2], xb.min, xb.max = xmin, xmax, xmin, xmax
  yb[1], yb[2], yb.min, yb.max = ymin, ymax, ymin, ymax
  return xmin, xmax, ymin, ymax
end

function Axes.update_ticks(self, xmin, xmax, ymin, ymax, pw, ph)
  local tx = math.floor(pw / 6)
  if tx < 2 then tx = 2 elseif tx > 10 then tx = 10 end
  local ty = math.floor(ph / 2)
  if ty < 2 then ty = 2 elseif ty > 8 then ty = 8 end

  local count, step = compute_ticks(xmin, xmax, tx, TMP_TICKS)
  local decimals = tick_decimals(step)
  local vals = self._x_tick_vals
  local labels = self._x_tick_labels
  for i = 1, count do
    local v = TMP_TICKS[i]
    local old = vals[i]
    vals[i] = v
    if old == nil or old ~= v or decimals ~= self._x_tick_decimals
      or type(labels[i]) ~= "string" then
      self._fmt_buf:reset()
      self._fmt_buf:append_fixed(v, decimals)
      labels[i] = self._fmt_buf:get_string()
    end
  end
  self._x_tick_count = count
  self._x_tick_step = step
  self._x_tick_decimals = decimals

  count, step = compute_ticks(ymin, ymax, ty, TMP_TICKS)
  decimals = tick_decimals(step)
  vals = self._y_tick_vals
  labels = self._y_tick_labels
  for i = 1, count do
    local v = TMP_TICKS[i]
    local old = vals[i]
    vals[i] = v
    if old == nil or old ~= v or decimals ~= self._y_tick_decimals
      or type(labels[i]) ~= "string" then
      self._fmt_buf:reset()
      self._fmt_buf:append_fixed(v, decimals)
      labels[i] = self._fmt_buf:get_string()
    end
  end
  self._y_tick_count = count
  self._y_tick_step = step
  self._y_tick_decimals = decimals
end

return Axes
