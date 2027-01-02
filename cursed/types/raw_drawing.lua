---@meta _
-- Layer 2: cells, colors, text and layout.

---Splits a rect into parts.
---@class Cursed.Raw.Layout
local Layout = {}

---Splits `rect` into one part per constraint.
---
---Pass the same `out_rects` each frame to avoid new tables.
---@param rect Cursed.RectLike
---@param direction "horizontal"|"vertical"
---@param constraints (Cursed.Raw.ConstraintValue|integer|string)[]
---@param options? {margin?: integer|Cursed.Margin, spacing?: integer}
---@param out_rects? Cursed.Rect[]
---@return Cursed.Rect[] rects
---@return integer count
function Layout.split(rect, direction, constraints, options, out_rects) end

---Splits `rect` into columns.
---
---See `Layout.split`.
---@param rect Cursed.RectLike
---@param constraints (Cursed.Raw.ConstraintValue|integer|string)[]
---@param options? {margin?: integer|Cursed.Margin, spacing?: integer}
---@param out_rects? Cursed.Rect[]
---@return Cursed.Rect[] rects
---@return integer count
function Layout.horizontal(rect, constraints, options, out_rects) end

---Splits `rect` into rows.
---
---See `Layout.split`.
---@param rect Cursed.RectLike
---@param constraints (Cursed.Raw.ConstraintValue|integer|string)[]
---@param options? {margin?: integer|Cursed.Margin, spacing?: integer}
---@param out_rects? Cursed.Rect[]
---@return Cursed.Rect[] rects
---@return integer count
function Layout.vertical(rect, constraints, options, out_rects) end

---One size for `Layout.split`, made by `Constraint`.
---@class Cursed.Raw.ConstraintValue
---@field kind "length"|"percentage"|"min"|"max"|"ratio"|"fill" What the size means.
---@field value number The size.

---Makes sizes for `Layout.split`.
---@class Cursed.Raw.Constraint
local Constraint = {}

---Exactly this many cells.
---@param cells integer
---@return Cursed.Raw.ConstraintValue
function Constraint.length(cells) end

---A share of the whole, from `0` to `100`.
---@param percent number
---@return Cursed.Raw.ConstraintValue
function Constraint.percentage(percent) end

---At least this many cells.
---
---Takes free space.
---@param cells integer
---@return Cursed.Raw.ConstraintValue
function Constraint.min(cells) end

---At most this many cells.
---@param cells integer
---@return Cursed.Raw.ConstraintValue
function Constraint.max(cells) end

---`part / whole` of the space.
---@param part number
---@param whole number
---@return Cursed.Raw.ConstraintValue
function Constraint.ratio(part, whole) end

---A share of what is left.
---
---Default weight `1`.
---@param weight? number
---@return Cursed.Raw.ConstraintValue
function Constraint.fill(weight) end

---Makes rects.
---@class Cursed.Raw.Rect
local Rect = {}

---Makes a rect.
---
---`x, y` is the top-left cell.
---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@return Cursed.Rect
function Rect.new(x, y, width, height) end

---Returns the first column after the rect.
---@param rect Cursed.Rect
---@return integer
function Rect.right(rect) end

---Returns the first row after the rect.
---@param rect Cursed.Rect
---@return integer
function Rect.bottom(rect) end

---Returns whether the rect has no cells.
---@param rect Cursed.Rect
---@return boolean
function Rect.is_empty(rect) end

---Returns whether a cell is inside of the rect.
---@param rect Cursed.Rect
---@param x integer
---@param y integer
---@return boolean
function Rect.contains(rect, x, y) end

---Returns a new rect that is smaller by `margin` on each side.
---@param rect Cursed.Rect
---@param margin integer|Cursed.Margin
---@return Cursed.Rect
function Rect.inner(rect, margin) end

---Returns a new rect with the cells that both have.
---@param rect Cursed.Rect
---@param other Cursed.Rect
---@return Cursed.Rect
function Rect.intersection(rect, other) end

