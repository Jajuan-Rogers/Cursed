-- Layer 1 images and videos. They belong to the running session, which closes them
-- when it ends for whatever reason.
local ffi = require("ffi")

local Decoder = require("cursed.media.decoder")
local ImageWidget = require("cursed.widgets.image")
local Media = require("cursed.media.player")
local Options = require("cursed.core.options")
local Sanitize = require("cursed.core.sanitize")
local Session = require("cursed.session")
local VideoWidget = require("cursed.widgets.video")
local WidgetsApi = require("cursed.widgets_api")

local FITS = Options.set_of("contain stretch")
local DISPLAY_KEYS = " fit z title border border_style"
local IMAGE_KEYS = Options.set_of("path width height" .. DISPLAY_KEYS)
local BLANK_KEYS = Options.set_of(DISPLAY_KEYS)
local VIDEO_KEYS = Options.set_of("path loop playing" .. DISPLAY_KEYS)

local MediaApi = {}

local function require_session(where)
  local session = Session.current()
  if session == nil then
    error(where .. " can only be used while a tui.run app is running", 0)
  end
  return session
end

local function display_options(where, opts)
  local fit = opts.fit
  if fit ~= nil then Options.choice(where, "fit", fit, FITS) end
  return {
    fit = fit or "contain",
    z = Options.number(where, "z", opts.z, -2 ^ 31, 2 ^ 31 - 1),
    block = WidgetsApi.block(where, opts),
  }
end

-- (path, opts) or a single table with opts.path.
local function read_path(where, path, opts, keys)
  if type(path) == "table" and opts == nil then
    opts = path
    path = opts.path
  end
  if opts == nil then opts = {} end
  Options.table(where, opts, keys)
  if type(path) ~= "string" or path == "" or path:find("%z") then
    error(where .. " expects a file path", 0)
  end
  return path, opts
end

local function dimension(where, name, value)
  if type(value) ~= "number" or not (value >= 1 and value <= Decoder.MAX_DIM)
    or value ~= math.floor(value) then
    error(where .. ": " .. name .. " must be an integer from 1 to " .. Decoder.MAX_DIM, 0)
  end
  return value
end

local function check_bytes(where, width, height)
  if width * height * 4 > Decoder.MAX_RGBA_BYTES then
    error(where .. ": the image is larger than " .. Decoder.MAX_RGBA_BYTES .. " bytes", 0)
  end
end

-- Images ------------------------------------------------------------------------

---@class Cursed.Image
local Image = {}
Image.__index = Image

local function new_image(session, display, pixels, width, height)
  display.rgba_ptr = pixels
  display.width, display.height = width, height
  display.upload_opts = {}
  local self = setmetatable({
    width = width,
    height = height,
    pixels = pixels,
    dirty = false,
    session = session,
    manager = session.image_manager,
    widget = ImageWidget.new(display),
  }, Image)
  return session:register_resource(self)
end

local function load_image(path, opts)
  local where = "tui.image"
  local session = require_session(where)
  path, opts = read_path(where, path, opts, IMAGE_KEYS)
  local width, height = opts.width, opts.height
  if width ~= nil or height ~= nil then
    dimension(where, "width", width)
    dimension(where, "height", height)
    check_bytes(where, width, height)
  end
  local display = display_options(where, opts)
  -- Uploading is left to the first draw, which knows whether KGP is in use.
  local _, w, h, _, _, _, pixels = Media.load_image(path, nil, {
    upload = false, width = width, height = height,
  })
  if pixels == nil then
    error(where .. ": " .. Sanitize.text(w) .. " (" .. Sanitize.text(path) .. ")", 0)
  end
  return new_image(session, display, pixels, w, h)
end

local function blank_image(width, height, opts)
  local where = "tui.image.blank"
  local session = require_session(where)
  dimension(where, "width", width)
  dimension(where, "height", height)
  check_bytes(where, width, height)
  opts = Options.table(where, opts == nil and {} or opts, BLANK_KEYS)
  local display = display_options(where, opts)
  local ok, pixels = pcall(ffi.new, "uint8_t[?]", width * height * 4)
  if not ok then error(where .. ": out of memory", 0) end
  return new_image(session, display, pixels, width, height)
end

-- Clamps a color channel. NaN becomes 0.
local function channel(value)
  if not (value > 0) then return 0 end
  if value > 255 then return 255 end
  return value
end

local function check_open(self)
  if self.pixels == nil then error("the image is closed", 3) end
end

-- Pixels are 1-indexed from the top left, and channels are 0..255 with an opaque
-- alpha by default. Pixels outside of the image are ignored.
---@param x number
---@param y number
---@param r number
---@param g number
---@param b number
---@param a? number Default 255.
---@return Cursed.Image self
function Image:set_pixel(x, y, r, g, b, a)
  check_open(self)
  local width = self.width
  if not (x >= 1 and x < width + 1 and y >= 1 and y < self.height + 1) then return self end
  local offset = ((math.floor(y) - 1) * width + math.floor(x) - 1) * 4
  local pixels = self.pixels
  r, g, b, a = channel(r), channel(g), channel(b), channel(a or 255)
  pixels[offset], pixels[offset + 1] = r, g
  pixels[offset + 2], pixels[offset + 3] = b, a
  self.dirty = true
  return self
end

-- Returns r, g, b, a, or nil outside of the image.
---@param x number
---@param y number
---@return integer? r
---@return integer? g
---@return integer? b
---@return integer? a
function Image:get_pixel(x, y)
  check_open(self)
  local width = self.width
  if not (x >= 1 and x < width + 1 and y >= 1 and y < self.height + 1) then return nil end
  local offset = ((math.floor(y) - 1) * width + math.floor(x) - 1) * 4
  local pixels = self.pixels
  return pixels[offset], pixels[offset + 1], pixels[offset + 2], pixels[offset + 3]
