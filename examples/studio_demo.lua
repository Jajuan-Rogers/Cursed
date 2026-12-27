local function find_root()
  local script = (arg and arg[0]) or "examples/studio_demo.lua"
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

local tui = require("cursed")
local Color = tui.Color
local Style = tui.Style
local Constraints = tui.Constraint

local temp_dir = nil
local temp_video = nil
local temp_image = nil
local media_error = nil

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function run_command(command)
  local status = os.execute(command)
  return status == true or status == 0
end

local function create_temp_dir()
  local pipe = io.popen('mktemp -d "${TMPDIR:-/tmp}/cursed_demo.XXXXXX"')
  if not pipe then
    return nil, "failed to invoke mktemp"
  end
  local dir = pipe:read("*a")
  local ok = pipe:close()
  if dir then
    dir = dir:gsub("\r?\n$", "")
  end
  if (ok ~= true and ok ~= 0) or not dir or dir == "" then
    return nil, "mktemp -d failed"
  end
  if dir == "/" or dir == "." or dir == ".." then
    return nil, "mktemp -d returned invalid path"
  end
  return dir
end

local function cleanup_assets()
  if temp_video then
    os.remove(temp_video)
    temp_video = nil
  end
  if temp_image then
    os.remove(temp_image)
    temp_image = nil
  end
  if temp_dir then
    local dir = temp_dir
    temp_dir = nil
    if dir ~= "" and dir ~= "/" and dir ~= "." and dir ~= ".." then
      os.execute("rm -rf -- " .. shell_quote(dir))
    end
  end
end

local dir, dir_err = create_temp_dir()
if not dir then
  media_error = "could not create temporary directory: " .. tostring(dir_err)
else
  temp_dir = dir
  temp_video = temp_dir .. "/video.mp4"
  temp_image = temp_dir .. "/image.png"
  if not run_command(
    "ffmpeg -y -loglevel error -f lavfi -i "
      .. "'testsrc=duration=8:size=160x90:rate=15' "
      .. "-pix_fmt yuv420p " .. shell_quote(temp_video)
  ) then
    media_error = "ffmpeg could not generate the sample video"
  elseif not run_command(
    "ffmpeg -y -loglevel error -f lavfi -i 'testsrc=duration=1:size=64x64:rate=1' "
      .. "-frames:v 1 " .. shell_quote(temp_image)
  ) then
    media_error = "ffmpeg could not generate the sample image"
  end
  if media_error then
    cleanup_assets()
  end
end

local S = {
  blitter_cycle = { "kgp", "sextant", "halfblock" },
  frame_us = 16667,
  last_draw_time = nil,
  fps_start = nil,
  fps_frames = 0,
  display_fps = 60,
  last_stats_update = -1,
  tick_count = 0,
  phase = 0,
  key_counts = { press = 0, ["repeat"] = 0, release = 0 },
  mouse_count = 0,
}

local spark_size = 72
S.spark_data = {}
for i = 1, spark_size do S.spark_data[i] = 16667 end

S.tabs = tui.Tabs.new({
  titles = { "1 Media", "2 Charts", "3 Input" },
  selected = 1,
  divider = " │ ",
  highlight_style = {
    fg = Color.rgb(245, 248, 255),
    bg = Color.rgb(56, 96, 168),
    attrs = Style.attrs("bold"),
  },
  style = { fg = Color.rgb(190, 205, 225), bg = Color.rgb(18, 22, 32) },
})

S.root_constraints = { Constraints.length(1), Constraints.fill(1) }
S.root_opts = { spacing = 0 }
S.root_rects = {}

S.media_col_constraints = { Constraints.fill(1), Constraints.percentage(36) }
S.media_col_opts = { spacing = 1 }
S.media_col_rects = {}
S.media_left_constraints = { Constraints.fill(1), Constraints.length(3) }
S.media_left_opts = { spacing = 0 }
S.media_left_rects = {}
S.media_right_constraints = { Constraints.length(8), Constraints.fill(1) }
S.media_right_opts = { spacing = 0 }
S.media_right_rects = {}

S.chart_constraints = {
  Constraints.length(4),
  Constraints.length(7),
  Constraints.fill(1),
}
S.chart_opts = { spacing = 0 }
S.chart_rects = {}

S.input_col_constraints = { Constraints.percentage(38), Constraints.fill(1) }
S.input_col_opts = { spacing = 1 }
S.input_col_rects = {}

