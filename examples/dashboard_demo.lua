-- Dashboard of Layer 1 widgets around a media viewport.
-- tab or 1/2 switch tabs, j/k or a click select a view, space pauses, h/l seek 5s,
-- r restarts, b cycles the chart backend, q quits.
--   luajit examples/dashboard_demo.lua [--blitter=auto|kgp|sextant|halfblock] [video-file]
-- Without a file the video view is a procedural animation. A file needs the media shim.
local bit = require("bit")
local tui = require("cursed")

local band = bit.band
local IMG_W, IMG_H = 128, 72
local POINTS = 64

local path, blitter = nil, "auto"
for i = 1, #arg do
  local mode = arg[i]:match("^%-%-blitter=(.*)$")
  if mode then
    blitter = mode
  else
    path = arg[i]
  end
end

local backends = { "auto", "pixel", "sextant", "halfblock", "braille", "ascii" }
local backend_index = 1

local tabs, list, stats, gauge, progress, spark, bars, chart, log
local video, animation, still
local selection = tui.ListState.new({ selected = 1 })
local tabs_rect = { x = 1, y = 1, width = 0, height = 0 }
local list_rect = { x = 1, y = 1, width = 0, height = 0 }

local xs, ys, samples = {}, {}, {}
local rows = {
  { "FPS", "0.0" },
  { "Resolution", "0x0" },
  { "Position", "0.0s" },
  { "Chart", "-" },
}
local playing = true
local elapsed, step = 0, 0
local frames, fps_time = 0, 0

local function pattern(x, y)
  return band(x * 2 + step, 255), band(y * 4 + step, 255), band(x + y - step, 255)
end

local function gradient(x, y)
  return math.floor((x - 1) * 255 / (IMG_W - 1)), math.floor((y - 1) * 255 / (IMG_H - 1)), 160
end

local function refresh_stats(fps)
  local media = video or animation
  rows[1][2] = string.format("%.1f", fps)
  rows[2][2] = media.width .. "x" .. media.height
  local position = video and (video:position() or 0) or elapsed
  rows[3][2] = string.format("%.1fs", position)
  rows[4][2] = chart:active_backend() or backends[backend_index]
  stats:set_rows(rows)
end

local function load()
  tabs = tui.tabs({ "1 Dashboard", "2 Events" })
  list = tui.list({
    items = { "Video", "Image", "Chart" },
    title = "Views",
    border = "rounded",
    highlight_symbol = "> ",
  })
  stats = tui.table({
    header = { "Metric", "Value" },
    rows = rows,
    widths = { 12, "*" },
    title = "Stats",
    border = "rounded",
  })
  gauge = tui.gauge({ title = "Playback", border = "rounded",
    gauge_style = { fg = "black", bg = "green" } })
  progress = tui.progress({ label = "Work", total = 100, width = 16, spinner = "dots" })
  for i = 1, 48 do samples[i] = 0 end
  spark = tui.sparkline({ data = samples, max = 100, title = "Load", border = "rounded" })
  bars = tui.barchart({
    bars = { 20, 40, 60, 80, 50, 30 },
    max = 100,
    bar_width = 2,
    title = "Queues",
    border = "rounded",
  })
  for i = 1, POINTS do
    xs[i] = (i - 1) * 8 / (POINTS - 1)
    ys[i] = 0
  end
  chart = tui.chart({
    x = { min = 0, max = 8 },
    y = { min = -1.5, max = 1.5 },
    series = { { name = "signal", kind = "line", color = "cyan" } },
  })
  log = tui.console({ title = "Events", border = "rounded", max_lines = 200 })
  log:print("Keys and clicks are logged here.")

  if path then
    video = tui.video(path, { title = "Video Viewport", border = "rounded" })
  else
    animation = tui.image.blank(IMG_W, IMG_H, { title = "Video Viewport", border = "rounded" })
    animation:fill_fn(pattern)
  end
  still = tui.image.blank(IMG_W, IMG_H, { title = "Image Viewport", border = "rounded" })
  still:fill_fn(gradient)
  refresh_stats(0)
end

