local function find_root()
  local script = (arg and arg[0]) or "examples/dashboard_demo.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/ffi/terminal.lua", "r")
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
local Terminal = require("cursed.ffi.terminal")
local Renderer = require("cursed.core.renderer")
local Capabilities = require("cursed.core.capabilities")
local Rect = require("cursed.layout.rect")
local Layout = require("cursed.layout.layout")
local Constraint = Layout.Constraint
local cell = require("cursed.core.cell")
local Color = cell.Color
local Style = cell.Style
local ImageManager = require("cursed.kgp.manager")
local Media = require("cursed.media.player")
local Parser = require("cursed.input.parser")
local Block = require("cursed.widgets.block")
local Paragraph = require("cursed.widgets.paragraph")
local List = require("cursed.widgets.list")
local ListState = List.ListState
local TableWidget = require("cursed.widgets.table")
local TableState = TableWidget.TableState
local Gauge = require("cursed.widgets.gauge")
local Image = require("cursed.widgets.image")
local Video = require("cursed.widgets.video")
local posix = require("cursed.ffi.posix")

local function run_command(cmd)
  local status = os.execute(cmd)
  if status ~= true and status ~= 0 then
    return false
  end
  return true
end

local function remove_if(path)
  if path then os.remove(path) end
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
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

local video_arg = nil
local forced_blitter = nil
if arg then
  local i = 1
  while i <= #arg do
    local value = arg[i]
    if value == "--blitter" then
      i = i + 1
      forced_blitter = arg[i]
    elseif value:sub(1, 10) == "--blitter=" then
      forced_blitter = value:sub(11)
    elseif not video_arg then
      video_arg = value
    end
    i = i + 1
  end
end

local video_path = video_arg
local temp_dir = nil
local temp_video = nil
local temp_image = nil
local image_path = nil

local function cleanup_assets()
  if temp_video then
    remove_if(temp_video)
    temp_video = nil
  end
  if temp_image then
    remove_if(temp_image)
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
  io.stderr:write("failed to create temp directory: " .. tostring(dir_err) .. "\n")
  os.exit(1)
end
temp_dir = dir

if not video_path or video_path == "" then
  temp_video = temp_dir .. "/video.mp4"
  temp_image = temp_dir .. "/image.png"
  video_path = temp_video
  image_path = temp_image

  local ok_video = run_command(
    "ffmpeg -y -loglevel error -f lavfi -i "
      .. "'testsrc=duration=5:size=320x180:rate=24' "
      .. "-pix_fmt yuv420p " .. shell_quote(temp_video)
  )
  local ok_image = ok_video and run_command(
    "ffmpeg -y -loglevel error -f lavfi -i 'color=c=red:s=64x64' "
      .. "-frames:v 1 " .. shell_quote(temp_image)
  )
  if not ok_video or not ok_image then
    cleanup_assets()
    io.stderr:write("failed to generate dashboard demo assets with ffmpeg\n")
    os.exit(1)
  end
else
  temp_image = temp_dir .. "/image.png"
  image_path = temp_image
  local ok_image = run_command(
    "ffmpeg -y -loglevel error -f lavfi -i 'color=c=red:s=64x64' "
      .. "-frames:v 1 " .. shell_quote(temp_image)
  )
  if not ok_image then
    cleanup_assets()
    io.stderr:write("failed to generate dashboard demo image with ffmpeg\n")
    os.exit(1)
  end
end

local term, term_err = Terminal.new(0, 1)
if not term then
  cleanup_assets()
  io.stderr:write("failed to initialize terminal: " .. tostring(term_err) .. "\n")
  os.exit(1)
end

local rows, cols = term:get_size()
if not rows then
  term:close()
  cleanup_assets()
  io.stderr:write("failed to read terminal size: " .. tostring(cols) .. "\n")
  os.exit(1)
end

local renderer = Renderer.new(cols, rows, term)
local manager = ImageManager.new({})
renderer:set_image_manager(manager)

local exit_signal = nil

local function bool_text(value)
  if value then return "yes" end
  return "no"
end