S.video_block = tui.Block.new({ title = "Media Playback", border_type = "rounded" })
S.image_block = tui.Block.new({ title = "Image", border_type = "rounded" })
S.video_widget = tui.Video.new({
  fit = "contain",
  block = S.video_block,
  blitter = "auto",
})
S.gauge = tui.Gauge.new({
  ratio = 0,
  label = "Playback",
  gauge_style = {
    fg = Color.rgb(90, 230, 150),
    bg = Color.rgb(24, 70, 48),
    attrs = Style.attrs("bold"),
  },
  style = { fg = Color.rgb(220, 235, 230), bg = Color.rgb(20, 30, 30) },
  label_style = { fg = Color.rgb(245, 255, 250), attrs = Style.attrs("bold") },
  block = tui.Block.new({ title = "Progress", border_type = "rounded" }),
})

S.stats_rows = {
  { "FPS", "0.0" },
  { "Frame", "0.0us" },
  { "Blitter", "auto" },
  { "Kitty", "no" },
  { "Video", "0x0" },
  { "Position", "0.0s" },
}
S.stats_table = tui.Table.new({
  header = { "Metric", "Value" },
  rows = S.stats_rows,
  widths = { Constraints.length(8), Constraints.fill(1) },
  column_spacing = 1,
  header_style = { fg = Color.rgb(180, 220, 255), attrs = Style.attrs("bold") },
  style = { fg = Color.rgb(230, 235, 245), bg = Color.rgb(24, 28, 40) },
  block = tui.Block.new({ title = "Telemetry", border_type = "rounded" }),
})
S.stats_state = tui.TableState.new({ selected = 1 })

S.media_para = tui.Paragraph.new({
  text = "Media unavailable: " .. tostring(media_error or "unknown error")
    .. "\nCharts and Input tabs remain live.",
  wrap = true,
  style = { fg = Color.rgb(255, 220, 190), bg = Color.rgb(42, 24, 20) },
  block = S.video_block,
})

S.sparkline = tui.Sparkline.new({
  data = S.spark_data,
  max = 33000,
  direction = "ltr",
  style = { fg = Color.rgb(120, 230, 255), bg = Color.rgb(18, 26, 34) },
  block = tui.Block.new({ title = "Frame time (µs)", border_type = "rounded" }),
})

S.bars = {}
for i = 1, 10 do
  S.bars[i] = { label = tostring(i), value = 50, style = { fg = Color.rgb(255, 180 + i * 5, 90) } }
end
S.bar_chart = tui.BarChart.new({
  bars = S.bars,
  max = 100,
  direction = "vertical",
  bar_width = 2,
  bar_gap = 1,
  value_style = { fg = Color.rgb(255, 180, 90), attrs = Style.attrs("bold") },
  label_style = { fg = Color.rgb(200, 220, 245) },
  style = { fg = Color.rgb(220, 230, 240), bg = Color.rgb(22, 26, 36) },
  block = tui.Block.new({ title = "BarChart", border_type = "rounded" }),
})

S.canvas = tui.Canvas.new({
  x_bounds = { 0, 20 },
  y_bounds = { -2, 2 },
  style = { fg = Color.rgb(220, 240, 255), bg = Color.rgb(14, 20, 30) },
  block = tui.Block.new({ title = "Braille Canvas", border_type = "rounded" }),
})
S.canvas_xs = {}
S.canvas_ys = {}
for i = 1, 64 do
  S.canvas_xs[i] = (i - 1) * (20 / 63)
  S.canvas_ys[i] = 0
