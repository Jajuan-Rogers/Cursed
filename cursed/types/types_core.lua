---@meta _
-- Shared value types: colors, styles, text, rects and keys.

---A color name or a packed color integer.
---
---- Names ignore case, and `-` equals `_`. `"default"` is the terminal's own color.
---- Hex strings: `"#ff8800"` or `"#f80"`.
---- Integers come from `tui.Color.rgb(red, green, blue)` and `tui.getColor()`.
---@alias Cursed.Color Cursed.ColorName|string|integer

---Text attribute. `"faint"` = `"dim"`, `"inverse"` = `"reverse"`,
---`"strikethrough"` = `"strike"`.
---@alias Cursed.Attr "bold"|"dim"|"faint"|"italic"|"underline"|"blink"|"reverse"|"inverse"|"strike"|"strikethrough"

---Box border line style.
---@alias Cursed.Border "plain"|"rounded"|"double"|"thick"
---Horizontal text alignment.
---@alias Cursed.Align "left"|"center"|"right"

---Foreground, background and attributes. Omitted fields use terminal defaults.
---@class (exact) Cursed.StyleSpec
---@field fg? Cursed.Color Foreground (text) color.
---@field bg? Cursed.Color Background color.
---@field attrs? integer|Cursed.Attr|Cursed.Attr[] One name, a list, or a bit mask.

---A foreground color, or a `{ fg, bg, attrs }` table.
---@alias Cursed.Style Cursed.Color|Cursed.StyleSpec

---One run of text with its own style.
---@class (exact) Cursed.StyledText
---@field text? string|number Text to show. Default `""`.
---@field style? Cursed.Style Style of this run only.

---Plain text or `{ text = ..., style = ... }`.
---@alias Cursed.Text string|number|Cursed.StyledText

---One paragraph line: a single span, or an array of spans drawn side by side.
---@alias Cursed.Line Cursed.Text|Cursed.Text[]

---A value `draw_ctx.text` and `draw_ctx.print` can draw.
---@alias Cursed.Value string|number|boolean

---Size of one split part:
---
---- integer: exact number of cells.
---- `"*"`: share of the remaining space. `"2*"`: a double share.
---- `"30%"`: percentage (0 to 100) of the space being split.
---@alias Cursed.Size integer|"*"|"2*"|"30%"|string

---Any table with these four fields is accepted as a rect.
---
---Cell coordinates are 1-based: `x = 1, y = 1` is the top-left screen cell.
---@class Cursed.RectLike
---@field x number Left column (1-based).
---@field y number Top row (1-based).
---@field width number Width in columns.
---@field height number Height in rows.

---Space removed from each side by `rect:inner`. `horizontal` and `vertical` add to
---the matching pair of sides.
---@class (exact) Cursed.Margin
---@field top? integer Rows removed at the top. Default `0`.
---@field right? integer Columns removed on the right. Default `0`.
---@field bottom? integer Rows removed at the bottom. Default `0`.
---@field left? integer Columns removed on the left. Default `0`.
---@field horizontal? integer Columns removed on both left and right.
---@field vertical? integer Rows removed on both top and bottom.

---A rect, as returned by `tui.rows`, `tui.panel` and `draw_ctx`.
---
---Those are only valid until the next frame. `tui.Rect.new` makes one that stays.
---@class Cursed.Rect: Cursed.RectLike
---@field x integer Left column (1-based).
---@field y integer Top row (1-based).
---@field width integer Width in columns.
---@field height integer Height in rows.
local Rect = {}

---Returns `x + width`: the first column to the right of the rect.
---
---@return integer col
---@nodiscard
function Rect:right() end

---Returns `y + height`: the first row below the rect.
---
---@return integer row
---@nodiscard
function Rect:bottom() end

---Returns `true` if `width` or `height` is `0`.
---
---@return boolean empty
---@nodiscard
function Rect:is_empty() end

---Tests whether a cell lies inside the rect. Handy for mouse hit tests.
---
---```lua
---if button_rect:contains(col, row) then clicked = true end
---```
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@return boolean inside
---@nodiscard
function Rect:contains(col, row) end

---Returns a new rect shrunk by `margin`; `self` is not changed. Allocates.
---
---@param margin? integer|Cursed.Margin Cells per side, or per-side table. Default `0`.
---@return Cursed.Rect rect Width and height never go below `0`.
---@nodiscard
function Rect:inner(margin) end

---Returns the overlap with `other` as a new rect (`0` sized if none). Allocates.
---
---@param other Cursed.RectLike Rect in the same coordinates as `self`.
---@return Cursed.Rect rect
---@nodiscard
function Rect:intersection(other) end

---A key for `tui.keyboard.isDown`, and what `tui.keypressed` gets: the names of LÖVE.
---
---Letters are lower case, also with Shift.
---@alias Cursed.KeyConstant "up"|"down"|"left"|"right"|"return"|"escape"|"space"|"tab"|"backspace"|"delete"|"insert"|"home"|"end"|"pageup"|"pagedown"|"shift"|"ctrl"|"alt"|"lshift"|"rshift"|"lctrl"|"rctrl"|"lalt"|"ralt"|"f1"|"f2"|"f3"|"f4"|"f5"|"f6"|"f7"|"f8"|"f9"|"f10"|"f11"|"f12"|string

---Key name passed to `keypressed` of `tui.run({ ... })`: a typed character (`"a"`, `"A"`, `" "`) or one
---of the named keys.
---@alias Cursed.Key "up"|"down"|"left"|"right"|"enter"|"esc"|"tab"|"backtab"|"backspace"|"delete"|"insert"|"home"|"end"|"pageup"|"pagedown"|"f1"|"f2"|"f3"|"f4"|"f5"|"f6"|"f7"|"f8"|"f9"|"f10"|"f11"|"f12"|string

---Modifier keys held during an input event.
---
---The table is reused between events: copy the fields you want to keep.
---@class Cursed.KeyMods
---@field ctrl boolean Control is held.
---@field alt boolean Alt / Option is held.
---@field shift boolean Shift is held.
---@field super boolean Super / Command is held (`false` for mouse events).
---@field is_repeat boolean Auto-repeat of a held key (Kitty keyboard protocol only).

---Mouse button. Extra buttons are reported as `"button8"`, `"button9"`, ...
---@alias Cursed.MouseButton "left"|"middle"|"right"|"none"|string
