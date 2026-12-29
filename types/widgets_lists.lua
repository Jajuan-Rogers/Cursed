---@meta _
-- List, table, tabs and paragraph: options and handles.

---Border and title options shared by widgets that can be boxed.
---@class (exact) Cursed.BlockOptions
---@field title? string|number Title on the top edge. Setting it implies a border.
---
---`true` means `"plain"`. Default: `false`, or `"plain"` if `title` is set.
---@field border? boolean|Cursed.Border
---@field border_style? Cursed.Style Style of the border and title.

---@class (exact) Cursed.ListOptions: Cursed.BlockOptions
---@field items? Cursed.Text[] Rows. Copied: change them with `list:set_items`.
---@field selected? integer Initially selected row (1-based). Default: none.
---@field style? Cursed.Style Base style of the list.
---@field highlight_style? Cursed.Style Selected row. Default `{ attrs = "reverse" }`.
---@field highlight_symbol? string Prefix of the selected row, e.g. `"> "`. Default none.

---@class (exact) Cursed.TableOptions: Cursed.BlockOptions
---@field header? Cursed.Text[] Header cells. Default: no header.
---@field rows? Cursed.Text[][] Rows of cells. Copied: change with `set_rows`.
---
---Column widths. Default: equal shares, for the column count at creation.
---@field widths? Cursed.Size[]
---@field spacing? integer Blank columns between cells. Default `1`.
---@field selected? integer Initially selected row (1-based). Default: none.
---@field style? Cursed.Style Base style of the table.
---@field header_style? Cursed.Style Header row. Default `{ attrs = "bold" }`.
---@field highlight_style? Cursed.Style Selected row. Default `{ attrs = "reverse" }`.

---@class (exact) Cursed.TabsOptions: Cursed.BlockOptions
---@field titles? (string|number)[] Tab titles, left to right.
---@field selected? integer Active tab (1-based). Default `1`.
---@field divider? string Text between tabs. Default `" │ "`.
---@field padding? integer Blank columns on each side of a title. Default `0`.
---@field style? Cursed.Style Inactive tabs.
---@field highlight_style? Cursed.Style Active tab. Default `{ attrs = "reverse" }`.

---@class (exact) Cursed.ParagraphOptions: Cursed.BlockOptions
---A string (`"\n"` starts a new line) or an array of lines.
---@field text? string|number|Cursed.Line[]
---@field wrap? boolean Wrap long lines. Default `false`.
---@field align? Cursed.Align Default `"left"`.
---@field scroll? integer Lines scrolled down, `0` or more. Default `0`.
---@field style? Cursed.Style Base style.

---Selection state kept by you: `draw_ctx.draw(list_or_table, rect, state)`.
---
---A plain table such as `{ selected = 1 }` works. The methods below exist only on
---states made with `tui.ListState.new()` or `tui.TableState.new()`.
---@class Cursed.SelectState
---@field selected? integer Selected row (1-based), or `nil`.
---@field offset? integer Rows scrolled past the top (0-based). Updated by drawing.
---@field item_count? integer Row count. Updated by drawing.
local SelectState = {}

---Selects the next row, stopping at the last. Mutates `self`.
---
---@return integer? selected New row (1-based), or `nil` if there are no rows.
function SelectState:select_next() end

---Selects the previous row, stopping at the first. Mutates `self`.
---
---@return integer? selected New row (1-based), or `nil` if there are no rows.
function SelectState:select_prev() end

---Selects the row under a mouse click. Mutates `self` only on a hit.
---
---@param rect Cursed.RectLike The rect the widget was drawn into.
---@param row integer Screen row of the click (1-based).
---@return integer? selected Clicked row index (1-based), or `nil` on a miss.
function SelectState:select_at_click(rect, row) end

---A selectable list. Created by `tui.list`, drawn by `draw_ctx.draw`.
---@class Cursed.List
---@field items Cursed.Text[] The copied rows. Replace them with `set_items`.
---
---Replaces all rows (copied) and returns `self`. `nil` empties the list.
---
---```lua
---file_list:set_items({ "one", { text = "two", style = "red" } })
---```
---@field set_items fun(self: Cursed.List, items?: Cursed.Text[]): Cursed.List

---A table of cells. Created by `tui.table`, drawn by `draw_ctx.draw`.
---@class Cursed.Table
---@field rows Cursed.Text[][] The copied rows. Replace them with `set_rows`.
---
---Replaces all body rows (copied) and returns `self`. `nil` removes them.
---
---```lua
---process_table:set_rows({ { "1", "init" }, { "42", "nvim" } })
---```
---@field set_rows fun(self: Cursed.Table, rows?: Cursed.Text[][]): Cursed.Table

---A one-row tab bar. Created by `tui.tabs`.
---@class Cursed.Tabs
---@field titles string[] The copied titles. Replace them with `set_titles`.
---@field selected integer Active tab (1-based). Assign to switch tabs.
---
---Replaces all titles (copied) and returns `self`.
---@field set_titles fun(self: Cursed.Tabs, titles?: (string|number)[]): Cursed.Tabs
---
---Selects the tab under a mouse click.
---
---- `rect`: the rect the tabs were drawn into.
---- `col`: screen column of the click (1-based).
---- Returns the clicked tab index (also stored in `selected`), or `nil`.
---@field tab_at_click fun(self: Cursed.Tabs, rect: Cursed.RectLike, col: integer): integer?

---A block of styled text. Created by `tui.paragraph`.
---@class Cursed.Paragraph
---@field scroll_y integer Lines scrolled down (0-based). Assign to scroll.
---
---Replaces the text (same forms as the `text` option) and returns `self`.
---
---```lua
---help_text:set_text("first line\nsecond line")
---```
---@field set_text fun(self: Cursed.Paragraph, text?: string|number|Cursed.Line[]): Cursed.Paragraph

---@alias Cursed.BlockOpts Cursed.BlockOptions
---@alias Cursed.ListOpts Cursed.ListOptions
---@alias Cursed.TableOpts Cursed.TableOptions
---@alias Cursed.TabsOpts Cursed.TabsOptions
---@alias Cursed.ParagraphOpts Cursed.ParagraphOptions
