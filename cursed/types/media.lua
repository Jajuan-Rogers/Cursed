---@meta _
-- `tui.image` and `tui.video`. Both need a running `tui.run` session.

---How media fills its rect: keep the aspect ratio, or stretch to fill.
---@alias Cursed.Fit "contain"|"stretch"

---@class (exact) Cursed.DisplayOptions: Cursed.BlockOptions
---@field fit? Cursed.Fit Default `"contain"`.
---@field z? integer KGP image z-index. Negative draws below text.

---@class (exact) Cursed.ImageOptions: Cursed.DisplayOptions
---@field path? string File path, when options are the only argument.
---@field width? integer Decode width in pixels; set with `height`.
---@field height? integer Decode height in pixels; set with `width`.

---@class (exact) Cursed.ImageBlankOptions: Cursed.DisplayOptions

---@class (exact) Cursed.VideoOptions: Cursed.DisplayOptions
---@field path? string File path, when options are the only argument.
---@field loop? boolean Restart at the end. Default `true`.
---@field playing? boolean Start playing. Default `true`.

---`tui.image(path, options)` decodes a file; `tui.image.blank` makes an empty one.
---@class Cursed.ImageConstructor
---@overload fun(path: string, options?: Cursed.ImageOptions): Cursed.Image
---@overload fun(options: Cursed.ImageOptions): Cursed.Image
local ImageConstructor = {}

---Creates a transparent RGBA image of `width` x `height` pixels.
---
---```lua
---local heat_image = tui.image.blank(64, 32)
---```
---
---@param width integer Pixels, at least `1`.
---@param height integer Pixels, at least `1`.
---@param options? Cursed.ImageBlankOptions Display options.
---@return Cursed.Image image
function ImageConstructor.blank(width, height, options) end

---An RGBA image owned by the session. Pixel positions are 1-based from the top left;
---channels are `0..255`.
---@class Cursed.Image: Cursed.WidgetBase
---@field width integer Image width in pixels.
---@field height integer Image height in pixels.
---
---Writes one pixel and returns `self`. Outside the image it does nothing.
---
---```lua
---heat_image:set_pixel(1, 1, 255, 0, 0)
---```
---@field set_pixel fun(self: Cursed.Image, col: number, row: number, red: number, green: number, blue: number, alpha?: number): Cursed.Image
---
---Returns `red, green, blue, alpha` of a pixel, or `nil` outside the image.
---@field get_pixel fun(self: Cursed.Image, col: number, row: number): (integer?, integer?, integer?, integer?)
---
---Sets every pixel to one color (`alpha` defaults to `255`); returns `self`.
---@field fill fun(self: Cursed.Image, red: number, green: number, blue: number, alpha?: number): Cursed.Image
---
---Sets each pixel from `pixel_fn(col, row)`, which returns
---`red, green, blue, alpha?`. Returns `self`.
---
---```lua
---heat_image:fill_fn(function(col, row) return col * 4, row * 8, 128 end)
---```
---@field fill_fn fun(self: Cursed.Image, pixel_fn: fun(col: integer, row: integer): (number, number, number, number?)): Cursed.Image
---
---Frees the image before the session ends.
---@field close fun(self: Cursed.Image): boolean

---A video owned by the session. It advances only while it is being drawn.
---@class Cursed.Video: Cursed.WidgetBase
---@field width integer Source width in pixels.
---@field height integer Source height in pixels.
---@field duration number Length in seconds.
---@field fps number Source frames per second.
---
---Returns `true` while playing.
---@field is_playing fun(self: Cursed.Video): boolean
---
---Resumes, or starts over after the end. Returns `self`.
---@field play fun(self: Cursed.Video): Cursed.Video
---
---Pauses and returns `self`.
---@field pause fun(self: Cursed.Video): Cursed.Video
---
---Switches between play and pause; returns `self`.
---@field toggle fun(self: Cursed.Video): Cursed.Video
---
---Returns the position in seconds from the start.
---@field position fun(self: Cursed.Video): number
---
---Jumps to `seconds` from the start. Returns `true`, or `false` and a message.
---@field seek fun(self: Cursed.Video, seconds: number): (boolean, string?)
---
---Returns the error that stopped playback, or `nil`.
---@field last_error fun(self: Cursed.Video): string?
---
---Closes the decoder before the session ends.
---@field close fun(self: Cursed.Video): boolean?

---@alias Cursed.DisplayOpts Cursed.DisplayOptions
---@alias Cursed.ImageOpts Cursed.ImageOptions
---@alias Cursed.ImageBlankOpts Cursed.ImageBlankOptions
---@alias Cursed.VideoOpts Cursed.VideoOptions