end

---@param r number
---@param g number
---@param b number
---@param a? number Default 255.
---@return Cursed.Image self
function Image:fill(r, g, b, a)
  check_open(self)
  r, g, b, a = channel(r), channel(g), channel(b), channel(a or 255)
  local pixels = self.pixels
  for offset = 0, self.width * self.height * 4 - 4, 4 do
    pixels[offset], pixels[offset + 1] = r, g
    pixels[offset + 2], pixels[offset + 3] = b, a
  end
  self.dirty = true
  return self
end

-- Sets every pixel to the r, g, b[, a] returned by fn(x, y).
---@param fn fun(x: integer, y: integer): number, number, number, number?
---@return Cursed.Image self
function Image:fill_fn(fn)
  check_open(self)
  if type(fn) ~= "function" then error("image:fill_fn expects a function", 2) end
  local pixels, width = self.pixels, self.width
  local offset = 0
  self.dirty = true
  for y = 1, self.height do
    for x = 1, width do
      local r, g, b, a = fn(x, y)
      r, g, b, a = channel(r), channel(g), channel(b), channel(a or 255)
      pixels[offset], pixels[offset + 1] = r, g
      pixels[offset + 2], pixels[offset + 3] = b, a
      offset = offset + 4
    end
  end
  return self
end

function Image:render(frame, rect)
  if self.pixels == nil then return false end
  local widget = self.widget
  if widget.image_id == nil then
    local drawn, err = widget:render(frame, rect)
    -- The first upload already has the current pixels.
    if widget.image_id ~= nil then self.dirty = false end
    return drawn, err
  end
  if self.dirty then
    local ok, err = self.manager:update_rgba(
      widget.image_id, self.pixels, self.width, self.height)
    if not ok then return nil, err end
    self.dirty = false
  end
  return widget:render(frame, rect)
end

-- Frees the image before the session ends.
---@return boolean
function Image:close()
  if self.pixels == nil then return true end
  local widget = self.widget
  local image_id = widget.image_id
  self.pixels = nil
  widget.image_id = nil
  widget.rgba_ptr, widget.rgba_buf, widget.rgba, widget.ptr = nil, nil, nil, nil
  self.session:unregister_resource(self)
  if image_id ~= nil then self.manager:free_image(image_id) end
  return true
end

-- tui.image(path, opts) decodes a file, and tui.image.blank(width, height, opts) starts
-- with transparent pixels.
---@type Cursed.ImageConstructor
MediaApi.image = setmetatable({
  blank = Options.guard(blank_image),
}, {
  __call = Options.guard(function(_, path, opts) return load_image(path, opts) end),
})

-- Videos ------------------------------------------------------------------------

---@class Cursed.Video
local Video = {}
Video.__index = Video

-- tui.video(path, opts). The video plays, with loop = true by default, while it is
-- being drawn.
--- Opens a video. Only usable while `tui.run` is running.
---@param path string|Cursed.VideoOpts
---@param opts? Cursed.VideoOpts
---@return Cursed.Video
MediaApi.video = Options.guard(function(path, opts)
  local where = "tui.video"
  local session = require_session(where)
  path, opts = read_path(where, path, opts, VIDEO_KEYS)
  local loop = Options.boolean(where, "loop", opts.loop, true)
  local playing = Options.boolean(where, "playing", opts.playing, true)
  local display = display_options(where, opts)
  local player, err = Media.VideoPlayer.open(path, session.image_manager, {
    blitter = session.renderer.blitter,
    loop = loop,
    playing = playing,
  })
  if player == nil then
    error(where .. ": " .. Sanitize.text(err) .. " (" .. Sanitize.text(path) .. ")", 0)
  end
  display.player = player
  return session:register_resource(setmetatable({
    width = player.src_width,
    height = player.src_height,
    duration = player.duration,
    fps = player.fps,
    session = session,
    player = player,
    widget = VideoWidget.new(display),
  }, Video))
end)

function Video:render(frame, rect)
  if self.player.closed then return false end
  self.player:tick()
  return self.widget:render(frame, rect)
end

---@return boolean
function Video:is_playing()
  return self.player.playing
end

-- Starts over if the video had ended.
---@return Cursed.Video self
function Video:play()
  local player = self.player
  if player.playing then return self end
  if player.at_eof then player:restart(Session.time()) else player:toggle_pause() end
  return self
end

---@return Cursed.Video self
function Video:pause()
  if self.player.playing then self.player:toggle_pause() end
  return self
end

---@return Cursed.Video self
function Video:toggle()
  if self.player.playing then return self:pause() end
  return self:play()
end

-- Seconds from the start of the video.
---@return number
function Video:position()
  return self.player.current_pts
end

-- Returns true, or false and an error message.
---@param seconds number
---@return boolean ok
---@return string? err
function Video:seek(seconds)
  if not Options.is_finite(seconds) then error("video:seek expects a finite number", 2) end
  local ok, err = self.player:seek(seconds, Session.time())
  if not ok then return false, err end
  return true
end

-- The error that stopped playback, or nil.
---@return string?
function Video:last_error()
  return self.player.error
end

-- Closes the decoder before the session ends.
---@return boolean?
function Video:close()
  if self.player.closed then return true end
  self.session:unregister_resource(self)
  return self.player:close()
end

return MediaApi
