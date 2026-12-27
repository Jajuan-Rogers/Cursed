local function find_root()
  local script = (arg and arg[0]) or "tests/test_media.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/media/decoder.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local function shim_exists()
  local f = io.open(root .. "/libmedia_shim.so", "rb")
  if not f then return false end
  f:close()
  return true
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function make_temp_dir(prefix)
  local pipe = io.popen("mktemp -d " .. shell_quote((os.getenv("TMPDIR") or "/tmp") .. "/" .. prefix .. ".XXXXXX"))
  if not pipe then error("failed to run mktemp -d") end
  local dir = pipe:read("*l")
  pipe:close()
  if not dir or dir == "" then error("mktemp -d returned empty path") end
  return dir
end

if not shim_exists() then
  local build_dir = make_temp_dir("cursed_make_shim")
  local log_path = build_dir .. "/make.log"
  local ok = os.execute(
    "cd " .. shell_quote(root) .. " && make shim >" .. shell_quote(log_path) .. " 2>&1"
  )
  if ok ~= true and ok ~= 0 then
    local f = io.open(log_path, "r")
    local details = f and f:read("*a") or ""
    if f then f:close() end
    os.execute("rm -rf " .. shell_quote(build_dir))
    error("failed to build libmedia_shim.so: " .. details)
  end
  os.execute("rm -rf " .. shell_quote(build_dir))
end

local ffi = require("ffi")
local Decoder = require("cursed.media.decoder")
local Media = require("cursed.media.player")
local ImageManager = require("cursed.kgp.manager")
local Renderer = require("cursed.core.renderer")
local base64 = require("cursed.kgp.base64")
local posix = require("cursed.ffi.posix")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function count_plain(text, needle)
  local count = 0
  local pos = 1
  while true do
    local found = text:find(needle, pos, true)
    if not found then break end
    count = count + 1
    pos = found + #needle
  end
  return count
end

local function shm_snapshot()
  local set = {}
  local pipe = io.popen("ls -1 /dev/shm 2>/dev/null")
  if pipe then
    for line in pipe:lines() do
      if line:match("^lt_%d+_%d+$") then set[line] = true end
    end
    pipe:close()
  end
  return set
end

