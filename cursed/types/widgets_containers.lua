---@meta _
-- Tree, menu, modal and layer.

---A tree node. A plain string or number is a leaf.
---@class (exact) Cursed.TreeNode
---@field label? string|number Text of the row.
---@field children? (string|number|Cursed.TreeNode)[] Child nodes.
---@field expanded? boolean Show the children. Default `false`.
---@field style? Cursed.Style Style of this row.
---@field data? any Your own payload.

---@class (exact) Cursed.TreeOptions: Cursed.BlockOptions
---@field nodes? (string|number|Cursed.TreeNode)[] Top-level nodes.
---@field show_guides? boolean Draw branch lines. Default `true`.
---@field indent? integer Columns per level, `1..8`. Default `2`.
---@field style? Cursed.Style Base style.
---@field selected_style? Cursed.Style Default reverse.
---@field guide_style? Cursed.Style Branch lines. Default dim.

---A collapsible tree. Created by `tui.tree`, drawn by `draw_ctx.draw`.
---
---Rows are numbered from `1` among the currently visible nodes.
---@class Cursed.Tree: Cursed.WidgetBase
---
---Set this to be told when the user selects another node.
---
---```lua
---function files.changed(self, node) status = node end
---```
---@field changed? fun(self: any, node: Cursed.TreeNode?)
---
---Set this to be told when the user presses Enter on a node without children, or clicks it
---again.
---
---```lua
---function files.activated(self)
---  local row, node = self:selected()
---  open(node.data.path)
---end
---```
---@field activated? fun(self: Cursed.Tree)
---Replaces all nodes, resets selection and scroll, and returns `self`.
---@field set_nodes fun(self: Cursed.Tree, nodes?: (string|number|Cursed.TreeNode)[]): Cursed.Tree
---
---Shows or hides branch lines and returns `self`. `nil` means `true`.
---@field set_show_guides fun(self: Cursed.Tree, show_guides?: boolean): Cursed.Tree
---
---Sets columns per level (`1..8`, `nil` means `2`) and returns `self`.
---@field set_indent fun(self: Cursed.Tree, indent?: integer): Cursed.Tree
---
---Sets the base style (`nil` for none) and returns `self`.
---@field set_style fun(self: Cursed.Tree, style?: Cursed.Style): Cursed.Tree
---
---Sets the selected row style (`nil` means reverse) and returns `self`.
---@field set_selected_style fun(self: Cursed.Tree, style?: Cursed.Style): Cursed.Tree
---
---Sets the branch line style (`nil` means dim) and returns `self`.
---@field set_guide_style fun(self: Cursed.Tree, style?: Cursed.Style): Cursed.Tree
---
---Returns the selected label, your node value and its visible row (1-based).
---Returns `nil` if nothing is selected.
---@field selected fun(self: Cursed.Tree): (string?, (string|number|Cursed.TreeNode)?, integer?)
---
---Selects a visible row (1-based) and returns `self`.
---@field select fun(self: Cursed.Tree, row: integer): Cursed.Tree
---
---Flips the selected node open or closed; returns `self`.
---@field toggle fun(self: Cursed.Tree): Cursed.Tree
---
---Opens the selected node; returns `self`.
---@field expand fun(self: Cursed.Tree): Cursed.Tree
---
---Closes the selected node; returns `self`.
---@field collapse fun(self: Cursed.Tree): Cursed.Tree
---
---Opens every node; returns `self`.
---@field expand_all fun(self: Cursed.Tree): Cursed.Tree
---
---Closes every node; returns `self`.
---@field collapse_all fun(self: Cursed.Tree): Cursed.Tree
---
---Returns the number of visible rows.
---@field row_count fun(self: Cursed.Tree): integer
---
---Handles arrows, Home, End, PageUp, PageDown, Enter and Space.
---Right opens or enters a node; Left closes it or goes to the parent.
---@field handle_key fun(self: Cursed.Tree, key: Cursed.Key, modifiers?: Cursed.KeyMods): boolean
---
---Left click selects a row (1-based screen `col`, `row`). Clicking the arrow or
---the selected row toggles it. Returns `true` if consumed.
---@field handle_mouse fun(self: Cursed.Tree, col: number, row: number, button?: Cursed.MouseButton): boolean
---
---Scrolls 3 rows per wheel event; positive `delta_row` scrolls up.
---@field handle_wheel fun(self: Cursed.Tree, delta_col: number, delta_row: number): boolean

