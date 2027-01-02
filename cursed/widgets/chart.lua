local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift
local bxor, rol, tobit = bit.bxor, bit.rol, bit.tobit

local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")
local cell = require("cursed.core.cell")
local Markup = require("cursed.core.markup")
local OutBuf = require("cursed.core.outbuf")
local Canvas = require("cursed.widgets.canvas")
local RasterCanvas = require("cursed.media.raster_canvas")

local Color = cell.Color
local Style = cell.Style
local byte = string.byte

local MAX_TICKS = 32
local TMP_TICKS = {}

local function finite(value)
  if value == nil then return nil end
  local n = tonumber(value)
  if n == nil then return nil end
  if n ~= n or n == math.huge or n == -math.huge then return nil end
  return n
end

local function clamp(value, lo, hi)
  if value < lo then return lo end
  if value > hi then return hi end
  return value
end

local function nice_step(range, target)
  local r = finite(range)
  if not r or r <= 0 then return 1 end
  local t = finite(target) or 5
  if t < 1 then t = 1 end
  local raw = r / t
  if raw <= 0 then return 1 end
  local exp = math.floor(math.log(raw) / math.log(10))
  local base = 10 ^ exp
  if base <= 0 or base == math.huge then return raw end
  local fraction = raw / base
  local nice
  if fraction <= 1 then
    nice = 1
  elseif fraction <= 2 then
    nice = 2
  elseif fraction <= 5 then
    nice = 5
  else
    nice = 10
  end
  return nice * base
end

local function compute_ticks(min_v, max_v, target, out)
  if not finite(min_v) or not finite(max_v) then return 0, 1 end
  if min_v > max_v then min_v, max_v = max_v, min_v end
  if min_v == max_v then max_v = min_v + 1 end
  local want = finite(target) or 5
  want = math.floor(want)
  if want < 2 then want = 2 elseif want > 24 then want = 24 end
  local step = nice_step(max_v - min_v, want)
  if not finite(step) or step <= 0 then return 0, 1 end
  local first = math.ceil(min_v / step - 1e-10) * step
  local count = 0
  local v = first
  local limit = max_v + step * 1e-9
  while v <= limit and count < MAX_TICKS do
    count = count + 1
    out[count] = v
    v = v + step
  end
  return count, step
end

local function tick_decimals(step)
  local decimals = 0
  if step > 0 and step < 1 then
    local s = step
    while s < 0.999999 and decimals < 6 do
      s = s * 10
      decimals = decimals + 1
    end
  end
  return decimals
end

local COLORMAPS = RasterCanvas.colormaps

local function resolve_colormap_lut(self, series)
  local spec, steps = series.colormap, series.colormap_steps
  if spec == nil then spec, steps = self.colormap, self.colormap_steps end
  local lut, count = RasterCanvas.resolve_lut(spec, steps)
  if not lut then return nil, count end
  return ffi.cast("const uint8_t *", lut), count
end

-- Maps v into 0..count-1. Halving keeps the subtraction finite when the value
-- range itself exceeds the double range (e.g. -1e308..1e308).
local function heat_index(v, min_v, max_v, count)
  local norm = (v * 0.5 - min_v * 0.5) / (max_v * 0.5 - min_v * 0.5)
  if not (norm > 0) then return 0 end
  if norm > 1 then norm = 1 end
  return math.floor(norm * (count - 1) + 0.5)
end

local MARKER_KINDS = {
  dot = 1, cross = 2, x = 3, diamond = 4, circle = 5, square = 6,
}
local MARKER_NAMES = { "dot", "cross", "x", "diamond", "circle", "square" }
local DEFAULT_MARKER_KIND = 5
local COLOR_SPANS = {}

local function resolve_color_input(color)
  if color == nil then return nil end
  if type(color) == "number" then return color end
  if type(color) == "string" and #color > 0 then
    local b0 = byte(color, 1)
    if b0 == 35 then
      local hex = string.sub(color, 2)
      if #hex == 3 then
        local r = tonumber(string.sub(hex, 1, 1), 16)
        local g = tonumber(string.sub(hex, 2, 2), 16)
        local b = tonumber(string.sub(hex, 3, 3), 16)
        if r and g and b then
          return Color.rgb(r * 17, g * 17, b * 17)
        end
      elseif #hex == 6 then
        local r = tonumber(string.sub(hex, 1, 2), 16)
        local g = tonumber(string.sub(hex, 3, 4), 16)
        local b = tonumber(string.sub(hex, 5, 6), 16)
        if r and g and b then return Color.rgb(r, g, b) end
      end
    end
    local numeric = tonumber(color)
    if numeric then return numeric end
    local palette = cell.palette
    if palette then
      local packed = palette.lookup(color)
      if packed and packed ~= 0 then return packed end
    end
    if Markup then
      local n = Markup.parse(color, COLOR_SPANS)
      if n > 0 and COLOR_SPANS[1].fg ~= 0 then return COLOR_SPANS[1].fg end
    end
  end
  return nil
end

local CHAR_STRINGS = {}
for i = 0, 127 do CHAR_STRINGS[i] = string.char(i) end

