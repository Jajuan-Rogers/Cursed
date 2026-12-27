local function find_root()
  local script = (arg and arg[0]) or "examples/video_demo.lua"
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
local cell = require("cursed.core.cell")
local ImageManager = require("cursed.kgp.manager")
local Media = require("cursed.media.player")
local posix = require("cursed.ffi.posix")

local Color = cell.Color
local Style = cell.Style

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local temp_dir = nil
local generated_path = nil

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
  if generated_path then
    os.remove(generated_path)
    generated_path = nil
  end
  if temp_dir then
    local dir = temp_dir
    temp_dir = nil
    if dir ~= "" and dir ~= "/" and dir ~= "." and dir ~= ".." then
      os.execute("rm -rf -- " .. shell_quote(dir))
    end
  end
end

local input_path = arg and arg[1]
if not input_path or input_path == "" then
  local dir, dir_err = create_temp_dir()
  if not dir then
    io.stderr:write("failed to create temp directory: " .. tostring(dir_err) .. "\n")
    os.exit(1)
  end
  temp_dir = dir
  generated_path = temp_dir .. "/video.mp4"
  input_path = generated_path
  local cmd = "ffmpeg -y -loglevel error -f lavfi -i "
    .. "'testsrc=duration=5:size=320x180:rate=30' "
    .. "-pix_fmt yuv420p " .. shell_quote(generated_path)
  local status = os.execute(cmd)
  if status ~= true and status ~= 0 then
    cleanup_assets()
    io.stderr:write("failed to generate demo video with ffmpeg\n")
    os.exit(1)
  end
end

local term, term_err = Terminal.new(0, 1)
if not term then
  io.stderr:write("failed to initialize terminal: " .. tostring(term_err) .. "\n")
  cleanup_assets()
  os.exit(1)
end

local rows, cols, xpixel, ypixel = term:get_size()
if not rows then
  io.stderr:write("failed to get terminal size: " .. tostring(cols) .. "\n")
  term:close()
  cleanup_assets()
  os.exit(1)
end

local renderer = Renderer.new(cols, rows, term)
local manager = ImageManager.new({})
renderer:set_image_manager(manager)

local function cell_pixels()
  local cw = (cols > 0 and xpixel and xpixel > 0) and math.floor(xpixel / cols) or 8
  local ch = (rows > 0 and ypixel and ypixel > 0) and math.floor(ypixel / rows) or 16
  if cw < 1 then cw = 1 end
  if ch < 1 then ch = 1 end
  return cw, ch
end

local cell_w, cell_h = cell_pixels()
local main_rows = math.max(1, rows - 1)
local target_w = math.max(1, cols * cell_w)
local target_h = math.max(1, main_rows * cell_h)

local player, player_err = Media.VideoPlayer.open(input_path, manager, {
  target_w = target_w,
  target_h = target_h,
  loop = true,
  playing = true,
  max_frame_skip = 3,
  cell_w = cell_w,
  cell_h = cell_h,
})
if not player then
  if type(manager.unlink_shm) == "function" then
    pcall(manager.unlink_shm, manager)
  end
  io.stderr:write("failed to open video: " .. tostring(player_err) .. "\n")
  term:close()
  cleanup_assets()
  os.exit(1)
end

local filename = input_path:match("([^/\\]+)$") or input_path
local running = true
local player_closed = false

local function contain_dimensions(box_cols, box_rows, cw, ch)
  if player.src_width <= 0 or player.src_height <= 0 then
    return box_cols, box_rows
  end
  local box_w = box_cols * cw
  local box_h = box_rows * ch
  if box_w <= 0 or box_h <= 0 then return box_cols, box_rows end
  local src_aspect = player.src_width / player.src_height
  local box_aspect = box_w / box_h
  local use_cols, use_rows
  if src_aspect > box_aspect then
    use_cols = box_cols
    use_rows = math.max(1, math.floor((box_w / src_aspect) / ch + 0.5))
    if use_rows > box_rows then use_rows = box_rows end
  else
    use_rows = box_rows
    use_cols = math.max(1, math.floor((box_h * src_aspect) / cw + 0.5))
    if use_cols > box_cols then use_cols = box_cols end
  end
  return use_cols, use_rows
end

