---@meta _
-- Layer 2: the terminal, images, video and libc.

---Turns terminal input into events.
---@class Cursed.Raw.Parser
---@field events Cursed.Event[] What `feed` returned last.
local Parser = {}

---Makes a parser.
---@return Cursed.Raw.Parser
function Parser.new() end

---Forgets unfinished input.
---@return Cursed.Raw.Parser self
function Parser:reset() end

---Returns whether an Escape byte waits for more.
---
---It is the Esc key if nothing follows.
---@return boolean
function Parser:has_pending_esc() end

---Returns whether pasted text has begun to arrive and not ended.
---@return boolean
function Parser:has_pending_paste() end

---Ends a paste whose end did not arrive, so that keys work again.
---
---Call it when nothing came for a while. `tui.run` does that after two seconds.
---@param out_events? table[] Where to add the event.
---@return integer count
---@return table[]? events
function Parser:flush_paste(out_events) end

---Parses bytes.
---
---The events are only valid until the next call.
---@param input string|ffi.cdata*
---@param len? integer
---@param out_events? Cursed.Event[]
---@return integer count
---@return Cursed.Event[]? events
function Parser:feed(input, len, out_events) end

---Reports a waiting Escape byte as the Esc key.
---@param out_events? Cursed.Event[]
---@return integer count
---@return Cursed.Event[]? events
function Parser:flush_pending_esc(out_events) end

---Draws into one buffer, compares it to the last one and writes what changed. Functions that write return the number of bytes, or `nil, err`.
---@class Cursed.Raw.Renderer
---@field width integer
---@field height integer
---@field curr Cursed.Raw.Buffer The frame that is drawn now.
---@field kitty_keyboard_enabled boolean
---@field mouse_enabled boolean
local Renderer = {}

---Makes a renderer.
---
---Options: `width`, `height`, `terminal`, `write_fn`, `image_manager`, `caps`, `blitter`.
---@param options table|number
---@param height? number
---@param write_fn? fun(ptr: ffi.cdata*, len: integer)
---@return Cursed.Raw.Renderer
function Renderer.new(options, height, write_fn) end

---Limits a size to what a buffer can hold.
---@param width integer
---@param height integer
---@return integer width
---@return integer height
function Renderer.clamp_size(width, height) end

---Sets where output goes.
---@param write_fn fun(ptr: ffi.cdata*, len: integer): integer?
---@return boolean ok
function Renderer:set_write_fn(write_fn) end

---Sends output to a terminal.
---@param terminal Cursed.Raw.Terminal
---@return boolean ok
function Renderer:set_terminal(terminal) end

---Sets what sends images.
---@param manager? Cursed.Raw.ImageManager
---@return boolean ok
function Renderer:set_image_manager(manager) end

---Sets what the terminal can do, as from `Capabilities.detect`.
---@param caps table
---@param defer_kitty_keyboard? boolean
---@return boolean? ok
---@return string? err
function Renderer:set_caps(caps, defer_kitty_keyboard) end

---Sets how pixels are drawn.
---@param mode Cursed.Blitter
---@return boolean? ok
---@return string? err
function Renderer:set_blitter(mode) end

---Writes every cell again with the next frame.
---@return boolean ok
function Renderer:invalidate() end

---Changes the size.
---@param width integer
---@param height integer
---@return boolean ok
function Renderer:resize(width, height) end

---Switches to the alternate screen.
---@return integer? bytes
---@return string? err
function Renderer:enter_alt_screen() end

---Returns to the normal screen.
---@return integer? bytes
---@return string? err
function Renderer:exit_alt_screen() end

---Uses `height` rows below the cursor instead of the whole screen. Call it before the first
---frame, in place of `enter_alt_screen`.
---@param fresh_line? boolean Start on the line after the cursor.
---@return integer? bytes
---@return string? err
function Renderer:enter_inline(fresh_line) end