---How a menu is shown: a top bar, or a popup at a screen position.
---@alias Cursed.MenuMode "menubar"|"popup"|"context"

---A menu entry. `"-"` as an entry is a separator.
---@class (exact) Cursed.MenuItem
---@field label? string|number Text of the entry.
---@field shortcut? string Shown only; bind the key yourself.
---@field disabled? boolean Cannot be activated.
---@field items? (string|number|Cursed.MenuItem)[] Submenu (excludes `action`).
---@field action? fun(data: any) Called with `data` when activated.
---@field data? any Your own payload.
---@field separator? boolean Draw a separator line.

---@class (exact) Cursed.MenuOptions
---@field items? (string|number|Cursed.MenuItem)[] Top-level entries.
---@field mode? Cursed.MenuMode Default `"menubar"`.
---@field max_depth? integer Submenu levels, `1..32`. Default `8`.
---@field border? boolean|Cursed.Border Popup border. Default `"plain"`.
---@field style? Cursed.Style Base style.
---@field selected_style? Cursed.Style Default reverse.
---@field disabled_style? Cursed.Style Default dim.
---@field shortcut_style? Cursed.Style Default dim.

---A menu bar or popup menu. Created by `tui.menu`; draw it last.
---@class Cursed.Menu: Cursed.WidgetBase
---
---Set this to be told when the user picks an item. Runs after the `action` of the item.
---
---```lua
---function main_menu.activated(self, item)
---  if item == "Quit" then tui.event.quit() end
---end
---```
---@field activated? fun(self: Cursed.Menu, item: string|number|Cursed.MenuItem)
local Menu = {}

---Replaces all entries, closes popups and returns `self`.
---@param items (string|number|Cursed.MenuItem)[]
---@return Cursed.Menu menu
function Menu:set_items(items) end

---Changes the mode (`nil` means `"menubar"`), closes popups and returns `self`.
---@param mode? Cursed.MenuMode
---@return Cursed.Menu menu
function Menu:set_mode(mode) end

---Sets the submenu level limit (`1..32`, `nil` means `8`) and returns `self`.
---@param max_depth? integer
---@return Cursed.Menu menu
function Menu:set_max_depth(max_depth) end

---Sets the popup border (`false` for none) and returns `self`.
---@param border? boolean|Cursed.Border
---@return Cursed.Menu menu
function Menu:set_border(border) end

---@class Cursed.Menu
---Sets the base style (`nil` for none) and returns `self`.
---
---@field set_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu
---
---Sets the highlighted entry style (`nil` means reverse) and returns `self`.
---
---@field set_selected_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu
---
---Sets the disabled entry style (`nil` means dim) and returns `self`.
---
---@field set_disabled_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu
---
---Sets the shortcut text style (`nil` means dim) and returns `self`.
---
---@field set_shortcut_style fun(self: Cursed.Menu, style?: Cursed.Style): Cursed.Menu

---Opens the menu and returns `self`.
---
---- `"menubar"`: `col` is the entry index (1-based); `row` is ignored.
---- `"popup"` / `"context"`: `col`, `row` are the screen anchor (1-based).
---
---```lua
---context_menu:open(col, row)
---```
---
---@param col? integer Default `1`.
---@param row? integer Default `1`.
---@return Cursed.Menu menu `self`, for chaining.
function Menu:open(col, row) end

---Closes all popups and returns `self`.
---@return Cursed.Menu menu
function Menu:close() end

---Returns `true` while a popup is open.
---@return boolean open
---@nodiscard
function Menu:is_open() end