---Makes frames for drawing outside of a loop, such as in tests.
---@class Cursed.Raw.FrameClass: Cursed.Raw.Frame
local FrameClass = {}

---Makes a frame that draws into a buffer.
---@param source Cursed.Raw.Buffer|{buffer: Cursed.Raw.Buffer, area?: Cursed.Rect, image_manager?: Cursed.Raw.ImageManager}
---@return Cursed.Raw.Frame
function FrameClass.new(source) end

---Draws a widget, or calls a function `(frame, rect)`.
---@param widget Cursed.Widget
---@param rect? Cursed.RectLike
---@return boolean drawn
function FrameClass:render_widget(widget, rect) end

---Same as `render_widget`.
---@param widget Cursed.Widget
---@param rect? Cursed.RectLike
---@return boolean drawn
function FrameClass:render(widget, rect) end

---Draws a widget with a state of your own, such as a `ListState`.
---@param widget Cursed.Widget
---@param rect? Cursed.RectLike
---@param state? any
---@return boolean drawn
function FrameClass:render_stateful_widget(widget, rect, state) end

---A grid of cells, `1, 1` at the top left. Colors are packed integers, `0` is the default.
---@class Cursed.Raw.Buffer: Cursed.CellBuffer
---@field KEEP_BG integer As `bg`: the background that the cell has stays.
local Buffer = {}

---Makes an empty buffer.
---@param width integer
---@param height integer
---@return Cursed.Raw.Buffer
function Buffer.new(width, height) end

---Returns the place of a cell in memory, from `0`.
---
---Does not check bounds.
---@param x integer
---@param y integer
---@return integer
function Buffer:index(x, y) end

---Empties every cell.
---@param fg? integer
---@param bg? integer
---@param attrs? integer
---@return boolean ok
function Buffer:clear(fg, bg, attrs) end

---Changes the size and empties every cell.
---@param width integer
---@param height integer
---@return boolean ok
function Buffer:resize(width, height) end

---Writes one glyph.
---
---Control characters are refused.
---@param x integer
---@param y integer
---@param glyph string
---@param fg? integer
---@param bg? integer
---@param attrs? integer
---@param width? integer
---@return boolean written
function Buffer:set_cell(x, y, glyph, fg, bg, attrs, width) end

---Writes one line of text and returns how many columns it took.
---
---Control characters are left out.
---@param x integer
---@param y integer
---@param text string
---@param fg? integer
---@param bg? integer
---@param attrs? integer
---@param max_width? integer
---@return integer columns
function Buffer:set_string(x, y, text, fg, bg, attrs, max_width) end

---Like `set_string`, for UTF-8 in a `uint8_t` array.
---
---Makes no Lua string.
---@param x integer
---@param y integer
---@param bytes ffi.cdata*
---@param len integer
---@param fg? integer
---@param bg? integer
---@param attrs? integer
---@param max_width? integer
---@param offset? integer
---@return integer columns
function Buffer:set_bytes(x, y, bytes, len, fg, bg, attrs, max_width, offset) end

---Writes a glyph of one column, given as its `len` UTF-8 bytes in a little-endian integer.
---
---The glyph is not checked.
---@param x integer
---@param y integer
---@param word integer
---@param len integer
---@param fg integer
---@param bg integer
---@param attrs integer
---@return boolean written
function Buffer:put_word(x, y, word, len, fg, bg, attrs) end

---Returns the glyph of a cell as such an integer.
---
---Does not check bounds.
---@param x integer
---@param y integer
---@return integer word
function Buffer:get_word(x, y) end

---Gives every cell with the default background this one.
---@param bg integer
function Buffer:set_default_bg(bg) end

---Fills cells, both corners included, with spaces or with a glyph of one column.
---@param x1 integer
---@param y1 integer
---@param x2 integer
---@param y2 integer
---@param fg? integer
---@param bg? integer
---@param attrs? integer
---@param glyph? string
function Buffer:fill(x1, y1, x2, y2, fg, bg, attrs, glyph) end

