-- Layer 1 charts: named series filled from plain Lua tables.
local ffi = require("ffi")

local Chart = require("cursed.widgets.chart")
local Options = require("cursed.core.options")
local Sanitize = require("cursed.core.sanitize")
local Session = require("cursed.session")

local MAX_SERIES = 64
local MAX_POINTS = 2 ^ 20
local MAX_CELLS = 2 ^ 22
local MIN_CAPACITY = 256
local GAP = 0 / 0

local CHART_KEYS = Options.set_of("title x y series grid legend backend colormap")
local AXIS_KEYS = Options.set_of("label min max")
local SERIES_KEYS = {
  line = Options.set_of("name kind color alpha"),
  step = Options.set_of("name kind color alpha"),
  area = Options.set_of("name kind color alpha baseline"),
  scatter = Options.set_of("name kind color alpha marker size"),
  histogram = Options.set_of("name kind color alpha baseline bar_width"),
  heatmap = Options.set_of("name kind colormap min max"),
}
-- The marker kinds of cursed.widgets.chart.
local MARKERS = { dot = 1, cross = 2, x = 3, diamond = 4, circle = 5, square = 6 }
local BACKENDS = {
  auto = "auto", kgp = "pixel", pixel = "pixel", sextant = "sextant",
  halfblock = "halfblock", braille = "braille", ascii = "ascii",
}

---A chart of named series. Created by `tui.chart`, drawn by `draw_ctx.draw`.
---@class Cursed.Chart
local ChartApi = {}
ChartApi.__index = ChartApi

local function new_series(index, opts)
  local where = "tui.chart series " .. index
  if type(opts) ~= "table" then error(where .. " must be a table", 0) end
  local kind = opts.kind
  if kind == nil then kind = "line" end
  Options.choice(where, "kind", kind, SERIES_KEYS)
  Options.table(where, opts, SERIES_KEYS[kind])
  if type(opts.name) ~= "string" or opts.name == "" then
    error(where .. ": name must be a string that is not empty", 0)
  end
  if opts.colormap ~= nil then
    Options.choice(where, "colormap", opts.colormap, Chart.colormaps)
  end
  if opts.marker ~= nil then Options.choice(where, "marker", opts.marker, MARKERS) end
  local min, max = Options.bounds(where, opts.min, opts.max)
  return {
    type = kind,
    name = Sanitize.text(opts.name),
    color = Options.color(where, "color", opts.color),
    alpha = Options.number(where, "alpha", opts.alpha, 0, 255),
    marker_kind = MARKERS[opts.marker or "circle"],
    point_radius = Options.number(where, "size", opts.size, 0, 256),
    baseline = Options.number(where, "baseline", opts.baseline),
    bar_width = Options.number(where, "bar_width", opts.bar_width, 0),
    colormap = opts.colormap,
    min = min,
    max = max,
    count = 0,
  }
end

local function read_axis(where, axis)
  if axis == nil then return nil, nil end
  Options.table(where, axis, AXIS_KEYS)
  local min, max = Options.bounds(where, axis.min, axis.max)
  return Options.text(where, "label", axis.label), min and { min, max }
end