local run_ok, run_err = term:with_raw_mode(function()
  local caps = Capabilities.detect(term, { force_blitter = forced_blitter or "auto" })
  renderer:set_caps(caps)
  if caps.kitty_keyboard and not renderer.kitty_keyboard_enabled then
    renderer:enable_kitty_keyboard(3)
  end

  local session_player = nil
  local session_ok, session_err = xpcall(function()
  local viewport_block = Block.new({ title = "Viewport", border_type = "rounded" })

  local image_widget, image_err = Image.from_file(image_path, manager, {
    fit = "contain",
    block = viewport_block,
    z = 1,
  })
  if not image_widget then
    error("failed to load image: " .. tostring(image_err), 0)
  end

  local player, player_err = Media.VideoPlayer.open(video_path, manager, {
    loop = true,
    playing = true,
    max_frame_skip = 3,
  })
  if not player then
    error("failed to open video: " .. tostring(player_err), 0)
  end
  session_player = player

  local video_widget = Video.new({
    fit = "contain",
    block = viewport_block,
    z = 1,
  })

  local video_name = video_path:match("([^/\\]+)$") or video_path
  local image_name = image_path:match("([^/\\]+)$") or image_path

  local item_kinds = { "video", "image", "video", "image" }
  local items = {
    { text = "Video: " .. video_name },
    { text = "Image: " .. image_name },
    { text = "Live View: Video" },
    { text = "Live View: Image" },
  }

  local highlight_style = {
    fg = Color.rgb(245, 248, 255),
    bg = Color.rgb(58, 86, 140),
    attrs = Style.attrs("bold"),
  }

  local list_widget = List.new({
    items = items,
    highlight_style = highlight_style,
    highlight_symbol = "> ",
    block = Block.new({ title = "Media & Views", border_type = "rounded" }),
  })
  local list_state = ListState.new({ selected = 1 })

  local stats_rows = {
    { "FPS", "0.0" },
    { "Resolution", "0x0" },
    { "Cell Pixels", "0x0" },
    { "Frame Time", "0.0us" },
  }

  local stats_table = TableWidget.new({
    header = { "Metric", "Value" },
    rows = stats_rows,
    widths = { Constraint.length(12), Constraint.fill(1) },
    column_spacing = 1,
    highlight_style = highlight_style,
    header_style = {
      fg = Color.rgb(180, 220, 255),
      attrs = Style.attrs("bold"),
    },
    style = { fg = Color.rgb(230, 235, 245), bg = Color.rgb(24, 28, 40) },
    block = Block.new({ title = "Engine Stats", border_type = "rounded" }),
  })
  local stats_state = TableState.new({ selected = 1 })

  local gauge = Gauge.new({
    ratio = 0,
    label = "Playback",
    gauge_style = {
      fg = Color.rgb(90, 230, 150),
      bg = Color.rgb(24, 70, 48),
      attrs = Style.attrs("bold"),
    },
    style = { fg = Color.rgb(220, 235, 230), bg = Color.rgb(20, 30, 30) },
    label_style = { fg = Color.rgb(245, 255, 250), attrs = Style.attrs("bold") },
    block = Block.new({ title = "Playback", border_type = "rounded" }),
  })

  local keys_text = "Keys: j/k/Up/Down select | click list | Space pause | "
    .. "Left/Right seek 5s | b blitter | q/Ctrl+C quit"
  local last_event_text = "Event: none"
  local last_event_type = "none"
  local caps_text = "Caps: kgp=" .. bool_text(caps.kgp)
    .. " kitty_keyboard=" .. bool_text(caps.kitty_keyboard)
    .. " sync_output=" .. bool_text(caps.sync_output)
    .. " truecolor=" .. bool_text(caps.truecolor)
    .. " tmux=" .. bool_text(caps.tmux)

  local inspector_blitter = "Blitter: " .. tostring(renderer.blitter)
  local event_paragraph = Paragraph.new({
    text = last_event_text .. " [" .. last_event_type .. "]\n"
      .. inspector_blitter .. "\n"
      .. caps_text .. "\n"
      .. keys_text,
    wrap = true,
    style = { fg = Color.rgb(220, 228, 240), bg = Color.rgb(22, 26, 38) },
    block = Block.new({ title = "Events & Keys", border_type = "rounded" }),
  })

  local function refresh_inspector()
    inspector_blitter = "Blitter: " .. tostring(renderer.blitter)
    event_paragraph:set_text(
      last_event_text .. " [" .. last_event_type .. "]\n"
        .. inspector_blitter .. "\n"
        .. caps_text .. "\n"
        .. keys_text
    )
  end

  local root_constraints = { Constraint.percentage(32), Constraint.fill(1) }
  local root_opts = { spacing = 1 }
  local right_constraints = {
    Constraint.fill(1),
    Constraint.length(10),
    Constraint.length(6),
  }
  local right_opts = { spacing = 1 }
  local middle_constraints = { Constraint.length(3), Constraint.fill(1) }
  local middle_opts = { spacing = 0 }

  local root_rects = {}
  local right_rects = {}
  local middle_rects = {}

  local function selected_kind()
    local selected = list_state.selected or 1
    if selected < 1 then selected = 1 end
    if selected > #item_kinds then selected = #item_kinds end
    return item_kinds[selected] or "video"
  end

  local function draw_dashboard(frame)
    Layout.split(frame.area, "horizontal", root_constraints, root_opts, root_rects)
    local left_rect = root_rects[1]
    local right_rect = root_rects[2]

    Layout.split(right_rect, "vertical", right_constraints, right_opts, right_rects)
    local viewport_rect = right_rects[1]
    local middle_rect = right_rects[2]
    local bottom_rect = right_rects[3]

    Layout.split(middle_rect, "vertical", middle_constraints, middle_opts, middle_rects)
    local gauge_rect = middle_rects[1]
    local table_rect = middle_rects[2]

    frame:render_stateful_widget(list_widget, left_rect, list_state)

    local kind = selected_kind()
    viewport_block.title = kind == "image" and "Image Viewport" or "Video Viewport"
    if kind == "image" then
      frame:render_widget(image_widget, viewport_rect)
    else
      frame:render_stateful_widget(video_widget, viewport_rect, player)
    end

    local ratio = 0
    if player and player.duration and player.duration > 0 then
      ratio = (player.current_pts or 0) / player.duration
      if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
    end
    gauge.ratio = ratio
    frame:render_widget(gauge, gauge_rect)
    frame:render_stateful_widget(stats_table, table_rect, stats_state)
    frame:render_widget(event_paragraph, bottom_rect)
  end

  local function describe_event(event)
    if event.type == "key" then
      local prefix = ""
      if event.ctrl then prefix = prefix .. "Ctrl+" end
      if event.alt then prefix = prefix .. "Alt+" end
      if event.shift then prefix = prefix .. "Shift+" end
      if event.super then prefix = prefix .. "Super+" end
      local suffix = ""
      if event.event_type and event.event_type ~= "press" then
        suffix = " (" .. event.event_type .. ")"
      end
      return "Key: " .. prefix .. tostring(event.key) .. suffix
    elseif event.type == "mouse" then
      return "Mouse: " .. tostring(event.kind) .. " " .. tostring(event.button)
        .. " @" .. tostring(event.x) .. "," .. tostring(event.y)
    end
    return "Event"
  end

  local running = true
  local blitter_cycle = { "kgp", "sextant", "halfblock" }

  local function cycle_blitter()
    local current = renderer.blitter
    local next_index = 1
    for i = 1, #blitter_cycle do
      if blitter_cycle[i] == current then
        next_index = (i % #blitter_cycle) + 1
        break
      end
    end
    local ok, err = renderer:set_blitter(blitter_cycle[next_index])
    if not ok then
      last_event_text = "Blitter error: " .. tostring(err)
    end
  end

  local function handle_event(event, now)
    if event.type == "key" then
      local key = event.key
      if key == "q" or (key == "c" and event.ctrl) then
        last_event_text = describe_event(event)
        last_event_type = event.event_type or "press"
        refresh_inspector()
        running = false
        return
      elseif key == "j" or key == "down" then
        list_state:select_next()
      elseif key == "k" or key == "up" then
        list_state:select_prev()
      elseif key == "b" then
        cycle_blitter()
      elseif key == " " or key == "space" then
        player:toggle_pause(now)
      elseif key == "left" or key == "h" then
        local target = (player.current_pts or 0) - 5.0
        if target < 0 then target = 0 end
        player:seek(target, now)
      elseif key == "right" or key == "l" then
        local target = (player.current_pts or 0) + 5.0
        if player.duration and player.duration > 0 and target > player.duration then
          target = player.duration
        end
        player:seek(target, now)
      elseif key == "r" then
        player:restart(now)
      end
      last_event_text = describe_event(event)
      last_event_type = event.event_type or "press"
      refresh_inspector()
    elseif event.type == "mouse" then
      if event.kind == "scroll_up" then
        list_state:select_prev()
      elseif event.kind == "scroll_down" then
        list_state:select_next()
      elseif event.kind == "down" and event.button == "left" then
        local list_rect = root_rects[1]
        if list_rect and event.x >= list_rect.x
          and event.x < list_rect.x + list_rect.width then
          list_state:select_at_click(list_rect, event.y)
        end
      end
      last_event_text = describe_event(event)
      last_event_type = "none"
      refresh_inspector()
    end
  end

  local function update_stats(fps, frame_time_us)
    local frame = renderer.frame
    local cw = frame and frame.cell_px and frame.cell_px.w or 8
    local ch = frame and frame.cell_px and frame.cell_px.h or 16
    local kind = selected_kind()
    local res_w, res_h
    if kind == "image" and image_widget then
      res_w, res_h = image_widget.width, image_widget.height
    else
      res_w, res_h = player.width, player.height
    end
    stats_rows[1][2] = string.format("%.1f", fps)
    stats_rows[2][2] = string.format("%dx%d", res_w or 0, res_h or 0)
    stats_rows[3][2] = string.format("%dx%d", cw, ch)
    stats_rows[4][2] = string.format("%.1fus", frame_time_us)

    local pts = player.current_pts or 0
    local duration = player.duration or 0
    gauge.label = string.format("%.2fs / %.2fs", pts, duration)
    if duration > 0 then
      local ratio = pts / duration
      if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
      gauge.ratio = ratio
    else
      gauge.ratio = 0
    end
  end

  local function clear_events(events)
    for i = #events, 1, -1 do
      events[i] = nil
    end
  end

  local function main_loop()
    local parser = Parser.new()
    local input_events = {}
    local now = posix.monotonic_sec() or 0
    local fps_start = now
    local fps_frames = 0
    local display_fps = 0
    local frame_time_us = 0
    local last_stats_update = now

    while running do
      now = posix.monotonic_sec() or now
      player:tick(now)

      local timeout = player:next_timeout_ms(now)
      if timeout == nil then timeout = 50 end
      if timeout > 50 then timeout = 50 end
      if parser:has_pending_esc() and timeout > 25 then timeout = 25 end

      local event, a = term:poll_events(timeout)
      clear_events(input_events)

      if event == "resize" then
        -- Renderer:draw queries the new terminal size on the next frame.
      elseif event == "signal" then
        exit_signal = tonumber(a) or 15
        running = false
        break
      elseif event == "input" then
        parser:feed(a, nil, input_events)
      elseif event == nil and a ~= nil then
        error("poll_events: " .. tostring(a), 0)
      elseif event == nil and parser:has_pending_esc() then
        parser:flush_pending_esc(input_events)
      end

      local event_now = posix.monotonic_sec() or now
      if #input_events > 0 then
        for i = 1, #input_events do
          handle_event(input_events[i], event_now)
        end
      end
      if not running then break end

      event_now = posix.monotonic_sec() or event_now
      player:tick(event_now)

      local draw_start = posix.monotonic_sec() or event_now
      renderer:draw(term, draw_dashboard)
      local draw_end = posix.monotonic_sec() or draw_start
      local elapsed_us = (draw_end - draw_start) * 1000000
      if frame_time_us == 0 then
        frame_time_us = elapsed_us
      else
        frame_time_us = frame_time_us * 0.9 + elapsed_us * 0.1
      end

      fps_frames = fps_frames + 1
      if draw_end - fps_start >= 0.5 then
        display_fps = fps_frames / (draw_end - fps_start)
        fps_frames = 0
        fps_start = draw_end
      end
      if draw_end - last_stats_update >= 0.2 then
        update_stats(display_fps, frame_time_us)
        last_stats_update = draw_end
      end
    end
  end

  renderer:enter_alt_screen()
  renderer:hide_cursor()
  renderer:enable_mouse()

  local loop_ok, loop_err = xpcall(main_loop, debug.traceback)
  if not loop_ok then
    error(loop_err, 0)
  end
  end, debug.traceback)

  if session_player then
    session_player:close()
  end
  local teardown_ok, teardown_err = renderer:teardown()
  if manager and type(manager.unlink_shm) == "function" then
    pcall(manager.unlink_shm, manager)
  end
  if session_ok and not teardown_ok then
    session_ok = false
    session_err = teardown_err
  end
  if not session_ok then
    error(session_err, 0)
  end
end)

if manager and type(manager.unlink_shm) == "function" then
  pcall(manager.unlink_shm, manager)
end
term:close()
cleanup_assets()

if not run_ok then
  io.stderr:write("dashboard demo error: " .. tostring(run_err) .. "\n")
  os.exit(1)
end
if exit_signal then
  os.exit(128 + exit_signal)
end