---Prints lines above an inline app, together with the next frame.
---@param lines string Must be free of escape sequences other than colors. Each line ends with `"\r\n"`.
---@param long? boolean Whether one of them may be wider than the terminal.
function Renderer:print_above(lines, long) end

---Returns the escape sequence that sets a text color, for `print_above`.
---@param color integer A value from `tui.Color`.
---@return string sequence
---@nodiscard
function Renderer:color_sequence(color) end

---For image managers: puts bytes that paint an image into the frame.
---@param pos integer Where the output buffer continues.
---@param x integer Column, from `0`.
---@param y integer Row, from `0`.
---@param ptr ffi.cdata* The bytes.
---@param len integer How many.
---@return integer pos
function Renderer:put_image(pos, x, y, ptr, len) end

---For image managers: empties cells of a row, and the pixels on them.
---@param pos integer Where the output buffer continues.
---@param x integer Column, from `0`.
---@param y integer Row, from `0`.
---@param count integer How many cells.
---@param bg integer The color they get.
---@return integer pos
function Renderer:put_erase(pos, x, y, count, bg) end

---Hides the cursor.
---@return integer? bytes
---@return string? err
function Renderer:hide_cursor() end

---Shows the cursor.
---@return integer? bytes
---@return string? err
function Renderer:show_cursor() end

---Turns mouse input on.
---
---With `motion`, also movement without a button.
---@param motion? boolean
---@return integer? bytes
---@return string? err
function Renderer:enable_mouse(motion) end

---Turns mouse input off.
---@return integer? bytes
---@return string? err
function Renderer:disable_mouse() end

---Turns on events for when the window gets or loses the focus.
---@return integer? bytes
---@return string? err
function Renderer:enable_focus() end

---Turns those events off.
---@return integer? bytes
---@return string? err
function Renderer:disable_focus() end

---Lets pasted text arrive as one event, of the type `"paste"` with a `text`.
---@return integer? bytes
---@return string? err
function Renderer:enable_paste() end

---Lets pasted text arrive as keys again.
---@return integer? bytes
---@return string? err
function Renderer:disable_paste() end

---Puts text on the clipboard of the computer, if the terminal allows that.
---@param text string
---@return integer? bytes
---@return string? err
function Renderer:set_clipboard(text) end

---Sets the window title.
---
---It must not contain control characters. `nil` brings the old one back.
---@param title? string
---@return integer? bytes
---@return string? err
function Renderer:set_title(title) end

---Turns the Kitty keyboard protocol on.
---@param flags? integer
---@return integer? bytes
---@return string? err
function Renderer:enable_kitty_keyboard(flags) end

---Turns it off.
---@return integer? bytes
---@return string? err
function Renderer:disable_kitty_keyboard() end

---Draws one frame and writes what changed.
---@param size Cursed.Raw.Terminal|{rows: integer, cols: integer}?
---@param draw fun(frame: Cursed.Raw.Frame)
---@return integer? bytes
---@return string? err
function Renderer:draw(size, draw) end

---Writes what changed.
---@return integer? bytes
---@return string? err
function Renderer:flush() end

---Same as `flush`.
---@return integer? bytes
---@return string? err
function Renderer:render() end

---Returns to plain text.
---@return integer? bytes
---@return string? err
function Renderer:reset_style() end

---Restores everything that was turned on.
---@return boolean? ok
---@return string? err
function Renderer:teardown() end

---Finds out what the terminal can do.
---@class Cursed.Raw.Capabilities
local Capabilities = {}

---Asks the terminal and reads the environment.
---
---Options: `timeout_ms`, `force_blitter`, `tmux`.
---@param terminal Cursed.Raw.Terminal
---@param options? table
---@return table? caps
---@return string? err
function Capabilities.detect(terminal, options) end

---Wraps a sequence so that tmux passes it on.
---@param sequence string
---@return string
function Capabilities.wrap_tmux(sequence) end

