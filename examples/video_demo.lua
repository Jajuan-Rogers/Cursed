-- Video player: space plays or pauses, h/l or arrows seek 5s, r restarts, q quits.
--   luajit examples/video_demo.lua [--blitter=auto|kgp|sextant|halfblock] [video-file]
-- Without a file a procedural animation is shown. Playing a file needs the media shim.
local bit = require("bit")
local tui = require("cursed")

local band = bit.band
local IMG_W, IMG_H = 160, 90

local path, blitter = nil, "auto"
for i = 1, #arg do
  local mode = arg[i]:match("^%-%-blitter=(.*)$")
  if mode then
    blitter = mode
  else
    path = arg[i]
  end
end
local name = path and (path:match("([^/\\]+)$") or path) or "procedural"

local media
local playing = true
local elapsed, step = 0, 0

local function pattern(x, y)
  return band(x * 2 + step, 255), band(y * 3 + step, 255), band(x + y - step, 255)
end

local function load()
  if path then
    media = tui.video(path)
  else
    media = tui.image.blank(IMG_W, IMG_H)
    media:fill_fn(pattern)
  end
end

local function update(dt)
  if path or not playing then return end
  elapsed = elapsed + dt
  step = math.floor(elapsed * 60)
  media:fill_fn(pattern)
end

local function draw(g)
  local body, status = g.split_v("*", 1)
  g.draw(media, body)

  g.color("bright_white", "blue")
  g.attr("bold")
  if not path then
    g.text(status, " ", name, " | ", media.width, "x", media.height, " | ",
      playing and "PLAY" or "PAUSE", " | ", elapsed, "s | space q")
    return
  end
  local err = media:last_error()
  if err then
    g.text(status, " ", name, " | error: ", err)
  else
    g.text(status, " ", name, " | ", media.width, "x", media.height, " | ",
      media:is_playing() and "PLAY" or "PAUSE", " | ", media:position() or 0, "s / ",
      media.duration or 0, "s | space h l r q")
  end
end

local function seek_by(seconds)
  local target = math.max(0, (media:position() or 0) + seconds)
  local duration = media.duration or 0
  if duration > 0 then target = math.min(target, duration) end
  media:seek(target)
end

local function keypressed(key)
  if key == "q" then
    tui.quit()
  elseif key == " " or key == "space" then
    if path then media:toggle() else playing = not playing end
  elseif path and (key == "h" or key == "left") then
    seek_by(-5)
  elseif path and (key == "l" or key == "right") then
    seek_by(5)
  elseif path and key == "r" then
    media:seek(0)
    media:play()
  end
end

tui.run({
  target_fps = 30,
  mouse = false,
  blitter = blitter,
  load = load,
  update = update,
  draw = draw,
  keypressed = keypressed,
})
