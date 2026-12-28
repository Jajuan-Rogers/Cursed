-- Studio showcase with Media, Charts and Input tabs.
-- 1/2/3 or tab switch tabs, q quits. Media: space pauses, r restarts, h/l seek 5s.
-- Charts: b cycles the chart backend, the mouse moves the crosshair.
-- Input: j/k or click and wheel select an event.
--   luajit examples/studio_demo.lua [--blitter=auto|kgp|sextant|halfblock] [video-file]
-- Without a file the video is a procedural animation. A file needs the media shim.
local bit = require("bit")
local tui = require("cursed")

local band = bit.band
local IMG_W, IMG_H = 128, 72
local POINTS = 64
local MAX_EVENTS = 50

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

local tabs, stats, gauge, spark, bars, canvas, chart, events, inspector
local video, animation, still
local selection = tui.ListState.new({ selected = 1 })
local tabs_rect = { x = 1, y = 1, width = 0, height = 0 }
local list_rect = { x = 1, y = 1, width = 0, height = 0 }

local items = { "Waiting for input..." }
local details = { "Press keys, click or scroll." }
local presses, repeats, releases, mouse_count = 0, 0, 0, 0

local frame_times, xs, ys, wave_x, wave_y = {}, {}, {}, {}, {}
local rows = {
  { "FPS", "0.0" },
  { "Frame", "0us" },
  { "Blitter", blitter },
  { "Chart", "-" },
  { "Video", "0x0" },
  { "Position", "0.0s" },
}
local playing = true
local elapsed, clock, step = 0, 0, 0
local frames, fps_time = 0, 0

local function pattern(x, y)
  return band(x * 2 + step, 255), band(y * 4 + step, 255), band(x + y - step, 255)
end

local function gradient(x, y)
  return math.floor((x - 1) * 255 / (IMG_W - 1)), math.floor((y - 1) * 255 / (IMG_H - 1)), 160
end