---The terminal that the app runs in.
---@class Cursed.Raw.Terminal
local Terminal = {}

---Opens the terminal.
---
---Default: stdin and stdout.
---@param fd_in? integer
---@param fd_out? integer
---@param options? table
---@return Cursed.Raw.Terminal? terminal
---@return string? err
function Terminal.new(fd_in, fd_out, options) end

---Gets every key right away and without echo.
---@return boolean? ok
---@return string? err
function Terminal:enter_raw_mode() end

---Returns to normal input.
---@return boolean? ok
---@return string? err
function Terminal:exit_raw_mode() end

---Calls `body` in raw mode.
---
---Restores the terminal even after an error.
---@param body fun(): any
---@return any ...
function Terminal:with_raw_mode(body) end

---Returns the size, or `nil, err`.
---@return integer? rows
---@return integer|string cols
---@return integer? width_px
---@return integer? height_px
function Terminal:get_size() end

---Waits for input, a resize or a signal.
---
---Negative: as long as it takes.
---@param timeout_ms number
---@return "input"|"resize"|"signal"|nil event
---@return any ...
function Terminal:poll_events(timeout_ms) end

---Writes all bytes.
---@param data string|ffi.cdata*
---@param len? integer
---@return integer? bytes
---@return string? err
function Terminal:write_all(data, len) end

---Restores the terminal and the signals.
---@return boolean? ok
---@return string? err
function Terminal:close() end

---Sends images with the Kitty graphics protocol, and only what changed.
---@class Cursed.Raw.ImageManager
local ImageManager = {}

---Makes an image manager.
---@param options? {tmux_mode?: boolean, sink_mode?: string, caps?: table, start_image_id?: integer}
---@return Cursed.Raw.ImageManager
function ImageManager.new(options) end

---Sets how pixels are sent: `"direct"` or `"shm"`.
---@param mode string
---@return boolean ok
function ImageManager:set_sink_mode(mode) end

---Queues a new image.
---@param pixels string|ffi.cdata*
---@param width integer
---@param height integer
---@param options? {image_id?: integer, fmt?: integer}
---@return integer? image_id
---@return string? err
function ImageManager:upload_rgba(pixels, width, height, options) end

---Queues new pixels for an image.
---@param image_id integer
---@param pixels string|ffi.cdata*
---@param width integer
---@param height integer
---@param options? table
---@return integer? image_id
---@return string? err
function ImageManager:update_rgba(image_id, pixels, width, height, options) end

---Queues the removal of an image.
---@param image_id integer
---@return boolean? ok
---@return string? err
function ImageManager:free_image(image_id) end

---Starts a frame.
---
---Every image that stays must be placed again.
function ImageManager:begin_frame() end

---Shows an image in this frame.
---@param image_id integer
---@param x integer
---@param y integer
---@param cols integer
---@param rows integer
---@param options? {placement_id?: integer, z?: integer}
---@return table? placement
---@return string? err
function ImageManager:place(image_id, x, y, cols, rows, options) end

---Sends every placement again with the next frame.
---@return boolean ok
function ImageManager:invalidate() end

---Writes the changes since the last frame.
---@param out Cursed.Raw.OutBuf
---@return integer? count
---@return string? err
function ImageManager:diff_and_emit(out) end

---Call when the output was written.
function ImageManager:commit() end

---Call when writing failed, so that everything is sent again.
function ImageManager:rollback() end

---Removes shared memory that the terminal did not pick up.
---@return boolean ok
function ImageManager:unlink_shm() end

---Writes the removal of all images.
---@param out Cursed.Raw.OutBuf
---@return integer count
function ImageManager:cleanup(out) end

---Draws RGBA pixels with characters.
---@class Cursed.Raw.Blitter
local Blitter = {}