local function update(dt)
  if playing then
    elapsed = elapsed + dt
    step = math.floor(elapsed * 40)
  end

  for i = 1, #samples - 1 do samples[i] = samples[i + 1] end
  samples[#samples] = 50 + 40 * math.sin(elapsed * 3)
  for i = 1, #bars.bars do
    bars.bars[i].value = 50 + 45 * math.sin(elapsed + i * 0.8)
  end

  local view = selection.selected or 1
  if view == 1 and animation and playing then
    animation:fill_fn(pattern)
  elseif view == 3 then
    for i = 1, POINTS do ys[i] = math.sin(xs[i] + elapsed * 2) end
    chart:set("signal", xs, ys, POINTS)
  end

  if video then
    local duration = video.duration or 0
    gauge:set_ratio(duration > 0 and (video:position() or 0) / duration or 0)
  else
    gauge:set_ratio(elapsed % 10 / 10)
  end
  progress:set_completed(step % 100)

  frames, fps_time = frames + 1, fps_time + dt
  if fps_time >= 0.5 then
    refresh_stats(frames / fps_time)
    frames, fps_time = 0, 0
  end
end

local function copy_rect(to, from)
  to.x, to.y, to.width, to.height = from.x, from.y, from.width, from.height
end

local function draw(g)
  local header, body, help = g.split_v(1, "*", 1)
  copy_rect(tabs_rect, header)
  g.draw(tabs, header)

  if tabs.selected == 2 then
    list_rect.width = 0
    g.draw(log, body)
  else
    local left, right = g.split_h(body, "28%", "*")
    local views, load_pane, queues = g.split_v(left, 5, 4, "*")
    copy_rect(list_rect, views)
    g.draw(list, views, selection)
    g.draw(spark, load_pane)
    g.draw(bars, queues)

    local viewport, playback, work, telemetry = g.split_v(right, "*", 3, 1, 7)
    local view = selection.selected or 1
    if view == 1 then
      g.draw(video or animation, viewport)
    elseif view == 2 then
      g.draw(still, viewport)
    else
      g.draw(chart, g.box(viewport, "Chart"))
    end
    g.draw(gauge, playback)
    g.draw(progress, work)
    g.draw(stats, telemetry)
  end

  g.color("bright_black")
  g.text(help, "tab/1/2 tabs  j/k view  space pause  h/l seek  r restart  b backend  q quit")
end

local function seek_to(seconds)
  if video then
    local duration = video.duration or 0
    if duration > 0 then seconds = math.min(seconds, duration) end
    video:seek(math.max(0, seconds))
  else
    elapsed = math.max(0, seconds)
  end
end

local function keypressed(key)
  log:print("key", key)
  if key == "q" then
    tui.quit()
  elseif key == "1" then
    tabs.selected = 1
  elseif key == "2" then
    tabs.selected = 2
  elseif key == "tab" then
    tabs.selected = tabs.selected % 2 + 1
  elseif key == "j" or key == "down" then
    selection:select_next()
  elseif key == "k" or key == "up" then
    selection:select_prev()
  elseif key == " " or key == "space" then
    playing = not playing
    if video then
      if playing then video:play() else video:pause() end
    end
  elseif key == "h" or key == "left" then
    seek_to((video and video:position() or elapsed) - 5)
  elseif key == "l" or key == "right" then
    seek_to((video and video:position() or elapsed) + 5)
  elseif key == "r" then
    seek_to(0)
    playing = true
    if video then video:play() end
  elseif key == "b" then
    backend_index = backend_index % #backends + 1
    chart:set_backend(backends[backend_index])
    log:print("chart backend", backends[backend_index])
  end
end

local function mousepressed(x, y, button)
  log:print("click", button, "at", x, y)
  if button ~= "left" then return end
  if y == tabs_rect.y then
    tabs:tab_at_click(tabs_rect, x)
  elseif x >= list_rect.x and x < list_rect.x + list_rect.width then
    selection:select_at_click(list_rect, y)
  end
end

local function wheelmoved(_, dy)
  if dy > 0 then
    selection:select_prev()
  elseif dy < 0 then
    selection:select_next()
  end
end

local function mousemoved(x, y)
  if tabs.selected == 1 and selection.selected == 3 then chart:hover(x, y) end
end

tui.run({
  target_fps = 30,
  blitter = blitter,
  load = load,
  update = update,
  draw = draw,
  keypressed = keypressed,
  mousepressed = mousepressed,
  mousemoved = mousemoved,
  wheelmoved = wheelmoved,
})
