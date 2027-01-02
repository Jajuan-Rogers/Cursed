-- Every chart type in cursed/widgets/chart/kinds.lua is complete: it draws with each backend,
-- has a method and hover docs, and survives the samples that real data comes with.
local script = (arg and arg[0]) or "tests/test_chart_kinds.lua"
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]+$") or "."
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local ffi = require("ffi")
local tui = require("cursed")
local Kinds = require("cursed.widgets.chart.kinds")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function read(path)
  local file = assert(io.open(root .. "/" .. path, "r"))
  local text = file:read("*a")
  file:close()
  return text
end

local BACKENDS = { "pixel", "octant", "sextant", "halfblock", "braille", "ascii" }
local WIDTH, HEIGHT = 30, 10

-- Draws `chart` without grid, axes and legend, and returns everything that it put on screen.
local function draw(chart, backend, width, height)
  local buffer = tui.Buffer.new(width, height)
  local frame = tui.Frame.new({ buffer = buffer, area = tui.Rect.new(1, 1, width, height),
    cell_px = { w = 4, h = 8 }, blitter = "sextant" })
  if backend == "pixel" then
    frame.image_manager = tui.ImageManager.new({ tmux_mode = false, use_shm = false, direct = true })
  end
  check(chart:render(frame, frame.area) == true, backend .. " renders")
  check(chart._active_backend == backend, backend .. " is used, not " .. chart._active_backend)
  local out = ffi.string(buffer.cells, buffer.count * ffi.sizeof(buffer.cells[0]))
  local raster = chart._raster
  if raster then out = out .. ffi.string(raster.u32, raster.width * raster.height * 4) end
  return out
end

local function new_chart(kind_name, backend, samples)
  local chart = tui.Chart.new({ backend = backend, grid = false, axes = false, legend = false,
    x_bounds = { 0, 6 }, y_bounds = { 0, 6 } })
  if samples then
    local kind = Kinds.all[kind_name]
    chart[kind_name](chart, kind.grid and { samples, samples } or samples, { color = "red" })
  end
  return chart
end

local aliases = read("cursed/types/charts.lua"):match("@alias Cursed%.SeriesKind ([^\n]+)")
local raw_docs = read("cursed/types/raw_widgets.lua")
local nan, inf = 0 / 0, 1 / 0

local count = 0
for name, kind in pairs(Kinds.all) do
  count = count + 1
  check(type(kind.options) == "string", name .. " lists its options")
  check(type(tui.Chart[name]) == "function", name .. " needs a method Chart:" .. name)
  check(raw_docs:find("function Chart:" .. name .. "(", 1, true),
    name .. " needs hover docs in cursed/types/raw_widgets.lua")
  check(aliases:find('"' .. name .. '"', 1, true),
    name .. " needs to be in Cursed.SeriesKind, in cursed/types/charts.lua")
  check(tui.chart({ series = { { name = "a", kind = name } } }), name .. " works in tui.chart")

  for _, backend in ipairs(BACKENDS) do
    local where = name .. " with " .. backend
    local drawn = draw(new_chart(name, backend, { 1, 4, 2, 5, 3 }), backend, WIDTH, HEIGHT)
    local empty = draw(new_chart(name, backend), backend, WIDTH, HEIGHT)
    check(drawn ~= empty, where .. " draws nothing")
    for _, samples in ipairs({ { nan, 1, inf, -inf, 2 }, { 1e308, -1e308 }, { nan }, { 3 } }) do
      draw(new_chart(name, backend, samples), backend, WIDTH, HEIGHT)
      draw(new_chart(name, backend, samples), backend, 1, 1)
    end
  end
end
for name in aliases:gmatch('"([^"]+)"') do
  check(Kinds.all[name], "Cursed.SeriesKind has " .. name .. ", which is no chart type")
end
check(count >= 6, "chart types are found")

-- Histograms with bins, without x_bounds and y_bounds, used to fail for values far apart.
do
  local values = { -1e308, 1e308, 1.7976931348623157e308, -1.7976931348623157e308, 0, 1, -1,
    1e-320, 1e17, 1e17 + 16, inf, -inf, nan }
  local function pick() return values[math.random(#values)] end
  math.randomseed(1)
  for round = 1, 1500 do
    local samples = {}
    for i = 1, math.random(0, 6) do samples[i] = pick() end
    local options = { bins = ({ 1, 4, 1024, nan, inf, -3, 2.5 })[math.random(7)] }
    if math.random(3) == 1 then options.min = pick() end
    if math.random(3) == 1 then options.max = pick() end
    local chart = tui.Chart.new({ backend = BACKENDS[round % 5 + 2] })
    chart:histogram(samples, options)
    draw(chart, chart.backend, WIDTH, HEIGHT)
  end
end

print("[PASS] tests/test_chart_kinds.lua")