local function extract_shm_names(stream, dest, seen)
  dest = dest or {}
  seen = seen or {}
  local pos = 1
  while true do
    local start_pos = stream:find("\x1b_G", pos, true)
    if not start_pos then break end
    local end_pos = stream:find("\x1b\\", start_pos + 3, true)
    if not end_pos then break end
    local body = stream:sub(start_pos + 3, end_pos - 1)
    local control, payload = body:match("^([^;]*);(.*)$")
    if not control then control = body; payload = "" end
    if control:find("t=s", 1, true) and payload ~= "" then
      local name = base64.decode(payload)
      if type(name) == "string" and name:match("^/lt_%d+_%d+$") then
        if not seen[name] then
          seen[name] = true
          dest[#dest + 1] = name
        end
      end
    end
    pos = end_pos + 2
  end
  return dest
end

local function split_apc(stream)
  local sequences = {}
  local pos = 1
  while true do
    local start_pos = stream:find("\x1b_G", pos, true)
    if not start_pos then break end
    local end_pos = stream:find("\x1b\\", start_pos + 3, true)
    if not end_pos then break end
    sequences[#sequences + 1] = stream:sub(start_pos, end_pos + 1)
    pos = end_pos + 2
  end
  return sequences
end

local function parse_apc(sequence)
  check(sequence:sub(1, 3) == "\x1b_G", "APC prefix")
  check(sequence:sub(-2) == "\x1b\\", "APC suffix")
  local body = sequence:sub(4, #sequence - 2)
  local control, payload = body:match("^([^;]*);(.*)$")
  if not control then control = body; payload = "" end
  return control, payload
end

local media_tmp_dir = make_temp_dir("cursed_media_test")
local png_path = media_tmp_dir .. "/red.png"
local mp4_path = media_tmp_dir .. "/test.mp4"
local junk_path = media_tmp_dir .. "/junk.bin"

local function cleanup_assets()
  os.remove(png_path)
  os.remove(mp4_path)
  os.remove(junk_path)
  os.execute("rm -rf " .. shell_quote(media_tmp_dir))
end

local function run_command(cmd, what)
  local status = os.execute(cmd)
  if status ~= true and status ~= 0 then
    cleanup_assets()
    error("command failed (" .. what .. "): " .. cmd)
  end
end

run_command(
  "ffmpeg -y -loglevel error -f lavfi -i 'color=c=red:s=64x64' "
    .. "-frames:v 1 -vf 'lutrgb=r=255:g=0:b=0' " .. shell_quote(png_path),
  "generate PNG"
)
run_command(
  "ffmpeg -y -loglevel error -f lavfi -i 'testsrc=duration=1:size=64x64:rate=15' "
    .. "-pix_fmt yuv420p " .. shell_quote(mp4_path),
  "generate MP4"
)
do
  local f, ferr = io.open(junk_path, "wb")
  if not f then
    cleanup_assets()
    error(ferr)
  end
  f:write("this is definitely not a valid media file\0\1\2\3")
  f:close()
end

local baseline_shm = shm_snapshot()
local all_shm_names = {}
local all_shm_seen = {}
local function track_stream(stream)
  extract_shm_names(stream, all_shm_names, all_shm_seen)
end

local function cleanup_shm()
  for i = 1, #all_shm_names do
    pcall(posix.shm_unlink, all_shm_names[i])
  end
  for i = #all_shm_names, 1, -1 do
    all_shm_names[i] = nil
  end
  all_shm_seen = {}
end

local function test_decoder_png()
  local decoder, err = Decoder.open(png_path)
  check(decoder ~= nil, "PNG open failed: " .. tostring(err))
  check(decoder:width() == 64 and decoder:height() == 64, "PNG output dimensions")
  check(decoder:src_width() == 64 and decoder:src_height() == 64, "PNG source dimensions")
  check(decoder:fps() == 0.0, "PNG fps should be 0")
  check(decoder:duration() == 0.0, "PNG duration should be 0")

  local ptr, pts = decoder:next_frame()
  check(ptr ~= nil, "PNG first frame decode failed")
  check(math.abs(pts) < 1e-6, "PNG PTS should be 0")
  local rgba = ffi.string(ptr, 4)
  local r, g, b, a = rgba:byte(1, 4)
  check(r == 255 and g == 0 and b == 0 and a == 255,
    string.format("PNG pixel mismatch: %d,%d,%d,%d", r, g, b, a))

  local ptr2, reason = decoder:next_frame()
  check(ptr2 == nil and reason == "eof", "PNG second call should report EOF")
  check(decoder:close() == true, "PNG close")
  check(decoder:close() == true, "PNG double close should be safe")
  local closed_ptr, closed_err = decoder:next_frame()
  check(closed_ptr == nil and closed_err == "closed", "closed decoder next_frame")
  check(decoder:width() == 0 and decoder:height() == 0, "closed decoder dimensions")
end

local function test_decoder_video()
  local decoder, err = Decoder.open(mp4_path)
  check(decoder ~= nil, "MP4 open failed: " .. tostring(err))
  check(math.abs(decoder:fps() - 15.0) < 0.02,
    "MP4 fps expected ~15, got " .. tostring(decoder:fps()))
  check(math.abs(decoder:duration() - 1.0) < 0.1,
    "MP4 duration expected ~1s, got " .. tostring(decoder:duration()))
  check(decoder:width() == 64 and decoder:height() == 64, "MP4 dimensions")

  local count = 0
  local previous_pts = -1.0
  local last_pts = 0.0
  while true do
    local ptr, pts = decoder:next_frame()
    if not ptr then
      check(pts == "eof", "MP4 decode should end at EOF")
      break
    end
    count = count + 1
    check(count <= 200, "MP4 decode runaway")
    check(pts >= previous_pts - 1e-5, "MP4 PTS must be monotonic")
    previous_pts = pts
    last_pts = pts
  end
  check(count >= 14 and count <= 16, "MP4 frame count: " .. tostring(count))
  check(math.abs(last_pts - (count - 1) / 15.0) < 0.03, "MP4 last PTS")

  check(decoder:seek(0) == true, "MP4 seek(0)")
  local ptr0, pts0 = decoder:next_frame()
  check(ptr0 ~= nil and math.abs(pts0) < 0.03, "MP4 frame after seek(0)")
  check(decoder:rewind() == true, "MP4 rewind")
  local ptr_r, pts_r = decoder:next_frame()
  check(ptr_r ~= nil and math.abs(pts_r) < 0.03, "MP4 frame after rewind")
  decoder:close()

  local resize_decoder = assert(Decoder.open(mp4_path, { target_w = 64, target_h = 64 }))
  assert(resize_decoder:next_frame())
  assert(resize_decoder:next_frame())
  local ptr_before = resize_decoder.ptr
  local cap_before = resize_decoder.cap

  check(resize_decoder:resize(32, 32) == true, "mid-stream resize(32,32)")
  check(resize_decoder:width() == 32 and resize_decoder:height() == 32, "resized dims")
  check(resize_decoder:src_width() == 64 and resize_decoder:src_height() == 64,
    "resize preserves source dims")
  check(resize_decoder.ptr == ptr_before and resize_decoder.cap == cap_before,
    "shrinking resize should reuse RGBA buffer")

  local mid_ptr, mid_pts = resize_decoder:next_frame()
  check(mid_ptr ~= nil and mid_pts > 0.1, "decode after mid-stream resize")

  check(resize_decoder:resize(128, 128) == true, "resize larger")
  check(resize_decoder:width() == 128 and resize_decoder:height() == 128,
    "larger resize dims")
  check(resize_decoder.cap >= 128 * 128 * 4, "RGBA buffer grown for resize")
  check(resize_decoder.ptr ~= ptr_before, "RGBA buffer reallocated for larger resize")
  local large_ptr = resize_decoder:next_frame()
  check(large_ptr ~= nil, "decode after larger resize")
  resize_decoder:close()
end

local function test_fault_tolerance()
  local missing, missing_err = Decoder.open("/tmp/cursed_does_not_exist_98765.mp4")
  check(missing == nil and type(missing_err) == "string", "missing file error")

  local corrupted, corrupted_err = Decoder.open(junk_path)
  check(corrupted == nil and type(corrupted_err) == "string", "corrupted file error")

  local decoder = assert(Decoder.open(mp4_path))
  check(decoder:resize(0, 0) == true, "resize(0,0)")
  check(decoder:width() == 64 and decoder:height() == 64, "resize(0,0) resets source")
  check(decoder:resize(-5, -3) == true, "negative resize")
  check(decoder:width() == 64 and decoder:height() == 64, "negative resize resets source")

  check(decoder:seek(-10) == true, "negative seek")
  local ptr = decoder:next_frame()
  check(ptr ~= nil, "frame after negative seek")
  check(decoder:seek(9999) == true, "huge seek")
  decoder:next_frame()

  check(decoder:close() == true, "fault decoder close")
  check(decoder:close() == true, "double close")
  local closed, closed_err = decoder:next_frame()
  check(closed == nil and closed_err == "closed", "next_frame after close")
  local resize_after, resize_err = decoder:resize(10, 10)
  check(resize_after == nil and resize_err == "closed", "resize after close")
end

local function test_media_load_image()
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local image_id, width, height, src_w, src_h = Media.load_image(
    png_path, manager, { target_w = 32, target_h = 32 }
  )
  check(image_id == 1, "load_image image_id")
  check(width == 32 and height == 32, "load_image target dimensions")
  check(src_w == 64 and src_h == 64, "load_image source dimensions")

  local stream = manager:diff_and_emit()
  check(stream:find("t=d", 1, true) ~= nil, "load_image emits direct upload")
  check(stream:find("s=32", 1, true) ~= nil and stream:find("v=32", 1, true) ~= nil,
    "load_image upload dimensions")
  local sequences = split_apc(stream)
  local control, payload = parse_apc(sequences[1])
  check(control:find("a=t", 1, true) ~= nil, "load_image upload action")
  local pixels = base64.decode(payload)
  check(pixels:byte(1, 4) == 255 and pixels:byte(2, 4) == 0
    and pixels:byte(3, 4) == 0 and pixels:byte(4, 4) == 255,
    "load_image decoded red pixel")

  local bad_id, bad_err = Media.load_image("/tmp/cursed_missing_image.png", manager)
  check(bad_id == nil and type(bad_err) == "string", "load_image error path")
end

-- Reads a segment through shm_open: /dev/shm only exists on Linux.
local function read_shm(name, len)
  local fd = assert(posix.shm_open(name, posix.O_RDONLY, 0))
  local ptr, err = posix.mmap(nil, len, posix.PROT_READ, posix.MAP_SHARED, fd, 0)
  posix.close(fd)
  assert(ptr, err)
  local contents = ffi.string(ptr, len)
  assert(posix.munmap(ptr, len))
  return contents
end

local function test_shm_update_and_free()
  local manager = ImageManager.new({ mode = "shm", tmux_mode = false })
  local rgba1 = ffi.new("uint8_t[?]", 16)
  local rgba2 = ffi.new("uint8_t[?]", 16)
  local bytes1 = {}
  local bytes2 = {}
  for i = 0, 15 do
    rgba1[i] = (i * 3 + 1) % 256
    rgba2[i] = (i * 5 + 200) % 256
    bytes1[#bytes1 + 1] = string.char(rgba1[i])
    bytes2[#bytes2 + 1] = string.char(rgba2[i])
  end
  bytes1 = table.concat(bytes1)
  bytes2 = table.concat(bytes2)

  local image_id, upload_err = manager:upload_rgba(rgba1, 2, 2)
  check(image_id == 1, "shm update fixture upload: " .. tostring(upload_err))
  local sink = {}
  check(manager:diff_and_emit(sink) > 0, "shm upload diff")
  local upload_stream = table.concat(sink)
  track_stream(upload_stream)
  local upload_names = extract_shm_names(upload_stream)
  check(#upload_names == 1, "upload should create one shm segment")
  local upload_name = upload_names[1]
  check(read_shm(upload_name, #bytes1) == bytes1, "initial shm content")

  local updated_id, update_err = manager:update_rgba(1, rgba2, 2, 2)
  check(updated_id == 1, "update_rgba failed: " .. tostring(update_err))
  local update_sink = {}
  check(manager:diff_and_emit(update_sink) > 0, "shm update diff")
  local update_stream = table.concat(update_sink)
  track_stream(update_stream)
  local update_seqs = split_apc(update_stream)
  check(#update_seqs == 1, "update emits one APC")
  local update_control, update_payload = parse_apc(update_seqs[1])
  check(update_control:find("a=f", 1, true) ~= nil, "update action a=f")
  check(update_control:find("t=s", 1, true) ~= nil, "update transport t=s")
  check(update_control:find("S=16", 1, true) ~= nil, "update size S=16")
  check(update_control:find("f=32", 1, true) ~= nil, "update format f=32")
  check(update_control:find("s=2", 1, true) ~= nil and update_control:find("v=2", 1, true) ~= nil,
    "update dimensions")
  check(update_control:find("i=1", 1, true) ~= nil, "update image id")
  check(update_control:find("q=2", 1, true) ~= nil, "update quiet")

  local update_name = base64.decode(update_payload)
  check(update_name:match("^/lt_%d+_%d+$") ~= nil, "update shm name")
  check(read_shm(update_name, #bytes2) == bytes2, "updated shm content exact bytes")

  check(manager:free_image(1) == true, "free_image")
  local free_stream = manager:diff_and_emit()
  check(free_stream == "\x1b_Ga=d,d=I,i=1,q=2;\x1b\\", "free_image delete command")
  track_stream(free_stream)
end

local function test_video_player_pacing()
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local player, open_err = Media.VideoPlayer.open(mp4_path, manager, {
    loop = true,
    playing = true,
    max_frame_skip = 3,
  })
  check(player ~= nil, "VideoPlayer open failed: " .. tostring(open_err))
  check(player.image_id == 1, "player initial image_id")
  check(player.width == 64 and player.height == 64, "player dimensions")
  check(math.abs(player.fps - 15.0) < 0.02, "player fps")
  check(math.abs(player.duration - 1.0) < 0.1, "player duration")

  local initial = manager:diff_and_emit()
  check(initial:find("t=d", 1, true) ~= nil, "player initial upload queued")

  check(player:tick(0) == false, "first tick only pre-decodes next frame")
  local timeout0 = player:next_timeout_ms(0)
  check(timeout0 ~= nil and timeout0 >= 66 and timeout0 <= 68,
    "initial timeout accuracy: " .. tostring(timeout0))

  check(player:tick(1 / 15) == true, "tick at frame boundary advances")
  check(player.frames_updated == 1, "frames_updated increments")
  local update_stream = manager:diff_and_emit()
  check(update_stream:find("a=f", 1, true) ~= nil, "tick update uses a=f")
  check(count_plain(update_stream, "a=f,f=32") == 1, "one update transmitted per tick")

  local t1 = 1 / 15
  local timeout_next = player:next_timeout_ms(t1)
  check(timeout_next ~= nil and timeout_next >= 66 and timeout_next <= 68,
    "next timeout accuracy: " .. tostring(timeout_next))
  local timeout_half = player:next_timeout_ms(t1 + (1 / 15) * 0.5)
  check(timeout_half ~= nil and timeout_half >= 32 and timeout_half <= 34,
    "half-interval timeout accuracy: " .. tostring(timeout_half))

  local pause_time = t1 + (1 / 15) * 0.5
  check(player:toggle_pause(pause_time) == false, "toggle_pause pauses")
  check(player:next_timeout_ms(pause_time + 100) == nil, "paused timeout is nil")
  local paused_frames = player.frames_updated
  check(player:tick(pause_time + 0.5) == false, "paused tick does not advance")
  check(player.frames_updated == paused_frames, "paused frame count stable")

  local resume_time = 11.0
  check(player:toggle_pause(resume_time) == true, "toggle_pause resumes")
  local timeout_resume = player:next_timeout_ms(resume_time)
  check(timeout_resume ~= nil and timeout_resume >= 32 and timeout_resume <= 34,
    "paused media clock resumes accurately: " .. tostring(timeout_resume))
  check(player:tick(resume_time + 1 / 15) == true, "resumed tick advances")
  manager:diff_and_emit()

  local dropped_before = player.dropped_frames
  local frames_before = player.frames_updated
  local jump_time = resume_time + 1 / 15 + 1.0
  check(player:tick(jump_time) == true, "tick after large jump should advance")
  check(player.frames_updated == frames_before + 1, "jump uploads one frame")
  check(player.dropped_frames > dropped_before and
    player.dropped_frames <= dropped_before + 3, "frame drop cap max_frame_skip")

  local drop_stream = manager:diff_and_emit()
  check(count_plain(drop_stream, "a=f,f=32") == 1, "drop tick transmits exactly one update")
  check(drop_stream:find("a=f", 1, true) ~= nil, "dropped tick update command")

  local image_id = player.image_id
  check(player:close() == true, "player close")
  check(player:close() == true, "player double close")
  local close_stream = manager:diff_and_emit()
  check(close_stream:find("a=d,d=I,i=" .. image_id .. ",q=2", 1, true) ~= nil,
    "player close frees image")
  check(player:tick(100) == false, "closed player tick")
end

local function test_video_player_loop_and_eof()
  local loop_manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local loop_player = assert(Media.VideoPlayer.open(mp4_path, loop_manager, { loop = true }))
  loop_manager:diff_and_emit()
  check(loop_player:tick(0) == false, "loop tick 0")
  local wrapped = false
  for k = 1, 16 do
    local advanced = loop_player:tick(k / 15)
    check(advanced == true, "loop tick should advance at k=" .. k)
    if k == 15 then
      wrapped = loop_player.current_pts < 0.05
    end
    loop_manager:diff_and_emit()
  end
  check(wrapped, "loop should wrap to frame 0")
  loop_player:close()
  loop_manager:diff_and_emit()

  local eof_manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local eof_player = assert(Media.VideoPlayer.open(mp4_path, eof_manager, { loop = false }))
  eof_manager:diff_and_emit()
  check(eof_player:tick(0) == false, "eof tick 0")
  for k = 1, 14 do
    check(eof_player:tick(k / 15) == true, "eof tick should advance at k=" .. k)
    eof_manager:diff_and_emit()
  end
  check(eof_player:tick(15 / 15) == false, "non-loop EOF tick pauses")
  check(eof_player.at_eof == true, "non-loop sets at_eof")
  check(eof_player.playing == false, "non-loop pauses on final frame")
  check(eof_player:next_timeout_ms(1.1) == nil, "EOF timeout is nil")
  check(eof_player:tick(2.0) == false, "paused EOF tick stays false")
  eof_player:close()
  eof_manager:diff_and_emit()
end

local function test_video_player_seek_restart_resize_aspect()
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local player = assert(Media.VideoPlayer.open(mp4_path, manager, {
    loop = true,
    playing = true,
  }))
  manager:diff_and_emit()

  check(player:tick(0) == false, "seek test tick 0")
  check(player:tick(1 / 15) == true, "seek test tick 1")
  manager:diff_and_emit()

  local seek_neg, seek_neg_err = player:seek(-10, 1.0)
  check(seek_neg == true, "seek(-10) clamps: " .. tostring(seek_neg_err))
  check(manager:diff_and_emit():find("a=f", 1, true) ~= nil, "seek queues a=f")

  local seek_big, seek_big_err = player:seek(9999, 1.2)
  check(seek_big == true or (seek_big == false and seek_big_err == "eof"),
    "seek(9999) fault tolerance")
  manager:diff_and_emit()

  local frames_before = player.frames_updated
  check(player:restart(1.4) == true, "restart")
  check(player.playing == true, "restart resumes playback")
  check(player.frames_updated == frames_before + 1, "restart uploads first frame")
  check(manager:diff_and_emit():find("a=f", 1, true) ~= nil, "restart queues update")

  local _, contain_cols, contain_rows = player:place(1, 1, 20, 20, {
    aspect = "contain",
    cell_w = 8,
    cell_h = 16,
  })
  check(contain_cols == 20 and contain_rows == 10,
    "contain aspect box 20x20: " .. tostring(contain_cols) .. "x" .. tostring(contain_rows))
  local _, contain_cols2, contain_rows2 = player:place(1, 1, 16, 4, {
    aspect = "contain",
    cell_w = 8,
    cell_h = 16,
  })
  check(contain_cols2 == 8 and contain_rows2 == 4,
    "contain aspect box 16x4: " .. tostring(contain_cols2) .. "x" .. tostring(contain_rows2))
  manager:diff_and_emit()

  local old_image_id = player.image_id
  check(player:resize(32, 32) == true, "player resize")
  check(player.width == 32 and player.height == 32, "player resized dims")
  check(player.src_width == 64 and player.src_height == 64, "player resize source dims")
  check(player.image_id ~= old_image_id, "player resize uploads new image id")
  local resize_stream = manager:diff_and_emit()
  check(resize_stream:find("a=d,d=I,i=" .. old_image_id .. ",q=2", 1, true) ~= nil,
    "player resize frees old image")
  check(resize_stream:find("a=t", 1, true) ~= nil, "player resize uploads new image")
  check(resize_stream:find("a=p", 1, true) ~= nil, "player resize re-places image")
  player:close()
  manager:diff_and_emit()
end

local function test_renderer_video_integration()
  local captured = {}
  local function sink(ptr, len)
    captured[#captured + 1] = ffi.string(ptr, len)
  end
  local renderer = Renderer.new(4, 1, sink)
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  renderer:set_image_manager(manager)
  local player = assert(Media.VideoPlayer.open(mp4_path, manager))
  player:place(1, 1, 2, 1)

  renderer:flush()
  local first = table.concat(captured)
  captured = {}
  check(first:sub(1, #Renderer.SYNC_BEGIN) == Renderer.SYNC_BEGIN,
    "video first frame sync begin")
  check(first:sub(-#Renderer.SYNC_END) == Renderer.SYNC_END,
    "video first frame sync end")
  check(first:find("a=p", 1, true) ~= nil, "video first frame placement")
  check(player:tick(0) == false, "renderer integration tick 0")
  check(player:tick(1 / 15) == true, "renderer integration tick 1")
  player:place(1, 1, 2, 1)
  renderer:flush()
  local second = table.concat(captured)
  captured = {}
  check(second:sub(1, #Renderer.SYNC_BEGIN) == Renderer.SYNC_BEGIN,
    "video update frame sync begin")
  check(second:sub(-#Renderer.SYNC_END) == Renderer.SYNC_END,
    "video update frame sync end")
  local update_pos = second:find("\x1b_Ga=f", 1, true)
  check(update_pos ~= nil and update_pos > #Renderer.SYNC_BEGIN
    and update_pos <= #second - #Renderer.SYNC_END,
    "video update a=f emitted inside sync block")
  check(player:close() == true, "renderer integration close")
  manager:diff_and_emit()
end

local function test_media_benchmark()
  local decoder = assert(Decoder.open(mp4_path))
  local manager = ImageManager.new({ tmux_mode = false })
  local width = decoder:width()
  local height = decoder:height()
  local first_ptr = assert(decoder:next_frame())
  local image_id, upload_err = manager:upload_rgba(first_ptr, width, height)
  check(image_id ~= nil, "benchmark upload failed: " .. tostring(upload_err))
  local initial_stream = manager:diff_and_emit()
  track_stream(initial_stream)

  local function run_pass()
    check(decoder:rewind() == true, "benchmark rewind")
    local chunks = {}
    local frames = 0
    while true do
      local ptr = decoder:next_frame()
      if not ptr then break end
      local updated, update_err = manager:update_rgba(image_id, ptr, width, height, {
        mode = "shm",
        tmux_mode = false,
      })
      if not updated then error("benchmark update failed: " .. tostring(update_err)) end
      manager:diff_and_emit(chunks)
      frames = frames + 1
    end
    return frames, table.concat(chunks)
  end

  local warm_frames, warm_stream = run_pass()
  track_stream(warm_stream)
  check(warm_frames >= 14, "benchmark warmup frames")

  collectgarbage("collect")
  local mem_before = collectgarbage("count")
  local outputs = {}
  local total_frames = 0
  local start_time = posix.monotonic_sec()
  for pass = 1, 3 do
    local frames, stream = run_pass()
    total_frames = total_frames + frames
    outputs[#outputs + 1] = stream
  end
  local elapsed = posix.monotonic_sec() - start_time
  local mem_after = collectgarbage("count")

  for i = 1, #outputs do
    track_stream(outputs[i])
  end

  local fps = total_frames / math.max(elapsed, 1e-9)
  local gc_growth = mem_after - mem_before
  print(string.format(
    "[BENCH] media decode+update_rgba: frames=%d time=%.4fs fps=%.1f lua_gc_growth=%.1fKB",
    total_frames, elapsed, fps, gc_growth
  ))
  check(total_frames == warm_frames * 3, "benchmark frame total")
  check(fps > 0, "benchmark fps should be positive")
  check(gc_growth < 256,
    "steady-state Lua GC growth too high: " .. tostring(gc_growth) .. "KB")
  decoder:close()
end

local ok, err = xpcall(function()
  test_decoder_png()
  test_decoder_video()
  test_fault_tolerance()
  test_media_load_image()
  test_shm_update_and_free()
  test_video_player_pacing()
  test_video_player_loop_and_eof()
  test_video_player_seek_restart_resize_aspect()
  test_renderer_video_integration()
  test_media_benchmark()
end, debug.traceback)

cleanup_shm()
cleanup_assets()

if not ok then
  error(err, 0)
end

local final_shm = shm_snapshot()
for name in pairs(final_shm) do
  if not baseline_shm[name] then
    pcall(posix.shm_unlink, "/" .. name)
    error("leaked shm segment after tests: /" .. name)
  end
end

print("[PASS] test_media.lua")
return true
