-- Series of a chart: reading their samples, whatever form they have, and setting them up.
local Colors = require("cursed.widgets.chart.colors")
local Scale = require("cursed.widgets.chart.scale")

local finite = Scale.finite
local resolve_color_input = Colors.resolve

local Series = {}

local MARKER_KINDS = {
  dot = 1, cross = 2, x = 3, diamond = 4, circle = 5, square = 6,
}
local DEFAULT_MARKER_KIND = 5

Series.MARKERS = MARKER_KINDS
Series.DEFAULT_MARKER = DEFAULT_MARKER_KIND

-- Unplottable samples are stored as NaN, not nil: the arrays stay dense and
-- monomorphic, and consumers skip gaps with `v == v`.
Series.GAP = 0 / 0

local function series_xy_info(series)
  local xarr = series.x or series.xs
  local yarr = series.y or series.ys
  if type(yarr) ~= "table" and type(yarr) ~= "cdata"
    and type(series.values) == "table" and type(series.values[1]) == "number" then
    yarr = series.values
  end
  if type(yarr) == "table" or type(yarr) == "cdata" then
    local ny
    if type(yarr) == "table" then
      ny = #yarr
    else
      ny = tonumber(series.count or series.n) or 0
    end
    local nx = ny
    if type(xarr) == "table" then
      nx = #xarr
    elseif type(xarr) == "cdata" then
      nx = ny
    end
    if nx > ny then nx = ny end
    if nx < 0 then nx = 0 end
    if ny == 0 then return nil, nil, nil, 0 end
    return xarr, yarr, nil, nx
  end
  local data = series.points or series.data
  if type(data) == "cdata" then
    local n = tonumber(series.count or series.n) or 0
    if n > 0 then return nil, nil, data, n end
    return nil, nil, nil, 0
  end
  if type(data) == "table" and type(data[1]) ~= "table" or
    (type(data) == "table" and data[1] ~= nil) then
    local n = #data
    if n > 0 and type(data[1]) == "number" then
      return nil, nil, data, n
    elseif n > 0 and type(data[1]) == "table" then
      local first = data[1]
      if first.x ~= nil or first[1] ~= nil or first.y ~= nil then
        return nil, nil, data, n
      end
    end
  end
  return nil, nil, nil, 0
end

local function point_at(xarr, yarr, data, index)
  if yarr ~= nil then
    if type(yarr) == "cdata" then
      local off = index - 1
      local y = yarr[off]
      local x = index
      if xarr ~= nil then
        if type(xarr) == "cdata" then
          x = xarr[off]
        else
          x = xarr[index]
        end
      end
      return x, y
    end
    local y = yarr[index]
    local x = index
    if xarr ~= nil then
      if type(xarr) == "cdata" then
        x = xarr[index - 1]
      else
        x = xarr[index]
      end
    end
    return x, y
  end
  if type(data) == "cdata" then
    return index, data[index - 1]
  end
  local p = data[index]
  if type(p) == "number" then return index, p end
  if type(p) == "table" then
    local x = p.x
    if x == nil then x = p[1] end
    local y = p.y
    if y == nil then y = p[2] end
    if y == nil then y = p.value end
    return x, y
  end
  return nil, nil
end