local function refresh_inspector()
  inspector:set_text({
    "Selected event:",
    details[selection.selected or #details] or "No event selected.",
    "",
    "press=" .. presses .. " repeat=" .. repeats .. " release=" .. releases
      .. " mouse=" .. mouse_count,
    "",
    "1/2/3 or tab: switch tabs",
    "j/k, click or wheel: select",
    "q or Ctrl+C: quit",
  })
end

local function add_event(description, mods)
  local detail = description
  if mods.ctrl then detail = detail .. " +Ctrl" end
  if mods.alt then detail = detail .. " +Alt" end
  if mods.shift then detail = detail .. " +Shift" end
  if mods.super then detail = detail .. " +Super" end
  items[#items + 1] = description
  details[#details + 1] = detail
  if #items > MAX_EVENTS then
    table.remove(items, 1)
    table.remove(details, 1)
  end
  events:set_items(items)
  selection.item_count = #items
  selection.selected = #items
  refresh_inspector()
end

local function refresh_stats(fps, frame_us)
  local media = video or animation
  rows[1][2] = string.format("%.1f", fps)
  rows[2][2] = string.format("%.0fus", frame_us)
  rows[4][2] = chart:active_backend() or backends[backend_index]
  rows[5][2] = media.width .. "x" .. media.height
  local position = video and (video:position() or 0) or elapsed
  rows[6][2] = string.format("%.1fs", position)
  stats:set_rows(rows)
end

local function paint(c)
  c:polyline(wave_x, wave_y, POINTS, "cyan")
  c:line(0, -2, 20, -2, "blue")
  c:line(0, 2, 20, 2, "blue")
  local cx = 10 + math.cos(clock * 1.3) * 4
  local cy = math.sin(clock * 1.8) * 1.2
  c:circle(cx, cy, 0.8, "orange")
  c:point(cx, cy, "white")
  c:label(0.4, 1.55, "sin(x)", "green")
  c:label(15.5, -1.55, "orbit", "orange")
end

local function load()
  tabs = tui.tabs({ "1 Media", "2 Charts", "3 Input" })
  stats = tui.table({
    header = { "Metric", "Value" },
    rows = rows,
    widths = { 8, "*" },
    title = "Telemetry",
    border = "rounded",
  })
  gauge = tui.gauge({ title = "Progress", border = "rounded",
    gauge_style = { fg = "black", bg = "green" } })

  for i = 1, 72 do frame_times[i] = 0 end
  spark = tui.sparkline({ data = frame_times, max = 66000, title = "Frame time (us)",
    border = "rounded" })
  local values = {}
  for i = 1, 10 do values[i] = { label = tostring(i), value = 50 } end
  bars = tui.barchart({ bars = values, max = 100, bar_width = 2, title = "BarChart",
    border = "rounded" })
  for i = 1, POINTS do
    xs[i] = (i - 1) * 8 / (POINTS - 1)
    ys[i] = 0
    wave_x[i] = (i - 1) * 20 / (POINTS - 1)
    wave_y[i] = 0
  end
  canvas = tui.canvas({ x = { min = 0, max = 20 }, y = { min = -2, max = 2 }, draw = paint,
    title = "Braille Canvas", border = "rounded" })
  chart = tui.chart({
    x = { min = 0, max = 8 },
    y = { min = -1.5, max = 1.5 },
    series = { { name = "signal", kind = "line", color = "cyan" } },
  })

  events = tui.list({ items = items, title = "Event List", border = "rounded",
    highlight_symbol = "> " })
  selection.item_count = #items
  inspector = tui.paragraph({ wrap = true, title = "Input Inspector", border = "rounded" })
  refresh_inspector()

  if path then
    video = tui.video(path, { title = "Media Playback", border = "rounded" })
  else
    animation = tui.image.blank(IMG_W, IMG_H, { title = "Media Playback", border = "rounded" })
    animation:fill_fn(pattern)
  end
  still = tui.image.blank(IMG_W, IMG_H, { title = "Image", border = "rounded" })
  still:fill_fn(gradient)
  refresh_stats(0, 0)
end

local function update(dt)
  clock = clock + dt
  if playing then elapsed = elapsed + dt end

  for i = 1, #frame_times - 1 do frame_times[i] = frame_times[i + 1] end
  frame_times[#frame_times] = math.floor(dt * 1000000)

  if tabs.selected == 1 then
    if animation and playing then
      step = math.floor(elapsed * 40)
      animation:fill_fn(pattern)
    end
    if video then
      local duration = video.duration or 0
      gauge:set_ratio(duration > 0 and (video:position() or 0) / duration or 0)
    else
      gauge:set_ratio(elapsed % 10 / 10)
    end
  elseif tabs.selected == 2 then
    for i = 1, #bars.bars do
      bars.bars[i].value = 50 + 45 * math.sin(clock * 1.3 + i * 0.8)
    end
    for i = 1, POINTS do
      ys[i] = math.sin(xs[i] + clock * 2)
      wave_y[i] = math.sin(wave_x[i] * 0.8 + clock * 1.8)
    end
    chart:set("signal", xs, ys, POINTS)
  end

  frames, fps_time = frames + 1, fps_time + dt
  if fps_time >= 0.5 then
    refresh_stats(frames / fps_time, fps_time / frames * 1000000)
    frames, fps_time = 0, 0
  end
end

local function copy_rect(to, from)
  to.x, to.y, to.width, to.height = from.x, from.y, from.width, from.height
end

local function draw(g)
  local header, body = g.split_v(1, "*")
  copy_rect(tabs_rect, header)
  g.draw(tabs, header)
  list_rect.width = 0

  if tabs.selected == 1 then
    local left, right = g.split_h(body, "*", "36%")
    local viewport, playback = g.split_v(left, "*", 3)
    local picture, telemetry = g.split_v(right, "40%", "*")
    g.draw(video or animation, viewport)
    g.draw(gauge, playback)
    g.draw(still, picture)
    g.draw(stats, telemetry)
  elseif tabs.selected == 2 then
    local top, middle, bottom = g.split_v(body, 4, 7, "*")
    local drawing, plot = g.split_h(bottom, "*", "*")
    g.draw(spark, top)
    g.draw(bars, middle)
    g.draw(canvas, drawing)
    local title = g.box(plot, "Chart (b backend)")
    g.draw(chart, title)
  else
    local left, right = g.split_h(body, "38%", "*")
    copy_rect(list_rect, left)
    g.draw(events, left, selection)
    g.draw(inspector, right)
  end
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

local function media_key(key)
  if key == " " or key == "space" then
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
  end
end

local function select_event(move)
  if move < 0 then selection:select_prev() else selection:select_next() end
  refresh_inspector()
end

local function keypressed(key, mods)
  if mods.is_repeat then repeats = repeats + 1 else presses = presses + 1 end
  -- Selection keys are not logged, or each one would move the selection to itself.
  if tabs.selected == 3 and (key == "j" or key == "down") then return select_event(1) end
  if tabs.selected == 3 and (key == "k" or key == "up") then return select_event(-1) end
  add_event((mods.is_repeat and "Key repeat " or "Key press ") .. key, mods)

  if key == "q" then
    tui.quit()
  elseif key == "1" then
    tabs.selected = 1
  elseif key == "2" then
    tabs.selected = 2
  elseif key == "3" then
    tabs.selected = 3
  elseif key == "tab" then
    tabs.selected = tabs.selected % 3 + 1
  elseif key == "b" then
    backend_index = backend_index % #backends + 1
    chart:set_backend(backends[backend_index])
  elseif tabs.selected == 1 then
    media_key(key)
  end
end

local function keyreleased(key, mods)
  releases = releases + 1
  add_event("Key release " .. key, mods)
end

local function add_mouse(kind, x, y, mods)
  mouse_count = mouse_count + 1
  add_event("Mouse " .. kind .. " at " .. x .. "," .. y, mods)
end

local function mousepressed(x, y, button, mods)
  if y == tabs_rect.y then
    add_mouse("down " .. button, x, y, mods)
    if button == "left" then tabs:tab_at_click(tabs_rect, x) end
  elseif x >= list_rect.x and x < list_rect.x + list_rect.width then
    mouse_count = mouse_count + 1
    if button == "left" then selection:select_at_click(list_rect, y) end
    refresh_inspector()
  else
    add_mouse("down " .. button, x, y, mods)
  end
end

local function mousereleased(x, y, button, mods)
  if x >= list_rect.x and x < list_rect.x + list_rect.width then return end
  add_mouse("up " .. button, x, y, mods)
end

local function mousemoved(x, y)
  if tabs.selected == 2 then chart:hover(x, y) end
end

local function wheelmoved(_, dy, mods)
  mouse_count = mouse_count + 1
  if tabs.selected == 3 and dy ~= 0 then
    select_event(-dy)
  else
    add_event("Mouse wheel " .. dy, mods)
  end
end

tui.run({
  target_fps = 30,
  blitter = blitter,
  load = load,
  update = update,
  draw = draw,
  keypressed = keypressed,
  keyreleased = keyreleased,
  mousepressed = mousepressed,
  mousereleased = mousereleased,
  mousemoved = mousemoved,
  wheelmoved = wheelmoved,
})
