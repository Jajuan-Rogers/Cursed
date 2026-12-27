local ffi = require("ffi")

local function find_root()
  local script = (arg and arg[0]) or "examples/rich_charts_demo.lua"
  local dir = script
  while #dir > 0 do
    local b = string.byte(dir, #dir)
    if b == 47 or b == 92 then
      dir = string.sub(dir, 1, #dir - 1)
      break
    end
    dir = string.sub(dir, 1, #dir - 1)
  end
  if #dir == 0 then dir = "." end
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/init.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local tui = require("cursed")
local Color = tui.Color
local posix = tui.Posix

local function is_cli_mode()
  if type(arg) ~= "table" then return false end
  for i = 1, #arg do
    if arg[i] == "--cli" or arg[i] == "-cli" then return true end
  end
  return false
end

local function sleep_ms(ms)
  local pfd = ffi.new("struct pollfd[1]")
  pfd[0].fd = -1
  pfd[0].events = 0
  pfd[0].revents = 0
  posix.poll(pfd, 1, ms)
end

local function run_cli()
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
  local total_bytes = 2 * 1024 * 1024
  local bytes = mp:add_task({
    description = "Fetching data",
    total = total_bytes,
    unit = "bytes",
  })
  local indexer = mp:add_task({ description = "Indexing palette" })

  local function body()
    for _ = 1, 24 do
      local now = posix.monotonic_sec() or 0
      items:update(4, now)
      bytes:update(80 * 1024, now)
      indexer:update(1, now)
      mp:render(now, true)
      sleep_ms(18)
    end
    local now = posix.monotonic_sec() or 0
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

local BACKENDS = { "pixel", "sextant", "halfblock", "braille", "ascii" }
local PLOT_MODES = { "line_area", "scatter", "step", "histogram", "heatmap" }
local POINTS = 96

local function make_chart_data()
  local x = {}
  local y1 = {}
  local y2 = {}
  local y3 = {}
  local hist = {}
  for i = 1, POINTS do
    local t = (i - 1) * 8 / (POINTS - 1)
    x[i] = t
    y1[i] = math.sin(t) + math.cos(t * 2.3) * 0.25
    y2[i] = math.cos(t * 1.4) * 0.7
    y3[i] = math.sin(t * 0.7 + 1.0) * 0.55
  end
  for i = 1, 14 do
    hist[i] = i
  end
  return { x = x, y1 = y1, y2 = y2, y3 = y3, hist = hist }
end

local function run_fullscreen()
  local D = make_chart_data()
  local S = {
    backend_index = 1,
    plot_index = 1,
    phase = 0,
    frame_count = 0,
    last_draw = nil,
  }

  local line_series = {
    { name = "signal", type = "line", x = D.x, y = D.y1, color = Color.cyan },
    { name = "baseline", type = "area", x = D.x, y = D.y2, color = Color.orange, alpha = 255 },
    { name = "reference", type = "step", x = D.x, y = D.y3, color = Color.hot_pink },
  }
  local scatter_series = {
    { name = "samples", type = "scatter", x = D.x, y = D.y1, color = Color.spring_green },
    { name = "trend", type = "line", x = D.x, y = D.y3, color = Color.gold },
  }
  local step_series = {
    { name = "steps", type = "step", x = D.x, y = D.y1, color = Color.deep_sky_blue },
  }
  local hist_totals = {}
  local hist_series = {
    { name = "bins", type = "histogram", x = D.hist, y = hist_totals, color = Color.coral },
  }
  local heat_cols, heat_rows = 24, 12
  local heat_values = {}
  for i = 1, heat_cols * heat_rows do heat_values[i] = 0 end
  local heat_series = {
    {
      name = "density", type = "heatmap", cols = heat_cols,
      rows = heat_rows, values = heat_values, colormap = "viridis",
    },
  }
  local series_sets = { line_series, scatter_series, step_series, hist_series, heat_series }
  for i = 1, #D.hist do hist_totals[i] = 0 end

  local chart = tui.Chart.new({
    series = series_sets[1],
    backend = BACKENDS[1],
    x_bounds = { 0, 8 },
    y_bounds = { -1.5, 1.5 },
    x_label = "time",
    y_label = "value",
    block = tui.Block.new({ title = "Native Chart Engine", border_type = "rounded" }),
  })

  local spinner = tui.Spinner.new({ preset = "dots", interval = 0.08 })
  local mp = tui.MultiProgress.new({
    bar_width = 18,
    spinner_preset = "dots",
    block = tui.Block.new({ title = "Status", border_type = "rounded" }),
  })
  local task1 = mp:add_task({ description = "Render", total = 100, unit = "items" })
  local task2 = mp:add_task({
    description = "Pipeline", total = 400 * 1024, unit = "bytes",
  })
  local task3 = mp:add_task({ description = "Stream sample" })
  local task_phase = 0

  local function cycle_backend()
    S.backend_index = S.backend_index % #BACKENDS + 1
    chart.backend = BACKENDS[S.backend_index]
  end

  local function cycle_plot()
    S.plot_index = S.plot_index % #PLOT_MODES + 1
    chart:set_series(series_sets[S.plot_index])
  end

  local function update_data(now)
    S.phase = S.phase + 0.04
    for i = 1, POINTS do
      local t = (i - 1) * 8 / (POINTS - 1)
      D.y1[i] = math.sin(t + S.phase) + math.cos(t * 2.3 - S.phase) * 0.25
      D.y2[i] = math.cos(t * 1.4 + S.phase * 0.7) * 0.7
      D.y3[i] = math.sin(t * 0.7 + S.phase * 1.2 + 1.0) * 0.55
    end
    for i = 1, #D.hist do
      hist_totals[i] = math.floor((math.sin(i * 0.65 + S.phase) + 1.2) * 2.5)
    end
    for r = 0, heat_rows - 1 do
      for c = 0, heat_cols - 1 do
        local v = math.sin(c * 0.38 + S.phase) * math.cos(r * 0.55 - S.phase * 0.4)
        heat_values[r * heat_cols + c + 1] = (v + 1) * 0.5
      end
    end
    task_phase = task_phase + 3.5
    task1:set_completed(task_phase % 100, now)
    local bytes_done = (math.floor(task_phase * 4) % 400) * 1024
    task2:set_completed(bytes_done, now)
    task3:update(1, now)
  end

  local app = {
    setup = function(ctx)
      ctx.dirty = true
    end,
    on_event = function(event, ctx)
      if event.type == "mouse" and type(event.x) == "number"
        and type(event.y) == "number" then
        local dx, dy = chart:mouse_to_data(event.x, event.y)
        if dx then
          chart.cursor_x = dx
          chart.cursor_y = dy
          ctx.dirty = true
        end
        return
      end
      local key = event.key
      if key == "q" or (key == "c" and event.ctrl) then
        ctx:quit()
      elseif key == "b" then
        cycle_backend()
        ctx.dirty = true
      elseif key == "p" then
        cycle_plot()
        ctx.dirty = true
      end
    end,
    on_tick = function(now, ctx)
      update_data(now)
      ctx.dirty = true
    end,
    draw = function(frame, ctx)
      S.frame_count = S.frame_count + 1
      local now = ctx.now or (posix.monotonic_sec() or 0)
      local rects = {}
      tui.Layout.split(frame.area, "vertical", {
        tui.Constraint.fill(1),
        tui.Constraint.length(5),
      }, { spacing = 0 }, rects)
      local chart_rect = rects[1]
      local status_rect = rects[2]
      chart:render(frame, chart_rect)

      local inner = { x = status_rect.x + 1, y = status_rect.y + 1,
        width = math.max(0, status_rect.width - 2),
        height = math.max(0, status_rect.height - 2) }
      if inner.width > 0 and inner.height > 0 then
        spinner:render(frame, { x = inner.x, y = inner.y, width = 1, height = 1 })
        mp:render_stateful(frame, { x = inner.x + 2, y = inner.y,
          width = math.max(0, inner.width - 2), height = inner.height }, now)
      end
    end,
    cleanup = function(ctx)
      pcall(chart.close, chart, ctx.image_manager)
    end,
  }

  local call_ok, run_ok, err, sig = pcall(tui.run, {
    alt_screen = true,
    mouse = true,
    target_fps = 30,
    detect_capabilities = true,
  }, app)
  if not call_ok then
    io.stderr:write(tostring(run_ok) .. "\n")
    return 1
  end
  if run_ok == false and err == "signal" then
    return 128 + (tonumber(sig) or 0)
  end
  if not run_ok then
    io.stderr:write(tostring(err) .. "\n")
    return 1
  end
  return 0
end

if is_cli_mode() then
  os.exit(run_cli())
end
os.exit(run_fullscreen())
