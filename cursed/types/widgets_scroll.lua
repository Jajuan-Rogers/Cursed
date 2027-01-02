---@meta _
-- Scrollbar and scroll area.

---@alias Cursed.Orientation "vertical"|"horizontal"

---@class (exact) Cursed.ScrollbarOptions
---@field orientation? Cursed.Orientation Default `"vertical"`.
---@field content_size? integer Total rows or columns. Default `0`.
---@field viewport_size? integer Visible rows or columns. Default `0`.
---@field offset? integer Starting position (0-based), clamped. Default `0`.
---@field track_style? Cursed.Style Default dim.
---@field thumb_style? Cursed.Style Default: terminal default.
---@field show_arrows? boolean Arrow cells (length 3 or more). Default `false`.

---A one-cell-thick scrollbar. Created by `tui.scrollbar`.
---
---Drawn in the first column (vertical) or first row (horizontal) of its rect.
---@class Cursed.Scrollbar: Cursed.WidgetBase
---
---Set this to be told when the user scrolls.
---
---```lua
---function bar.changed(self, offset) status = offset end
---```
---@field changed? fun(self: any, offset: integer)
local Scrollbar = {}

---Returns the scroll position (0-based).
---
---@return integer offset
---@nodiscard
function Scrollbar:offset() end

---Returns the largest offset: `content_size - viewport_size`, at least `0`.
---
---@return integer offset
---@nodiscard
function Scrollbar:max_offset() end

---Updates both sizes, re-clamps the offset and returns `self`.
---
---```lua
---side_bar:set_metrics(#log_lines, visible_rows)
---```
---
---@param content_size integer Total rows or columns, `0` or more.
---@param viewport_size integer Visible rows or columns, `0` or more.
---@return Cursed.Scrollbar scrollbar `self`, for chaining.
function Scrollbar:set_metrics(content_size, viewport_size) end

---Sets the position, clamped to `0..max_offset()`, and returns `self`.
---
---@param offset integer 0-based position.
---@return Cursed.Scrollbar scrollbar `self`, for chaining.
function Scrollbar:set_offset(offset) end

---Moves the position by `delta` (positive is down or right) and returns `self`.
---
---@param delta integer Rows or columns.
---@return Cursed.Scrollbar scrollbar `self`, for chaining.
function Scrollbar:scroll_by(delta) end

---Jumps to a fraction of the range and returns `self`.
---
---@param ratio number `0` is the start, `1` the end; clamped.
---@return Cursed.Scrollbar scrollbar `self`, for chaining.
function Scrollbar:scroll_to_ratio(ratio) end

---Returns `true` while the thumb is being dragged.
---
---@return boolean dragging
---@nodiscard
function Scrollbar:is_dragging() end

---Handles a left press: arrows step, the track pages, the thumb starts a drag.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton Only `"left"` or `nil` count.
---@return boolean consumed
function Scrollbar:handle_mouse(col, row, button) end

---Moves the dragged thumb. Call from `mousemoved`.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@return boolean consumed `false` if no drag is active.
function Scrollbar:handle_drag(col, row) end

---Ends a drag. Call from `mousereleased`.
---
---@return boolean was_dragging
function Scrollbar:handle_release() end

---@alias Cursed.ScrollbarVisibility "auto"|"always"|"never"

---@class (exact) Cursed.ScrollAreaOptions: Cursed.BlockOptions
---@field content_width? integer Columns; `nil` or `0` follows the viewport.
---@field content_height? integer Rows; `nil` or `0` follows the viewport.
---@field show_v_bar? Cursed.ScrollbarVisibility Vertical bar. Default `"auto"`.
---@field show_h_bar? Cursed.ScrollbarVisibility Horizontal bar. Default `"auto"`.
---@field wheel_step? integer Cells per wheel tick, `1..1000`. Default `3`.
---@field style? Cursed.Style Content background.
---@field track_style? Cursed.Style Default dim.
---@field thumb_style? Cursed.Style Default: terminal default.

