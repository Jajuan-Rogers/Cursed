---@meta _
-- The calendar: options and handle. Dates are text such as "2027-01-31", see tui.date.

---A day: text such as `"2027-01-31"`, or a table such as `os.date("*t")` returns.
---
---Text like this can be compared and sorted: `"2027-01-31" < "2027-02-01"`.
---@alias Cursed.Date string|{year: integer, month: integer, day: integer}

---@class (exact) Cursed.CalendarOptions: Cursed.BlockOptions
---@field selected? Cursed.Date Selected day at the start. Default: none.
---@field month? string Month shown at the start, e.g. `"2027-01"`. Default: that of `selected`, or this one.
---@field min? Cursed.Date First day that can be selected.
---@field max? Cursed.Date Last day that can be selected.
---@field week_start? "monday"|"sunday" First column. Default `"monday"`.
---@field week_numbers? boolean Show the ISO numbers of the weeks. Default `false`.
---
---Days that stand out: dates, or styles by date.
---
---```lua
---marks = { "2027-01-06", ["2027-01-31"] = { fg = "red" } }
---```
---@field marks? table
---@field month_names? string[] Twelve names, for other languages.
---@field day_names? string[] Seven names from Monday on, two columns wide.
---@field style? Cursed.Style Base style.
---@field header_style? Cursed.Style Month and year. Default `{ attrs = "bold" }`.
---@field day_names_style? Cursed.Style Names of days, and week numbers. Default `{ attrs = "dim" }`.
---@field highlight_style? Cursed.Style Selected day. Default `{ attrs = "reverse" }`.
---@field today_style? Cursed.Style Today. Default `{ attrs = { "bold", "underline" } }`.
---@field outside_style? Cursed.Style Days of other months, or beyond `min` and `max`. Default `{ attrs = "dim" }`.
---@field marked_style? Cursed.Style Marked days. Default `{ fg = "yellow", attrs = "bold" }`.

---One month with a selected day. Created by `tui.calendar`, drawn by `tui.graphics.draw`.
---
---It takes 20 x 8 cells, 23 x 8 with week numbers, and two more each way with a border.
---
---- The arrow keys select a day, Page Up and Page Down go to the same day of another month, with
---  Shift of another year. Home and End are the first and last day of the month.
---- A click selects a day. The mouse wheel and the arrows at the top only show another month.
---@class Cursed.Calendar: Cursed.WidgetBase
local Calendar = {}

---Returns the selected day, as text.
---
---```lua
---local day = calendar:selected()  --> "2027-01-31"
---```
---@return string? date
function Calendar:selected() end

---Selects a day and shows its month. `nil` selects none. Does not call `changed`.
---
---A day before `min` or after `max` selects the nearest one that is allowed.
---@param date? Cursed.Date
---@return Cursed.Calendar self
function Calendar:select(date) end

---Returns the month that is shown.
---@return integer year
---@return integer month
function Calendar:month() end

---Shows a month, without selecting a day. Month `13` is January of the next year.
---@param year integer
---@param month integer
---@return Cursed.Calendar self
function Calendar:show_month(year, month) end

---Makes a day stand out.
---
---```lua
---calendar:mark("2027-01-31"):mark("2027-02-01", { fg = "red" })
---```
---@param date Cursed.Date
---@param style? Cursed.Style|boolean Default `marked_style`. `false` takes the mark away.
---@return Cursed.Calendar self
function Calendar:mark(date, style) end

---Takes all marks away.
---@return Cursed.Calendar self
function Calendar:clear_marks() end

---Moves the selection. Returns whether it used the key, and the day for Enter.
---`tui.graphics.draw` calls this for you.
---@param key string
---@param modifiers? Cursed.KeyMods
---@return boolean used
---@return string? date
function Calendar:handle_key(key, modifiers) end

---Selects the day at a screen cell. Returns whether there is one, and the day if it was selected
---already. `tui.graphics.draw` calls this for you.
---@param x integer
---@param y integer
---@param button? Cursed.MouseButton|integer
---@return boolean used
---@return string? date
function Calendar:handle_mouse(x, y, button) end

---Shows another month. `tui.graphics.draw` calls this for you.
---@param dx number
---@param dy number
---@return boolean used
function Calendar:handle_wheel(dx, dy) end

---@class Cursed.Calendar
---Set this to be told when the user selects another day.
---
---```lua
---function calendar.changed(self, date) status = tui.date.format(date, "%A, %e %B") end
---```
---@field changed? fun(self: Cursed.Calendar, date: string)
---
---Set this to be told when the user presses Enter on a day, or clicks it again.
---@field activated? fun(self: Cursed.Calendar, date: string)
