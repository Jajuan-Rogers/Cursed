-- Multi-series charts and a heatmap with a progress panel.
-- p plot, b backend, m colormap, mouse crosshair, q quit.
--   luajit examples/rich_charts_demo.lua          (full screen)
--   luajit examples/rich_charts_demo.lua --cli    (inline scrollback output)
local tui = require("cursed")

local function is_cli_mode()
  for i = 1, #arg do
    if arg[i] == "--cli" or arg[i] == "-cli" then return true end
  end
  return false
end

local function run_cli()
  local Color = tui.Color
  local console = tui.Console.new({
    fd = 1,
    color_system = "auto",
    sync_output = false,
  })
  console:rule("Cursed Rich Charts Demo", { fg = Color.cyan, attrs = tui.Style.bold })
  console:print("[bold deep_sky_blue]Named palette swatches[/] (Rich-style markup, zero regex)")
  local swatches = {
    "crimson", "coral", "teal", "gold", "slate_blue",
    "deep_sky_blue", "spring_green", "hot_pink",
  }
  for i = 1, #swatches do
    local name = swatches[i]
    local color = Color[name] or Color.cyan
    console:print("[" .. name .. "]████[/] " .. name
      .. "  [bold]" .. tostring(color) .. "[/]")
  end
  console:print("")
  console:print("[bold gold]Inline scrollback progress (no alternate screen)[/]")

  local mp = tui.MultiProgress.new({
    console = console,
    max_hz = 20,
    bar_width = 24,
    spinner_preset = "dots",
  })
  local items = mp:add_task({ description = "Decoding frames", total = 100, unit = "items" })
  local bytes = mp:add_task({
    description = "Fetching data",
    total = 2 * 1024 * 1024,
    unit = "bytes",
  })
  local indexer = mp:add_task({ description = "Indexing palette" })

  local function body()
    for _ = 1, 24 do
      local now = tui.time()
      items:update(4, now)
      bytes:update(80 * 1024, now)
      indexer:update(1, now)
      mp:render(now, true)
      tui.sleep(0.018)
    end
    local now = tui.time()
    items:finish(now)
    bytes:finish(now)
    indexer:finish(now)
    mp:render(now, true)
  end

  local ok, err = pcall(mp.with_progress, mp, body)
  if not ok then
    console:rule("Error", { fg = Color.red })
    console:print("[bold red]" .. tostring(err) .. "[/]")
    return 1
  end
  console:rule("Complete", { fg = Color.spring_green })
  console:print("[bold spring_green]Done[/] — 3 concurrent tasks finished cleanly.")
  return 0
end

if is_cli_mode() then
  os.exit(run_cli())
end

local POINTS = 96
local BINS = 14
local HEAT_COLS, HEAT_ROWS = 24, 12

local backends = { "auto", "pixel", "sextant", "halfblock", "braille", "ascii" }
local backend_index = 1
local colormaps = { "viridis", "magma", "plasma", "inferno", "grayscale" }
local colormap_index = 1

local plots = { "line_area", "scatter", "step", "histogram", "heatmap" }
local titles = {}
local plot_index = 1
local charts = {}
local bars = {}

local xs, y1, y2, y3 = {}, {}, {}, {}
local bins, totals, cells = {}, {}, {}
local phase, task_phase = 0, 0

local function chart_for(series, x_max, y_min, y_max)
  return tui.chart({
    x = { label = "time", min = 0, max = x_max or 8 },
    y = { label = "value", min = y_min or -1.5, max = y_max or 1.5 },
    series = series,
  })
end