---Returns the number of open popup levels.
---@return integer depth
---@nodiscard
function Menu:depth() end

---Handles menu navigation keys while the menu is active.
---
---```lua
---local consumed, item = main_menu:handle_key(key, modifiers)
---```
---
---@param key Cursed.Key
---@param modifiers? Cursed.KeyMods
---@return boolean consumed
---@return string|number|Cursed.MenuItem? item Activated entry, as you passed it.
function Menu:handle_key(key, modifiers) end

---Handles a click on the bar or a popup.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton
---@return boolean consumed
---@return string|number|Cursed.MenuItem? item Activated entry, as you passed it.
function Menu:handle_mouse(col, row, button) end

---Highlights the entry under the mouse. Call from `mousemoved`.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@return boolean consumed
function Menu:handle_hover(col, row) end

---Modal size: cells (`>= 1`), a fraction below `1`, or a percentage like `"60%"`.
---@alias Cursed.ModalSize integer|number|string

---@class (exact) Cursed.ModalOptions
---@field title? string|number Title on the top edge. Default: none.
---@field width? Cursed.ModalSize Default `"60%"`.
---@field height? Cursed.ModalSize Default `"50%"`.
---@field min_width? integer Smallest width in columns.
---@field min_height? integer Smallest height in rows.
---@field max_width? integer Largest width in columns.
---@field max_height? integer Largest height in rows.
---@field backdrop? boolean Cover the content behind. Default `true`.
---@field backdrop_dim? boolean Dim the backdrop; `false` blanks it. Default `true`.
---@field border? boolean|Cursed.Border Default `"rounded"`; `true` = `"plain"`.
---@field border_style? Cursed.Style Default: same as `style`.
---@field style? Cursed.Style Box style.
---@field close_on_esc? boolean Default `true`.
---@field close_on_backdrop? boolean Close on outside click. Default `false`.
---@field open? boolean Start open. Default `false`.
---@field on_close? fun(modal: Cursed.Modal) Called when the modal closes.

---A centered dialog. Created by `tui.modal`, drawn by `draw_ctx.modal`.
---@class Cursed.Modal: Cursed.WidgetBase
---
---Set this to get the keys that no widget in the dialog uses while it is open. They do not
---reach `tui.keypressed`.
---
---```lua
---function confirm.keypressed(self, key)
---  if key == "y" then delete_file() self:close() end
---end
---```
---@field keypressed? fun(self: Cursed.Modal, key: Cursed.KeyConstant, mods: Cursed.KeyMods)
local Modal = {}

---Shows the modal and returns `self`.
---@return Cursed.Modal modal
function Modal:open() end

---Hides the modal, calls `on_close` if it was open, and returns `self`.
---@return Cursed.Modal modal
function Modal:close() end

---Returns `true` while shown.
---@return boolean open
---@nodiscard
function Modal:is_open() end

---Replaces the title (`nil` removes it) and returns `self`.
---@param title? string|number
---@return Cursed.Modal modal
function Modal:set_title(title) end

---Changes the size and returns `self`. A `nil` side keeps its value.
---@param width? Cursed.ModalSize
---@param height? Cursed.ModalSize
---@return Cursed.Modal modal
function Modal:set_size(width, height) end

---Interior of the box in screen cells at the last draw. Reused; `0` sized before.
---@return Cursed.RectLike rect
---@nodiscard
function Modal:content_rect() end

---Whole box including the border, in screen cells at the last draw. Reused.
---@return Cursed.RectLike rect
---@nodiscard
function Modal:outer_rect() end

---Consumes every key while open; Esc closes it if `close_on_esc`.
---
---```lua
---if dialog:handle_key(key) then return end
---```
---
---@param key Cursed.Key
---@return boolean consumed `true` whenever the modal was open.
function Modal:handle_key(key) end

---Consumes every click while open.
---
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton
---@return boolean consumed
---@return boolean inside_content The click was inside the box interior.
function Modal:handle_mouse(col, row, button) end

