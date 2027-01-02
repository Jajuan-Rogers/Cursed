local function find_root()
  local script = (arg and arg[0]) or "tests/bench_audit.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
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

local ffi = require("ffi")
local jit = require("jit")
local jitu = require("jit.util")
local vmdef = require("jit.vmdef")
local posix = require("cursed.ffi.posix")
local tui = require("cursed")

local function check(condition, message)
  if not condition then error(message or "audit assertion failed", 2) end
  return condition
end

local trace_starts = 0
local trace_stops = 0
local total_aborts = 0
local nyi_seen = {}
local nyi_list = {}
-- "Register coalescing too complex" is not about the code: the trace that LuaJIT happened to
-- pick has too many values for the registers. It picks another one later. That is fine while
-- it warms up, but not when frames are measured.
local COALESCING = "register coalescing too complex"
local measuring = false
local abort_seen = {}
local abort_list = {}

local function location_of(func, pc)
  local ok, info = pcall(jitu.funcinfo, func, pc)
  if ok and info then
    if info.loc then return info.loc end
    if info.ffid and vmdef.ffnames then
      return vmdef.ffnames[info.ffid] or "C"
    end
  end
  return "?"
end

local function format_abort_reason(otr, oex)
  if type(otr) == "number" then
    local template = vmdef.traceerr and vmdef.traceerr[otr]
    if template == nil then return "trace error " .. tostring(otr) end
    local info = oex
    if template == "NYI: bytecode %s" and type(info) == "number" then
      local oidx = 6 * info
      info = string.sub(vmdef.bcnames, oidx + 1, oidx + 6)
    elseif type(info) == "function" then
      info = location_of(info, 0)
    end
    local ok, formatted = pcall(string.format, template, info)
    if ok then return formatted end
    return template .. " (" .. tostring(info) .. ")"
  end
  return tostring(otr)
end