---Like `fill`, with the glyph as in `put_word`.
---@param x1 integer
---@param y1 integer
---@param x2 integer
---@param y2 integer
---@param fg? integer
---@param bg? integer
---@param attrs? integer
---@param word integer
---@param len integer
function Buffer:fill_word(x1, y1, x2, y2, fg, bg, attrs, word, len) end

---Returns a cell (`ch`, `ch_len`, `width`, `attrs`, `fg`, `bg`), or `nil` outside of the buffer.
---@param x integer
---@param y integer
---@return ffi.cdata*? cell
function Buffer:get_cell(x, y) end

---Same as `get_cell`.
---@param x integer
---@param y integer
---@return ffi.cdata*? cell
function Buffer:cell_at(x, y) end

---How characters are measured and decoded.
---@class Cursed.Raw.Cell
local Cell = {}

---Raises an error if the cell struct is not laid out as expected.
---@return boolean ok
function Cell.assert_abi() end

---Decodes the character at byte `index`.
---
---Returns `nil` for malformed UTF-8.
---@param text string
---@param index integer
---@return integer? codepoint
---@return integer next_index
function Cell.decode_utf8(text, index) end

---Returns whether a character joins the one before it.
---@param codepoint integer
---@return boolean
function Cell.is_combining(codepoint) end

---Returns how many columns a character takes.
---@param codepoint integer
---@return 0|1|2 columns
function Cell.char_width(codepoint) end

---Returns how many columns a text takes.
---@param text string
---@return integer columns
function Cell.string_width(text) end

---Packed colors. Every function that takes a color also takes one of these integers.
---@class Cursed.Raw.Color
local Color = {}

---Returns the terminal's own color, `0`.
---@return integer color
function Color.default() end

---Packs a color from channels `0` to `255`.
---@param red integer
---@param green integer
---@param blue integer
---@return integer color
function Color.rgb(red, green, blue) end

---Packs a color of the 256 color palette, `0` to `255`.
---@param index integer
---@return integer color
function Color.ansi256(index) end

---Same as `ansi256`.
---@param index integer
---@return integer color
function Color.ansi16(index) end

---Returns whether this is the terminal's own color.
---@param color integer
---@return boolean
function Color.is_default(color) end

---Returns whether this is an RGB color.
---@param color integer
---@return boolean
function Color.is_rgb(color) end

---Returns whether this is a color of the 256 color palette.
---@param color integer
---@return boolean
function Color.is_ansi256(color) end

---Returns what kind of color this is.
---@param color integer
---@return "default"|"rgb"|"ansi256"|"unknown"
function Color.kind(color) end

---Returns the channels of an RGB color, or the index of a palette color.
---@param color integer
---@return integer red_or_index
---@return integer? green
---@return integer? blue
function Color.components(color) end

---Returns the usual channels of a color of the 256 color palette.
---@param index integer
---@return integer red
---@return integer green
---@return integer blue
function Color.ansi256_rgb(index) end

---Returns the usual channels of one of the first 16 colors.
---@param index integer
---@return integer red
---@return integer green
---@return integer blue
function Color.ansi16_rgb(index) end

---Returns the nearest color of the 256 color palette.
---@param color integer
---@return integer index
function Color.to_ansi256(color) end

---Returns the nearest of the first 16 colors.
---@param color integer
---@return integer index
function Color.to_ansi16(color) end

---Returns the nearest color that a terminal with this color system can show.
---
---`nil` for `"none"`.
---@param color integer
---@param system "truecolor"|"256"|"16"|"none"
---@return integer? color
function Color.downgrade(color, system) end

---Mixes two colors.
---
---`t` goes from `0` to `1`. Fast, but the middle can look dull.
---@param from integer
---@param to integer
---@param t number
---@return integer color
function Color.lerp_rgb(from, to, t) end