---Draws the dialog and starts its content. `tui.graphics.modal` does this for you.
---
---Draw into the frame as usual, then call `finish`, also after an error.
---@param frame Cursed.Raw.Frame
---@param viewport Cursed.RectLike Where to center the dialog.
---@return Cursed.Rect? content `nil` while it is closed. Do not call `finish` then.
function Modal:begin(frame, viewport) end

---Ends the content.
---@return Cursed.Modal modal
function Modal:finish() end

---@alias Cursed.TreeOpts Cursed.TreeOptions
---@alias Cursed.MenuOpts Cursed.MenuOptions
---@alias Cursed.ModalOpts Cursed.ModalOptions

---@class (exact) Cursed.LayerOptions
---@field x? number Column of its left edge. Default `1`.
---@field y? number Row of its top edge. Default `1`.
---@field width? number Columns. Default: as wide as what it is drawn on.
---@field height? number Rows. Default: as high as what it is drawn on.
---@field opacity? number From `0`, invisible, to `1`, the default.
---
---Puts the layer on the finished screen, whenever it is drawn. Higher numbers are further in
---front. `x` and `y` are cells of the screen then. Without it, a layer covers what was drawn
---before it.
---@field z? number

---A see-through sheet of cells, like a Canvas in LÖVE. Created by `tui.layer`, drawn by
---`tui.graphics.layer`.
---
---- Where nothing was drawn on it, the picture and the clicks go through.
---- Images and videos on a layer are made of cells, so that they can be see-through.
---- A cell has room for one glyph. Where two meet, the one that is easier to see wins.
---
---```lua
---local toast = tui.layer({ x = 5, y = 2, width = 20, height = 1, z = 10 })
---function tui.update(dt)
---  toast:set_opacity(math.max(0, toast:opacity() - dt))
---end
---```
---@class Cursed.Layer: Cursed.WidgetBase
local Layer = {}

---Moves the layer and returns `self`. A `nil` side keeps its value.
---@param x? number Column of the left edge.
---@param y? number Row of the top edge.
---@return Cursed.Layer layer
function Layer:set_position(x, y) end

---Changes the size and returns `self`. `nil`: as large as what it is drawn on.
---@param width? number
---@param height? number
---@return Cursed.Layer layer
function Layer:set_size(width, height) end

---Sets how solid the whole layer is and returns `self`.
---@param opacity? number From `0`, invisible, to `1`, the default.
---@return Cursed.Layer layer
function Layer:set_opacity(opacity) end

---Changes what the layer is in front of and returns `self`. See `Cursed.LayerOptions`.
---@param z? number `nil`: what was drawn before it.
---@return Cursed.Layer layer
function Layer:set_z(z) end

---Returns the position.
---@return integer x
---@return integer y
---@nodiscard
function Layer:position() end

---Returns the size. `nil` stands for the size of what it is drawn on.
---@return integer? width
---@return integer? height
---@nodiscard
function Layer:size() end

---Returns how solid the layer is, from `0` to `1`.
---@return number opacity
---@nodiscard
function Layer:opacity() end

---Returns the number given to `set_z`, or `nil`.
---@return number? z
---@nodiscard
function Layer:z() end

---Converts a cell of what the layer was last drawn on to a cell of the layer.
---@param x number
---@param y number
---@return number x
---@return number y
---@nodiscard
function Layer:to_content(x, y) end

---Returns whether something visible was drawn on the layer at a cell of what is below it.
---Mouse input does not get through there.
---@param x number
---@param y number
---@return boolean covers
---@nodiscard
function Layer:covers(x, y) end

---For custom widgets: starts drawing on the layer. `tui.graphics.layer` does it for you.
---
---Draw into the frame as usual, then call `finish`, also after an error.
---@param frame Cursed.Raw.Frame
---@param rect Cursed.RectLike Where the layer goes, and its size unless it has its own.
---@return Cursed.RectLike? content `nil` if there is no room. Do not call `finish` then.
function Layer:begin(frame, rect) end

---Ends the drawing and puts the layer on the frame.
---@return Cursed.Layer layer
function Layer:finish() end