---Draws 1 x 2 pixels per cell.
---@param buffer Cursed.CellBuffer
---@param rect Cursed.RectLike
---@param pixels ffi.cdata*
---@param width integer
---@param height integer
---@param options? table
---@return boolean drawn
---@return integer? cols
---@return integer? rows
function Blitter.halfblock(buffer, rect, pixels, width, height, options) end

---Draws 2 x 3 pixels per cell, in two colors.
---@param buffer Cursed.CellBuffer
---@param rect Cursed.RectLike
---@param pixels ffi.cdata*
---@param width integer
---@param height integer
---@param options? table
---@return boolean drawn
---@return integer? cols
---@return integer? rows
function Blitter.sextant(buffer, rect, pixels, width, height, options) end

---Draws 2 x 4 pixels per cell, in two colors, with characters that few fonts have.
---@param buffer Cursed.CellBuffer
---@param rect Cursed.RectLike
---@param pixels ffi.cdata*
---@param width integer
---@param height integer
---@param options? table
---@return boolean drawn
---@return integer? cols
---@return integer? rows
function Blitter.octant(buffer, rect, pixels, width, height, options) end

---Draws with the blitter of this name.
---@param mode "halfblock"|"octant"|"sextant"
---@param buffer Cursed.CellBuffer
---@param rect Cursed.RectLike
---@param pixels ffi.cdata*
---@param width integer
---@param height integer
---@param options? table
---@return boolean drawn
---@return integer? cols
---@return integer? rows
function Blitter.blit(mode, buffer, rect, pixels, width, height, options) end

---RGBA pixels to draw on. `0, 0` is the top-left one, channels go from `0` to `255`.
---@class Cursed.Raw.RasterCanvas: Cursed.Raw.Widget
---@field width integer
---@field height integer
---@field buf ffi.cdata* The pixels.
local RasterCanvas = {}

---Makes a transparent canvas.
---
---Options: `width`, `height`, `block`, `z`.
---@param width integer|table
---@param height? integer
---@return Cursed.Raw.RasterCanvas
function RasterCanvas.new(width, height) end

---Packs a color for `fill_rect_u32`.
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return integer word
function RasterCanvas.pack_rgba(red, green, blue, alpha) end

---Returns the colors of a colormap, or `nil, err`.
---@param colormap Cursed.Colormap|table|ffi.cdata*
---@param steps? integer
---@return ffi.cdata*? lut
---@return integer|string count
function RasterCanvas.get_lut(colormap, steps) end

---Same as `get_lut`.
---@param colormap Cursed.Colormap|table|ffi.cdata*
---@param steps? integer
---@return ffi.cdata*? lut
---@return integer|string count
function RasterCanvas.lut(colormap, steps) end

---Same as `get_lut`.
---@param colormap Cursed.Colormap|table|ffi.cdata*
---@param steps? integer
---@return ffi.cdata*? lut
---@return integer|string count
function RasterCanvas.resolve_lut(colormap, steps) end

---Returns how many pixels fit into this many cells.
---@param cols integer
---@param rows integer
---@param backend string
---@param cell_px? table
---@return integer width
---@return integer height
function RasterCanvas.native_size(cols, rows, backend, cell_px) end

---Changes the size.
---
---Allocates only to grow.
---@param width integer
---@param height integer
---@return boolean ok
function RasterCanvas:ensure_size(width, height) end

---Same as `ensure_size`.
---@param width integer
---@param height integer
---@return boolean ok
function RasterCanvas:resize(width, height) end

---Fills the canvas.
---
---Default: transparent.
---@param red? integer
---@param green? integer
---@param blue? integer
---@param alpha? integer
---@return boolean ok
function RasterCanvas:clear(red, green, blue, alpha) end

---Returns a pixel.
---
---`nil` outside of the canvas.
---@param x integer
---@param y integer
---@return integer? red
---@return integer? green
---@return integer? blue
---@return integer? alpha
function RasterCanvas:get_pixel(x, y) end

---Sets a pixel.
---@param x number
---@param y number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return boolean drawn
function RasterCanvas:pixel(x, y, red, green, blue, alpha) end

