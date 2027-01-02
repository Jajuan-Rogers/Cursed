---@meta _
-- Text box, checkbox and big text.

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
---
---`"octant"` is as small as `"braille"`, but solid. The terminal or its font needs the octant
---characters of Unicode 16.
---@alias Cursed.BigTextMode "halfblock"|"octant"|"sextant"|"braille"|"block"|"ascii"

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

---@class (exact) Cursed.TextboxOptions: Cursed.BlockOptions
---@field text? string The text to start with.
---@field placeholder? string Shown while the box is empty.
---@field multiline? boolean Several lines: Enter starts a new one. Default `false`.
---@field wrap? boolean Break long lines. Default `true`. Otherwise they scroll sideways.
---@field password? boolean Show dots instead of the text. Default `false`.
---@field max_length? integer The most characters that fit. Default: no limit.
---@field read_only? boolean The text can be selected and not changed. Default `false`.
---@field style? Cursed.Style Style of the text and the box.
---@field selection_style? Cursed.Style Style of selected text. Default reverse.
---@field placeholder_style? Cursed.Style Default dim.

---A box for typing text. Created by `tui.textbox`, drawn by `tui.graphics.draw`.
---
---It handles the keyboard, the mouse and pasted text by itself while it has the focus:
---
---- Arrows, Home, End, PageUp and PageDown move. With Ctrl or Alt they move by words.
---- Shift, or dragging the mouse, selects. A double click selects a word, a third the line.
---- Ctrl+A selects all. Ctrl+Z and Ctrl+Y undo and redo.
---- Ctrl+X cuts and Ctrl+V pastes. Ctrl+C copies, if `tui.run` has `ctrl_c_quits = false`.
---- Ctrl+W, Ctrl+U and Ctrl+K delete a word, and up to the start or end of the line.
---
---```lua
---local name = tui.textbox({ placeholder = "Your name" })
---function name.activated(self) greet(self:text()) end
---function tui.draw() tui.graphics.draw(name, 1, 1, 30, 1) end
---```
---@class Cursed.Textbox: Cursed.WidgetBase
---
---Set this to be told when the user changes the text.
---
---```lua
---function search.changed(self, text) results = find_all(text) end
---```
---@field changed? fun(self: Cursed.Textbox, text: string)
---
---Set this to be told when the user presses Enter, or Ctrl+Enter or Alt+Enter in a box with
---several lines.
---
---```lua
---function search.activated(self) open_first(self:text()) end
---```
---@field activated? fun(self: Cursed.Textbox)
local Textbox = {}

---Returns the text. Lines end with `"\n"`.
---@return string text
---@nodiscard
function Textbox:text() end

---Replaces the text, puts the cursor at its end and returns `self`. This cannot be undone.
---@param text? string
---@return Cursed.Textbox textbox
function Textbox:set_text(text) end

---Removes the text and returns `self`.
---@return Cursed.Textbox textbox
function Textbox:clear() end

---Puts text at the cursor, in place of the selection, and returns `self`.
---@param text string
---@return Cursed.Textbox textbox
function Textbox:insert(text) end

---Returns the selected text, or `nil`.
---@return string? text
---@nodiscard
function Textbox:selected_text() end

---Selects all text and returns `self`.
---@return Cursed.Textbox textbox
function Textbox:select_all() end

---Copies the selected text. Returns `false` if nothing is selected.
---
---The terminal also puts it on the clipboard of the computer, if it lets programs do that.
---A password is never copied.
---@return boolean copied
function Textbox:copy() end

---Copies the selected text and deletes it. Returns `false` if nothing is selected.
---@return boolean cut
function Textbox:cut() end

---Takes back the last change. Returns `false` if there is none.
---@return boolean changed
function Textbox:undo() end

---Makes the change again that `undo` took back. Returns `false` if there is none.
---@return boolean changed
function Textbox:redo() end

---Returns where the cursor is, both from `1`.
---@return integer line
---@return integer column Counts characters.
---@nodiscard
function Textbox:cursor() end

---Moves the cursor and returns `self`.
---@param line integer
---@param column integer Counts characters, from `1`.
---@return Cursed.Textbox textbox
function Textbox:set_cursor(line, column) end

---Returns the number of characters. The end of a line counts as one.
---@return integer characters
---@nodiscard
function Textbox:length() end

---Returns the number of lines, `1` or more.
---@return integer lines
---@nodiscard
function Textbox:line_count() end

---Sets what is shown while the box is empty and returns `self`.
---@param text? string
---@return Cursed.Textbox textbox
function Textbox:set_placeholder(text) end

---Sets whether the user cannot change the text and returns `self`.
---@param read_only? boolean Default `true`.
---@return Cursed.Textbox textbox
function Textbox:set_read_only(read_only) end

---Returns whether the user cannot change the text.
---@return boolean read_only
---@nodiscard
function Textbox:is_read_only() end

---Shows or hides the cursor and returns `self`. `tui.graphics.draw` does this for you.
---@param focused boolean
---@return Cursed.Textbox textbox
function Textbox:set_focused(focused) end

---Returns whether it has the keyboard focus.
---@return boolean focused
---@nodiscard
function Textbox:is_focused() end

---Handles a key. Only needed with `tui.run({ ... })`.
---@param key Cursed.Key
---@param modifiers? Cursed.KeyMods
---@return boolean used
---@return boolean? finished Whether Enter was pressed to finish.
function Textbox:handle_key(key, modifiers) end

---Puts pasted text in place of the selection. Only needed with `tui.run({ ... })`.
---@param text string
---@return boolean used
function Textbox:handle_paste(text) end

---Handles a click. Only needed with `tui.run({ ... })`.
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton
---@return boolean used
function Textbox:handle_mouse(col, row, button) end

---Selects up to a cell while the mouse button is down.
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@return boolean used
function Textbox:handle_drag(col, row) end

---Scrolls. Only needed with `tui.run({ ... })`.
---@param delta_col number Not used.
---@param delta_row number Positive is up.
---@return boolean used
function Textbox:handle_wheel(delta_col, delta_row) end