---Mixes two colors the way eyes see them.
---
---`t` goes from `0` to `1`.
---@param from integer
---@param to integer
---@param t number
---@return integer color
function Color.lerp_oklab(from, to, t) end

---Makes a gradient, for example as the `colormap` of a chart.
---
---A stop is a color or `{ position, color }`.
---@param stops (Cursed.Color|{[1]: number, [2]: Cursed.Color})[]
---@param steps integer
---@param options? {space?: "oklab"|"rgb"}
---@return table gradient
function Color.gradient(stops, steps, options) end

---Writes a gradient as RGBA into a `uint8_t` array of `steps * 4` bytes.
---
---Allocates nothing.
---@param out ffi.cdata*
---@param steps integer
---@param stops (Cursed.Color|{[1]: number, [2]: Cursed.Color})[]
---@param options? {space?: "oklab"|"rgb"}
---@return boolean ok
function Color.gradient_into(out, steps, stops, options) end

---Attributes of text, as bits: `Style.BOLD`, `Style.ITALIC` and so on.
---@class Cursed.Raw.Style
---@field BOLD integer
---@field DIM integer
---@field ITALIC integer
---@field UNDERLINE integer
---@field BLINK integer
---@field REVERSE integer
---@field STRIKETHROUGH integer
local Style = {}

---Combines names such as `"bold"` and bits into one integer.
---@param ... string|integer
---@return integer attrs
function Style.attrs(...) end

---Same as `attrs`.
---@param ... string|integer
---@return integer attrs
function Style.attr(...) end

---Returns whether any of `bits` is set.
---@param attrs integer
---@param bits integer
---@return boolean
function Style.has(attrs, bits) end

---Color names.
---@class Cursed.Raw.Palette
local Palette = {}

---Packs channels from `0` to `255`.
---
---They are not checked.
---@param red integer
---@param green integer
---@param blue integer
---@return integer color
function Palette.pack(red, green, blue) end

---Returns the color with this name.
---@param name string
---@return integer? color
function Palette.lookup(name) end

---Like `lookup`, for a part of a string.
---@param text string
---@param first integer
---@param last integer
---@return integer? color
function Palette.lookup_bytes(text, first, last) end

---Turns a name, a hex string or a packed color into a packed color.
---
---`nil` if it is none of these.
---@param color Cursed.Color
---@return integer? color
function Palette.resolve(color) end

---Adds the named constants to `Color` and `Style`.
---
---Cursed does this when it loads.
---@param color Cursed.Raw.Color
---@param style Cursed.Raw.Style
---@return Cursed.Raw.Palette palette
function Palette.install(color, style) end

---A part of a text with one look.
---@class Cursed.Raw.Span
---@field start_byte integer First byte.
---@field end_byte integer Last byte.
---@field fg integer
---@field bg integer
---@field attrs integer

---Parses `[bold red]text[/]`.
---@class Cursed.Raw.Markup
local Markup = {}

---Finds the parts of a text.
---
---Only the first `count` spans are valid. Pass the same table again to avoid new ones.
---@param text string
---@param out_spans? Cursed.Raw.Span[]
---@return integer count
---@return Cursed.Raw.Span[] spans
function Markup.parse(text, out_spans) end

---Returns the text of one span.
---@param text string
---@param span Cursed.Raw.Span
---@return string
function Markup.span_text(text, span) end

---Returns the text without its tags.
---@param text string
---@param out_spans? Cursed.Raw.Span[]
---@return string
function Markup.plain(text, out_spans) end

---Same as `out:append_uint` and `out:append_int`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@return integer pos
function Markup.append_int(out, value) end

---Same as `append_int`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@return integer pos
function Markup.format_int(out, value) end

---Same as `out:append_fixed`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@param decimals? integer
---@return integer pos
function Markup.append_float(out, value, decimals) end

---Same as `append_float`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@param decimals? integer
---@return integer pos
function Markup.format_float(out, value, decimals) end

