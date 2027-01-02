-- A grid of values shown as colors, or as characters in ASCII.
local ffi = require("ffi")
local bit = require("bit")
local bor, lshift = bit.bor, bit.lshift

local cell = require("cursed.core.cell")
local RasterCanvas = require("cursed.media.raster_canvas")
local Pen = require("cursed.widgets.chart.ascii_pen")
local Scale = require("cursed.widgets.chart.scale")
local Series = require("cursed.widgets.chart.series")

local Color = cell.Color
local byte = string.byte
local ascii_put = Pen.put
local finite = Scale.finite
local heatmap_info, heat_at = Series.grid_info, Series.grid_at

local ASCII_RAMP = " .:-=+*#%@"

local Heatmap = { options = "colormap min max", grid = true }

-- Stores what Chart:heatmap was given.
function Heatmap.assign(series, grid, opts)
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
end

function Heatmap.resolve_lut(chart, series)
  local spec, steps = series.colormap, series.colormap_steps
  if spec == nil then spec, steps = chart.colormap, chart.colormap_steps end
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

-- The values of the first and last color, or nil if there is nothing to draw.
local function value_range(series, data, cols, rows, is_matrix)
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
    if not have then return nil end
  end
  if min_v == max_v then max_v = min_v + 1 end
  return min_v, max_v
end

function Heatmap.raster(chart, raster, series)
  local rw, rh = chart._raster_rw, chart._raster_rh
  local data, cols, rows, is_matrix = heatmap_info(series)
  if not data or cols <= 0 or rows <= 0 then return end
  local rwidth = raster.width
  local rheight = raster.height
  if rwidth <= 0 or rheight <= 0 then return end
  local min_v, max_v = value_range(series, data, cols, rows, is_matrix)
  if not min_v then return end
  local lp, lut_count = Heatmap.resolve_lut(chart, series)
  local u32 = raster.u32
  local drew = false
  for r = 1, rows do
    local ry0 = math.floor((r - 1) * rh / rows)
    local ry1 = math.floor(r * rh / rows) - 1
    if ry1 < ry0 then ry1 = ry0 end
    if ry1 >= rheight then ry1 = rheight - 1 end
    if ry0 <= ry1 then
      for c = 1, cols do
        local v = heat_at(data, cols, rows, is_matrix, r, c)
        if type(v) ~= "number" then v = tonumber(v) end
        if v and v == v and v ~= math.huge and v ~= -math.huge then
          local tx0 = math.floor((c - 1) * rw / cols)
          local tx1 = math.floor(c * rw / cols) - 1
          if tx1 < tx0 then tx1 = tx0 end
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

function Heatmap.braille(chart, ctx, series)
  local xmin, xmax = chart.x_min, chart.x_max
  local ymin, ymax = chart.y_min, chart.y_max
  local data, cols, rows, is_matrix = heatmap_info(series)
  if not data or cols <= 0 or rows <= 0 then return end
  local min_v, max_v = value_range(series, data, cols, rows, is_matrix)
  if not min_v then return end
  local lp, lut_count = Heatmap.resolve_lut(chart, series)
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

function Heatmap.ascii(chart, pen, series, _, color)
  local pw, ph = chart._plot_w, chart._plot_h
  local data, cols, rows, is_matrix = heatmap_info(series)
  if not data or cols <= 0 or rows <= 0 then return end
  local min_v, max_v = value_range(series, data, cols, rows, is_matrix)
  if not min_v then return end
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

return Heatmap
