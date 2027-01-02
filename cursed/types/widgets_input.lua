---@meta _
-- Checkbox and big text.

---@class (exact) Cursed.CheckboxOptions
---@field label? string|number Text after the box. Default `""`.
---@field checked? boolean Initial state. Default `false`.
---@field indeterminate? boolean Show the mixed state. Default `false`.
---@field disabled? boolean Ignore keys, clicks and `toggle`. Default `false`.
---@field style? Cursed.Style Base style.
---@field focused_style? Cursed.Style Used while focused. Default reverse.
---@field disabled_style? Cursed.Style Used while disabled. Default dim.
---@field check_glyph? string Default `"[x]"`.
---@field unchecked_glyph? string Default `"[ ]"`.
---@field indeterminate_glyph? string Default `"[-]"`.

---A one-row checkbox. Created by `tui.checkbox`, drawn by `draw_ctx.draw`.
---@class Cursed.Checkbox: Cursed.WidgetBase
---
---Set this to be told when the user checks or unchecks it.
---
---```lua
---function accept.changed(self, checked) status = checked end
---```
---@field changed? fun(self: any, checked: boolean|"mixed")
---@field checked boolean Raw checked flag; see also `is_checked`.
---@field indeterminate boolean Mixed state is shown.
---@field disabled boolean Input is ignored.
---@field focused boolean Drawn with `focused_style`.
---@field label string Text after the box.
local Checkbox = {}

---Returns `true` if checked and not indeterminate.
---
---@return boolean checked
---@nodiscard
function Checkbox:is_checked() end

---Returns `true` in the mixed state.
---
---@return boolean indeterminate
---@nodiscard
function Checkbox:is_indeterminate() end

---Returns `true` if input is ignored.
---
---@return boolean disabled
---@nodiscard
function Checkbox:is_disabled() end

---Returns `true` if the checkbox is marked as focused.
---
---@return boolean focused
---@nodiscard
function Checkbox:is_focused() end

---Checks or unchecks, clears the mixed state and returns `self`.
---
---@param checked boolean
---@return Cursed.Checkbox checkbox `self`, for chaining.
function Checkbox:set_checked(checked) end

---Sets or clears the mixed state and returns `self`.
---
---@param indeterminate boolean
---@return Cursed.Checkbox checkbox `self`, for chaining.
function Checkbox:set_indeterminate(indeterminate) end

---Enables or disables input and returns `self`.
---
---@param disabled boolean
---@return Cursed.Checkbox checkbox `self`, for chaining.
function Checkbox:set_disabled(disabled) end

---Gives or removes focus and returns `self`. You decide which widget has focus.
---
---@param focused boolean
---@return Cursed.Checkbox checkbox `self`, for chaining.
function Checkbox:set_focused(focused) end

---Replaces the label and returns `self`.
---
---@param label string|number
---@return Cursed.Checkbox checkbox `self`, for chaining.
function Checkbox:set_label(label) end

---Flips the state (mixed becomes checked) and returns `self`. No-op if disabled.
---
---@return Cursed.Checkbox checkbox `self`, for chaining.
function Checkbox:toggle() end

---Toggles on Space or Enter without Ctrl, Alt or Super.
---
---```lua
---if accept_box:handle_key(key, modifiers) then return end
---```
---
---@param key Cursed.Key Key from `keypressed`.
---@param modifiers? Cursed.KeyMods
---@return boolean consumed
function Checkbox:handle_key(key, modifiers) end

---Toggles on a left click on the box or label, as last drawn.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton Only `"left"` or `nil` count.
---@return boolean consumed
function Checkbox:handle_mouse(col, row, button) end

---Font used by big text: how font pixels map onto cells.
---@alias Cursed.BigTextMode "halfblock"|"sextant"|"braille"|"block"|"ascii"

---@class (exact) Cursed.BigTextOptions
---@field text? string|number Up to 4096 bytes; `"\n"` starts a new line.
---@field mode? Cursed.BigTextMode Default `"halfblock"`.
---@field align? Cursed.Align Default `"left"`.
---@field color? Cursed.Color Glyph color. Default: terminal default.
---@field bg? Cursed.Color Background color. Default: terminal default.
---@field spacing? integer Font pixels between glyphs, `0..16`. Default `1`.
---@field wrap? boolean Wrap to the rect width. Default `false`.

---Large block-font text. Created by `tui.big_text`, drawn by `draw_ctx.draw`.
---@class Cursed.BigText: Cursed.WidgetBase
---@field text string Current text (read only; use `set_text`).
---@field mode Cursed.BigTextMode Current font (use `set_mode`).
---@field align Cursed.Align Current alignment (use `set_align`).
local BigText = {}

---Replaces the text and returns `self`. Cheap if the value did not change.
---
---@param text string|number
---@return Cursed.BigText big_text `self`, for chaining.
function BigText:set_text(text) end

---Changes the font and returns `self`.
---
---@param mode Cursed.BigTextMode
---@return Cursed.BigText big_text `self`, for chaining.
function BigText:set_mode(mode) end

---Changes the alignment and returns `self`.
---
---@param align Cursed.Align
---@return Cursed.BigText big_text `self`, for chaining.
function BigText:set_align(align) end

---@class Cursed.BigText
---Sets both colors and returns `self`.
---
---`color` is the glyph color. An omitted color becomes the terminal default.
---
---```lua
---clock_text:set_color("green")
---```
---
---@field set_color fun(self: Cursed.BigText, color?: Cursed.Color, bg_color?: Cursed.Color): Cursed.BigText

---Returns the size of the unwrapped text in cells.
---
---```lua
---local width, height = clock_text:measure()
---```
---
---@return integer width Columns.
---@return integer height Rows.
---@nodiscard
function BigText:measure() end

---@alias Cursed.CheckboxOpts Cursed.CheckboxOptions
---@alias Cursed.BigTextOpts Cursed.BigTextOptions