---Same as `out:append_human_bytes`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@param decimals? integer
---@return integer pos
function Markup.append_bytes(out, value, decimals) end

---Same as `append_bytes`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@param decimals? integer
---@return integer pos
function Markup.format_bytes(out, value, decimals) end

---Same as `out:append_rate`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@param decimals? integer
---@return integer pos
function Markup.append_rate(out, value, decimals) end

---Same as `append_rate`.
---@param out Cursed.Raw.OutBuf
---@param value number
---@param decimals? integer
---@return integer pos
function Markup.format_rate(out, value, decimals) end

---Same as `out:append_duration`.
---@param out Cursed.Raw.OutBuf
---@param seconds number
---@return integer pos
function Markup.append_duration(out, seconds) end

---Same as `append_duration`.
---@param out Cursed.Raw.OutBuf
---@param seconds number
---@return integer pos
function Markup.append_eta(out, seconds) end

---Same as `append_duration`.
---@param out Cursed.Raw.OutBuf
---@param seconds number
---@return integer pos
function Markup.format_eta(out, seconds) end

---A byte buffer that grows and is used again. Every `append` returns the new length.
---@class Cursed.Raw.OutBuf
---@field buf ffi.cdata* The bytes.
---@field pos integer How many bytes are in use.
local OutBuf = {}

---Makes an empty buffer.
---@param capacity? integer
---@return Cursed.Raw.OutBuf
function OutBuf.new(capacity) end

---Empties the buffer and keeps its memory.
---@return Cursed.Raw.OutBuf self
function OutBuf:reset() end

---Makes room for `extra` more bytes.
---
---Raises an error if that is too much.
---@param extra integer
function OutBuf:ensure(extra) end

---Like `ensure`, but returns `nil, err`.
---@param extra integer
---@return boolean? ok
---@return string? err
function OutBuf:try_ensure(extra) end

---Adds one byte.
---@param byte integer
---@return integer pos
function OutBuf:append_byte(byte) end

---Adds a string as it is, control characters too.
---@param text string
---@return integer pos
function OutBuf:append_literal(text) end

---Adds a short string as it is.
---
---Allocates nothing, also in code that is not compiled.
---@param text string
---@return integer pos
function OutBuf:append_text(text) end

---Adds a part of a string.
---@param text string
---@param first integer
---@param last integer
---@return integer pos
function OutBuf:append_string_slice(text, first, last) end

---Adds `len` bytes of an array.
---@param bytes ffi.cdata*
---@param len integer
---@return integer pos
function OutBuf:append_bytes(bytes, len) end

---Adds a whole number that is not negative.
---@param value number
---@return integer pos
function OutBuf:append_uint(value) end

---Adds a number rounded down.
---@param value number
---@return integer pos
function OutBuf:append_int(value) end

---Adds a number with this many digits after the point.
---@param value number
---@param decimals? integer
---@return integer pos
function OutBuf:append_fixed(value, decimals) end

---Adds a rounded number with `0` to `6` digits after the point.
---
---Default `2`.
---@param value number
---@param decimals? integer
---@return integer pos
function OutBuf:append_float(value, decimals) end

---Adds a size such as `1.4 MiB`.
---@param value number
---@param decimals? integer
---@return integer pos
function OutBuf:append_human_bytes(value, decimals) end

---Adds a speed such as `1.4 MiB/s`.
---@param value number
---@param decimals? integer
---@return integer pos
function OutBuf:append_rate(value, decimals) end

---Adds `07` for `7`.
---@param value integer
function OutBuf:append_two_digits(value) end

---Adds a time such as `01:30`.
---
---`--:--` if it is not known.
---@param seconds number
---@return integer pos
function OutBuf:append_duration(seconds) end

---Same as `append_duration`.
---@param seconds number
---@return integer pos
function OutBuf:append_eta(seconds) end

---Returns the bytes as a string.
---@return string
function OutBuf:get_string() end

---Same as `get_string`.
---@return string
function OutBuf:string() end