local function on_trace(what, tr, func, pc, otr, oex)
  if what == "start" then
    trace_starts = trace_starts + 1
  elseif what == "stop" then
    trace_stops = trace_stops + 1
  elseif what == "abort" then
    total_aborts = total_aborts + 1
    local reason = format_abort_reason(otr, oex)
    local loc = location_of(func, pc)
    local key = reason .. " @ " .. loc
    if reason:find("NYI", 1, true) ~= nil
      or reason:find("not yet implemented", 1, true) ~= nil then
      if not nyi_seen[key] and (measuring or not reason:find(COALESCING, 1, true)) then
        nyi_seen[key] = true
        nyi_list[#nyi_list + 1] = key
      end
    else
      if not abort_seen[key] then
        abort_seen[key] = true
        abort_list[#abort_list + 1] = key
      end
    end
  end
end

jit.attach(on_trace, "trace")

local function reset_events()
  trace_starts = 0
  trace_stops = 0
  total_aborts = 0
  nyi_seen = {}
  nyi_list = {}
  abort_seen = {}
  abort_list = {}
end

-- The most microseconds that a frame may take: 2.5 times the slowest of the CI machines (x64
-- and ARM Linux, macOS) in January 2027. Loops that LuaJIT gives up on cost ten times more.
-- Make the code faster instead of raising a limit.
local MAX_US = {
  full_stack_render = 170,
  layout_and_canvas = 150,
  blitter_halfblock = 77,
  blitter_sextant = 930,
  blitter_octant = 1350,
  parser_feed = 3.5,
  markup_parse = 3,
  raster_canvas_sextant = 460,
  raster_canvas_kgp = 1400,
  chart_pixel = 570,
  chart_braille = 730,
  chart_sextant = 590,
  chart_ascii = 350,
  chart_heatmap = 150,
  color_lerp_rgb = 0.1,
  color_lerp_oklab = 0.4,
  gradient_sample = 0.1,
  spring_step = 0.1,
  kgp_shm_diff = 2.7,
  kgp_shm_diff_tmux = 6,
  buffer_set_string_ascii = 0.8,
  buffer_set_string_cjk = 28,
  buffer_set_bytes_ascii = 0.8,
  buffer_set_bytes_cjk = 56,
  outbuf_numbers = 9.2,
  chart_pixel_640_area = 4400,
  layer1_text_layout = 110,
  layer1_selection = 1000,
  layer1_events = 76,
  layer1_chart = 3600,
  layer1_widgets = 120,
  layer1_new_widgets = 460,
  layer1_terminal_repl = 160,
  love_graphics = 310,
  love_gui = 220,
  love_layers = 480,
  love_textbox = 750,
  love_inline = 60,
  sixel_still = 90,
  sixel_graphic = 450,
  sixel_photo = 30000,
}

local MAX_GC_KB = 128
-- A trace that LuaJIT compiles late is memory too, and some take 100 KB. Frames during which
-- that happened are measured again. Code that leaks or allocates is over the limit each time.
local MAX_WINDOWS = 4

local function measure(frames, fn)
  collectgarbage("collect")
  collectgarbage("collect")
  local gc_before = collectgarbage("count")
  collectgarbage("stop")
  local alloc_before = collectgarbage("count")
  local start = posix.monotonic_sec()
  local loop_ok, loop_err = pcall(function()
    for _ = 1, frames do fn() end
  end)
  local elapsed = posix.monotonic_sec() - start
  local alloc_after = collectgarbage("count")
  collectgarbage("restart")
  if not loop_ok then error(loop_err, 0) end
  collectgarbage("collect")
  collectgarbage("collect")
  return elapsed, math.max(0, alloc_after - alloc_before),
    math.max(0, collectgarbage("count") - gc_before)
end

-- `max_alloc_kb` limits everything allocated by the measured frames with the
-- collector stopped, which gc_delta cannot see because it is taken after a collect.
local function run_workload(name, warmup, frames, fn, post_warmup, max_alloc_kb)
  reset_events()
  if type(jit.flush) == "function" then pcall(jit.flush) end
  for _ = 1, warmup do fn() end
  post_warmup = tonumber(post_warmup) or 0
  for _ = 1, post_warmup do fn() end
  local max_us = check(MAX_US[name], name .. ": has no limit in MAX_US")
  local elapsed, alloc_delta_kb, gc_delta = math.huge, nil, nil
  measuring = true
  for _ = 1, MAX_WINDOWS do
    local stops_before = trace_stops
    local window
    window, alloc_delta_kb, gc_delta = measure(frames, fn)
    -- Other processes can only make it slower, so the fastest measurement counts.
    elapsed = math.min(elapsed, window)
    local too_slow = elapsed * 1000000 / frames > max_us
    local too_large = gc_delta >= MAX_GC_KB or alloc_delta_kb > (max_alloc_kb or math.huge)
    if not too_slow and (not too_large or trace_stops == stops_before) then break end
  end
  measuring = false
  local alloc_b_per_frame = alloc_delta_kb * 1024 / frames
  local avg_us = elapsed * 1000000 / frames
  local fps = frames / elapsed
  print(string.format(
    "[AUDIT] %s: frames=%d time=%.4fs avg=%.2fus/frame fps=%.1f gc_delta=%.1fKB alloc=%.1fB/frame traces=%d/%d aborts=%d nyi=%d",
    name, frames, elapsed, avg_us, fps, gc_delta, alloc_b_per_frame,
    trace_starts, trace_stops, total_aborts, #nyi_list
  ))
  if #nyi_list > 0 then
    for i = 1, #nyi_list do
      print("  [NYI] " .. nyi_list[i])
    end
  end
  if #abort_list > 0 and os.getenv("CURSED_BENCH_VERBOSE") then
    for i = 1, #abort_list do
      print("  [ABORT] " .. abort_list[i])
    end
  end
  check(#nyi_list == 0, name .. ": hot path has NYI trace aborts")
  check(gc_delta < MAX_GC_KB, name .. ": GC delta too large: " .. tostring(gc_delta) .. "KB")
  check(avg_us <= max_us, string.format("%s: too slow: %.2fus/frame, limit %gus",
    name, avg_us, max_us))
  if max_alloc_kb then
    print(string.format("[AUDIT] %s: gc_stopped_alloc=%.1fKB limit=%dKB",
      name, alloc_delta_kb, max_alloc_kb))
    check(alloc_delta_kb <= max_alloc_kb, name .. ": GC-stopped allocation too large: "
      .. tostring(alloc_delta_kb) .. "KB")
  end
  return avg_us
end

local function discard_write(ptr, len)
  return len
end

local function make_full_stack_workload()
  local renderer = tui.Renderer.new(80, 24, discard_write)
  local size = { cols = 80, rows = 24, xpixel = 640, ypixel = 384 }
  local root_constraints = {
    tui.Constraint.percentage(34),
    tui.Constraint.fill(1),
  }
  local root_opts = { spacing = 1 }
  local left_constraints = {
    tui.Constraint.length(1),
    tui.Constraint.fill(1),
    tui.Constraint.length(4),
  }
  local left_opts = { spacing = 0 }
  local right_constraints = {
    tui.Constraint.fill(1),
    tui.Constraint.length(3),
    tui.Constraint.length(4),
    tui.Constraint.length(5),
  }
  local right_opts = { spacing = 0 }
  local root_rects = {}
  local left_rects = {}
  local right_rects = {}

  local tabs = tui.Tabs.new({
    titles = { "Media", "Charts", "Input" },
    selected = 1,
    highlight_style = { fg = tui.Color.rgb(255, 255, 255), bg = tui.Color.rgb(40, 80, 160) },
  })
  local list = tui.List.new({
    items = { { text = "Video" }, { text = "Image" }, { text = "Charts" }, { text = "Input" } },
    highlight_symbol = "> ",
    block = tui.Block.new({ title = "Views" }),
  })
  local paragraph = tui.Paragraph.new({
    text = "Immediate-mode dashboard audit\n"
      .. "All widgets render without per-frame allocation",
    wrap = true,
    style = { fg = tui.Color.rgb(220, 230, 240), bg = tui.Color.rgb(20, 24, 32) },
    block = tui.Block.new({ title = "Notes" }),
  })
  local table_rows = {
    { "FPS", "60.0" },
    { "Frame", "210us" },
    { "GC", "0KB" },
    { "Blitter", "sextant" },
  }
  local table_widget = tui.Table.new({
    header = { "Metric", "Value" },
    rows = table_rows,
    widths = { tui.Constraint.length(10), tui.Constraint.fill(1) },
    header_style = { fg = tui.Color.rgb(180, 220, 255) },
    style = { fg = tui.Color.rgb(230, 235, 245), bg = tui.Color.rgb(24, 28, 40) },
    block = tui.Block.new({ title = "Stats" }),
  })
  local table_state = tui.TableState.new({ selected = 1 })
  local gauge = tui.Gauge.new({
    ratio = 0.35,
    label = "Playback",
    gauge_style = { fg = tui.Color.rgb(90, 230, 150), bg = tui.Color.rgb(24, 70, 48) },
    block = tui.Block.new({ title = "Progress" }),
  })
  local spark_data = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }
  local sparkline = tui.Sparkline.new({ data = spark_data, max = 10, direction = "rtl" })
  local bar_values = { 3, 6, 2, 8, 5 }
  local bars = {}
  for i = 1, #bar_values do
    bars[i] = { label = "B" .. i, value = bar_values[i] }
  end
  local bar_chart = tui.BarChart.new({
    bars = bars,
    max = 10,
    bar_width = 1,
    bar_gap = 1,
  })
  local canvas = tui.Canvas.new({
    x_bounds = { 0, 10 },
    y_bounds = { -1, 1 },
  })
  local canvas_rect = { x = 1, y = 1, width = 10, height = 4 }
  local frame_index = 0
  local canvas_paint = function(ctx)
    local phase = frame_index * 0.1
    local prev_y = nil
    for i = 0, 20 do
      local x = i * 0.5
      local y = math.sin(phase + x)
      if prev_y ~= nil then
        ctx:line(x - 0.5, prev_y, x, y, tui.Color.rgb(80, 220, 255))
      end
      prev_y = y
    end
    local cx = 5 + math.cos(phase) * 2
    local cy = 0.5 + math.sin(phase) * 0.5
    ctx:circle(cx, cy, 0.7, tui.Color.rgb(255, 180, 80))
    ctx:label(0, 0.9, "sine", tui.Color.rgb(220, 255, 220))
  end

  local function draw_frame(frame)
    frame_index = frame_index + 1
    tabs.selected = (frame_index % 3) + 1
    table_state.selected = (frame_index % 4) + 1
    local s = frame_index % 10
    for i = 1, #spark_data do
      spark_data[i] = ((i + s) % 10) + 1
    end
    for i = 1, #bars do
      bars[i].value = ((frame_index + i * 2) % 10) + 1
    end
    gauge.ratio = 0.2 + (frame_index % 60) / 100

    tui.Layout.split(frame.area, "horizontal", root_constraints, root_opts, root_rects)
    local left = root_rects[1]
    local right = root_rects[2]
    tui.Layout.split(left, "vertical", left_constraints, left_opts, left_rects)
    tui.Layout.split(right, "vertical", right_constraints, right_opts, right_rects)

    frame:render_widget(tabs, left_rects[1])
    frame:render_widget(list, left_rects[2])
    frame:render_widget(paragraph, left_rects[3])
    frame:render_stateful_widget(table_widget, right_rects[1], table_state)
    frame:render_widget(gauge, right_rects[2])
    frame:render_widget(sparkline, tui.Rect.new(right_rects[3].x, right_rects[3].y,
      right_rects[3].width, 1))
    frame:render_widget(bar_chart, tui.Rect.new(right_rects[3].x, right_rects[3].y + 1,
      right_rects[3].width, 3))
    canvas_rect.x = right_rects[4].x
    canvas_rect.y = right_rects[4].y
    canvas_rect.width = right_rects[4].width
    canvas_rect.height = right_rects[4].height
    if canvas_rect.width > 0 and canvas_rect.height > 0 then
      canvas:render(frame, canvas_rect, canvas_paint)
    end
  end

  return function()
    renderer:draw(size, draw_frame)
  end
end

local function make_blitter_workload(mode)
  local w, h = 640, 360
  local rgba = ffi.new("uint8_t[?]", w * h * 4)
  for i = 0, w * h - 1 do
    local off = i * 4
    rgba[off] = i % 256
    rgba[off + 1] = (i * 3) % 256
    rgba[off + 2] = (i * 7) % 256
    rgba[off + 3] = 255
  end
  local buffer = tui.Buffer.new(120, 40)
  local rect = tui.Rect.new(1, 1, 120, 40)
  local opts = { fit = "stretch" }
  local blit = tui.Blitter[mode]
  return function()
    blit(buffer, rect, rgba, w, h, opts)
  end
end

local function make_canvas_workload()
  local renderer = tui.Renderer.new(80, 24, discard_write)
  local size = { cols = 80, rows = 24, xpixel = 640, ypixel = 384 }
  local canvas = tui.Canvas.new({ x_bounds = { 0, 20 }, y_bounds = { -2, 2 } })
  local rect = tui.Rect.new(1, 1, 80, 24)
  local xs = {}
  local ys = {}
  for i = 1, 40 do
    xs[i] = (i - 1) * 0.5
    ys[i] = math.sin(i * 0.15)
  end
  local tick = 0
  local function paint(ctx)
    tick = tick + 1
    local phase = tick * 0.05
    for i = 1, #xs do
      ys[i] = math.sin(i * 0.15 + phase)
    end
    ctx:polyline(xs, ys, #xs, tui.Color.rgb(80, 220, 255))
    ctx:rect(1, -1, 18, 2, tui.Color.rgb(120, 255, 120))
    ctx:circle(10 + math.cos(phase) * 3, math.sin(phase), 0.8,
      tui.Color.rgb(255, 160, 80))
    ctx:label(0, 1.8, "canvas audit", tui.Color.rgb(255, 255, 255))
  end
  local function draw(frame)
    canvas:render(frame, rect, paint)
  end
  return function()
    renderer:draw(size, draw)
  end
end

local bench_cleanups = {}
-- Run after every workload, so that shared memory never outlives the one using it.
local shm_cleanups = {}

local function run_cleanups(list)
  for i = #list, 1, -1 do
    local ok, err = pcall(list[i])
    if not ok then io.stderr:write("cleanup failed: ", tostring(err), "\n") end
    list[i] = nil
  end
end

-- The segments of this process are named lt_<pid>_<n>.
local function own_shm_segments()
  local found = {}
  local prefix = "lt_" .. posix.getpid() .. "_"
  local pipe = io.popen("ls -1 /dev/shm 2>/dev/null")
  if pipe then
    for line in pipe:lines() do
      if line:sub(1, #prefix) == prefix then found[#found + 1] = line end
    end
    pipe:close()
  end
  return found
end

-- Registered before the first upload, so a failed setup is cleaned up too.
local function new_shm_manager(sink, tmux_mode)
  local manager = tui.ImageManager.new({ mode = "shm", tmux_mode = tmux_mode })
  shm_cleanups[#shm_cleanups + 1] = function() manager:unlink_shm() end
  shm_cleanups[#shm_cleanups + 1] = function() manager:cleanup(sink) end
  return manager
end

local function make_kgp_workload()
  local sink = { write = function(self, chunk) return #chunk end }
  local manager = new_shm_manager(sink, false)
  local w, h = 16, 8
  local rgba = ffi.new("uint8_t[?]", w * h * 4)
  for i = 0, w * h * 4 - 1 do rgba[i] = (i * 7) % 256 end
  local image_id = assert(manager:upload_rgba(rgba, w, h))
  assert(manager:place(image_id, 1, 1, 16, 8, {}))
  manager:diff_and_emit(sink)
  local frame = 0
  return function()
    frame = frame + 1
    if frame % 30 == 0 then
      manager:update_rgba(image_id, rgba, w, h)
    end
    manager:diff_and_emit(sink)
  end
end

local function make_parser_workload()
  local parser = tui.Parser.new()
  local events = {}
  local input = "\x1b[97;1:2u\x1b[1;2:3A\x1b[<0;10;5M\x1b[27u"
  return function()
    for i = #events, 1, -1 do events[i] = nil end
    parser:feed(input, nil, events)
  end
end

local function make_markup_workload()
  local spans = {}
  local sample = "[bold red]Hello[/] [italic #ff8800 on #111111]world[/] "
    .. "[rgb(10,200,30)]numbers 123[/] [color(208)]ansi[/] [[literal]]"
  return function()
    local n = tui.Markup.parse(sample, spans)
    if n < 1 then error("markup parse returned no spans") end
  end
end

local function make_raster_workload(backend)
  local frame_buffer = tui.Buffer.new(24, 10)
  local cell_px = { w = 4, h = 4 }
  local frame = tui.Frame.new({
    buffer = frame_buffer,
    area = tui.Rect.new(1, 1, 24, 10),
    cell_px = cell_px,
    blitter = backend == "kgp" and "kgp" or "sextant",
  })
  local rect = tui.Rect.new(1, 1, 8, 4)
  local canvas = tui.RasterCanvas.new()
  local manager, sink
  if backend == "kgp" then
    manager = tui.ImageManager.new({
      tmux_mode = false, use_shm = false, direct = true,
    })
    frame.image_manager = manager
    sink = { write = function(self, chunk) return #chunk end }
    bench_cleanups[#bench_cleanups + 1] = function()
      pcall(manager.cleanup, manager, sink)
      if manager.unlink_shm then pcall(manager.unlink_shm, manager) end
    end
  end
  local count = 1000
  local xs = {}
  local waves = { {}, {}, {} }
  for i = 1, count do
    xs[i] = (i - 1) * 31 / (count - 1)
    local s = math.sin(i * 0.09)
    waves[1][i] = 12 + s * 8
    waves[2][i] = 12 + math.sin(i * 0.13 + 1.4) * 7
    waves[3][i] = 12 + math.cos(i * 0.07 - 0.8) * 9
  end
  local blit_opts = { blitter = backend == "kgp" and "kgp" or "sextant" }
  return function()
    if backend == "kgp" then
      canvas:resize(32, 16)
    else
      canvas:resize(16, 12)
    end
    canvas:clear(0, 0, 0, 255)
    local y1, y2, y3 = waves[1], waves[2], waves[3]
    for i = 2, count do
      local x0, x1 = xs[i - 1], xs[i]
      canvas:aa_line(x0, y1[i - 1], x1, y1[i], 80, 220, 255, 255)
      canvas:aa_line(x0, y2[i - 1], x1, y2[i], 255, 170, 80, 255)
      canvas:aa_line(x0, y3[i - 1], x1, y3[i], 130, 255, 150, 255)
    end
    canvas:blit_to_frame(frame, rect, blit_opts)
    if manager then
      manager:diff_and_emit(sink)
    end
  end
end

local function make_chart_workload(backend)
  local ffi = require("ffi")
  local frame_buffer = tui.Buffer.new(24, 10)
  local cell_px = { w = 2, h = 4 }
  local frame = tui.Frame.new({
    buffer = frame_buffer,
    area = tui.Rect.new(1, 1, 24, 10),
    cell_px = cell_px,
    blitter = backend == "pixel" and "kgp" or "sextant",
  })
  local manager, sink
  if backend == "pixel" then
    manager = tui.ImageManager.new({
      tmux_mode = false, use_shm = false, direct = true,
    })
    frame.image_manager = manager
    sink = { write = function(self, chunk) return #chunk end }
    bench_cleanups[#bench_cleanups + 1] = function()
      pcall(manager.cleanup, manager, sink)
      if manager.unlink_shm then pcall(manager.unlink_shm, manager) end
    end
  end
  local n = 1000
  local xs = ffi.new("double[?]", n)
  local ys1 = ffi.new("double[?]", n)
  local ys2 = ffi.new("double[?]", n)
  local ys3 = ffi.new("double[?]", n)
  for i = 0, n - 1 do
    local t = i * 8 / (n - 1)
    xs[i] = t
    ys1[i] = math.sin(t) + math.cos(t * 2.1) * 0.2
    ys2[i] = math.cos(t * 1.3) * 0.6
    ys3[i] = math.sin(t * 0.7 + 1.0) * 0.5
  end
  local chart = tui.Chart.new({
    backend = backend,
    x_bounds = { 0, 8 },
    y_bounds = { -1.4, 1.4 },
  })
  chart:line(xs, ys1, { count = n, name = "line", color = "cyan" })
  chart:area(xs, ys2, { count = n, name = "area", color = "orange" })
  chart:scatter(xs, ys3, { count = n, name = "scatter", marker = "dot",
    size = 1, color = "spring_green" })
  local rect = tui.Rect.new(1, 1, 24, 10)
  local update_index = 0
  return function()
    update_index = update_index + 1
    local idx = update_index % n
    ys1[idx] = math.sin(idx * 0.01 + update_index * 0.001) * 0.9
    ys2[idx] = math.cos(idx * 0.01) * 0.5
    ys3[idx] = math.sin(idx * 0.02) * 0.4
    chart:update_series(1, xs, ys1, n)
    chart:update_series(2, xs, ys2, n)
    chart:update_series(3, xs, ys3, n)
    chart:render(frame, rect)
    if manager then manager:diff_and_emit(sink) end
  end
end

local function make_heatmap_workload()
  local ffi = require("ffi")
  local frame_buffer = tui.Buffer.new(24, 10)
  local frame = tui.Frame.new({
    buffer = frame_buffer,
    area = tui.Rect.new(1, 1, 24, 10),
    cell_px = { w = 2, h = 4 },
    blitter = "sextant",
  })
  local cols, rows = 32, 32
  local grid = ffi.new("double[?]", cols * rows)
  for r = 0, rows - 1 do
    for c = 0, cols - 1 do
      grid[r * cols + c] = (math.sin(c * 0.25) + math.cos(r * 0.21) + 2) / 4
    end
  end
  local chart = tui.Chart.new({ backend = "sextant" })
  chart:heatmap(grid, { rows = rows, cols = cols, min = 0, max = 1,
    colormap = "viridis" })
  local rect = tui.Rect.new(1, 1, 24, 10)
  local tick = 0
  return function()
    tick = tick + 1
    grid[tick % (cols * rows)] = (math.sin(tick * 0.01) + 1) * 0.5
    chart:update_series(1, nil, grid, cols * rows)
    chart:render(frame, rect)
  end
end

local function make_lerp_rgb_workload()
  local c1 = tui.Color.rgb(255, 32, 64)
  local c2 = tui.Color.rgb(32, 192, 255)
  local i = 0
  return function()
    i = (i + 1) % 1000
    return tui.Color.lerp_rgb(c1, c2, i / 999)
  end
end

local function make_lerp_oklab_workload()
  local c1 = tui.Color.rgb(255, 32, 64)
  local c2 = tui.Color.rgb(32, 192, 255)
  local i = 0
  return function()
    i = (i + 1) % 1000
    return tui.Color.lerp_oklab(c1, c2, i / 999)
  end
end

local function make_gradient_sample_workload()
  local grad = tui.Color.gradient({
    tui.Color.rgb(255, 0, 0),
    { 0.33, tui.Color.rgb(255, 220, 0) },
    { 0.66, tui.Color.rgb(0, 255, 128) },
    tui.Color.rgb(0, 0, 255),
  }, 256)
  local i = 0
  return function()
    i = (i + 1) % 1000
    return grad:sample(i / 999)
  end
end

local function make_spring_step_workload()
  local spring = tui.Spring.new(0, { stiffness = 180, damping = 24 })
  spring:set_target(1)
  local target = 1
  local i = 0
  return function()
    i = i + 1
    if i % 30 == 0 then
      target = -target
      spring:set_target(target)
    end
    return spring:step(1 / 60)
  end
end

local workloads = {}
workloads[#workloads + 1] = {
  name = "full_stack_render",
  warmup = 1200,
  frames = 5000,
  make = make_full_stack_workload,
}
workloads[#workloads + 1] = {
  name = "layout_and_canvas",
  warmup = 1000,
  frames = 5000,
  make = make_canvas_workload,
}
workloads[#workloads + 1] = {
  name = "blitter_halfblock",
  warmup = 200,
  frames = 5000,
  make = function() return make_blitter_workload("halfblock") end,
}
workloads[#workloads + 1] = {
  name = "blitter_sextant",
  warmup = 200,
  frames = 5000,
  make = function() return make_blitter_workload("sextant") end,
}
workloads[#workloads + 1] = {
  name = "blitter_octant",
  warmup = 200,
  frames = 5000,
  make = function() return make_blitter_workload("octant") end,
}
workloads[#workloads + 1] = {
  name = "parser_feed",
  warmup = 1000,
  frames = 5000,
  make = make_parser_workload,
}

workloads[#workloads + 1] = {
  name = "markup_parse",
  warmup = 500,
  frames = 5000,
  make = make_markup_workload,
}
workloads[#workloads + 1] = {
  name = "raster_canvas_sextant",
  warmup = 2000,
  frames = 500,
  make = function() return make_raster_workload("sextant") end,
}
workloads[#workloads + 1] = {
  name = "raster_canvas_kgp",
  warmup = 2000,
  frames = 200,
  make = function() return make_raster_workload("kgp") end,
}
workloads[#workloads + 1] = {
  name = "chart_pixel",
  warmup = 3000,
  frames = 2000,
  make = function() return make_chart_workload("pixel") end,
}
workloads[#workloads + 1] = {
  name = "chart_braille",
  warmup = 200,
  frames = 2000,
  make = function() return make_chart_workload("braille") end,
}
workloads[#workloads + 1] = {
  name = "chart_sextant",
  warmup = 3000,
  frames = 2000,
  make = function() return make_chart_workload("sextant") end,
}
workloads[#workloads + 1] = {
  name = "chart_ascii",
  warmup = 10000,
  frames = 2000,
  make = function() return make_chart_workload("ascii") end,
}
workloads[#workloads + 1] = {
  name = "chart_heatmap",
  warmup = 3000,
  frames = 2000,
  make = make_heatmap_workload,
}
workloads[#workloads + 1] = {
  name = "color_lerp_rgb",
  warmup = 1000,
  frames = 100000,
  make = make_lerp_rgb_workload,
}
workloads[#workloads + 1] = {
  name = "color_lerp_oklab",
  warmup = 1000,
  frames = 100000,
  make = make_lerp_oklab_workload,
}
workloads[#workloads + 1] = {
  name = "gradient_sample",
  warmup = 1000,
  frames = 100000,
  make = make_gradient_sample_workload,
}
workloads[#workloads + 1] = {
  name = "spring_step",
  warmup = 1000,
  frames = 100000,
  make = make_spring_step_workload,
}

local function make_buffer_string_workload(sample)
  local buf = tui.Buffer.new(80, 4)
  return function()
    buf:set_string(1, 1, sample, 0x02FFFFFF, 0, 0, 80)
  end
end

local function make_buffer_bytes_workload(sample)
  local buf = tui.Buffer.new(80, 4)
  local bytes = ffi.new("uint8_t[?]", #sample)
  ffi.copy(bytes, sample, #sample)
  local len = #sample
  return function()
    buf:set_bytes(1, 1, bytes, len, 0x02FFFFFF, 0, 0, 80)
  end
end

-- The input repeats every 500 frames, so the warmup sees every digit count the
-- measured frames use. A growing input would keep compiling traces for new lengths.
local function make_outbuf_numbers_workload()
  local out = tui.OutBuf.new(512)
  local tick = 0
  return function()
    tick = tick % 500 + 1
    out:reset()
    for i = 1, 16 do
      out:append_int((i - 8) * tick * 444)
      out:append_float((i - 8) * tick * 1.644, i % 7)
    end
  end
end

local function make_chart_640_workload()
  local ffi = require("ffi")
  local frame_buffer = tui.Buffer.new(80, 24)
  local cell_px = { w = 8, h = 16 }
  local frame = tui.Frame.new({
    buffer = frame_buffer,
    area = tui.Rect.new(1, 1, 80, 24),
    cell_px = cell_px,
    blitter = "kgp",
  })
  local manager = tui.ImageManager.new({
    tmux_mode = false, use_shm = false, direct = true,
  })
  frame.image_manager = manager
  local sink = { write = function(self, chunk) return #chunk end }
  bench_cleanups[#bench_cleanups + 1] = function()
    pcall(manager.cleanup, manager, sink)
    if manager.unlink_shm then pcall(manager.unlink_shm, manager) end
  end
  local n = 1000
  local xs = ffi.new("double[?]", n)
  local ys = ffi.new("double[?]", n)
  for i = 0, n - 1 do
    local t = i * 10 / (n - 1)
    xs[i] = t
    ys[i] = math.sin(t) * 0.8
  end
  local chart = tui.Chart.new({
    backend = "pixel",
    x_bounds = { 0, 10 },
    y_bounds = { -1, 1 },
  })
  chart:area(xs, ys, { count = n, name = "area640", color = "orange" })
  local rect = tui.Rect.new(1, 1, 80, 24)
  local tick = 0
  return function()
    tick = tick + 1
    ys[tick % n] = math.cos(tick * 0.02) * 0.75
    chart:update_series(1, xs, ys, n)
    chart:render(frame, rect)
    manager:diff_and_emit(sink)
  end
end

local function make_kgp_tmux_workload()
  local sink = { write = function(self, chunk) return #chunk end }
  local manager = new_shm_manager(sink, true)
  local w, h = 32, 16
  local rgba = ffi.new("uint8_t[?]", w * h * 4)
  for i = 0, w * h * 4 - 1 do rgba[i] = (i * 11) % 256 end
  local image_id = assert(manager:upload_rgba(rgba, w, h))
  assert(manager:place(image_id, 1, 1, 32, 16, {}))
  manager:diff_and_emit(sink)
  local frame = 0
  return function()
    frame = frame + 1
    if frame % 30 == 0 then
      manager:update_rgba(image_id, rgba, w, h)
    end
    manager:diff_and_emit(sink)
  end
end

-- These create shared memory, so `make` is only called inside the audit's xpcall.
workloads[#workloads + 1] = {
  name = "kgp_shm_diff",
  warmup = 10000,
  frames = 5000,
  post_warmup = 3000,
  make = make_kgp_workload,
}
workloads[#workloads + 1] = {
  name = "kgp_shm_diff_tmux",
  warmup = 2000,
  frames = 1000,
  make = make_kgp_tmux_workload,
}

workloads[#workloads + 1] = {
  name = "buffer_set_string_ascii",
  warmup = 500,
  frames = 5000,
  make = function() return make_buffer_string_workload(string.rep("HelloWorld", 8)) end,
}
workloads[#workloads + 1] = {
  name = "buffer_set_string_cjk",
  warmup = 500,
  frames = 5000,
  make = function() return make_buffer_string_workload(string.rep("中文测试", 10)) end,
}
workloads[#workloads + 1] = {
  name = "buffer_set_bytes_ascii",
  warmup = 500,
  frames = 5000,
  make = function() return make_buffer_bytes_workload(string.rep("HelloWorld", 8)) end,
}
workloads[#workloads + 1] = {
  name = "buffer_set_bytes_cjk",
  warmup = 500,
  frames = 5000,
  make = function() return make_buffer_bytes_workload(string.rep("中文测试", 10)) end,
}
workloads[#workloads + 1] = {
  name = "outbuf_numbers",
  warmup = 10000,
  frames = 5000,
  make = make_outbuf_numbers_workload,
}
workloads[#workloads + 1] = {
  name = "chart_pixel_640_area",
  warmup = 200,
  frames = 200,
  make = make_chart_640_workload,
}

-- Drives a real Layer 1 session; only the terminal is fake. Every step is due.
local function make_layer1_workload(app, input, cols, rows)
  cols, rows = cols or 80, rows or 24
  app.terminal = {
    get_size = function() return rows, cols, cols * 8, rows * 16 end,
    poll_events = function()
      if input then return "input", input end
      return nil
    end,
  }
  app.write_fn = discard_write
  app.detect_capabilities = false
  app.image_manager_opts = { tmux_mode = false }
  local session = require("cursed.session").new(app)
  session:start()
  bench_cleanups[#bench_cleanups + 1] = function() session:close() end
  local now = 0
  return function()
    now = now + 0.02
    session:step(now)
  end
end

local function make_layer1_text_layout_workload()
  local ticks, elapsed = 0, 0
  return make_layer1_workload({
    update = function(dt)
      ticks = ticks + 1
      elapsed = elapsed + dt
    end,
    draw = function(g)
      local header, body, footer = g.split_v(3, "*", 1)
      g.color("cyan")
      g.text(g.box(header, "Layer 1"), "ticks ", ticks, "  elapsed ", elapsed, "s")
      local left, right = g.split_h(body, "30%", "2*")
      local top, bottom = g.split_v(g.inset(left, 1), "*", "*")
      g.color("white", "navy")
      g.attr("bold")
      g.text(top, "int ", ticks * 7, "\nneg ", -ticks, "\nflag ", ticks % 2 == 0)
      g.attr()
      g.decimals(3)
      g.text(bottom, "sin ", math.sin(ticks * 0.1), "\ncos ", math.cos(ticks * 0.1))
      g.color("orange")
      local inner = g.box(right, "Values")
      g.text(inner, "a ", ticks * 0.25, "\nb ", ticks * 1.5, "\nc ", ticks % 100)
      g.color("black", "white")
      g.fill(footer)
      g.print(footer.x, footer.y, "frame ", ticks, " of ", g.width, "x", g.height)
    end,
  })
end

local function make_layer1_events_workload()
  local presses, releases, moved, wheel = 0, 0, 0, 0
  return make_layer1_workload({
    auto_redraw = false,
    keypressed = function(_, mods)
      if not mods.is_repeat then presses = presses + 1 end
    end,
    keyreleased = function() releases = releases + 1 end,
    mousemoved = function(x, _, dx) moved = moved + x + dx end,
    wheelmoved = function(_, dy) wheel = wheel + dy end,
    draw = function(g)
      g.print(1, 1, presses, " ", releases, " ", moved, " ", wheel)
    end,
  }, "\x1b[97;1:1u\x1b[97;1:3u\x1b[<35;12;7M\x1b[<35;14;8M\x1b[<64;14;8M\x1b[<65;14;8M")
end

local function make_layer1_chart_workload(blitter)
  local n, two_pi = 240, 2 * math.pi
  local xs, signal, envelope, samples = {}, {}, {}, {}
  local chart = tui.chart({
    title = "Cursed live telemetry",
    x = { label = "time", min = 0, max = two_pi },
    y = { label = "value", min = -1.3, max = 1.3 },
    series = {
      { name = "envelope", kind = "area", color = "orange", alpha = 160 },
      { name = "signal", kind = "line", color = "cyan" },
      { name = "samples", kind = "scatter", color = "spring_green", marker = "circle", size = 2 },
    },
  })
  bench_cleanups[#bench_cleanups + 1] = function() chart:close() end
  for i = 1, n do xs[i] = (i - 1) * two_pi / (n - 1) end
  local ticks, phase = 0, 0
  return make_layer1_workload({
    blitter = blitter,
    update = function(dt)
      ticks = ticks + 1
      phase = (phase + dt) % two_pi
      for i = 1, n do
        local x = xs[i]
        signal[i] = math.sin(x * 3 + phase)
        envelope[i] = 0.6 + 0.4 * math.sin(x + phase)
        samples[i] = math.cos(x * 2 - phase) * 0.8
      end
      chart:set("envelope", xs, envelope)
      chart:set("signal", xs, signal)
      chart:set("samples", xs, samples, n)
    end,
    draw = function(g)
      local plot, status = g.split_v("*", 3)
      g.draw(chart, plot)
      g.text(status, "frame ", ticks, "  phase ", phase)
    end,
  })
end

-- A game-like scene with the calls of tui.graphics.
local function make_love_graphics_workload()
  local ticks = 0
  local title = { "orange", "Score ", "white", 0, "#8888ff", " \228\184\173\230\150\135" }
  local zigzag = { 60, 20, 65, 15, 70, 20, 75, 15, 80, 20 }
  local sky = { 0.1, 0.1, 0.2 }
  tui.setBackgroundColor()
  return make_layer1_workload({
    blitter = "halfblock",
    update = function() ticks = ticks + 1 end,
    draw = function()
      title[4] = ticks % 1000
      tui.setColor(sky)
      tui.rectangle("fill", 1, 1, 120, 10)
      tui.setColor("white")
      tui.print(title, 2, 1)
      tui.print(ticks % 100 / 7, 40, 1)
      tui.setColor("yellow")
      tui.circle("fill", 20 + ticks % 50, 10, 6)
      tui.circle("line", 90, 15, 8 + ticks % 3)
      tui.setColor("#ff8800")
      tui.ellipse("line", 30, 25, 10, 4)
      tui.polygon("fill", 40, 20, 52 + ticks % 4, 28, 36, 30)
      tui.polygon("line", 100, 20, 110, 28, 92, 28)
      tui.line(zigzag)
      tui.line(1, 12, 118, 12 + ticks % 9)
      tui.push("all")
      tui.translate(ticks % 10, 2)
      tui.setLineStyle("rounded")
      tui.setStyle("bold", "underline")
      tui.rectangle("line", 3, 20, 12, 5)
      tui.print("@", 5, 22)
      tui.pop()
      tui.setScissor(60, 24, 30, 8)
      tui.printf("The quick brown fox jumps over the lazy dog, again and again.", 60, 24, 28, "center")
      tui.setScissor()
      tui.points(ticks % 117 + 1, 35.5)
    end,
  }, nil, 120, 36)
end

-- See-through shapes and text on a full screen, and three layers: one is drawn anew, one
-- keeps its content, and one is half see-through and in front.
local function make_love_layers_workload()
  local ticks = 0
  local world = tui.layer()
  local hud = tui.layer({ x = 80, y = 2, width = 36, height = 10, opacity = 0.75 })
  local toast = tui.layer({ x = 20, y = 15, width = 40, height = 3, z = 5 })
  local drawn = false
  local function draw_world()
    for y = 1, 36 do
      tui.setColor("sea_green")
      tui.print("~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~ . ~", 1, y)
    end
  end
  local function draw_hud(area)
    tui.clear("#000000c0")
    tui.setColor("white")
    tui.rectangle("line", area)
    for i = 1, 8 do tui.print("Score and other numbers", 3, i + 1) end
  end
  local function draw_toast(area)
    tui.setColor("black", "gold")
    tui.rectangle("fill", area)
    tui.printf("Saved \228\184\173\230\150\135", area, "center")
  end
  return make_layer1_workload({
    blitter = "halfblock",
    update = function() ticks = ticks + 1 end,
    draw = function()
      if drawn then tui.graphics.layer(world) else tui.graphics.layer(world, draw_world) end
      drawn = true
      tui.setColor(0, 0, 0, 0.4)
      tui.rectangle("fill", 1 + ticks % 20, 1, 60, 30)
      tui.setColor(1, 0.5, 0, 0.6)
      tui.circle("fill", 60, 18, 12 + ticks % 3)
      tui.print("fading text", 5, 5)
      toast:set_opacity(0.3 + ticks % 50 / 100)
      tui.graphics.layer(toast, draw_toast)
      tui.graphics.layer(hud, draw_hud)
    end,
  }, nil, 120, 36)
end

-- Two text boxes while someone types, selects and scrolls.
local function make_love_textbox_workload()
  local ticks = 0
  local name = tui.textbox({ title = "Name", text = "J\195\169r\195\180me" })
  local notes = tui.textbox({ multiline = true, title = "Notes",
    text = ("The quick brown fox jumps over the lazy dog, \228\184\173\230\150\135. "):rep(4000)
      .. ("\nshort"):rep(200) })
  notes:set_cursor(1, 200)
  return make_layer1_workload({
    blitter = "halfblock",
    update = function()
      ticks = ticks + 1
      notes:handle_wheel(0, ticks % 40 < 20 and -1 or 1)
    end,
    draw = function()
      tui.graphics.draw(name, 1, 1, 40, 3)
      tui.graphics.draw(notes, 1, 4, 120, 33)
    end,
  }, "\27[D\27[1;2D\27[1;2D", 120, 36)
end

-- A progress display below the prompt, with lines printed above it.
local function make_love_inline_workload()
  local ticks, old_print, print_above = 0, print, nil
  local step = make_layer1_workload({
    inline = 8,
    blitter = "halfblock",
    update = function()
      ticks = ticks + 1
      if ticks % 10 == 0 then print_above("compiled another file") end
    end,
    draw = function()
      tui.rectangle("line", 1, 1, 120, 8)
      for i = 1, 6 do
        tui.print("task", 3, i + 1)
        tui.print(ticks * i % 1000, 12, i + 1)
        tui.setColor("green")
        tui.rectangle("fill", 20, i + 1, ticks * i % 90, 1)
        tui.setColor()
      end
    end,
  }, nil, 120, 36)
  -- The one of the app, while the results of the benchmarks go to the old one.
  print_above, print = print, old_print
  return step
end

-- Sixel images of 320x240 pixels. `kind` is "still" with text that changes next to it,
-- "graphic" for a few colors with a part that moves, or "photo" for new pixels in each frame.
local function make_sixel_workload(kind)
  local SixelManager = require("cursed.sixel.manager")
  local manager = SixelManager.new({})
  local renderer = tui.Renderer.new({ width = 80, height = 24, write_fn = discard_write,
    image_manager = manager, blitter = "sixel", caps = { truecolor = true, blitter = "sixel" } })
  local width, height, pictures = 320, 240, {}
  for i = 0, 3 do
    local data = ffi.new("uint32_t[?]", width * height)
    for y = 0, height - 1 do
      for x = 0, width - 1 do
        local r, g, b = math.floor(x / 40) * 30, math.floor(y / 30) * 30, 90
        if kind == "photo" then
          r = math.floor(128 + 100 * math.sin(x / 50 + i))
          g, b = math.floor(y * 255 / height), (x * 3 + y + i * 9) % 256
        elseif math.abs(x - 40 - i * 60) < 12 and math.abs(y - 100) < 12 then
          r, g, b = 255, 255, 0
        end
        data[y * width + x] = 0xFF000000 + b * 65536 + g * 256 + r
      end
    end
    pictures[i] = data
  end
  local id = manager:upload_rgba(pictures[0], width, height)
  local size = { cols = 80, rows = 24, xpixel = 640, ypixel = 384 }
  local ticks, options = 0, {}
  local function draw(frame)
    frame.buffer:set_string(50 + ticks % 20, 3, "moving", 0, 0, 0)
    manager:place(id, 2, 2, 40, 15, options)
  end
  return function()
    ticks = ticks + 1
    if kind ~= "still" then manager:update_rgba(id, pictures[ticks % 4], width, height) end
    renderer:draw(size, draw)
  end
end

-- Widgets that take input, with the lookups for the focus.
local function make_love_gui_workload()
  local ticks = 0
  local list = tui.list({ items = { "one", "two", "three" }, title = "List" })
  local boxes = {}
  for i = 1, 8 do boxes[i] = tui.checkbox("box") end
  local area = tui.scroll_area({ content_height = 40 })
  local modal = tui.modal({ title = "Sure?", width = 30, height = 6 })
  local function content()
    for i = 1, 20 do tui.print(i, 1, i) end
    tui.graphics.draw(boxes[8], 5, 3, 10, 1)
  end
  local function question(body) tui.printf("Really?", body, "center") end
  return make_layer1_workload({
    blitter = "halfblock",
    update = function() ticks = ticks + 1 end,
    draw = function()
      local top, rest = tui.rows(8, "*")
      local left, right = tui.columns(rest, 30, "*")
      tui.graphics.draw(list, tui.panel(left, "Files"))
      for i = 1, 7 do tui.graphics.draw(boxes[i], top.x, i, 10, 1) end
      tui.graphics.scrollArea(area, right, content)
      if ticks % 100 == 0 then modal:close() elseif ticks % 50 == 0 then modal:open() end
      tui.graphics.modal(modal, question)
    end,
  }, nil, 120, 36)
end

local function make_layer1_widgets_workload()
  local ticks, wave = 0, {}
  for i = 1, 32 do wave[i] = 0 end
  local style = { fg = "white", bg = "navy" }
  local tabs = tui.tabs({ titles = { "Media", "Charts" }, style = style })
  local list = tui.list({ items = { "one", "two", "three" }, title = "List", style = style })
  local rows = tui.table({ header = { "Metric", "Value" }, rows = { { "fps", 60 }, { "ms", 16 } },
    widths = { 8, "*" }, border = "rounded" })
  local text = tui.paragraph({ text = "All widgets render\nwithout allocating", wrap = true })
  local gauge = tui.gauge({ ratio = 0, label = "Load", gauge_style = "cyan" })
  local spark = tui.sparkline({ data = wave, max = 1, style = "orange" })
  local bars = tui.barchart({ bars = { { label = "a", value = 1 }, { label = "b", value = 2 } },
    bar_width = 3, max = 4 })
  local canvas = tui.canvas({ x = { min = -1, max = 1 }, y = { min = -1, max = 1 },
    draw = function(c)
      c:line(-1, -1, 1, math.sin(ticks * 0.05), "red")
      c:circle(0, 0, 0.5, "cyan")
    end })
  -- Repeats every 500 frames, so the warmup covers the full bar and the restart.
  local progress = tui.progress({ total = 500, label = "Copying", width = 10 })
  local log = tui.console({ max_lines = 50, title = "Log" })
  for i = 1, 80 do log:print("line", i) end
  local state = { selected = 1 }
  return make_layer1_workload({
    blitter = "halfblock",
    update = function()
      ticks = ticks + 1
      wave[ticks % 32 + 1] = 0.5 + 0.5 * math.sin(ticks * 0.1)
      gauge:set_ratio(ticks % 100 / 100)
      bars.bars[1].value = ticks % 4
      state.selected = ticks % 3 + 1
      progress:set_completed(ticks % 500)
    end,
    draw = function(g)
      local top, middle, low, bottom = g.split_v(1, "*", 4, 1)
      g.draw(tabs, top)
      local a, b, c = g.split_h(middle, "*", "*", "*")
      g.draw(list, a, state)
      g.draw(rows, b)
      g.draw(log, c)
      local d, e, f, h, i = g.split_h(low, "*", "*", "*", "*", "*")
      g.draw(text, d)
      g.draw(gauge, e)
      g.draw(spark, f)
      g.draw(bars, h)
      g.draw(canvas, i)
      g.draw(progress, bottom)
    end,
  })
end

-- A screen of the interactive widgets, next to an open modal whose body nests a
-- layout, a scroll area and further widgets.
local function make_layer1_new_widgets_workload()
  local ticks = 0
  local nodes = {}
  for i = 1, 20 do
    local files = {}
    for j = 1, 20 do files[j] = { label = "file " .. j, children = { "symbol 1", "symbol 2" } } end
    nodes[i] = { label = "directory " .. i, expanded = i % 2 == 1, children = files }
  end
  local slices = { { name = "cpu", value = 3 }, { name = "gpu", value = 2 },
    { name = "io", value = 1 } }
  local checkbox = tui.checkbox({ label = "Follow output", checked = true })
  local title = tui.big_text({ text = "12:34", mode = "sextant", align = "center", color = "cyan" })
  local bar = tui.scrollbar({ content_size = 500, viewport_size = 20, show_arrows = true })
  local area = tui.scroll_area({ content_width = 60, content_height = 40, title = "Log" })
  local tree = tui.tree({ nodes = nodes, title = "Files" })
  local menu = tui.menu({ items = {
    { label = "File", items = { { label = "Open", shortcut = "Ctrl+O" }, "-",
      { label = "Recent", items = { "one", "two", { label = "three", disabled = true } } } } },
    "Help",
  } })
  local braille = tui.pie({ slices = slices, backend = "braille" })
  local halfblock = tui.pie({ slices = slices, backend = "halfblock", inner_radius = 0.5 })
  local sextant = tui.pie({ slices = slices, backend = "sextant", show_legend = false })
  local pixel = tui.pie({ slices = slices, backend = "pixel", show_legend = false })
  local modal = tui.modal({ title = "Settings", width = "60%", height = 12, open = true })
  local accept = tui.checkbox("Accept")
  local inner_area = tui.scroll_area({ content_height = 30 })

  menu:open(1):handle_key("end")
  menu:handle_key("enter")
  local function log_rows(g, content)
    for row = 1, content.height do g.print(1, row, "line ", row, " of the log") end
  end
  local function dialog(g, content)
    local top, middle = g.split_v(content, 1, "*")
    g.draw(accept, top)
    local left, right = g.split_h(middle, "*", "*")
    g.scroll_area(inner_area, left, log_rows)
    g.draw(pixel, right)
  end
  return make_layer1_workload({
    blitter = "kgp",
    update = function()
      ticks = ticks + 1
      checkbox:toggle()
      bar:set_offset(ticks % 480)
      area:scroll_to(ticks % 8, ticks % 20)
      inner_area:scroll_to(0, ticks % 15)
      tree:handle_key(ticks % 40 < 20 and "down" or "up")
      if ticks % 25 == 0 then
        local value = ticks % 4 + 1
        braille:set_value("cpu", value)
        halfblock:set_value("cpu", value)
        sextant:set_value("cpu", value)
        pixel:set_value("cpu", value)
      end
    end,
    draw = function(g)
      local bar_row, body, low = g.split_v(1, "*", 7)
      local left, middle, right, edge = g.split_h(body, "*", "*", "*", 1)
      g.draw(tree, left)
      g.scroll_area(area, middle, log_rows)
      local clock, toggle = g.split_v(right, 3, 1)
      g.draw(title, clock)
      g.draw(checkbox, toggle)
      g.draw(bar, edge)
      local a, b, c = g.split_h(low, "*", "*", "*")
      g.draw(braille, a)
      g.draw(halfblock, b)
      g.draw(sextant, c)
      g.draw(menu, bar_row)
      g.modal(modal, dialog)
    end,
  })
end

-- Widgets with something selected in them: marked rows, cells, days.
local function make_layer1_selection_workload()
  local items, rows = {}, {}
  for i = 1, 100 do
    items[i] = "file " .. i .. ".lua"
    rows[i] = { "row " .. i, tostring(i * 7), i % 3 == 0 and "" or "ok" }
  end
  local list = tui.list({ items = items, multi_select = true, title = "Files", selected = 1 })
  for i = 1, 100, 3 do list:mark(i) end
  local cells = tui.table({ header = { "name", "size", "state" }, rows = rows, selection = "cell",
    row_highlight_style = { bg = "#202040" }, column_highlight_style = { bg = "#202040" } })
  local columns = tui.table({ header = { "a", "b" }, rows = rows, widths = { "*", 8 },
    selection = "column", selected_column = 2 })
  local calendar = tui.calendar({ selected = "2027-02-10", week_numbers = true, border = true,
    marks = { "2027-02-03", "2027-02-17" } })
  local ticks = 0
  return make_layer1_workload({
    blitter = "halfblock",
    update = function()
      ticks = ticks + 1
      list:handle_key(ticks % 80 < 40 and "down" or "up")
      cells:handle_key(ticks % 4 < 2 and "right" or "left")
      cells:handle_key(ticks % 80 < 40 and "down" or "up")
      columns:handle_wheel(0, ticks % 80 < 40 and -1 or 1)
      calendar:handle_key(ticks % 10 < 5 and "right" or "left")
    end,
    draw = function(g)
      local a, b, c, d = g.split_h("*", "*", "*", 25)
      g.draw(list, a)
      g.draw(cells, b)
      g.draw(columns, c)
      g.draw(calendar, d)
    end,
  })
end

-- What a full-screen program and a scrolling one write, fed to the screens directly: a
-- child process would only add noise. The REPLs show output, history and a long input.
local function make_layer1_terminal_repl_workload()
  local log_chunk = "\27[1;32mok\27[0m \27[38;5;208mbuild\27[39m \27[38;2;90;160;255mstep\27[0m "
    .. "caf\195\169 \230\151\165\230\156\172 e\204\129\r\n\27]0;title\7\27[K\ttab\r\n"
  local screen_chunk = "\27[H\27[7m top \27[27m\27[K\27[3;10H\27[44mload\27[0m\27[5;1H\27[2K"
    .. "\27(0lqqk\27(B\27[2;8r\27[8;1H\n\27[r\27[10;4H\27[3P\27[2@\27[4X\27[6n\27_Ga=T;AAAA\27\\"
  local log = tui.terminal({ cmd = "sh", auto_start = false, title = "Log", scrollback = 200 })
  local full = tui.terminal({ cmd = "sh", auto_start = false, border = true })
  full:feed("\27[?1049h")
  local repl = tui.repl({ title = "Lua", max_lines = 100 })
  for i = 1, 60 do repl:submit("print('line', " .. i .. ") return " .. i .. " * 2") end
  repl:set_input(("local \230\151\165 = 1 "):rep(8))
  local plain = tui.repl({ prompt = "$ ", show_scrollbar = false })
  plain:append("ready", "green"):set_input("help")
  local ticks = 0
  return make_layer1_workload({
    blitter = "halfblock",
    update = function()
      ticks = ticks + 1
      log:feed(log_chunk)
      full:feed(screen_chunk)
      log:poll()
      full:screen():clear_reply()
      log:scroll(ticks % 20 < 10 and 1 or -2)
      repl:handle_wheel(0, ticks % 20 < 10 and 1 or -1)
    end,
    draw = function(g)
      local top, bottom = g.split_v("*", "*")
      local a, b = g.split_h(top, "*", "*")
      g.draw(log, a)
      g.draw(full, b)
      local c, d = g.split_h(bottom, "*", "*")
      g.draw(repl, c)
      g.draw(plain, d)
    end,
  })
end

workloads[#workloads + 1] = {
  name = "layer1_selection",
  warmup = 3000,
  frames = 5000,
  make = make_layer1_selection_workload,
  max_alloc_kb = 128,
}
workloads[#workloads + 1] = {
  name = "layer1_text_layout",
  warmup = 3000,
  frames = 5000,
  make = make_layer1_text_layout_workload,
  max_alloc_kb = 128,
}
workloads[#workloads + 1] = {
  name = "layer1_events",
  warmup = 3000,
  frames = 5000,
  make = make_layer1_events_workload,
  max_alloc_kb = 128,
}

workloads[#workloads + 1] = {
  name = "layer1_chart",
  warmup = 3000,
  frames = 5000,
  make = function() return make_layer1_chart_workload("kgp") end,
  max_alloc_kb = 128,
}

workloads[#workloads + 1] = {
  name = "layer1_widgets",
  warmup = 3000,
  frames = 5000,
  make = make_layer1_widgets_workload,
  max_alloc_kb = 128,
}

workloads[#workloads + 1] = {
  name = "layer1_new_widgets",
  warmup = 3000,
  frames = 5000,
  -- So many branches take a while to be compiled, and the traces count as memory.
  post_warmup = 6000,
  make = make_layer1_new_widgets_workload,
  max_alloc_kb = 128,
}

workloads[#workloads + 1] = {
  name = "layer1_terminal_repl",
  warmup = 3000,
  frames = 5000,
  make = make_layer1_terminal_repl_workload,
  max_alloc_kb = 128,
}

workloads[#workloads + 1] = {
  name = "love_graphics",
  warmup = 3000,
  frames = 5000,
  make = make_love_graphics_workload,
  max_alloc_kb = 128,
}

workloads[#workloads + 1] = {
  name = "love_gui",
  warmup = 3000,
  frames = 5000,
  make = make_love_gui_workload,
  max_alloc_kb = 128,
}
workloads[#workloads + 1] = {
  name = "love_layers",
  warmup = 3000,
  frames = 5000,
  make = make_love_layers_workload,
  max_alloc_kb = 128,
}
workloads[#workloads + 1] = {
  name = "love_textbox",
  warmup = 3000,
  frames = 5000,
  make = make_love_textbox_workload,
  max_alloc_kb = 128,
}

workloads[#workloads + 1] = {
  name = "love_inline",
  warmup = 3000,
  frames = 5000,
  make = make_love_inline_workload,
  max_alloc_kb = 1024,
}
for _, kind in ipairs({ "still", "graphic", "photo" }) do
  workloads[#workloads + 1] = {
    name = "sixel_" .. kind,
    warmup = kind == "still" and 3000 or 200,
    frames = kind == "still" and 5000 or 200,
    make = function() return make_sixel_workload(kind) end,
    max_alloc_kb = 128,
  }
end

-- An app that draws all kinds of things, one after the other, must draw each as fast as an
-- app that draws nothing else. LuaJIT never forgives code that it has given up on, so this
-- is where loops that it cannot always compile are found out.
local MIXED = {
  "raster_canvas_sextant", "raster_canvas_kgp", "chart_pixel", "chart_sextant", "chart_ascii",
  "chart_braille", "full_stack_render", "layer1_text_layout", "love_graphics",
}
local MAX_MIXED_RATIO = 2.5

local function find_workload(name)
  for i = 1, #workloads do
    if workloads[i].name == name then return workloads[i] end
  end
  error("no such workload: " .. tostring(name), 0)
end

-- `alone` has the time of each workload in a process of its own, on this machine.
local function run_mixed(alone)
  local guard = require("cursed.core.jit_guard")
  local slow = {}
  for i = 1, #MIXED do
    local name = MIXED[i]
    local draw = find_workload(name).make()
    -- Some workloads draw without a renderer, which would do this.
    local function fn()
      guard.frame()
      draw()
    end
    for _ = 1, 1500 do fn() end
    local best = math.huge
    for _ = 1, MAX_WINDOWS do
      best = math.min(best, (measure(300, fn)) * 1000000 / 300)
      if best <= alone[name] * MAX_MIXED_RATIO then break end
    end
    local ratio = best / alone[name]
    print(string.format("[AUDIT] mixed %s: avg=%.2fus/frame alone=%.2fus ratio=%.2f limit=%.1f",
      name, best, alone[name], ratio, MAX_MIXED_RATIO))
    if ratio > MAX_MIXED_RATIO then slow[#slow + 1] = name end
  end
  check(#slow == 0, "slower after other drawing: " .. table.concat(slow, " "))
end

-- Each workload gets a process of its own, so that the earlier ones do not decide how well,
-- and when, the later ones are compiled. `mixed` then runs some of them in one process.
--   luajit tests/bench_audit.lua [name]   runs only the workloads whose name contains `name`
--   luajit tests/bench_audit.lua --one name [file]   runs one workload in this process, and
--     adds its time to the file
if arg[1] ~= "--one" then
  local function quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end
  local luajit = quote(arg[-1] or "luajit") .. " " .. quote(arg[0]) .. " --one "
  local only = arg[1]
  local mixed = not only or ("mixed"):find(only, 1, true) ~= nil
  local needed = {}
  for i = 1, mixed and #MIXED or 0 do needed[MIXED[i]] = true end
  local times = os.tmpname()
  local ran, failed = 0, {}
  local function run(name)
    ran = ran + 1
    io.stdout:flush()
    local status = os.execute(luajit .. quote(name) .. " " .. quote(times))
    if status ~= 0 and status ~= true then failed[#failed + 1] = name end
  end
  for i = 1, #workloads do
    local name = workloads[i].name
    if not only or name:find(only, 1, true) or needed[name] then run(name) end
  end
  if mixed then
    if #failed == 0 then run("mixed") else print("[AUDIT] mixed: skipped after the failures") end
  end
  os.remove(times)
  check(ran > 0, "no such workload: " .. tostring(only))
  check(#failed == 0, "failed workloads: " .. table.concat(failed, " "))
  print("[PASS] tests/bench_audit.lua")
  return true
end

local audit_ok, audit_err = xpcall(function()
  if arg[2] == "mixed" then
    local alone = {}
    for line in io.lines(check(arg[3], "mixed needs the file with the times")) do
      local name, time = line:match("^(%S+) (%S+)$")
      alone[name] = tonumber(time)
    end
    run_mixed(alone)
    return
  end
  local w = find_workload(arg[2])
  local avg_us = run_workload(w.name, w.warmup, w.frames, w.make(), w.post_warmup, w.max_alloc_kb)
  if arg[3] then
    local file = assert(io.open(arg[3], "a"))
    file:write(w.name, " ", avg_us, "\n")
    file:close()
  end
end, debug.traceback)

collectgarbage("restart")
run_cleanups(shm_cleanups)
run_cleanups(bench_cleanups)
local leaked = own_shm_segments()
if type(jit.attach) == "function" then
  pcall(jit.attach, on_trace)
end
if not audit_ok then
  error(audit_err, 0)
end
check(#leaked == 0, "leaked shared memory: " .. table.concat(leaked, " "))
return true