---Draws a pixel over the one that is there.
---@param x number
---@param y number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return boolean drawn
function RasterCanvas:blend_pixel(x, y, red, green, blue, alpha) end

---Draws a line.
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return boolean drawn
function RasterCanvas:line(x1, y1, x2, y2, red, green, blue, alpha) end

---Draws a smooth line.
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return boolean drawn
function RasterCanvas:aa_line(x1, y1, x2, y2, red, green, blue, alpha) end

---Draws a smooth line in the color of the last one.
---
---For long series.
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@return boolean drawn
function RasterCanvas:aa_line_state(x1, y1, x2, y2) end

---Draws a rectangle.
---@param x number
---@param y number
---@param width number
---@param height number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@param filled? boolean
---@return boolean drawn
function RasterCanvas:rect(x, y, width, height, red, green, blue, alpha, filled) end

---Draws a circle.
---@param x number
---@param y number
---@param radius number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@param filled? boolean
---@return boolean drawn
function RasterCanvas:circle(x, y, radius, red, green, blue, alpha, filled) end

---Draws a smooth line through points.
---@param xs number[]|ffi.cdata*
---@param ys number[]|ffi.cdata*
---@param count integer
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return boolean drawn
function RasterCanvas:polyline(xs, ys, count, red, green, blue, alpha) end

---Fills between a line and `baseline_y`.
---@param xs number[]|ffi.cdata*
---@param ys number[]|ffi.cdata*
---@param count integer
---@param baseline_y number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return boolean drawn
function RasterCanvas:area_fill(xs, ys, count, baseline_y, red, green, blue, alpha) end

---Fills a rectangle with a color of `pack_rgba`.
---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@param word integer
---@return boolean drawn
function RasterCanvas:fill_rect_u32(x, y, width, height, word) end

---Draws a marker of a scatter plot.
---@param x number
---@param y number
---@param kind Cursed.Marker
---@param size number
---@param red integer
---@param green integer
---@param blue integer
---@param alpha? integer
---@return boolean drawn
function RasterCanvas:marker(x, y, kind, size, red, green, blue, alpha) end

---Fills a rectangle with the color for a value from `0` to `1`.
---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@param value number
---@param lut ffi.cdata*
---@param steps integer
---@return boolean? drawn
---@return string? err
function RasterCanvas:heatmap_tile(x, y, width, height, value, lut, steps) end

---Shows the canvas.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@param options? table
---@return boolean? drawn
---@return string? backend_or_err
---@return integer? cols
---@return integer? rows
function RasterCanvas:blit_to_frame(frame, rect, options) end

---Same as `render`.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@return boolean? drawn
function RasterCanvas:render_widget(frame, rect) end

---Frees the image that it uploaded.
---@param image_manager? Cursed.Raw.ImageManager
---@return boolean ok
function RasterCanvas:close(image_manager) end

---Same as `close`.
---@param image_manager? Cursed.Raw.ImageManager
---@return boolean ok
function RasterCanvas:destroy(image_manager) end

---Same as `close`.
---@param image_manager? Cursed.Raw.ImageManager
---@return boolean ok
function RasterCanvas:release(image_manager) end

---Decodes images and videos with FFmpeg.
---@class Cursed.Raw.Decoder
local Decoder = {}

---Opens a file.
---
---With a target size, frames are scaled to it.
---@param path string
---@param options? {target_w?: integer, target_h?: integer, protocol_whitelist?: string}
---@param target_h? integer
---@return Cursed.Raw.Decoder? decoder
---@return string? err
function Decoder.open(path, options, target_h) end

---Same as `open`.
---@param path string
---@param options? {target_w?: integer, target_h?: integer, protocol_whitelist?: string}
---@param target_h? integer
---@return Cursed.Raw.Decoder? decoder
---@return string? err
function Decoder.new(path, options, target_h) end