local function load()
  for i = 1, POINTS do
    xs[i] = (i - 1) * 8 / (POINTS - 1)
  end
  for i = 1, BINS do
    bins[i], totals[i] = i, 0
  end
  for r = 1, HEAT_ROWS do
    local row = {}
    for c = 1, HEAT_COLS do row[c] = 0 end
    cells[r] = row
  end
  for i = 1, #plots do
    titles[i] = "Native Chart Engine: " .. plots[i]
  end

  charts[1] = chart_for({
    { name = "signal", kind = "line", color = "cyan" },
    { name = "baseline", kind = "area", color = "orange", alpha = 255 },
    { name = "reference", kind = "step", color = "hot_pink" },
  })
  charts[2] = chart_for({
    { name = "samples", kind = "scatter", color = "spring_green" },
    { name = "trend", kind = "line", color = "gold" },
  })
  charts[3] = chart_for({ { name = "steps", kind = "step", color = "deep_sky_blue" } })
  charts[4] = chart_for({ { name = "bins", kind = "histogram", color = "coral" } },
    BINS + 1, 0, 6)
  charts[5] = chart_for({ { name = "density", kind = "heatmap" } })

  bars[1] = tui.progress({ label = "Render", total = 100, unit = "items",
    width = 18, spinner = "dots" })
  bars[2] = tui.progress({ label = "Pipeline", total = 400 * 1024, unit = "bytes",
    width = 18, spinner = "dots" })
  bars[3] = tui.progress({ label = "Stream sample", width = 18, spinner = "dots" })
end

local function update()
  phase = phase + 0.04
  for i = 1, POINTS do
    local t = xs[i]
    y1[i] = math.sin(t + phase) + math.cos(t * 2.3 - phase) * 0.25
    y2[i] = math.cos(t * 1.4 + phase * 0.7) * 0.7
    y3[i] = math.sin(t * 0.7 + phase * 1.2 + 1.0) * 0.55
  end

  local chart = charts[plot_index]
  if plot_index == 1 then
    chart:set("signal", xs, y1, POINTS)
    chart:set("baseline", xs, y2, POINTS)
    chart:set("reference", xs, y3, POINTS)
  elseif plot_index == 2 then
    chart:set("samples", xs, y1, POINTS)
    chart:set("trend", xs, y3, POINTS)
  elseif plot_index == 3 then
    chart:set("steps", xs, y1, POINTS)
  elseif plot_index == 4 then
    for i = 1, BINS do
      totals[i] = math.floor((math.sin(i * 0.65 + phase) + 1.2) * 2.5)
    end
    chart:set("bins", bins, totals, BINS)
  else
    for r = 1, HEAT_ROWS do
      local row = cells[r]
      for c = 1, HEAT_COLS do
        local v = math.sin((c - 1) * 0.38 + phase) * math.cos((r - 1) * 0.55 - phase * 0.4)
        row[c] = (v + 1) * 0.5
      end
    end
    chart:set_cells("density", cells)
  end

  task_phase = task_phase + 3.5
  bars[1]:set_completed(task_phase % 100)
  bars[2]:set_completed((math.floor(task_phase * 4) % 400) * 1024)
  bars[3]:update(1)
end

local function draw(g)
  local top, status, bottom = g.split_v("*", 1, 5)
  local plot = g.box(top, titles[plot_index])
  g.draw(charts[plot_index], plot)

  g.color("cyan")
  g.text(status, "backend: ", backends[backend_index], " (",
    charts[plot_index]:active_backend() or "-", ")  cmap: ", colormaps[colormap_index])
  g.color()

  local panel = g.box(bottom, "Status  p plot  b backend  m colormap  q quit")
  local first, second, third = g.split_v(panel, 1, 1, 1)
  g.draw(bars[1], first)
  g.draw(bars[2], second)
  g.draw(bars[3], third)
end

local function hover(x, y)
  charts[plot_index]:hover(x, y)
end

tui.run({
  target_fps = 30,
  load = load,
  update = update,
  draw = draw,

  keypressed = function(key)
    if key == "q" then
      tui.quit()
    elseif key == "p" then
      charts[plot_index]:hover()
      plot_index = plot_index % #plots + 1
    elseif key == "b" then
      backend_index = backend_index % #backends + 1
      for i = 1, #charts do charts[i]:set_backend(backends[backend_index]) end
    elseif key == "m" then
      colormap_index = colormap_index % #colormaps + 1
      charts[5]:set_colormap(colormaps[colormap_index])
    end
  end,

  mousemoved = hover,
  mousepressed = hover,
})