end
S.canvas_paint = function(ctx)
  local phase = S.phase
  for i = 1, #S.canvas_xs do
    local x = S.canvas_xs[i]
    S.canvas_ys[i] = math.sin(x * 0.8 + phase)
  end
  ctx:polyline(S.canvas_xs, S.canvas_ys, #S.canvas_xs, Color.rgb(80, 220, 255))
  ctx:line(0, -2, 20, -2, Color.rgb(70, 90, 120))
  ctx:line(0, 2, 20, 2, Color.rgb(70, 90, 120))
  local cx = 10 + math.cos(phase * 0.7) * 4
  local cy = math.sin(phase) * 1.2
  ctx:circle(cx, cy, 0.8, Color.rgb(255, 150, 80))
  ctx:point(cx, cy, Color.rgb(255, 255, 255))
  ctx:label(0.4, 1.55, "sin(x)", Color.rgb(210, 255, 220))
  ctx:label(15.5, -1.55, "orbit", Color.rgb(255, 220, 180))
end
S.canvas:set_paint(S.canvas_paint)

S.input_items = {
  "Waiting for input...",
  "Press keys or click with SGR mouse",
  "Keys: 1/2/3 or Tab switch tabs, b cycles blitter, q quits",
}
S.input_details = {
  "No input event yet.",
  "Mouse events are decoded from SGR sequences.",
  "Keyboard events use CSI u with press/repeat/release.",
}
S.input_list = tui.List.new({
  items = S.input_items,
  highlight_symbol = "> ",
  highlight_style = {
    fg = Color.rgb(245, 248, 255),
    bg = Color.rgb(55, 82, 135),
    attrs = Style.attrs("bold"),
  },
  style = { fg = Color.rgb(220, 230, 240), bg = Color.rgb(20, 24, 34) },
  block = tui.Block.new({ title = "Event List", border_type = "rounded" }),
})
S.input_state = tui.ListState.new({ selected = 1 })
S.input_para = tui.Paragraph.new({
  text = "",
  wrap = true,
  style = { fg = Color.rgb(220, 230, 240), bg = Color.rgb(20, 24, 34) },
  block = tui.Block.new({ title = "Input Inspector", border_type = "rounded" }),
})

S.tabs_rect = nil
S.list_rect = nil

local function selected_detail_text()
  local selected = S.input_state.selected or #S.input_items
  local detail = S.input_details[selected] or "No event selected."
  local counts = S.key_counts
  return "Selected event:\n" .. detail
    .. "\n\nCounters:\n"
    .. string.format(
      "keys: press=%d repeat=%d release=%d | mouse=%d",
      counts.press, counts["repeat"], counts.release, S.mouse_count
    )
    .. "\n\nControls:\n"
    .. "1/2/3 or Tab: switch tabs\n"
    .. "b: cycle blitter (kgp/sextant/halfblock)\n"
    .. "Media: Space pause, r restart, h/l seek 5s\n"
    .. "Input: j/k/Up/Down select, click/scroll list\n"
    .. "q or Ctrl+C: quit"
end

local function refresh_input_paragraph()
  S.input_para:set_text(selected_detail_text())
end

local function append_input_event(description, detail)
  local items = S.input_items
  local details = S.input_details
  local count = #items + 1
  items[count] = description
  details[count] = detail
  if #items > 50 then
    table.remove(items, 1)
    table.remove(details, 1)
    count = count - 1
  end
  S.input_state.selected = count
  S.input_state.item_count = #items
  refresh_input_paragraph()
end

local function describe_key_event(event)
  local modifiers = {}
  if event.ctrl then modifiers[#modifiers + 1] = "Ctrl" end
  if event.alt then modifiers[#modifiers + 1] = "Alt" end
  if event.shift then modifiers[#modifiers + 1] = "Shift" end
  if event.super then modifiers[#modifiers + 1] = "Super" end
  local mod_text = #modifiers > 0 and (table.concat(modifiers, "+") .. "+") or ""
  local event_type = event.event_type or "press"
  local char_text = event.char and (" char='" .. event.char .. "'") or ""
  local cp_text = event.codepoint and (" cp=" .. tostring(event.codepoint)) or ""
  return "Key " .. mod_text .. tostring(event.key) .. " [" .. event_type .. "]"
    .. char_text .. cp_text
end

local function describe_mouse_event(event)
  local buttons = {}
  if event.shift then buttons[#buttons + 1] = "Shift" end
  if event.alt then buttons[#buttons + 1] = "Alt" end
  if event.ctrl then buttons[#buttons + 1] = "Ctrl" end
  local mods = #buttons > 0 and (" " .. table.concat(buttons, "+")) or ""
  return string.format(
    "Mouse %s button=%s at (%d,%d)%s",
    tostring(event.kind), tostring(event.button),
    event.x or 0, event.y or 0, mods
  )
end

local function cycle_blitter(ctx)
  local current = ctx.renderer.blitter
  local next_mode = S.blitter_cycle[1]
  for i = 1, #S.blitter_cycle do
    if S.blitter_cycle[i] == current then
      next_mode = S.blitter_cycle[(i % #S.blitter_cycle) + 1]
      break
    end
  end
  ctx:set_blitter(next_mode)
end

local function handle_key_action(event, ctx)
  local key = event.key
  local now = ctx.now or 0
  if key == "q" or (key == "c" and event.ctrl) then
    ctx:quit()
    return
  end
  if key == "1" then
    S.tabs.selected = 1
    return
  elseif key == "2" then
    S.tabs.selected = 2
    return
  elseif key == "3" then
    S.tabs.selected = 3
    return
  elseif key == "tab" then
    S.tabs.selected = (S.tabs.selected % #S.tabs.titles) + 1
    return
  elseif key == "b" then
    cycle_blitter(ctx)
    return
  end

  local tab = S.tabs.selected
  if tab == 1 and S.player then
    if key == " " or key == "space" then
      S.player:toggle_pause(now)
    elseif key == "r" then
      S.player:restart(now)
    elseif key == "h" or key == "left" then
      local target = (S.player.current_pts or 0) - 5
      if target < 0 then target = 0 end
      S.player:seek(target, now)
    elseif key == "l" or key == "right" then
      local target = (S.player.current_pts or 0) + 5
      if S.player.duration and S.player.duration > 0
        and target > S.player.duration then
        target = S.player.duration
      end
      S.player:seek(target, now)
    end
  elseif tab == 3 then
    if key == "j" or key == "down" then
      S.input_state:select_next()
      refresh_input_paragraph()
    elseif key == "k" or key == "up" then
      S.input_state:select_prev()
      refresh_input_paragraph()
    end
  end
end

local function update_stats(ctx, now)
  local frame = ctx.frame
  local cw = frame and frame.cell_px and frame.cell_px.w or 8
  local ch = frame and frame.cell_px and frame.cell_px.h or 16
  local player = S.player
  local video_res = "none"
  if player then
    video_res = string.format("%dx%d", player.width or 0, player.height or 0)
  end
  S.stats_rows[1][2] = string.format("%.1f", S.display_fps)
  S.stats_rows[2][2] = string.format("%.1fus", S.frame_us)
  S.stats_rows[3][2] = tostring(ctx.renderer.blitter or "auto")
  S.stats_rows[4][2] = ctx.caps and ctx.caps.kitty_keyboard and "yes" or "no"
  S.stats_rows[5][2] = video_res .. string.format(" @%dx%d", cw, ch)
  if player then
    S.stats_rows[6][2] = string.format(
      "%.2fs / %.2fs",
      player.current_pts or 0, player.duration or 0
    )
  else
    S.stats_rows[6][2] = "unavailable"
  end
  S.last_stats_update = now
end

local function draw_media(frame, rect, ctx, now)
  tui.Layout.split(rect, "horizontal", S.media_col_constraints, S.media_col_opts, S.media_col_rects)
  local left = S.media_col_rects[1]
  local right = S.media_col_rects[2]
  tui.Layout.split(left, "vertical", S.media_left_constraints, S.media_left_opts, S.media_left_rects)
  tui.Layout.split(right, "vertical", S.media_right_constraints, S.media_right_opts, S.media_right_rects)

  if S.player and S.video_widget then
    frame:render_stateful_widget(S.video_widget, S.media_left_rects[1], S.player)
    local ratio = 0
    if S.player.duration and S.player.duration > 0 then
      ratio = (S.player.current_pts or 0) / S.player.duration
      if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
    end
    S.gauge.ratio = ratio
    frame:render_widget(S.gauge, S.media_left_rects[2])
  else
    frame:render_widget(S.media_para, S.media_left_rects[1])
    S.gauge.ratio = 0
    frame:render_widget(S.gauge, S.media_left_rects[2])
  end

  if S.image_widget then
    frame:render_widget(S.image_widget, S.media_right_rects[1])
  end
  if now - S.last_stats_update >= 0.2 or S.last_stats_update < 0 then
    update_stats(ctx, now)
  end
  frame:render_stateful_widget(S.stats_table, S.media_right_rects[2], S.stats_state)
end

local function draw_charts(frame, rect, ctx, now)
  tui.Layout.split(rect, "vertical", S.chart_constraints, S.chart_opts, S.chart_rects)

  local phase = now * 1.8
  S.phase = phase
  for i = 1, #S.bars do
    local value = 50 + 45 * math.sin(phase * 0.7 + i * 0.8)
    if value < 0 then value = 0 elseif value > 100 then value = 100 end
    S.bars[i].value = value
  end

  frame:render_widget(S.sparkline, S.chart_rects[1])
  frame:render_widget(S.bar_chart, S.chart_rects[2])
  frame:render_widget(S.canvas, S.chart_rects[3])
end

local function draw_input(frame, rect)
  tui.Layout.split(rect, "horizontal", S.input_col_constraints, S.input_col_opts, S.input_col_rects)
  local list_rect = S.input_col_rects[1]
  local para_rect = S.input_col_rects[2]
  S.list_rect = list_rect
  frame:render_stateful_widget(S.input_list, list_rect, S.input_state)
  frame:render_widget(S.input_para, para_rect)
end

local app = {}

function app.setup(ctx)
  if not media_error then
    local image_widget, image_err = tui.Image.from_file(
      temp_image, ctx.image_manager, { fit = "contain", block = S.image_block }
    )
    if image_widget then
      S.image_widget = image_widget
    else
      media_error = "image: " .. tostring(image_err)
    end
  end
  if not media_error then
    local player, player_err = tui.Media.VideoPlayer.open(
      temp_video, ctx.image_manager,
      { loop = true, playing = true, max_frame_skip = 3 }
    )
    if player then
      S.player = player
      ctx:set_video(player)
    else
      media_error = "video: " .. tostring(player_err)
    end
  end
  if media_error then
    S.media_para:set_text(
      "Media unavailable: " .. tostring(media_error)
        .. "\nCharts and Input tabs remain live."
    )
  end
  S.sparkline:set_data(S.spark_data)
  refresh_input_paragraph()
  S.fps_start = ctx.now
  S.last_draw_time = nil
end

function app.cleanup(ctx)
  cleanup_assets()
end

function app.on_tick(now, ctx)
  S.tick_count = S.tick_count + 1
  S.phase = now * 1.8
  return true
end

function app.on_event(event, ctx)
  if event.type == "key" then
    local event_type = event.event_type or "press"
    if S.key_counts[event_type] ~= nil then
      S.key_counts[event_type] = S.key_counts[event_type] + 1
    else
      S.key_counts[event_type] = 1
    end
    append_input_event(describe_key_event(event), describe_key_event(event))
    if event_type == "press" or event_type == "repeat" then
      handle_key_action(event, ctx)
    end
  elseif event.type == "mouse" then
    S.mouse_count = S.mouse_count + 1
    local description = describe_mouse_event(event)
    append_input_event(description, description)
    if event.kind == "scroll_up" then
      if S.tabs.selected == 3 then
        S.input_state:select_prev()
        refresh_input_paragraph()
      end
    elseif event.kind == "scroll_down" then
      if S.tabs.selected == 3 then
        S.input_state:select_next()
        refresh_input_paragraph()
      end
    elseif event.kind == "down" and event.button == "left" then
      if S.tabs_rect and event.y >= S.tabs_rect.y
        and event.y < S.tabs_rect.y + S.tabs_rect.height then
        S.tabs:tab_at_click(S.tabs_rect, event.x)
      end
      if S.tabs.selected == 3 and S.list_rect
        and event.x >= S.list_rect.x
        and event.x < S.list_rect.x + S.list_rect.width then
        S.input_state:select_at_click(S.list_rect, event.y)
        refresh_input_paragraph()
      end
    end
  end
end

function app.draw(frame, ctx)
  local now = ctx.now or 0
  if S.last_draw_time then
    local dt_us = (now - S.last_draw_time) * 1000000
    if dt_us < 0 then dt_us = 0 elseif dt_us > 100000 then dt_us = 100000 end
    S.frame_us = S.frame_us * 0.85 + dt_us * 0.15
    local data = S.spark_data
    for i = 1, spark_size - 1 do
      data[i] = data[i + 1]
    end
    data[spark_size] = S.frame_us
  end
  S.last_draw_time = now

  if S.fps_start == nil or now - S.fps_start >= 0.5 then
    if S.fps_start and now > S.fps_start then
      S.display_fps = S.fps_frames / (now - S.fps_start)
    end
    S.fps_start = now
    S.fps_frames = 0
  end
  S.fps_frames = S.fps_frames + 1

  tui.Layout.split(frame.area, "vertical", S.root_constraints, S.root_opts, S.root_rects)
  local tabs_rect = S.root_rects[1]
  local content_rect = S.root_rects[2]
  S.tabs_rect = tabs_rect
  frame:render_widget(S.tabs, tabs_rect)

  local selected = S.tabs.selected
  if selected == 1 then
    draw_media(frame, content_rect, ctx, now)
  elseif selected == 2 then
    draw_charts(frame, content_rect, ctx, now)
  else
    draw_input(frame, content_rect)
  end
end

local call_ok, run_ok, run_err, run_sig = pcall(tui.run, {
  alt_screen = true,
  mouse = true,
  kitty_keyboard = true,
  detect_capabilities = true,
  blitter = "auto",
  target_fps = 60,
  esc_timeout_ms = 25,
}, app)

cleanup_assets()

if not call_ok then
  io.stderr:write("studio demo error: " .. tostring(run_ok) .. "\n")
  os.exit(1)
end
if run_ok == false then
  if run_err == "signal" then
    os.exit(128 + (tonumber(run_sig) or 15))
  end
  io.stderr:write("studio demo error: " .. tostring(run_err) .. "\n")
  os.exit(1)
elseif run_ok ~= true then
  io.stderr:write("studio demo error: " .. tostring(run_err) .. "\n")
  os.exit(1)
end