---Returns the width of the frames in pixels.
---@return integer
function Decoder:width() end

---Returns the height of the frames in pixels.
---@return integer
function Decoder:height() end

---Returns the width of the video before scaling.
---@return integer
function Decoder:src_width() end

---Returns the height of the video before scaling.
---@return integer
function Decoder:src_height() end

---Returns the frames per second.
---@return number
function Decoder:fps() end

---Returns how long the video is.
---@return number seconds
function Decoder:duration() end

---Decodes a frame.
---
---The pixels are RGBA and valid until the next call. `nil, "eof"` at the end.
---@return ffi.cdata*? pixels
---@return number|string seconds_or_err
function Decoder:next_frame() end

---Decodes a frame without scaling it.
---@return boolean? ok
---@return number|string seconds_or_err
function Decoder:skip_frame() end

---Returns the pixels of a frame that `skip_frame` decoded.
---@return ffi.cdata*? pixels
---@return string? err
function Decoder:scale_current_frame() end

---Changes the target size.
---@param width integer
---@param height integer
---@return boolean? ok
---@return string? err
function Decoder:resize(width, height) end

---Goes to a time.
---@param seconds number
---@return boolean? ok
---@return string? err
function Decoder:seek(seconds) end

---Goes to the start.
---@return boolean? ok
---@return string? err
function Decoder:rewind() end

---Frees the decoder.
---@return boolean ok
function Decoder:close() end

---Plays a video in step with the clock. `tui.video` is easier.
---@class Cursed.Raw.VideoPlayer
---@field playing boolean
---@field loop boolean
local VideoPlayer = {}

---Opens a video.
---@param path string
---@param image_manager? Cursed.Raw.ImageManager
---@param options? {loop?: boolean, playing?: boolean, blitter?: Cursed.Blitter, target_w?: integer, target_h?: integer, max_frame_skip?: integer, protocol_whitelist?: string}
---@return Cursed.Raw.VideoPlayer? player
---@return string? err
function VideoPlayer.open(path, image_manager, options) end

---Same as `open`.
---@param path string
---@param image_manager? Cursed.Raw.ImageManager
---@param options? {loop?: boolean, playing?: boolean, blitter?: Cursed.Blitter, target_w?: integer, target_h?: integer, max_frame_skip?: integer, protocol_whitelist?: string}
---@return Cursed.Raw.VideoPlayer? player
---@return string? err
function VideoPlayer.new(path, image_manager, options) end

---Decodes the frame for this time.
---
---Returns whether there is a new one.
---@param now? number
---@return boolean changed
function VideoPlayer:tick(now) end

---Returns how long until the next frame.
---
---`nil` if there is none.
---@param now? number
---@return number? ms
function VideoPlayer:next_timeout_ms(now) end

---Pauses or goes on.
---@param now? number
---@return boolean playing
function VideoPlayer:toggle_pause(now) end

---Goes to a time.
---@param seconds number
---@param now? number
---@return boolean? ok
---@return string? err
function VideoPlayer:seek(seconds, now) end

---Plays from the start.
---@param now? number
---@return boolean? ok
---@return string? err
function VideoPlayer:restart(now) end

---Goes to the start.
---@param now? number
---@return boolean? ok
---@return string? err
function VideoPlayer:rewind(now) end

---Changes the size of the frames.
---@param width integer
---@param height integer
---@return boolean? ok
---@return string? err
function VideoPlayer:resize(width, height) end

---Returns the pixels of the current frame.
---@return ffi.cdata*? pixels
---@return integer width
---@return integer height
function VideoPlayer:rgba() end

---Sets how the frames are drawn.
---@param mode Cursed.Blitter
---@return boolean? ok
---@return string? err
function VideoPlayer:set_blitter(mode) end

---Shows the frame as an image.
---@param x integer
---@param y integer
---@param cols integer
---@param rows integer
---@param options? table
---@return table? placement
---@return integer|string? cols_or_err
---@return integer? rows
function VideoPlayer:place(x, y, cols, rows, options) end