local DEFAULT_SERIES_COLORS = {
  Color.rgb(80, 220, 255),
  Color.rgb(255, 170, 80),
  Color.rgb(120, 240, 140),
  Color.rgb(255, 105, 180),
  Color.rgb(255, 215, 0),
  Color.rgb(180, 130, 255),
  Color.rgb(255, 99, 71),
  Color.rgb(0, 191, 255),
}

local GRID_COLOR = Color.rgb(56, 62, 74)
local AXIS_COLOR = Color.rgb(110, 120, 136)
local CROSSHAIR_COLOR = Color.rgb(255, 255, 255)
local LABEL_COLOR = Color.rgb(190, 200, 214)
local LEGEND_BG = Color.rgb(18, 22, 30)

local function packed_rgb(color)
  if band(color, Color.FLAG_RGB) ~= 0 then
    return band(rshift(color, 16), 0xFF), band(rshift(color, 8), 0xFF),
      band(color, 0xFF)
  end
  if band(color, Color.FLAG_256) ~= 0 then
    local idx = band(color, 0xFF)
    if idx < 16 then return Color.ansi16_rgb(idx) end
    return Color.ansi256_rgb(idx)
  end
  return 200, 200, 200
end

local function resolve_series_color(series, index)
  local source = series.color
  if source == nil and series.style then
    if type(series.style) == "table" then source = series.style.fg end
  end
  local color = series._color_resolved
  if color == nil or series._color_source ~= source then
    if type(source) == "number" then
      color = source
    elseif type(source) == "string" then
      color = resolve_color_input(source)
    else
      color = nil
    end
    series._color_resolved = color
    series._color_source = source
  end
  if type(color) ~= "number" or color == 0 then
    color = DEFAULT_SERIES_COLORS[(index - 1) % #DEFAULT_SERIES_COLORS + 1]
  end
  return color
end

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

local function normalize_style(style)
  if type(style) ~= "table" then return style end
  local fg = resolve_color_input(style.fg)
  local bg = resolve_color_input(style.bg)
  if fg == style.fg and bg == style.bg then return style end
  return { fg = fg, bg = bg, attrs = style.attrs }
end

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

local function normalize_bounds(bounds, default_min, default_max)
  if type(bounds) == "table" then
    local a = finite(bounds.min or bounds[1])
    local b = finite(bounds.max or bounds[2])
    if a and b then
      if a > b then a, b = b, a end
      if a == b then
        local pad = a == 0 and 1 or math.abs(a) * 0.1
        a, b = a - pad, b + pad
      end
      return a, b, true
    end
  end
  return default_min, default_max, false
end

-- A quarter of DBL_MAX: spans between clamped bounds, and offsets from them to
-- samples of similar magnitude, stay finite.
local BOUND_LIMIT = 4e307

local function safe_range(lo, hi)
  lo = clamp(lo, -BOUND_LIMIT, BOUND_LIMIT)
  hi = clamp(hi, -BOUND_LIMIT, BOUND_LIMIT)
  if not (hi > lo) then hi = lo + math.max(1, math.abs(lo) * 0.1) end
  return lo, hi
end

local function map_pixel(v, min_v, scale, size)
  local px = (v - min_v) * scale
  if px ~= px then return 0 end
  return px
end

local function ascii_map(v, min_v, scale, size)
  local idx = math.floor((v - min_v) * scale + 0.5)
  if idx ~= idx then return 0 end
  if idx < 0 then idx = 0 elseif idx >= size then idx = size - 1 end
  return idx
end

local function draw_buffer_text(buffer, x, y, text, max_w, fg, bg, attrs)
  if type(text) ~= "string" or #text == 0 then return false end
  local xi = math.floor(tonumber(x) or 0)
  local yi = math.floor(tonumber(y) or 0)
  local w = math.floor(tonumber(max_w) or 0)
  if xi < 1 then
    w = w + xi - 1
    xi = 1
  end
  if yi < 1 or yi > buffer.height or w <= 0 or xi > buffer.width then
    return false
  end
  if xi + w - 1 > buffer.width then w = buffer.width - xi + 1 end
  if w <= 0 then return false end
  buffer:set_string(xi, yi, text, fg, bg, attrs, w)
  return true
end

-- `pen` holds the target buffer, plot origin and base style. Coordinates are
-- 0-based plot cells. Passing one object instead of its fields keeps the number
-- of live values in the per-sample loops low enough for LuaJIT to compile them.
local function ascii_put(pen, col, row, ascii_byte, fg)
  local buffer = pen.buffer
  local x = pen.x0 + col
  local y = pen.y0 + row
  if x < 1 or y < 1 or x > buffer.width or y > buffer.height then return end
  buffer:set_cell(x, y, CHAR_STRINGS[ascii_byte], fg, pen.bg, pen.attrs, 1)
end

-- These three draw runs of one or two cells without the loop, which LuaJIT would
-- blacklist: see aa_line_loop in raster_canvas.lua.
local function ascii_hline(pen, c0, c1, row, ascii_byte, fg)
  if c1 - c0 < 2 then
    if c1 >= c0 then ascii_put(pen, c0, row, ascii_byte, fg) end
    if c1 > c0 then ascii_put(pen, c1, row, ascii_byte, fg) end
    return
  end
  for col = c0, c1 do ascii_put(pen, col, row, ascii_byte, fg) end
end

local function ascii_vline(pen, col, r0, r1, ascii_byte, fg)
  if r0 > r1 then r0, r1 = r1, r0 end
  if r1 - r0 < 2 then
    ascii_put(pen, col, r0, ascii_byte, fg)
    if r1 > r0 then ascii_put(pen, col, r1, ascii_byte, fg) end
    return
  end
  for row = r0, r1 do ascii_put(pen, col, row, ascii_byte, fg) end
end

local function ascii_line(pen, x, y, x1, y1, ascii_byte, fg)
  local dx = math.abs(x1 - x)
  local sx = x < x1 and 1 or -1
  local dy = -math.abs(y1 - y)
  local sy = y < y1 and 1 or -1
  local err = dx + dy
  if dx < 2 and dy > -2 then
    ascii_put(pen, x, y, ascii_byte, fg)
    if dx > 0 or dy < 0 then ascii_put(pen, x1, y1, ascii_byte, fg) end
    return
  end
  for _ = 1, dx - dy + 1 do
    ascii_put(pen, x, y, ascii_byte, fg)
    if x == x1 and y == y1 then break end
    local e2 = 2 * err
    if e2 >= dy then
      err = err + dy
      x = x + sx
    end
    if e2 <= dx then
      err = err + dx
      y = y + sy
    end
  end
end

local Chart = {}
Chart.__index = Chart

Chart.colormaps = COLORMAPS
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
  end

  self._braille_paint = function(ctx)
    self:_paint_braille(ctx)
  end
  return self
end

Chart.Plot = Chart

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

-- Forces pixel, sextant and halfblock charts to be rasterized (and re-uploaded)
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
  reset_series_slot(series, plot_type)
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
  if bins ~= nil then
    bins = math.floor(bins)
    if bins < 1 then bins = 1 end
    if bins > 1024 then bins = 1024 end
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
    if max_v <= min_v then
      min_v = min_v - 0.5
      max_v = max_v + 0.5
    end
    local counts = {}
    for i = 1, bins do counts[i] = 0 end
    local span = max_v - min_v
    for i = 1, n do
      local v
      if type(values) == "cdata" then v = values[i - 1] else v = values[i] end
      v = finite(v)
      if v then
        local bi = math.floor((v - min_v) / span * bins)
        if bi < 0 then bi = 0 elseif bi >= bins then bi = bins - 1 end
        counts[bi + 1] = counts[bi + 1] + 1
      end
    end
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
  if type(grid) == "table" and type(grid[1]) == "table" then
    series.matrix = grid
    series.data = grid
    local rows = #grid
    local cols = rows > 0 and #grid[1] or 0
    series.rows = tonumber(opts.rows) or rows
    series.height = series.rows
    series.cols = tonumber(opts.cols or opts.width) or cols
    series.width = series.cols
  elseif type(grid) == "table" or type(grid) == "cdata" then
    series.values = grid
    series.data = grid
    local cols = tonumber(opts.cols or opts.width)
    local rows = tonumber(opts.rows or opts.height)
    series.cols = cols
    series.width = cols
    series.rows = rows
    series.height = rows
    if type(grid) == "table" then
      series.count = #grid
    else
      series.count = tonumber(opts.count or opts.n)
        or ((cols and rows) and cols * rows)
    end
    series.n = series.count
  end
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
  if series.type == "heatmap" then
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

function Chart:_compute_bounds()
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
    local st = series.type or "line"
    if st == "heatmap" then
      local _, cols, rows = heatmap_info(series)
      if cols > heat_cols then heat_cols = cols end
      if rows > heat_rows then heat_rows = rows end
    else
      if st == "histogram" or st == "area" then include_zero_y = true end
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

function Chart:_update_ticks(xmin, xmax, ymin, ymax, pw, ph)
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
    local st = series.type or "line"
    if st ~= "heatmap" then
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

local function resolve_backend(self, frame)
  local backend = self.backend or "auto"
  if backend == "auto" then
    local blit = frame.blitter
    if blit == nil and frame.caps then blit = frame.caps.blitter end
    if blit == nil and frame.caps and frame.caps.kgp then blit = "kgp" end
    if blit == nil then blit = "kgp" end
    if blit == "kgp" then
      backend = "pixel"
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
  if backend ~= "pixel" and backend ~= "sextant" and backend ~= "halfblock"
    and backend ~= "braille" and backend ~= "ascii" then
    backend = "braille"
  end
  return backend
end

local function draw_heatmap_raster(self, series, raster, rw, rh, x0, y0)
  local data, cols, rows, is_matrix = heatmap_info(series)
  if not data or cols <= 0 or rows <= 0 then return end
  local rwidth = raster.width
  local rheight = raster.height
  if rwidth <= 0 or rheight <= 0 then return end
  local min_v = finite(series.min_v or series.min)
  local max_v = finite(series.max_v or series.max)
  if min_v == nil or max_v == nil then
    min_v, max_v = math.huge, -math.huge
    local have = false
    for r = 1, rows do
      for c = 1, cols do
        local v = heat_at(data, cols, rows, is_matrix, r, c)
        if type(v) ~= "number" then v = tonumber(v) end
        if v and v == v and v ~= math.huge and v ~= -math.huge then
          have = true
          if v < min_v then min_v = v end
          if v > max_v then max_v = v end
        end
      end
    end
    if not have then return end
  end
  if min_v == max_v then max_v = min_v + 1 end
  local lp, lut_count = resolve_colormap_lut(self, series)
  local u32 = raster.u32
  local drew = false
  for r = 1, rows do
    local ry0 = y0 + math.floor((r - 1) * rh / rows)
    local ry1 = y0 + math.floor(r * rh / rows) - 1
    if ry1 < ry0 then ry1 = ry0 end
    if ry0 < 0 then ry0 = 0 end
    if ry1 >= rheight then ry1 = rheight - 1 end
    if ry0 <= ry1 then
      for c = 1, cols do
        local v = heat_at(data, cols, rows, is_matrix, r, c)
        if type(v) ~= "number" then v = tonumber(v) end
        if v and v == v and v ~= math.huge and v ~= -math.huge then
          local tx0 = x0 + math.floor((c - 1) * rw / cols)
          local tx1 = x0 + math.floor(c * rw / cols) - 1
          if tx1 < tx0 then tx1 = tx0 end
          if tx0 < 0 then tx0 = 0 end
          if tx1 >= rwidth then tx1 = rwidth - 1 end
          if tx0 <= tx1 then
            local off = heat_index(v, min_v, max_v, lut_count) * 4
            local word = bor(lp[off], lshift(lp[off + 1], 8),
              lshift(lp[off + 2], 16), lshift(lp[off + 3], 24))
            for row = ry0, ry1 do
              local base = row * rwidth
              for col = tx0, tx1 do
                u32[base + col] = word
              end
            end
            drew = true
          end
        end
      end
    end
  end
  if drew then raster._dirty = true end
end

-- Unplottable samples are stored as NaN, not nil: the arrays stay dense and
-- monomorphic, and consumers skip gaps with `v == v`.
local GAP = 0 / 0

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

local function raster_draw_line_points(self, n)
  local raster = self._raster
  local map_x = self._map_x
  local map_y = self._map_y
  local r, g, b = self._raster_cr, self._raster_cg, self._raster_cb
  local alpha = self._raster_ca
  local prev = false
  local px1, py1
  for i = 1, n do
    local px = map_x[i]
    local py = map_y[i]
    if px == px and py == py then
      if prev then
        raster:aa_line_state(px1, py1, px, py)
      else
        raster:pixel(px, py, r, g, b, alpha)
      end
      px1, py1 = px, py
      prev = true
    else
      prev = false
    end
  end
end

local function raster_draw_step_points(self, n)
  local raster = self._raster
  local map_x = self._map_x
  local map_y = self._map_y
  local r, g, b = self._raster_cr, self._raster_cg, self._raster_cb
  local alpha = self._raster_ca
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

local function raster_draw_scatter_points(self, n, radius, marker_kind)
  local raster = self._raster
  local map_x = self._map_x
  local map_y = self._map_y
  local r, g, b = self._raster_cr, self._raster_cg, self._raster_cb
  local alpha = self._raster_ca
  local mk = marker_kind or DEFAULT_MARKER_KIND
  local size = math.floor(radius or 2)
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

local function raster_draw_hist_points(self, n, base_i, bar_w)
  local raster = self._raster
  local map_x = self._map_x
  local map_y = self._map_y
  local r, g, b = self._raster_cr, self._raster_cg, self._raster_cb
  local alpha = self._raster_ca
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
local function update_raster_signature(self, backend, rw, rh, xmin, xmax, ymin, ymax, pw, ph)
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
    if st == "heatmap" then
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
        local gx = map_pixel(v, xmin, scale_x, rw)
        raster:line(gx, 0, gx, rh - 1, 56, 62, 74, 255)
      end
    end
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then
        local gy = rh - 1 - map_pixel(v, ymin, scale_y, rh)
        raster:line(0, gy, rw - 1, gy, 56, 62, 74, 255)
      end
    end
  end
  if self.show_axes and xmin <= 0 and xmax >= 0 then
    local ax = map_pixel(0, xmin, scale_x, rw)
    raster:line(ax, 0, ax, rh - 1, 110, 120, 136, 255)
  end
  if self.show_axes and ymin <= 0 and ymax >= 0 then
    local ay = rh - 1 - map_pixel(0, ymin, scale_y, rh)
    raster:line(0, ay, rw - 1, ay, 110, 120, 136, 255)
  end

  -- Heatmaps are a background: all of them go down before any other series.
  for si = 1, self.series_count do
    local series = self.series[si]
    if series.type == "heatmap" then
      draw_heatmap_raster(self, series, raster, rw, rh, 0, 0)
    end
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local st = series.type or "line"
    if st ~= "heatmap" then
      local xarr, yarr, data, n = series_xy_info(series)
      if n > 0 then
        map_series_points(self, xarr, yarr, data, n)
        local color = resolve_series_color(series, si)
        local r, g, b = packed_rgb(color)
        local alpha = clamp(math.floor(finite(series.alpha) or 255), 0, 255)
        self._raster_cr, self._raster_cg, self._raster_cb = r, g, b
        self._raster_ca = alpha
        raster._wu_r, raster._wu_g, raster._wu_b = r, g, b
        raster._wu_alpha = alpha
        if st == "line" then
          raster_draw_line_points(self, n)
        elseif st == "area" then
          local baseline = finite(series.baseline)
          if not baseline then baseline = finite(self.baseline) or 0 end
          local by = (ymax - baseline) * scale_y
          raster:area_fill(self._map_x, self._map_y, n, by, r, g, b,
            math.floor(alpha * 0.4 + 0.5))
          raster_draw_line_points(self, n)
        elseif st == "step" then
          raster_draw_step_points(self, n)
        elseif st == "scatter" then
          raster_draw_scatter_points(self, n, finite(series.point_radius) or 2,
            series.marker_kind)
        elseif st == "histogram" then
          local baseline = finite(series.baseline)
          if not baseline then baseline = finite(self.baseline) or 0 end
          local by = (ymax - baseline) * scale_y
          local bar_w = finite(series.bar_width)
          if bar_w and bar_w > 0 then
            bar_w = bar_w * scale_x
          else
            bar_w = math.max(1, math.floor(rw / math.max(n, 1) * 0.75))
          end
          bar_w = clamp(math.floor(bar_w + 0.5), 1, 1e9)
          raster_draw_hist_points(self, n, math.floor(by + 0.5), bar_w)
        end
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

local function render_raster_backend(self, frame, backend, xmin, xmax, ymin, ymax, pw, ph)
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
  update_raster_signature(self, backend, rw, rh, xmin, xmax, ymin, ymax, pw, ph)
  if not self._raster_valid then
    draw_raster(self, raster, xmin, xmax, ymin, ymax, rw, rh)
    self._raster_valid = true
  end

  local pr = self._plot_rect
  pr.x, pr.y, pr.width, pr.height = self._plot_x, self._plot_y, pw, ph
  local bopts = self._blit_opts
  bopts.blitter = backend == "pixel" and "kgp" or backend
  bopts.z = self.z
  return raster:blit_to_frame(frame, pr, bopts)
end

local function paint_heatmap_braille(self, series, ctx, xmin, xmax, ymin, ymax)
  local data, cols, rows, is_matrix = heatmap_info(series)
  if not data or cols <= 0 or rows <= 0 then return end
  local min_v = finite(series.min_v or series.min)
  local max_v = finite(series.max_v or series.max)
  if min_v == nil or max_v == nil then
    min_v, max_v = math.huge, -math.huge
    local have = false
    for r = 1, rows do
      for c = 1, cols do
        local v = finite(heat_at(data, cols, rows, is_matrix, r, c))
        if v then
          have = true
          if v < min_v then min_v = v end
          if v > max_v then max_v = v end
        end
      end
    end
    if not have then return end
  end
  if min_v == max_v then max_v = min_v + 1 end
  local lp, lut_count = resolve_colormap_lut(self, series)
  for r = 1, rows do
    for c = 1, cols do
      local v = finite(heat_at(data, cols, rows, is_matrix, r, c))
      if v then
        local off = heat_index(v, min_v, max_v, lut_count) * 4
        local cr = tonumber(lp[off]) or 0
        local cg = tonumber(lp[off + 1]) or 0
        local cb = tonumber(lp[off + 2]) or 0
        local cx = xmin + (c - 0.5) / cols * (xmax - xmin)
        local cy = ymax - (r - 0.5) / rows * (ymax - ymin)
        ctx:point(cx, cy, Color.rgb(cr, cg, cb))
      end
    end
  end
end

function Chart:_paint_braille(ctx)
  local xmin, xmax = self.x_min, self.x_max
  local ymin, ymax = self.y_min, self.y_max
  if self.show_grid then
    for i = 1, self._x_tick_count do
      local v = self._x_tick_vals[i]
      if v >= xmin and v <= xmax then ctx:line(v, ymin, v, ymax, GRID_COLOR) end
    end
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then ctx:line(xmin, v, xmax, v, GRID_COLOR) end
    end
  end
  if self.show_axes and xmin <= 0 and xmax >= 0 then
    ctx:line(0, ymin, 0, ymax, AXIS_COLOR)
  end
  if self.show_axes and ymin <= 0 and ymax >= 0 then
    ctx:line(xmin, 0, xmax, 0, AXIS_COLOR)
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    if series.type == "heatmap" then
      paint_heatmap_braille(self, series, ctx, xmin, xmax, ymin, ymax)
    end
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local st = series.type or "line"
    if st ~= "heatmap" then
      local xarr, yarr, data, n = series_xy_info(series)
      if n > 0 then
        local color = resolve_series_color(series, si)
        local baseline = finite(series.baseline)
        if not baseline then baseline = finite(self.baseline) or 0 end
        local cr, cg, cb = packed_rgb(color)
        local fill_color = Color.rgb(
          math.floor(cr * 0.45 + 0.5),
          math.floor(cg * 0.45 + 0.5),
          math.floor(cb * 0.45 + 0.5)
        )
        local prev = false
        local px1, py1
        local half_w = n > 1 and (xmax - xmin) / (n * 2.6) or 0
        for i = 1, n do
          local x, y = point_at(xarr, yarr, data, i)
          local fx, fy = finite(x), finite(y)
          if fx and fy then
            if st == "line" or st == "area" then
              if st == "area" then
                ctx:line(fx, fy, fx, baseline, fill_color)
              end
              if prev then ctx:line(px1, py1, fx, fy, color)
              else ctx:point(fx, fy, color) end
              px1, py1, prev = fx, fy, true
            elseif st == "step" then
              if prev then
                ctx:line(px1, py1, fx, py1, color)
                ctx:line(fx, py1, fx, fy, color)
              else
                ctx:point(fx, fy, color)
              end
              px1, py1, prev = fx, fy, true
            elseif st == "scatter" then
              local mk = series.marker_kind or DEFAULT_MARKER_KIND
              local size = finite(series.point_radius)
              if size == nil then size = finite(series.size) end
              size = math.max(1, math.floor(size or 2))
              local xspan = xmax - xmin
              local yspan = ymax - ymin
              local pw_chars = math.max(1, self._plot_w)
              local ph_chars = math.max(1, self._plot_h)
              local rx = size * xspan / (pw_chars * 2)
              local ry = size * yspan / (ph_chars * 4)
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
            elseif st == "histogram" then
              ctx:line(fx, baseline, fx, fy, fill_color)
              ctx:line(fx - half_w, fy, fx + half_w, fy, color)
            else
              ctx:point(fx, fy, color)
            end
          else
            prev = false
          end
        end
      end
    end
  end

  if self._has_cursor then
    local lx, ly = self._line_x, self._line_y
    ctx:line(lx, ymin, lx, ymax, CROSSHAIR_COLOR)
    ctx:line(xmin, ly, xmax, ly, CROSSHAIR_COLOR)
    ctx:point(lx, ly, CROSSHAIR_COLOR)
  end
end

local ASCII_RAMP = " .:-=+*#%@"
local ASCII_MARKERS = { 42, 43, 111, 35 }

local function render_braille_backend(self, frame, xmin, xmax, ymin, ymax, pw, ph)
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

-- Fills _map_x/_map_y with 0-based plot columns and rows, or GAP.
local function map_ascii_points(self, xarr, yarr, data, n, xmin, ymin, pw, ph)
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

local function ascii_draw_points(self, pen, n, ascii_byte, fg)
  local map_x, map_y = self._map_x, self._map_y
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then ascii_put(pen, col, row, ascii_byte, fg) end
  end
end

local function ascii_draw_path(self, pen, n, ascii_byte, fg)
  local map_x, map_y = self._map_x, self._map_y
  local prev_c, prev_r = GAP, GAP
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then
      if prev_c == prev_c then
        ascii_line(pen, prev_c, prev_r, col, row, ascii_byte, fg)
      else
        ascii_put(pen, col, row, ascii_byte, fg)
      end
    end
    prev_c, prev_r = col, row
  end
end

local function ascii_draw_area(self, pen, n, ascii_byte, fg, base_row)
  local map_x, map_y = self._map_x, self._map_y
  local prev_c, prev_r = GAP, GAP
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then
      ascii_vline(pen, col, row, base_row, 58, fg)
      if prev_c == prev_c then
        ascii_line(pen, prev_c, prev_r, col, row, ascii_byte, fg)
      else
        ascii_put(pen, col, row, ascii_byte, fg)
      end
    end
    prev_c, prev_r = col, row
  end
end

local function ascii_draw_steps(self, pen, n, ascii_byte, fg)
  local map_x, map_y = self._map_x, self._map_y
  local prev_c, prev_r = GAP, GAP
  for i = 1, n do
    local col, row = map_x[i], map_y[i]
    if col == col then
      if prev_c == prev_c then
        ascii_line(pen, prev_c, prev_r, col, prev_r, ascii_byte, fg)
        ascii_line(pen, col, prev_r, col, row, ascii_byte, fg)
      else
        ascii_put(pen, col, row, ascii_byte, fg)
      end
    end
    prev_c, prev_r = col, row
  end
end

local function ascii_draw_bars(self, pen, n, fg, base_row, pw)
  local map_x, map_y = self._map_x, self._map_y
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

local function paint_heatmap_ascii(self, series, pen, pw, ph, color)
  local data, cols, rows, is_matrix = heatmap_info(series)
  if not data or cols <= 0 or rows <= 0 then return end
  local min_v = finite(series.min_v or series.min)
  local max_v = finite(series.max_v or series.max)
  if min_v == nil or max_v == nil then
    min_v, max_v = math.huge, -math.huge
    local have = false
    for r = 1, rows do
      for c = 1, cols do
        local v = finite(heat_at(data, cols, rows, is_matrix, r, c))
        if v then
          have = true
          if v < min_v then min_v = v end
          if v > max_v then max_v = v end
        end
      end
    end
    if not have then return end
  end
  if min_v == max_v then max_v = min_v + 1 end
  for r = 0, ph - 1 do
    local sr = math.floor(r * rows / ph) + 1
    if sr > rows then sr = rows end
    for c = 0, pw - 1 do
      local sc = math.floor(c * cols / pw) + 1
      if sc > cols then sc = cols end
      local v = finite(heat_at(data, cols, rows, is_matrix, sr, sc))
      if v then
        local idx = heat_index(v, min_v, max_v, #ASCII_RAMP) + 1
        local ch = byte(ASCII_RAMP, idx)
        ascii_put(pen, c, r, ch, color)
      end
    end
  end
end

local function render_ascii_backend(self, frame, xmin, xmax, ymin, ymax, pw, ph)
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
        ascii_vline(pen, col, 0, ph - 1, 46, GRID_COLOR)
      end
    end
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then
        local row = ph - 1 - ascii_map(v, ymin, sy, ph)
        ascii_hline(pen, 0, pw - 1, row, 46, GRID_COLOR)
      end
    end
  end
  local axis_col, axis_row = nil, nil
  if self.show_axes and xmin <= 0 and xmax >= 0 then
    axis_col = ascii_map(0, xmin, sx, pw)
    ascii_vline(pen, axis_col, 0, ph - 1, 124, AXIS_COLOR)
  end
  if self.show_axes and ymin <= 0 and ymax >= 0 then
    axis_row = ph - 1 - ascii_map(0, ymin, sy, ph)
    ascii_hline(pen, 0, pw - 1, axis_row, 45, AXIS_COLOR)
  end
  if axis_col and axis_row then
    ascii_put(pen, axis_col, axis_row, 43, AXIS_COLOR)
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    if series.type == "heatmap" then
      paint_heatmap_ascii(self, series, pen, pw, ph,
        resolve_series_color(series, si))
    end
  end

  for si = 1, self.series_count do
    local series = self.series[si]
    local st = series.type or "line"
    local color = resolve_series_color(series, si)
    if st ~= "heatmap" then
      local xarr, yarr, data, n = series_xy_info(series)
      if n > 0 then
        local marker = series.marker
        local mbyte = ASCII_MARKERS[(si - 1) % #ASCII_MARKERS + 1]
        local mk = series.marker_kind
        if st == "scatter" then
          if mk == 1 then mbyte = 42
          elseif mk == 2 then mbyte = 43
          elseif mk == 3 then mbyte = 120
          elseif mk == 4 then mbyte = 35
          elseif mk == 5 then mbyte = 111
          elseif mk == 6 then mbyte = 35 end
        end
        if type(marker) == "string" and #marker > 0 then
          local mb = byte(marker, 1)
          if mb and mb < 128 then mbyte = mb end
        end
        local baseline = finite(series.baseline)
        if not baseline then baseline = finite(self.baseline) or 0 end
        local base_row = ph - 1 - ascii_map(baseline, ymin, sy, ph)
        map_ascii_points(self, xarr, yarr, data, n, xmin, ymin, pw, ph)
        if st == "line" then
          ascii_draw_path(self, pen, n, mbyte, color)
        elseif st == "area" then
          ascii_draw_area(self, pen, n, mbyte, color, base_row)
        elseif st == "step" then
          ascii_draw_steps(self, pen, n, mbyte, color)
        elseif st == "histogram" then
          ascii_draw_bars(self, pen, n, color, base_row, pw)
        else
          ascii_draw_points(self, pen, n, mbyte, color)
        end
      end
    end
  end

  if self._has_cursor then
    local col = ascii_map(self._line_x, xmin, sx, pw)
    local row = ph - 1 - ascii_map(self._line_y, ymin, sy, ph)
    ascii_vline(pen, col, 0, ph - 1, 124, CROSSHAIR_COLOR)
    ascii_hline(pen, 0, pw - 1, row, 45, CROSSHAIR_COLOR)
    ascii_put(pen, col, row, 43, CROSSHAIR_COLOR)
  end
  pen.buffer = nil
  return true
end

local function draw_axes_and_labels(self, buffer, xmin, xmax, ymin, ymax, pw, ph, margin_left, margin_bottom, ascii_border)
  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local fg = LABEL_COLOR
  local px0, py0 = self._plot_x, self._plot_y
  local ix = px0 - margin_left

  if margin_left > 0 then
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then
        local label = self._y_tick_labels[i]
        local row = ph > 1 and
          math.floor((ymax - v) / (ymax - ymin) * (ph - 1) + 0.5) or 0
        local lw = Common.text_width(label or "")
        local tx = px0 - lw
        if tx < ix then tx = ix end
        draw_buffer_text(buffer, tx, py0 + row, label, margin_left,
          fg, base_bg, base_attrs)
      end
    end
  end
  if margin_bottom > 0 then
    for i = 1, self._x_tick_count do
      local v = self._x_tick_vals[i]
      if v >= xmin and v <= xmax then
        local label = self._x_tick_labels[i]
        local col = pw > 1 and
          math.floor((v - xmin) / (xmax - xmin) * (pw - 1) + 0.5) or 0
        local lw = Common.text_width(label or "")
        local tx = px0 + col - math.floor(lw / 2)
        if tx < px0 then tx = px0 end
        if tx + lw - 1 > px0 + pw - 1 then tx = px0 + pw - lw end
        if tx < ix then tx = ix end
        draw_buffer_text(buffer, tx, py0 + ph, label, pw,
          fg, base_bg, base_attrs)
      end
    end
  end
  if type(self.x_label) == "string" and #self.x_label > 0
    and margin_bottom >= 2 then
    local lw = Common.text_width(self.x_label)
    local tx = px0 + math.floor((pw - lw) / 2)
    if tx < px0 then tx = px0 end
    draw_buffer_text(buffer, tx, py0 + ph + 1, self.x_label, pw,
      fg, base_bg, base_attrs)
  end
  if type(self.y_label) == "string" and #self.y_label > 0
    and margin_left > 0 then
    draw_buffer_text(buffer, ix, py0, self.y_label, margin_left,
      fg, base_bg, base_attrs)
  end

  if self.show_legend and pw >= 10 and ph >= 3 then
    local count = 0
    local max_name = 0
    for i = 1, self.series_count do
      local s = self.series[i]
      if type(s.name) == "string" and #s.name > 0 then
        count = count + 1
        local w = Common.text_width(s.name)
        if w > max_name then max_name = w end
      end
    end
    local box_w = max_name + 4
    local box_h = count + 2
    if count > 0 and box_w <= pw and box_h <= ph then
      local bx = px0 + pw - box_w
      local by = py0
      local tl = ascii_border and "+" or "┌"
      local tr = ascii_border and "+" or "┐"
      local bl = ascii_border and "+" or "└"
      local br = ascii_border and "+" or "┘"
      local hz = ascii_border and "-" or "─"
      local vt = ascii_border and "|" or "│"
      for r = 0, box_h - 1 do
        for c = 0, box_w - 1 do
          local ch = " "
          if r == 0 then ch = (c == 0 and tl or (c == box_w - 1 and tr or hz))
          elseif r == box_h - 1 then
            ch = (c == 0 and bl or (c == box_w - 1 and br or hz))
          elseif c == 0 then ch = vt
          elseif c == box_w - 1 then ch = vt end
          buffer:set_cell(bx + c, by + r, ch, fg, LEGEND_BG, base_attrs, 1)
        end
      end
      local row = 1
      for i = 1, self.series_count do
        local s = self.series[i]
        if type(s.name) == "string" and #s.name > 0 then
          local scol = resolve_series_color(s, i)
          local marker = ascii_border and "*" or "─"
          buffer:set_string(bx + 1, by + row, marker, scol, LEGEND_BG,
            base_attrs, 1)
          draw_buffer_text(buffer, bx + 3, by + row, s.name, box_w - 4,
            fg, LEGEND_BG, base_attrs)
          row = row + 1
        end
      end
    end
  end
end

function Chart:render(frame, rect, state)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  for i = 1, self.series_count do
    local series = self.series[i]
    if series.type == "heatmap" then
      local lut, lut_err = resolve_colormap_lut(self, series)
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
  local xmin, xmax, ymin, ymax = self:_compute_bounds()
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

  self:_update_ticks(xmin, xmax, ymin, ymax, pw, ph)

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
  if backend == "pixel" or backend == "sextant" or backend == "halfblock" then
    ok, err = render_raster_backend(self, frame, backend, xmin, xmax, ymin, ymax, pw, ph)
  else
    if self._raster and self._raster._kgp_image_id then
      self._raster:_release_kgp()
    end
    if backend == "braille" then
      ok = render_braille_backend(self, frame, xmin, xmax, ymin, ymax, pw, ph)
    else
      ok = render_ascii_backend(self, frame, xmin, xmax, ymin, ymax, pw, ph)
    end
  end
  if not ok then
    if backend == "pixel" or backend == "sextant" or backend == "halfblock" then
      -- A failed raster blit should not leave the chart blank or break a frame.
      ok = render_braille_backend(self, frame, xmin, xmax, ymin, ymax, pw, ph)
      self._active_backend = "braille"
    elseif err then
      return nil, err
    else
      return false
    end
  end

  draw_axes_and_labels(self, buffer, xmin, xmax, ymin, ymax, pw, ph,
    margin_left, margin_bottom, backend == "ascii")
  if top_margin > 0 then
    local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
    local lw = Common.text_width(self.title)
    local tx = ix + math.floor((iw - lw) / 2)
    if tx < ix then tx = ix end
    draw_buffer_text(buffer, tx, iy, self.title, iw,
      LABEL_COLOR, base_bg, base_attrs)
  end

  if self._has_cursor and type(self._readout_text) == "string" and pw >= 6 and ph >= 1 then
    local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
    draw_buffer_text(buffer, px0 + 1, py0, self._readout_text, pw - 2,
      CROSSHAIR_COLOR, base_bg, base_attrs)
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