-- Series are drawn, and listed in the legend, in array order.
--- Creates a chart of named series.
---@param opts? Cursed.ChartOpts
---@return Cursed.Chart
ChartApi.new = Options.guard(function(opts)
  if opts == nil then opts = {} end
  Options.table("tui.chart", opts, CHART_KEYS)
  local list = opts.series
  if list == nil then list = {} end
  if type(list) ~= "table" then error("tui.chart: series must be an array", 0) end
  local count = #list
  if count > MAX_SERIES then
    error("tui.chart supports at most " .. MAX_SERIES .. " series", 0)
  end
  for key in pairs(list) do
    if type(key) ~= "number" or key < 1 or key > count or key ~= math.floor(key) then
      error("tui.chart: series must be an array", 0)
    end
  end

  local series, stores = {}, {}
  for i = 1, count do
    series[i] = new_series(i, list[i])
    local name = list[i].name
    if stores[name] then
      error("tui.chart: duplicate series name: " .. Sanitize.text(name), 0)
    end
    stores[name] = { series = series[i], cap = 0, xbuf = nil, ybuf = nil }
  end

  local x_label, x_bounds = read_axis("tui.chart x", opts.x)
  local y_label, y_bounds = read_axis("tui.chart y", opts.y)
  local backend = opts.backend == nil and "auto" or opts.backend
  local colormap = opts.colormap == nil and "viridis" or opts.colormap
  local self = setmetatable({
    stores = stores,
    session = nil,
    chart = Chart.new({
      title = Options.text("tui.chart", "title", opts.title),
      x_label = x_label,
      y_label = y_label,
      x_bounds = x_bounds,
      y_bounds = y_bounds,
      series = series,
      grid = Options.boolean("tui.chart", "grid", opts.grid, true),
      legend = Options.boolean("tui.chart", "legend", opts.legend, true),
      backend = BACKENDS[Options.choice("tui.chart", "backend", backend, BACKENDS)],
      colormap = Options.choice("tui.chart", "colormap", colormap, Chart.colormaps),
    }),
  }, ChartApi)
  self:_adopt()
  return self
end)

-- Lets the running session close the chart. A chart created before tui.run is
-- adopted by its first draw, and one chart may be used by several sessions.
function ChartApi:_adopt()
  local session = Session.current()
  if session == nil or session == self.session then return end
  session:register_resource(self)
  self.session = session
end

local function find_store(self, method, name)
  local store = self.stores[name]
  if store == nil then
    error("chart:" .. method .. ": unknown series: " .. Sanitize.text(name), 3)
  end
  return store
end

local function grow(cap, needed)
  if cap < MIN_CAPACITY then cap = MIN_CAPACITY end
  while cap < needed do cap = cap * 2 end
  return cap
end

local function check_samples(name, label, values, n)
  for i = 1, n do
    if type(values[i]) ~= "number" then
      error("chart:set: " .. Sanitize.text(name) .. ": " .. label .. "[" .. i
        .. "] must be a number, got " .. type(values[i]), 3)
    end
  end
end

-- Writes src[1..n] to dst[offset..].
local function copy_samples(dst, offset, src, n)
  for i = 1, n do
    local v = src[i]
    if v - v ~= 0 then v = GAP end
    dst[offset + i - 1] = v
  end
end