---Frees the decoder and the image.
---@return boolean ok
function VideoPlayer:close() end

---Shortcuts to load files. `tui.image` and `tui.video` are easier.
---@class Cursed.Raw.Media
local Media = {}

---Loads and uploads the first frame of a file.
---
---Keep `owner` for as long as you use `pixels`.
---@param path string
---@param image_manager Cursed.Raw.ImageManager
---@param options? table
---@return integer? image_id
---@return integer|string width_or_err
---@return integer? height
---@return integer? source_width
---@return integer? source_height
---@return ffi.cdata*? pixels
---@return ffi.cdata*? owner
function Media.load_image(path, image_manager, options) end

---Same as `VideoPlayer.open`.
---@param path string
---@param image_manager? Cursed.Raw.ImageManager
---@param options? table
---@return Cursed.Raw.VideoPlayer? player
---@return string? err
function Media.load_video(path, image_manager, options) end

---Same as `load_video`.
---@param path string
---@param image_manager? Cursed.Raw.ImageManager
---@param options? table
---@return Cursed.Raw.VideoPlayer? player
---@return string? err
function Media.open(path, image_manager, options) end

---Same as `load_video`.
---@param path string
---@param image_manager? Cursed.Raw.ImageManager
---@param options? table
---@return Cursed.Raw.VideoPlayer? player
---@return string? err
function Media.open_video(path, image_manager, options) end

---Prints with colors and markup, without an app. `tui.console` is one for stdout.
---@class Cursed.Raw.Console
local Console = {}

---Makes a console.
---@param options? {fd?: integer, write_fn?: function, color_system?: string, no_color?: boolean, width?: integer, height?: integer, allow_ansi?: boolean}
---@return Cursed.Raw.Console
function Console.new(options) end

---Returns the size of the terminal.
---@return integer rows
---@return integer cols
function Console:get_size() end

---Returns the columns of the terminal.
---@return integer cols
function Console:get_width() end

---Prints values and a new line.
---
---Strings can have markup: `"[bold red]Error[/]"`.
---@param ... any
---@return boolean? ok
---@return string? err
function Console:print(...) end

---Like `print`, without the new line.
---@param ... any
---@return boolean? ok
---@return string? err
function Console:write(...) end

---Prints a line across the terminal, with a title in it.
---@param title? string
---@param style? Cursed.Style
---@return boolean? ok
---@return string? err
function Console:rule(title, style) end

---Makes lines in the shell that can be drawn again.
---
---With `body`, calls it and closes the region.
---@param options? Cursed.InlineRegionOptions
---@param body? fun(region: Cursed.InlineRegion)
---@return any region
function Console:inline_region(options, body) end

---libc functions. They return `nil, err, errno` after a failure.
---@class Cursed.Raw.Posix
local Posix = {}

---Raises an error if a struct is not laid out as on this system.
---@return boolean ok
function Posix.assert_abi() end

---Returns the text of an error number.
---@param errno integer
---@return string
function Posix.strerror(errno) end

---Reads the terminal settings.
---@param fd integer
---@param termios ffi.cdata*
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.tcgetattr(fd, termios) end

---Changes the terminal settings.
---@param fd integer
---@param actions integer
---@param termios ffi.cdata*
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.tcsetattr(fd, actions, termios) end

---Calls `ioctl`.
---@param fd integer
---@param request integer
---@param arg ffi.cdata*
---@return integer? result
---@return string? err
---@return integer? errno
function Posix.ioctl(fd, request, arg) end

---Waits for file descriptors.
---@param fds ffi.cdata*
---@param count integer
---@param timeout_ms integer
---@return integer? ready
---@return string? err
---@return integer? errno
function Posix.poll(fds, count, timeout_ms) end

