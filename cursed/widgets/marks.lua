-- The marked rows of a list with multi_select: several rows that are chosen, apart from the
-- selected one that the arrow keys move. Lists made by tui.list get these methods.
local Options = require("cursed.core.options")

local floor = math.floor

local Marks = {}

-- `marks[row]` is true for a marked row. Nothing else is in the table.
local function set_mark(self, row, on)
  local marks = self._marks
  if (marks[row] == true) == on then return end
  marks[row] = on or nil
  self._mark_count = self._mark_count + (on and 1 or -1)
  self._marks_changed = true
end

local function check_row(self, row)
  if self._marks == nil then error("the list was made without multi_select = true", 3) end
  if not Options.is_finite(row) or row ~= floor(row) or row < 1 or row > #self.items then
    error("expected the number of a row, from 1 to " .. #self.items, 3)
  end
end

function Marks:is_marked(row)
  return self._marks ~= nil and self._marks[row] == true
end

function Marks:mark(row, on)
  check_row(self, row)
  set_mark(self, row, on ~= false)
  -- Only the user's changes are reported.
  self._marks_changed = false
  return self
end

function Marks:mark_all(on)
  if self._marks == nil then error("the list was made without multi_select = true", 2) end
  for row = 1, #self.items do set_mark(self, row, on ~= false) end
  self._marks_changed = false
  return self
end

function Marks:marked()
  local rows, items = {}, {}
  if self._mark_count > 0 then
    for row = 1, #self.items do
      if self._marks[row] then
        rows[#rows + 1], items[#items + 1] = row, self.items[row]
      end
    end
  end
  return rows, items
end

function Marks:marked_count() return self._mark_count end

-- Called by tui.gui after input that the list has used.
function Marks:_notify()
  if not self._marks_changed then return end
  self._marks_changed = false
  if self.marked_changed ~= nil then self.marked_changed(self, (self:marked())) end
end

-- From `anchor`, where Shift was pressed first, to `row`. What the last one marked is undone.
local function extend_to(self, row)
  local anchor, last = self._mark_anchor, self._mark_last
  for i = math.min(anchor, last), math.max(anchor, last) do set_mark(self, i, false) end
  for i = math.min(anchor, row), math.max(anchor, row) do set_mark(self, i, true) end
  self._mark_last = row
end

-- Wraps the handlers for the selected row. Space marks it, Shift marks what it passes, and
-- Ctrl+A marks all rows, or none if they all are.
function Marks.with_keys(handle_key)
  return function(self, key, mods)
    local count = #self.items
    local ctrl = type(mods) == "table" and mods.ctrl
    local shift = type(mods) == "table" and mods.shift
    local other = type(mods) == "table" and (mods.alt or mods.super)
    if ctrl and not shift and not other and (key == "a" or key == "A") then
      local on = self._mark_count < count
      for row = 1, count do set_mark(self, row, on) end
      return true
    end
    local before = self._state.selected
    if (key == " " or key == "space") and not (ctrl or other) then
      self._mark_anchor = nil
      if before == nil or before > count then return false end
      set_mark(self, before, not self:is_marked(before))
      return true
    end
    local used, activated = handle_key(self, key, mods)
    local now = self._state.selected
    if not used or not shift or activated or now == nil then
      if used then self._mark_anchor = nil end
      return used, activated
    end
    -- Also start over if the selection has been moved by something else.
    if self._mark_anchor == nil or self._mark_last ~= before then
      self._mark_anchor = before or now
      self._mark_last = self._mark_anchor
    end
    extend_to(self, now)
    return used, activated
  end
end

-- A click on the symbol in front of a row marks it. Elsewhere it selects the row.
function Marks.with_mouse(handle_mouse)
  return function(self, x, y, button)
    local used, activated = handle_mouse(self, x, y, button)
    if not used then return used, activated end
    self._mark_anchor = nil
    local state = self._state
    local from = state._mark_x
    if from == nil or x < from or x >= from + state._mark_width then return used, activated end
    set_mark(self, state.selected, not self:is_marked(state.selected))
    return true
  end
end

function Marks.attach(self)
  self._marks, self._mark_count, self._marks_changed = {}, 0, false
  return self
end

-- For new rows: the old numbers mean nothing for them.
function Marks.reset(self)
  if self._marks == nil then return end
  Marks.attach(self)
  self._mark_anchor = nil
end

return Marks