---A scrollable viewport. Created by `tui.scroll_area`.
---
---Draw it with `draw_ctx.scroll_area(scroll_area, rect, render_fn)`.
---@class Cursed.ScrollArea: Cursed.WidgetBase
local ScrollArea = {}

---Returns the content size set by options or `set_content_size`.
---
---@return integer? width `nil` or `0` follows the viewport.
---@return integer? height `nil` or `0` follows the viewport.
---@nodiscard
function ScrollArea:content_size() end

---Returns the scroll position, 0-based.
---
---@return integer col_offset
---@return integer row_offset
---@nodiscard
function ScrollArea:offset() end

---Returns the largest scroll position, based on the last draw.
---
---@return integer col_offset
---@return integer row_offset
---@nodiscard
function ScrollArea:max_offset() end

---Returns the visible size at the last draw (`0, 0` before it).
---
---@return integer width
---@return integer height
---@nodiscard
function ScrollArea:viewport() end

---Sets the content size and returns `self`. An omitted side follows the viewport.
---
---```lua
---log_area:set_content_size(nil, #log_lines)
---```
---
---@param width? integer Columns; `nil` means `0`.
---@param height? integer Rows; `nil` means `0`.
---@return Cursed.ScrollArea scroll_area `self`, for chaining.
function ScrollArea:set_content_size(width, height) end

---Scrolls to an absolute 0-based position (clamped) and returns `self`.
---
---@param col_offset? integer `nil` keeps the current value.
---@param row_offset? integer `nil` keeps the current value.
---@return Cursed.ScrollArea scroll_area `self`, for chaining.
function ScrollArea:scroll_to(col_offset, row_offset) end

---Scrolls relative to the current position (clamped) and returns `self`.
---
---@param delta_col? integer Positive moves right. Default `0`.
---@param delta_row? integer Positive moves down. Default `0`.
---@return Cursed.ScrollArea scroll_area `self`, for chaining.
function ScrollArea:scroll_by(delta_col, delta_row) end

---Scrolls as little as needed to show a content region, and returns `self`.
---
---No effect before the first draw.
---
---@param col integer Content column (1-based).
---@param row integer Content row (1-based).
---@param width? integer Region columns. Default `1`.
---@param height? integer Region rows. Default `1`.
---@return Cursed.ScrollArea scroll_area `self`, for chaining.
function ScrollArea:ensure_visible(col, row, width, height) end

---Converts a screen cell to a content cell.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@return integer? content_col `nil` outside the viewport.
---@return integer? content_row
---@nodiscard
function ScrollArea:to_content(col, row) end

---Scrolls on arrows, PageUp, PageDown, Home and End (no Ctrl, Alt or Super).
---
---@param key Cursed.Key
---@param modifiers? Cursed.KeyMods
---@return boolean scrolled `true` only if the position changed.
function ScrollArea:handle_key(key, modifiers) end

---Scrolls by wheel ticks, as passed to `wheelmoved`.
---
---@param delta_col number Positive scrolls right.
---@param delta_row number Positive scrolls up.
---@return boolean scrolled
function ScrollArea:handle_wheel(delta_col, delta_row) end

---Handles clicks on its own scrollbars only.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton Only `"left"` or `nil` count.
---@return boolean consumed
function ScrollArea:handle_mouse(col, row, button) end

---Continues a scrollbar drag. Call from `mousemoved`.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@return boolean consumed
function ScrollArea:handle_drag(col, row) end

---Ends a scrollbar drag. Call from `mousereleased`.
---
---@return boolean was_dragging
function ScrollArea:handle_release() end

---Starts to draw the content. `tui.graphics.scrollArea` does this for you.
---
---Draw into the frame as usual, then call `finish`, also after an error.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike
---@return Cursed.Rect? content `nil` if there is no room. Do not call `finish` then.
function ScrollArea:begin(frame, rect) end

---Ends the content and draws the scrollbars.
---@return Cursed.ScrollArea scroll_area
function ScrollArea:finish() end

---@alias Cursed.ScrollbarOpts Cursed.ScrollbarOptions
---@alias Cursed.ScrollAreaOpts Cursed.ScrollAreaOptions