---Reads up to `count` bytes.
---@param fd integer
---@param buffer ffi.cdata*
---@param count integer
---@return integer? bytes
---@return string? err
---@return integer? errno
function Posix.read(fd, buffer, count) end

---Writes up to `count` bytes.
---@param fd integer
---@param buffer string|ffi.cdata*
---@param count integer
---@return integer? bytes
---@return string? err
---@return integer? errno
function Posix.write(fd, buffer, count) end

---Calls `fcntl`.
---@param fd integer
---@param command integer
---@param arg? integer
---@return integer? result
---@return string? err
---@return integer? errno
function Posix.fcntl(fd, command, arg) end

---Opens shared memory.
---@param name string
---@param flags integer
---@param mode integer
---@return integer? fd
---@return string? err
---@return integer? errno
function Posix.shm_open(name, flags, mode) end

---Removes shared memory.
---@param name string
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.shm_unlink(name) end

---Sets the size of a file.
---@param fd integer
---@param length integer
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.ftruncate(fd, length) end

---Reserves the space of a file.
---@param fd integer
---@param offset integer
---@param length integer
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.posix_fallocate(fd, offset, length) end

---Maps a file into memory.
---@param address ffi.cdata*?
---@param length integer
---@param protection integer
---@param flags integer
---@param fd integer
---@param offset integer
---@return ffi.cdata*? pointer
---@return string? err
---@return integer? errno
function Posix.mmap(address, length, protection, flags, fd, offset) end

---Removes a mapping.
---@param address ffi.cdata*
---@param length integer
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.munmap(address, length) end

---Closes a file descriptor.
---@param fd integer
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.close(fd) end

---Returns the id of this process.
---@return integer
function Posix.getpid() end

---Returns whether this is a terminal.
---@param fd integer
---@return boolean?
---@return string? err
---@return integer? errno
function Posix.isatty(fd) end

---Returns a clock that never goes back.
---@return number? seconds
function Posix.monotonic_sec() end

---Empties a set of signals.
---@param set ffi.cdata*
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.sigemptyset(set) end

---Puts all signals into a set.
---@param set ffi.cdata*
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.sigfillset(set) end

---Adds a signal to a set.
---@param set ffi.cdata*
---@param signal integer
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.sigaddset(set, signal) end

---Blocks or unblocks signals.
---@param how integer
---@param set ffi.cdata*?
---@param old_set? ffi.cdata*
---@return boolean? ok
---@return string? err
---@return integer? errno
function Posix.sigprocmask(how, set, old_set) end

---Makes a file descriptor that receives signals.
---
---Linux only.
---@param fd integer
---@param mask ffi.cdata*
---@param flags integer
---@return integer? fd
---@return string? err
---@return integer? errno
function Posix.signalfd(fd, mask, flags) end

---Makes a kernel event queue. macOS only.
---@return integer fd `-1` after a failure.
function Posix.kqueue() end

---Registers and waits for events of a queue. macOS only.
---@param fd integer The queue.
---@param changes ffi.cdata*? Events to register.
---@param change_count integer
---@param events ffi.cdata*? Receives the events that happened.
---@param event_count integer
---@param timeout ffi.cdata*? A `struct timespec`. `nil` waits as long as it takes.
---@return integer count `-1` after a failure.
function Posix.kevent(fd, changes, change_count, events, event_count, timeout) end

---Makes what `Terminal` waits for input, resizes and signals with. macOS only.
---@param fd_in integer
---@param options? table Replaces system calls, for tests.
---@return table? backend
---@return string? err
---@return integer? errno
function Posix.new_kqueue_backend(fd_in, options) end

---Same as `new_kqueue_backend`.
---@param fd_in integer
---@param options? table
---@return table? backend
---@return string? err
---@return integer? errno
function Posix.create_kqueue_backend(fd_in, options) end

---Replaces the system calls of new kqueue backends, for tests. macOS only.
---@param ops? table `nil` returns to the real ones.
function Posix.set_backend_ops(ops) end
