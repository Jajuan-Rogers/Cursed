-- Batch 4 regressions: [F-10] [F-11] [F-17] [F-19] [F-27] [F-30] [F-31] [F-39]
-- [F-40] [F-42] [F-44]

local function find_root()
  local script = (arg and arg[0]) or "tests/test_batch4_media.lua"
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
local tui = require("cursed")
local Decoder = tui.Decoder
local VideoPlayer = tui.VideoPlayer
local ImageManager = tui.ImageManager
local posix = tui.Posix

local LUAJIT = arg and arg[-1] or "luajit"

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function near(actual, expected, tolerance, message)
  if type(actual) ~= "number" or math.abs(actual - expected) > tolerance then
    error(string.format("%s: expected %s +/- %s, got %s",
      message, expected, tolerance, tostring(actual)), 2)
  end
end

local function has(text, needle)
  return text:find(needle, 1, true) ~= nil
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function run(cmd)
  local status = os.execute(cmd)
  return status == true or status == 0
end

local function capture(cmd)
  local pipe = assert(io.popen(cmd))
  local text = pipe:read("*a")
  pipe:close()
  return text
end

local function read_file(path)
  local f = assert(io.open(path, "rb"))
  local data = f:read("*a")
  f:close()
  return data
end

local function write_file(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

-- make is mtime-driven, so this also replaces a stale pre-Batch-4 build.
check(run("cd " .. shell_quote(root) .. " && make shim >/dev/null"), "make shim failed")

local tmp = capture("mktemp -d " .. shell_quote(
  (os.getenv("TMPDIR") or "/tmp") .. "/cursed_batch4.XXXXXX")):gsub("%s+$", "")
check(tmp ~= "", "mktemp failed")

local has_ffmpeg = run("command -v ffmpeg >/dev/null 2>&1")
local encoders = has_ffmpeg and capture("ffmpeg -hide_banner -encoders 2>/dev/null") or ""

-- Returns the fixture path, or nil when this FFmpeg lacks the encoder.
local function make_clip(name, encoder, args)
  if not encoders:find("%s" .. encoder:gsub("%-", "%%-") .. "%s") then
    print("[SKIP] " .. name .. ": no " .. encoder .. " encoder")
    return nil
  end
  local path = tmp .. "/" .. name
  check(run("ffmpeg -y -loglevel error " .. args .. " -c:v " .. encoder .. " "
    .. shell_quote(path)), "fixture " .. name)
  return path
end

-- Frame N is solid gray with limited-range luma 16 + N * step.
local function gray_source(rate, frames, step)
  return "-f lavfi -i \"nullsrc=s=32x32:r=" .. rate
    .. ",format=yuv420p,geq=lum='16+N*" .. step .. "':cb=128:cr=128"
  , " -frames:v " .. frames
end

local function gray_level(n, step)
  return n * step * 255 / 219
end

local function direct_manager()
  return ImageManager.new({ mode = "direct", tmux_mode = false })
end

local function test_lazy_shim()
  local script = "package.path = " .. string.format("%q", package.path) .. "; "
    .. "local tui = require('cursed'); "
    .. "local d, err = tui.Decoder.open('/tmp/any.mp4'); "
    .. "assert(d == nil and type(err) == 'string', 'open must fail closed'); "
    .. "assert(err:find('CURSED_MEDIA_SHIM', 1, true), err); "
    .. "local p, perr = tui.VideoPlayer.open('/tmp/any.mp4', nil, { blitter = 'sextant' }); "
    .. "assert(p == nil and perr:find('CURSED_MEDIA_SHIM', 1, true), perr)"
  check(run("CURSED_MEDIA_SHIM=/nonexistent/libmedia_shim.so "
    .. shell_quote(LUAJIT) .. " -e " .. shell_quote(script)),
    "F-19: init loads and open fails closed without a shim")
end

local HTTP_SERVER = [[
import http.server, os, sys
os.chdir(sys.argv[1])
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        with open("hits", "a") as f: f.write("x")
        super().do_GET()
    def log_message(self, *args): pass
server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
with open("port.tmp", "w") as f: f.write("%d %d" % (server.server_port, os.getpid()))
os.rename("port.tmp", "port")
server.serve_forever()
]]

local function test_protocol_whitelist(clip)
  local started = posix.monotonic_sec()
  local d, err = Decoder.open("http://127.0.0.1:1/test.mp4")
  check(d == nil and type(err) == "string", "F-40: http rejected")
  check(posix.monotonic_sec() - started < 1.0, "F-40: rejection is immediate")
  check(Decoder.open("concat:" .. (clip or "a")) == nil, "F-40: concat rejected")
  d, err = Decoder.open("x.mp4", { protocol_whitelist = 5 })
  check(d == nil and err == "invalid protocol_whitelist", "F-40: option type")
  d, err = Decoder.open("x.mp4", { protocol_whitelist = "" })
  check(d == nil and err == "invalid protocol_whitelist", "F-40: empty option")
  if not clip then return end

  -- A live server separates "refused by policy" from "nothing was listening".
  write_file(tmp .. "/server.py", HTTP_SERVER)
  check(run("python3 " .. shell_quote(tmp .. "/server.py") .. " " .. shell_quote(tmp)
    .. " >/dev/null 2>&1 &"), "start http server")
  local ready
  for _ = 1, 100 do
    ready = io.open(tmp .. "/port", "r")
    if ready then break end
    os.execute("sleep 0.05")
  end
  check(ready, "http server did not start")
  local port, pid = ready:read("*a"):match("(%d+) (%d+)")
  ready:close()
  local ok, failure = pcall(function()
    local url = "http://127.0.0.1:" .. port .. "/" .. clip:match("[^/]+$")
    check(Decoder.open(url) == nil, "F-40: live http rejected by default")
    check(io.open(tmp .. "/hits", "r") == nil, "F-40: no request reached the server")
    local opened = Decoder.open(url, { protocol_whitelist = "http,tcp" })
    check(opened, "F-40: explicit opt-in opens http")
    check(opened:next_frame(), "F-40: opted-in stream decodes")
    opened:close()
    local player = VideoPlayer.open(url, nil,
      { blitter = "sextant", protocol_whitelist = "http,tcp" })
    check(player, "F-40: player forwards protocol_whitelist")
    player:close()
  end)
  os.execute("kill " .. pid)
  if not ok then error(failure, 0) end
end

local function test_scale_current_frame(clip)
  local d = assert(Decoder.open(clip))
  local ptr, err = d:scale_current_frame()
  check(ptr == nil and err == "no decoded frame", "F-17: nothing retained at open")
  check(d:skip_frame() == true and d:skip_frame() == true, "skip two frames")
  local skipped = assert(d:scale_current_frame())
  local bytes = ffi.string(skipped, d:width() * d:height() * 4)

  local reference = assert(Decoder.open(clip))
  reference:next_frame()
  local expected = assert(reference:next_frame())
  check(bytes == ffi.string(expected, #bytes), "F-17: retained frame matches next_frame")
  reference:close()

  check(d:seek(0) == true, "seek")
  check(d:scale_current_frame() == nil, "F-17: seek invalidates the retained frame")
  repeat local more = d:skip_frame() until not more
  check(d:scale_current_frame() == nil, "F-17: EOF invalidates the retained frame")
  d:close()
  ptr, err = d:scale_current_frame()
  check(ptr == nil and err == "closed", "closed decoder")
end

local function test_vfr(clip)
  -- Frames 0-4 at 0.0-0.4s, frames 5-9 at 2.5-2.9s.
  local player = assert(VideoPlayer.open(clip, nil,
    { blitter = "sextant", loop = false, max_frame_skip = 8 }))
  check(player:tick(0) == false, "vfr tick 0")
  check(player:tick(2.5) == true, "vfr tick across the gap")
  near(player.current_pts, 2.5, 0.002, "F-17: presented PTS")
  near(player:rgba()[0], gray_level(5, 20), 3, "F-17: pixels match the presented PTS")

  -- Frame 4 is late enough to be dropped, but nothing replaces it until 2.5s.
  check(player:restart(10) == true, "vfr restart")
  check(player:tick(10.6) == true, "F-17: tick inside the gap presents a frame")
  near(player.current_pts, 0.4, 0.002, "F-17: dropped frame before a gap is recovered")
  near(player:rgba()[0], gray_level(4, 20), 3, "F-17: recovered pixels")
  check(player:tick(11) == false and player:tick(12) == false, "held through the gap")
  near(player:rgba()[0], gray_level(4, 20), 3, "F-17: pixels stay put during the gap")
  check(player:tick(12.5) == true, "gap ends on schedule")
  near(player.current_pts, 2.5, 0.002, "F-17: PTS after the gap")
  near(player:rgba()[0], gray_level(5, 20), 3, "F-17: pixels after the gap")

  check(player:seek(1.5, 3.0) == true, "vfr seek into the gap")
  near(player.current_pts, 0.4, 0.002, "F-10: the frame before the gap is on screen")
  near(player:rgba()[0], gray_level(4, 20), 3, "F-10: gap seek pixels")
  check(player:seek(99, 3.0) == true, "vfr seek past the end")
  near(player.current_pts, 2.9, 0.002, "F-10: past-the-end seek shows the last frame")
  near(player:rgba()[0], gray_level(9, 20), 3, "F-10: last frame pixels")
  player:close()
end

local function test_long_gop(clip)
  local player = assert(VideoPlayer.open(clip, nil, { blitter = "sextant", loop = false }))
  local frame = 1 / 30
  player:tick(0)
  for i = 1, 100 do player:tick(i * frame) end
  local before = player.current_pts
  check(before > 3.0, "played well past the only keyframe")
  local w, h = 48, 27
  for _ = 1, 20 do
    check(player:resize(w, h) == true, "resize")
    w, h = w + 2, h + 1
  end
  near(player.current_pts, before, frame + 0.001, "F-10: resize must not rewind")
  local _, rw, rh = player:rgba()
  check(rw == 86 and rh == 46, "resized rgba dimensions")

  -- Presenting early must not let playback outrun the clock.
  for i = 101, 130 do
    player:tick(i * frame)
    player:resize(48 + i % 2, 27)
  end
  near(player.current_pts, 130 * frame, 2 * frame + 0.001, "F-10: resize storm keeps time")

  for _, t in ipairs({ 5.0, 0.5, 3.21, 0.0, 2.0 }) do
    check(player:seek(t, 200) == true, "seek " .. t)
    near(player.current_pts, t, frame + 0.001, "F-10: seek lands near its target")
  end

  -- EOF drops the retained frame, so resize has to decode it again.
  check(player:seek(5.9, 0) == true, "seek near the end")
  for i = 1, 10 do player:tick(i * frame) end
  check(player.at_eof, "reached EOF")
  local final = player.current_pts
  check(player:resize(40, 24) == true, "resize at EOF")
  near(player.current_pts, final, 0.001, "F-10: resize at EOF keeps the final frame")
  player:close()

  local endless = setmetatable({
    decoder = {
      skip_frame = function() return true, 0.0 end,
      scale_current_frame = function(self) return self end,
      seek = function() return true end,
    },
    duration = 0, frame_interval = frame,
  }, VideoPlayer)
  local ptr, pts = endless:_decode_at(1e6)
  check(ptr and pts == 0.0, "F-10: stuck timestamps cannot loop forever")
end

-- Zero the payload of JPEG frames first..last (0-based) inside an AVI.
local function corrupt_mjpeg(source, name, first, last)
  local data = read_file(source)
  local parts, pos, index = {}, 1, 0
  while true do
    local tag = data:find("00dc....\255\216", pos)
    if not tag then break end
    local a, b, c, d = data:byte(tag + 4, tag + 7)
    local size = a + b * 256 + c * 65536 + d * 16777216
    local body = tag + 8
    parts[#parts + 1] = data:sub(pos, body - 1)
    parts[#parts + 1] = (index >= first and index <= last) and ("\0"):rep(size)
      or data:sub(body, body + size - 1)
    pos = body + size
    index = index + 1
  end
  check(index > last, "found every JPEG packet")
  parts[#parts + 1] = data:sub(pos)
  local path = tmp .. "/" .. name
  write_file(path, table.concat(parts))
  return path
end

local function decode_all(path)
  local d = assert(Decoder.open(path))
  local frames = 0
  while true do
    local ok, err = d:next_frame()
    if not ok then
      d:close()
      return frames, err
    end
    frames = frames + 1
  end
end

local function test_corrupt_packets(clip)
  local frames, reason = decode_all(clip)
  check(frames == 100 and reason == "eof", "intact clip")
  frames, reason = decode_all(corrupt_mjpeg(clip, "bad1.avi", 20, 20))
  check(frames == 99 and reason == "eof",
    "F-11: one bad packet skipped, got " .. frames .. " " .. tostring(reason))
  frames, reason = decode_all(corrupt_mjpeg(clip, "bad64.avi", 20, 83))
  check(frames == 36 and reason == "eof",
    "F-11: 64 bad packets tolerated, got " .. frames .. " " .. tostring(reason))
  local bad65 = corrupt_mjpeg(clip, "bad65.avi", 20, 84)
  frames, reason = decode_all(bad65)
  check(frames == 20 and reason == "decode error",
    "F-11: 65 bad packets are fatal, got " .. frames .. " " .. tostring(reason))

  local player = assert(VideoPlayer.open(tmp .. "/bad1.avi", nil,
    { blitter = "sextant", loop = false }))
  for i = 0, 105 do player:tick(i / 25) end
  check(player.at_eof and player.error == nil, "F-11: player plays through to EOF")
  player:close()

  local script = "package.path = " .. string.format("%q", package.path) .. "; "
    .. "local d = assert(require('cursed.media.decoder').open(" .. string.format("%q", bad65) .. ")); "
    .. "repeat local more = d:next_frame() until not more"
  local decode = shell_quote(LUAJIT) .. " -e " .. shell_quote(script) .. " 2>&1"
  local quiet = capture("env -u CURSED_FFMPEG_LOG " .. decode)
  check(quiet == "", "F-11: skipped packets must not write to stderr: " .. quiet:sub(1, 200))
  check(has(capture("CURSED_FFMPEG_LOG=1 " .. decode), "No JPEG data"),
    "CURSED_FFMPEG_LOG restores FFmpeg diagnostics")
end

local function test_kgp_cap(clip)
  local uploads = {}
  local manager = direct_manager()
  for _, name in ipairs({ "upload_rgba", "update_rgba" }) do
    local shift = name == "update_rgba" and 1 or 0
    local original = manager[name]
    manager[name] = function(self, ...)
      local w, h = select(2 + shift, ...), (select(3 + shift, ...))
      uploads[#uploads + 1] = { w = w, h = h }
      return original(self, ...)
    end
  end
  local player = assert(VideoPlayer.open(clip, manager))
  check(player.src_width == 160 and player.src_height == 90, "source dims")

  local buffer = tui.Buffer.new(200, 60)
  local frame = tui.Frame.new({ buffer = buffer, area = tui.Rect.new(1, 1, 200, 60),
    cell_px = { w = 10, h = 20 } })
  frame.image_manager = manager
  frame.blitter = "kgp"
  for _, fit in ipairs({ "contain", "stretch" }) do
    local widget = tui.Video.new({ player = player, fit = fit })
    for _, size in ipairs({ { 200, 60 }, { 1, 1 }, { 10, 60 }, { 200, 1 }, { 8, 2 }, { 200, 60 } }) do
      check(widget:render(frame, tui.Rect.new(1, 1, size[1], size[2])), "kgp render")
      check(player.width >= 1 and player.height >= 1, "F-27: dims stay positive")
    end
    check(player.width == 160 and player.height == 90, "F-27: native size when oversized")
  end
  player:tick(0)
  player:tick(1)
  check(#uploads > 4, "uploads observed")
  for _, upload in ipairs(uploads) do
    check(upload.w <= 160 and upload.h <= 90,
      "F-27: uploaded " .. upload.w .. "x" .. upload.h)
  end

  frame.blitter = "sextant"
  check(tui.Video.new({ player = player, fit = "stretch" })
    :render(frame, tui.Rect.new(1, 1, 200, 60)), "sextant render")
  check(player.width == 400 and player.height == 180, "F-27: sextant sizing untouched")
  player:close()
end

local function test_start_time(clip)
  local probe = assert(Decoder.open(clip))
  local ptr, pts = probe:next_frame()
  check(ptr, "ts first frame")
  near(pts, 0.0, 0.001, "F-30: first PTS")
  near(probe:duration(), 6.0, 0.1, "ts duration")
  probe:close()

  local player = assert(VideoPlayer.open(clip, nil, { blitter = "sextant", loop = false }))
  for _, t in ipairs({ 0.0, 1.0, 2.56, 4.3, 5.8, 0.2, 3.0 }) do
    check(player:seek(t, 0) == true, "ts seek " .. t)
    near(player.current_pts, t, 0.041, "F-30: ts seek")
    near(player:rgba()[0], gray_level(math.floor(player.current_pts * 25 + 0.5), 1), 4,
      "F-30: ts seek pixels")
  end
  player:close()
end

local function test_caller_image_id(clip)
  local manager = direct_manager()
  local player = assert(VideoPlayer.open(clip, manager, { image_id = 42 }))
  check(player.image_id == 42, "caller image id")
  player:place(1, 1, 10, 5)
  manager:diff_and_emit()
  check(player:resize(40, 24) == true, "resize")
  local stream = manager:diff_and_emit()
  check(not has(stream, "d=I,i=42"), "F-31: resize must not delete the caller's image")
  check(has(stream, "a=t") and has(stream, "a=p"), "F-31: re-uploaded and re-placed")
  player:close()
  check(has(manager:diff_and_emit(), "d=I,i=42"), "close still frees the image")
end

local PRIMARIES = {
  red = { 255, 0, 0 }, lime = { 0, 255, 0 }, blue = { 0, 0, 255 }, white = { 255, 255, 255 },
}

local function check_primary(name, size, matrix, range, tags, label)
  local clip = make_clip(label .. "_" .. name .. ".mkv", "ffv1",
    "-f lavfi -i color=c=" .. name .. ":s=" .. size .. ":r=5:d=0.4,format=gbrp,"
    .. "scale=out_color_matrix=" .. matrix .. ":out_range=" .. range .. ",format=yuv444p " .. tags)
  if not clip then return end
  local d = assert(Decoder.open(clip))
  local function verify(ptr, how)
    for channel = 1, 3 do
      near(ptr[channel - 1], PRIMARIES[name][channel], 3,
        "F-39: " .. label .. " " .. name .. " " .. how .. " channel " .. channel)
    end
    check(ptr[3] == 255, "opaque alpha")
  end
  verify(assert(d:next_frame()), "native")
  check(d:resize(20, 12), "resize")
  verify(assert(d:scale_current_frame()), "resized")
  d:close()
end

local function test_colorspace()
  for name in pairs(PRIMARIES) do
    check_primary(name, "64x64", "bt709", "tv",
      "-colorspace bt709 -color_range tv", "bt709")
    check_primary(name, "64x64", "bt709", "pc",
      "-colorspace bt709 -color_range pc", "bt709full")
    check_primary(name, "64x64", "bt601", "tv", "-color_range tv", "sd_untagged")
  end
  check_primary("lime", "1280x720", "bt709", "tv",
    "-colorspace unknown -color_range tv", "hd_untagged")

  local gray = make_clip("gray.png", "png",
    "-f lavfi -i color=c=black:s=8x8,format=gray,geq=lum=200 -frames:v 1")
  if gray then
    local d = assert(Decoder.open(gray))
    near(assert(d:next_frame())[0], 200, 1, "F-39: gray stills keep full range")
    d:close()
  end
end

local function test_stills()
  for name, encoder in pairs({
    ["a.bmp"] = "bmp", ["a.png"] = "png", ["a.tiff"] = "tiff", ["a.webp"] = "libwebp",
  }) do
    local clip = make_clip(name, encoder, "-f lavfi -i color=c=red:s=16x16 -frames:v 1")
    if clip then
      -- Without an extension the demuxer has to come from probing.
      local bare = tmp .. "/bare_" .. encoder
      write_file(bare, read_file(clip))
      for _, path in ipairs({ clip, bare }) do
        local d = assert(Decoder.open(path))
        check(d:fps() == 0 and d:duration() == 0, "F-44: " .. path .. " is a still")
        check(d:next_frame(), "F-44: still decodes")
        d:close()
      end
    end
  end
end

-- F-42: draining delayed frames must stay exact whichever threading is chosen.
local function test_threaded_frame_count()
  for name, encoder in pairs({
    ["t_h264.mp4"] = "libx264", ["t_mpeg4.mp4"] = "mpeg4", ["t_vp9.webm"] = "libvpx-vp9",
    ["t_png.mkv"] = "png",
  }) do
    local clip = make_clip(name, encoder,
      "-f lavfi -i testsrc=s=64x64:r=10:d=3 -pix_fmt " .. (encoder == "png" and "rgb24" or "yuv420p"))
    if clip then
      check(decode_all(clip) == 30, "F-42: " .. name .. " frame count")
      local d = assert(Decoder.open(clip))
      for _ = 1, 3 do
        repeat local more, reason = d:skip_frame() until not more
        check(d:rewind(), "rewind")
        local ok, pts = d:next_frame()
        check(ok, "F-42: decodes after EOF and seek")
        near(pts, 0, 0.001, "F-42: " .. name .. " restarts at zero")
      end
      d:close()
    end
  end
end

local ok, err = xpcall(function()
  test_lazy_shim()
  if not has_ffmpeg then
    test_protocol_whitelist(nil)
    print("[SKIP] ffmpeg CLI not found; fixture tests skipped")
    return
  end

  local small = make_clip("small.avi", "mjpeg",
    "-f lavfi -i testsrc=s=160x90:r=25:d=4 -pix_fmt yuvj420p")
  test_protocol_whitelist(small)
  if small then
    test_scale_current_frame(small)
    test_corrupt_packets(small)
    test_kgp_cap(small)
    test_caller_image_id(small)
  end

  local graph, frames = gray_source(10, 10, 20)
  local vfr = make_clip("vfr.mkv", "ffv1",
    graph .. ",setpts='if(lt(N,5),N,N+20)/(10*TB)'\"" .. frames .. " -fps_mode passthrough")
  if vfr then test_vfr(vfr) end

  local gop = make_clip("gop.mp4", "mpeg4",
    "-f lavfi -i testsrc=s=160x90:r=30:d=6 -g 600 -sc_threshold 1000000000")
  if gop then test_long_gop(gop) end

  graph, frames = gray_source(25, 150, 1)
  local ts = make_clip("start.ts", "mpeg2video", graph .. "\"" .. frames .. " -g 12 -bf 2 -q:v 2")
  if ts then test_start_time(ts) end

  test_colorspace()
  test_stills()
  test_threaded_frame_count()
end, debug.traceback)

run("rm -rf " .. shell_quote(tmp))
if not ok then error(err, 0) end

print("[PASS] test_batch4_media.lua")