local function heatmap_info(series)
  local matrix = series.matrix
  if type(matrix) ~= "table" then
    local d = series.data
    if type(d) == "table" and type(d[1]) == "table" then
      matrix = d
    end
  end
  if type(matrix) == "table" then
    local rows = #matrix
    if rows > 0 and type(matrix[1]) == "table" then
      local cols = #matrix[1]
      if cols > 0 then return matrix, cols, rows, true end
    end
  end
  local flat = series.values or series.heatmap
  if type(flat) ~= "table" and type(flat) ~= "cdata"
    and type(series.data) == "table" and type(series.data[1]) == "number" then
    flat = series.data
  end
  if type(flat) ~= "table" and type(flat) ~= "cdata"
    and type(series.data) == "cdata" then
    flat = series.data
  end
  if type(flat) == "table" or type(flat) == "cdata" then
    local cols = tonumber(series.cols or series.width)
    local rows = tonumber(series.rows or series.height)
    if not cols or cols < 1 then
      if type(flat) == "table" then
        cols = math.floor(math.sqrt(#flat))
        if cols < 1 then cols = 1 end
      else
        cols = 0
      end
    end
    if not rows or rows < 1 then
      if type(flat) == "table" then
        rows = math.ceil(#flat / cols)
      else
        rows = tonumber(series.count or series.n) or 0
        if cols > 0 and rows > 0 then rows = math.ceil(rows / cols) end
      end
    end
    if rows > 0 and cols > 0 then return flat, cols, rows, false end
  end
  return nil, 0, 0, false
end

local function heat_at(data, cols, rows, is_matrix, row, col)
  if row < 1 or row > rows or col < 1 or col > cols then return nil end
  if is_matrix then
    local r = data[row]
    if type(r) ~= "table" then return nil end
    return r[col]
  end
  local idx = (row - 1) * cols + col
  if type(data) == "cdata" then return data[idx - 1] end
  return data[idx]
end

-- The value that areas and bars start from.
local function baseline_of(chart, series)
  return finite(series.baseline) or finite(chart.baseline) or 0
end

local function finite_count(value)
  local n = tonumber(value)
  if n == nil or n ~= n or n == math.huge or n == -math.huge then return nil end
  n = math.floor(n)
  if n < 0 then n = 0 end
  return n
end

local function is_data_arg(value)
  if type(value) == "cdata" then return true end
  if type(value) ~= "table" then return false end
  if value[1] ~= nil then return type(value[1]) == "number" end
  return false
end

local function parse_xy_args(a, b, c)
  local xs, ys, opts
  if c ~= nil then
    if is_data_arg(b) then
      xs, ys, opts = a, b, c
    else
      ys, opts = a, type(b) == "table" and b or c
    end
  elseif is_data_arg(b) then
    xs, ys, opts = a, b, {}
  else
    ys = a
    opts = type(b) == "table" and b or {}
  end
  if type(opts) ~= "table" then opts = {} end
  local count = tonumber(opts.count or opts.n)
  if count == nil and type(ys) == "cdata" then count = 0 end
  return xs, ys, opts, count
end

local function reset_series_slot(series, plot_type)
  series.type = plot_type
  series.x = nil
  series.xs = nil
  series.y = nil
  series.ys = nil
  series.points = nil
  series.data = nil
  series.values = nil
  series.matrix = nil
  series.heatmap = nil
  series.count = nil
  series.n = nil
  series.width = nil
  series.height = nil
  series.cols = nil
  series.rows = nil
  series.color = nil
  series._color_resolved = nil
  series.name = nil
  series.label = nil
  series.alpha = nil
  series.marker = nil
  series.marker_kind = DEFAULT_MARKER_KIND
  series.point_radius = nil
  series.size = nil
  series.baseline = nil
  series.bar_width = nil
  series.style = nil
  series.colormap = nil
  series.colormap_steps = nil
  series.min = nil
  series.max = nil
  series.min_v = nil
  series.max_v = nil
  series.bins = nil
  series.bin_edges = nil
  return series
end

local function apply_series_opts(series, opts)
  opts = opts or {}
  series.name = opts.name or opts.label
  series.label = series.name
  series.color = opts.color or opts.fg
  if series.color ~= nil then
    series._color_resolved = resolve_color_input(series.color)
  end
  series.alpha = opts.alpha or opts.opacity
  series.baseline = opts.baseline
  series.bar_width = opts.bar_width
  series.style = opts.style
  series.marker = opts.marker
  local mk = opts.marker
  if type(mk) == "number" then
    series.marker_kind = math.floor(mk)
  elseif type(mk) == "string" then
    series.marker_kind = MARKER_KINDS[mk] or DEFAULT_MARKER_KIND
  else
    series.marker_kind = DEFAULT_MARKER_KIND
  end
  series.size = opts.size
  series.point_radius = opts.point_radius or opts.size
  series.colormap = opts.colormap
  series.colormap_steps = opts.colormap_steps
  series.min = opts.min
  series.max = opts.max
  series.min_v = opts.min
  series.max_v = opts.max
  if type(series.style) == "table" then
    series.style.fg = resolve_color_input(series.style.fg)
    series.style.bg = resolve_color_input(series.style.bg)
  end
  return series
end

-- Takes over a series table made by the caller.
local function adopt_slot(slot)
  if slot.color ~= nil and type(slot.color) == "string" then
    slot._color_resolved = resolve_color_input(slot.color)
    slot._color_source = slot.color
  end
  if slot.name == nil and slot.label ~= nil then slot.name = slot.label end
  if slot.marker_kind == nil and slot.marker ~= nil then
    local mk = slot.marker
    if type(mk) == "number" then
      slot.marker_kind = math.floor(mk)
    elseif type(mk) == "string" then
      slot.marker_kind = MARKER_KINDS[mk] or DEFAULT_MARKER_KIND
    end
  end
end

Series.xy_info = series_xy_info
Series.point_at = point_at
Series.grid_info = heatmap_info
Series.grid_at = heat_at
Series.baseline = baseline_of
Series.finite_count = finite_count
Series.parse_xy_args = parse_xy_args
Series.reset = reset_series_slot
Series.apply_opts = apply_series_opts
Series.adopt = adopt_slot

return Series