-- chart:set(name, ys) uses x = 1..#ys. chart:set(name, xs, ys, n) reads the first n
-- samples, so larger tables can be reused. NaN and infinite samples leave a gap.
-- Nothing changes if an argument is rejected.
--- Replaces the samples of a series: `set(name, ys)` or `set(name, xs, ys, n)`.
---@param name string
---@param xs number[] The y values when `ys` is omitted.
---@param ys? number[]
---@param n? integer Number of samples to read.
---@return Cursed.Chart self
---@overload fun(self: Cursed.Chart, name: string, ys: number[]): Cursed.Chart
function ChartApi:set(name, xs, ys, n)
  local store = find_store(self, "set", name)
  local series = store.series
  if series.type == "heatmap" then
    error("chart:set: use chart:set_cells for heatmap series", 2)
  end
  if ys == nil then
    if n ~= nil then error("chart:set: n needs both xs and ys", 2) end
    xs, ys = nil, xs
  end
  if type(ys) ~= "table" or (xs ~= nil and type(xs) ~= "table") then
    error("chart:set expects tables of numbers", 2)
  end
  if n == nil then
    n = #ys
    if xs ~= nil and #xs ~= n then
      error("chart:set: xs has " .. #xs .. " samples but ys has " .. n, 2)
    end
  elseif type(n) ~= "number" or not (n >= 0) or n ~= math.floor(n) then
    error("chart:set: n must be an integer that is not negative", 2)
  end
  if n > MAX_POINTS then
    error("chart:set supports at most " .. MAX_POINTS .. " samples per series", 2)
  end
  if xs ~= nil then check_samples(name, "xs", xs, n) end
  check_samples(name, "ys", ys, n)

  if n > store.cap then
    local cap = grow(store.cap, n)
    store.xbuf = ffi.new("double[?]", cap)
    store.ybuf = ffi.new("double[?]", cap)
    store.cap = cap
    series.y = store.ybuf
  end
  if xs ~= nil then
    copy_samples(store.xbuf, 0, xs, n)
    series.x = store.xbuf
  else
    series.x = nil
  end
  copy_samples(store.ybuf, 0, ys, n)
  series.count = n
  return self
end

-- `rows` is an array of equally long rows, the first one at the top.
--- Replaces the cells of a heatmap series.
---@param name string
---@param rows number[][]
---@return Cursed.Chart self
function ChartApi:set_cells(name, rows)
  local store = find_store(self, "set_cells", name)
  local series = store.series
  if series.type ~= "heatmap" then
    error("chart:set_cells: use chart:set for " .. series.type .. " series", 2)
  end
  if type(rows) ~= "table" then
    error("chart:set_cells expects an array of rows", 2)
  end
  local height = #rows
  local width = 0
  for r = 1, height do
    local row = rows[r]
    if type(row) ~= "table" then
      error("chart:set_cells: row " .. r .. " must be a table", 2)
    end
    if r == 1 then
      width = #row
      if width == 0 then error("chart:set_cells: rows must not be empty", 2) end
      if width * height > MAX_CELLS then
        error("chart:set_cells supports at most " .. MAX_CELLS .. " cells", 2)
      end
    elseif #row ~= width then
      error("chart:set_cells: row " .. r .. " has " .. #row .. " cells, expected " .. width, 2)
    end
    for c = 1, width do
      if type(row[c]) ~= "number" then
        error("chart:set_cells: cell [" .. r .. "][" .. c .. "] must be a number, got "
          .. type(row[c]), 2)
      end
    end
  end

  local cells = width * height
  if cells > store.cap then
    store.cap = grow(store.cap, cells)
    store.ybuf = ffi.new("double[?]", store.cap)
  end
  for r = 1, height do
    copy_samples(store.ybuf, (r - 1) * width, rows[r], width)
  end
  series.values = cells > 0 and store.ybuf or nil
  series.cols, series.rows, series.count = width, height, cells
  return self
end

function ChartApi:handle_hover(x, y) self:hover(x, y) end

-- Points the crosshair at screen cell x, y, as passed to mousemoved. It is hidden
-- without arguments and outside of the plot area.
---@param x? number
---@param y? number
---@return Cursed.Chart self
function ChartApi:hover(x, y)
  local chart = self.chart
  if x == nil then
    chart:clear_cursor()
    return self
  end
  if type(x) ~= "number" or type(y) ~= "number" then
    error("chart:hover expects numbers", 2)
  end
  local left, top = chart._plot_x, chart._plot_y
  if x >= left and x < left + chart._plot_w and y >= top and y < top + chart._plot_h then
    chart:_set_pointer(x, y)
  else
    chart:clear_cursor()
  end
  return self
end

--- Switches the renderer.
---@param self Cursed.Chart
---@param name Cursed.ChartBackend
---@return Cursed.Chart self
ChartApi.set_backend = Options.guard(function(self, name)
  self.chart:set_backend(BACKENDS[Options.choice("chart:set_backend", "backend", name, BACKENDS)])
  return self
end)

-- Applies to every series that was created without its own colormap.
---@param self Cursed.Chart
---@param name Cursed.Colormap
---@return Cursed.Chart self
ChartApi.set_colormap = Options.guard(function(self, name)
  self.chart:set_colormap(Options.choice("chart:set_colormap", "colormap", name, Chart.colormaps))
  return self
end)

-- The backend the last draw used, which "auto" resolves to; nil before that.
---@return Cursed.ActiveChartBackend?
function ChartApi:active_backend()
  return self.chart._active_backend
end

-- The cursed.raw Chart behind this one.
---@return table
function ChartApi:raw()
  return self.chart
end

function ChartApi:render(frame, rect)
  self:_adopt()
  return self.chart:render(frame, rect)
end

--- Frees the chart before the session ends.
function ChartApi:close()
  if self.session then self.session:unregister_resource(self) end
  self.session = nil
  return self.chart:close()
end

return ChartApi