local function handle_input(text, now)
  local i = 1
  while i <= #text do
    local byte = text:byte(i)
    if byte == 27 and text:byte(i + 1) == 91 and text:byte(i + 2) then
      i = i + 3
    else
      local ch = string.char(byte)
      if ch == "q" then
        running = false
        return
      elseif ch == " " then
        player:toggle_pause(now)
      elseif ch == "h" then
        local target = math.max(0, (player.current_pts or 0) - 5.0)
        player:seek(target, now)
      elseif ch == "l" then
        local target = (player.current_pts or 0) + 5.0
        if player.duration > 0 and target > player.duration then
          target = player.duration
        end
        player:seek(target, now)
      elseif ch == "r" then
        player:restart(now)
      end
      i = i + 1
    end
  end
end

local function cleanup_resources()
  if not player_closed then
    player_closed = true
    if player then
      player:close()
      player = nil
    end
  end
  local sequence = manager:cleanup()
  if sequence and #sequence > 0 then
    local framed = Renderer.SYNC_BEGIN .. sequence .. Renderer.SYNC_END
    term:write_all(framed, #framed)
  end
  if type(manager.unlink_shm) == "function" then
    pcall(manager.unlink_shm, manager)
  end
end

local function draw_status(now)
  local state
  if player.at_eof and not player.playing then
    state = "EOF"
  elseif player.playing then
    state = "PLAY"
  else
    state = "PAUSE"
  end
  local status = string.format(
    " %s | %dx%d | %.1ffps | %s | %.2fs / %.2fs",
    filename,
    player.width,
    player.height,
    player.fps,
    state,
    player.current_pts or 0,
    player.duration or 0
  )
  local bg = Color.rgb(36, 40, 62)
  local fg = Color.rgb(235, 240, 255)
  renderer.curr:set_string(
    1, rows, status, fg, bg, Style.attrs("bold"), cols
  )
end

local function render_frame(now)
  local use_cols, use_rows = contain_dimensions(cols, main_rows, cell_w, cell_h)
  local px = math.max(1, math.floor((cols - use_cols) / 2) + 1)
  local py = math.max(1, math.floor((main_rows - use_rows) / 2) + 1)

  renderer.curr:clear()
  player:place(px, py, use_cols, use_rows, { z = -1 })
  draw_status(now)
  renderer:flush()
end

local function on_resize(new_rows, new_cols, new_xpixel, new_ypixel)
  rows, cols = new_rows, new_cols
  xpixel, ypixel = new_xpixel, new_ypixel
  main_rows = math.max(1, rows - 1)
  cell_w, cell_h = cell_pixels()
  target_w = math.max(1, cols * cell_w)
  target_h = math.max(1, main_rows * cell_h)

  player.placed = nil
  renderer:resize(cols, rows)
  local resize_ok, resize_err = player:resize(target_w, target_h)
  if not resize_ok then
    error("video resize failed: " .. tostring(resize_err), 0)
  end
end

local function main_loop()
  while running do
    local now = posix.monotonic_sec() or 0
    local timeout = player:next_timeout_ms(now)
    if timeout == nil then timeout = 50 end

    local event, a, b, c, d = term:poll_events(timeout)
    if event == "resize" and type(a) == "number" then
      on_resize(a, b, c, d)
    elseif event == "signal" then
      running = false
    elseif event == "input" then
      handle_input(a, now)
    elseif event == nil and a ~= nil then
      running = false
    end

    if running then
      now = posix.monotonic_sec() or now
      player:tick(now)
      render_frame(now)
    end
  end
end

local run_ok, run_err = term:with_raw_mode(function()
  local loop_ok, loop_err = xpcall(function()
    renderer:enter_alt_screen()
    renderer:hide_cursor()
    main_loop()
  end, debug.traceback)
  cleanup_resources()
  renderer:show_cursor()
  renderer:exit_alt_screen()
  if not loop_ok then
    error(loop_err, 0)
  end
end)

if not player_closed and player then
  player_closed = true
  pcall(player.close, player)
  player = nil
end
if type(manager.unlink_shm) == "function" then
  pcall(manager.unlink_shm, manager)
end
term:close()
cleanup_assets()

if not run_ok then
  io.stderr:write("video demo error: " .. tostring(run_err) .. "\n")
  os.exit(1)
end
