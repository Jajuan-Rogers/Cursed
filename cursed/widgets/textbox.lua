-- A box for typing text, with one line or many.
--
-- The text is a list of lines. Positions are a line and how many of its bytes are before the
-- cursor. What the box shows starts at `_top` (a line) and `_top_at` (the byte its first row
-- starts at), so only the lines in view are ever laid out, however long the text is.
local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local Keys = require("cursed.core.keys")
local Sanitize = require("cursed.core.sanitize")
local cell = require("cursed.core.cell")
local posix = require("cursed.ffi.posix")

local band, bxor = require("bit").band, require("bit").bxor
local byte, sub, find = string.byte, string.sub, string.find
local floor, min, max = math.floor, math.min, math.max
local concat = table.concat
local decode_utf8, char_width = cell.decode_utf8, cell.char_width
local from_love, button_name = Keys.from_love, Keys.button_name

local WHERE = "tui.textbox"
local KEYS = Options.set_of("text placeholder multiline wrap password max_length read_only "
  .. "style selection_style placeholder_style title border border_style")
local REVERSE = Options.ATTRS.reverse
local DEFAULT_PLACEHOLDER = { attrs = Options.ATTRS.dim }
local TAB_COLUMNS = 4
local MASK = "\226\128\162"
-- The most bytes of text, and of what undo keeps.
local MAX_BYTES, MAX_UNDO_BYTES, MAX_UNDO = 16777216, 33554432, 1000
local WHEEL_ROWS = 3
local DOUBLE_CLICK_SECONDS = 0.4
-- Wider than any box: what is not drawn yet does not wrap.
local UNBOUNDED = 1e9

local Textbox = {}
Textbox.__index = Textbox

-- What cut and copy put where paste finds it, for terminals without a clipboard.
local clipboard = ""

-- Glyphs ----------------------------------------------------------------------------------

-- The glyph that starts after `at` bytes of a line: how many bytes are before the next one,
-- and its columns. Marks without a width belong to the glyph before them.
local function glyph_at(text, at)
  local b = byte(text, at + 1)
  local following, columns
  if b < 0x80 then
    following, columns = at + 1, b == 9 and TAB_COLUMNS or 1
  else
    local cp, next_i = decode_utf8(text, at + 1)
    following, columns = next_i - 1, char_width(cp)
    if columns < 1 then columns = 1 end
  end
  local size = #text
  while following < size do
    local lead = byte(text, following + 1)
    -- The first mark is U+0300.
    if lead < 0xCC then break end
    local cp, next_i = decode_utf8(text, following + 1)
    if char_width(cp) ~= 0 then break end
    following = next_i - 1
  end
  return following, columns
end

local function glyph_before(text, at)
  while at > 0 do
    at = at - 1
    local b = byte(text, at + 1)
    if b < 0x80 then return at end
    if b >= 0xC0 and (at == 0 or b < 0xCC or char_width((decode_utf8(text, at + 1))) ~= 0) then
      return at
    end
  end
  return 0
end

-- The columns of the bytes from `first` up to `last`.
local function columns_between(text, first, last)
  local total = 0
  while first < last do
    local following, columns = glyph_at(text, first)
    first, total = following, total + columns
  end
  return total
end

local function count_glyphs(text, first, last)
  local count = 0
  while first < last do first, count = glyph_at(text, first), count + 1 end
  return count
end

-- The position in a row that is closest to a column. Stops before `last`.
local function at_column(text, first, last, column)
  local total = 0
  while first < last do
    local following, columns = glyph_at(text, first)
    if total + columns > column then
      if (column - total) * 2 >= columns then return following end
      return first
    end
    first, total = following, total + columns
  end
  return first
end

local SPACE, WORD, OTHER = 0, 1, 2
local function class_at(text, at)
  local b = byte(text, at + 1)
  if b == 32 or b == 9 then return SPACE end
  if b >= 0x80 or b == 95 or (b >= 48 and b <= 57) or (b >= 65 and b <= 90)
    or (b >= 97 and b <= 122) then
    return WORD
  end
  return OTHER
end

local function word_after(text, at)
  local size = #text
  while at < size and class_at(text, at) == SPACE do at = at + 1 end
  if at >= size then return size end
  local class = class_at(text, at)
  while at < size and class_at(text, at) == class do at = at + 1 end
  return at
end

local function word_before(text, at)
  while at > 0 and class_at(text, at - 1) == SPACE do at = at - 1 end
  if at == 0 then return 0 end
  local class = class_at(text, at - 1)
  while at > 0 and class_at(text, at - 1) == class do at = at - 1 end
  return at
end

-- Rows ------------------------------------------------------------------------------------

-- Where the row that starts at `first` ends, which is where the next row starts, or nil if
-- it is the last one of its line. Breaks after spaces, or within a word that is too long.
local function row_end(text, first, width)
  local size, total, at = #text, 0, first
  if size - first <= width and not find(text, "[\9\128-\255]", first + 1) then return nil end
  local after_space = nil
  while at < size do
    local following, columns = glyph_at(text, at)
    if total + columns > width and at > first then
      -- Spaces may stick out, so that the next row starts with a word.
      if byte(text, at + 1) == 32 then
        return following < size and following or nil
      end
      return after_space or at
    end
    if byte(text, at + 1) == 32 then after_space = following end
    at, total = following, total + columns
  end
  return nil
end

-- The row of a line that contains `at`.
local function row_start(self, text, at)
  if not self._wrap then return 0 end
  local first, width = 0, self._row_width
  while true do
    local following = row_end(text, first, width)
    if following == nil or following > at then return first end
    first = following
  end
end

-- The next row, or nil at the end of the text.
local function next_row(self, line, first)
  local lines = self._lines
  local following = self._wrap and row_end(lines[line], first, self._row_width) or nil
  if following then return line, following end
  if line < #lines then return line + 1, 0 end
  return nil
end

local function previous_row(self, line, first)
  if first > 0 then return line, row_start(self, self._lines[line], first - 1) end
  if line == 1 then return nil end
  local text = self._lines[line - 1]
  return line - 1, row_start(self, text, #text)
end

-- Selection -------------------------------------------------------------------------------

-- The ends of the selection in the order of the text, or nil.
local function selected_range(self)
  local line, at = self._anchor_line, self._anchor_at
  if line == nil or (line == self._line and at == self._at) then return nil end
  if line < self._line or (line == self._line and at < self._at) then
    return line, at, self._line, self._at
  end
  return self._line, self._at, line, at
end

local function text_between(self, line1, at1, line2, at2)
  local lines = self._lines
  if line1 == line2 then return sub(lines[line1], at1 + 1, at2) end
  local parts = { sub(lines[line1], at1 + 1) }
  for i = line1 + 1, line2 - 1 do parts[#parts + 1] = lines[i] end
  parts[#parts + 1] = sub(lines[line2], 1, at2)
  return concat(parts, "\n")
end

-- Moves the cursor. With `extend` the selection grows, else it ends.
local function move_to(self, line, at, extend)
  if extend then
    if self._anchor_line == nil then
      self._anchor_line, self._anchor_at = self._line, self._at
    end
  else
    self._anchor_line = nil
  end
  self._line, self._at = line, at
  self._goal, self._follow, self._typing = nil, true, false
end

-- Editing ---------------------------------------------------------------------------------

local function count_characters(text)
  local _, continued = text:gsub("[\128-\191]", "")
  return #text - continued
end

-- Replaces a range of the text. Returns what was there, and the end of what is there now.
local function splice(self, line1, at1, line2, at2, text)
  local lines = self._lines
  local removed = text_between(self, line1, at1, line2, at2)
  local head, tail = sub(lines[line1], 1, at1), sub(lines[line2], at2 + 1)
  local end_line, end_at
  local break_at = find(text, "\n", 1, true)
  if line1 == line2 and not break_at then
    lines[line1] = head .. text .. tail
    end_line, end_at = line1, at1 + #text
  else
    local added, from = {}, 1
    while break_at do
      added[#added + 1] = sub(text, from, break_at - 1)
      from = break_at + 1
      break_at = find(text, "\n", from, true)
    end
    added[#added + 1] = sub(text, from)
    local count, old = #lines, line2 - line1 + 1
    local shift = #added - old
    end_line, end_at = line1 + #added - 1, #added[#added]
    if #added == 1 then end_at = end_at + at1 end
    added[1] = head .. added[1]
    added[#added] = added[#added] .. tail
    if shift > 0 then
      for i = count, line2 + 1, -1 do lines[i + shift] = lines[i] end
    elseif shift < 0 then
      for i = line2 + 1, count do lines[i + shift] = lines[i] end
      for i = count, count + shift + 1, -1 do lines[i] = nil end
    end
    for i = 1, #added do lines[line1 + i - 1] = added[i] end
  end
  self._bytes = self._bytes + #text - #removed
  self._length = self._length + count_characters(text) - count_characters(removed)
  self._version = self._version + 1
  -- What the box shows may be gone.
  if self._top > line1 then
    self._top, self._top_at = min(self._top, #lines), 0
  elseif self._top == line1 then
    self._top_at = row_start(self, lines[line1], min(self._top_at, #lines[line1]))
  end
  return removed, end_line, end_at
end

local function forget_undo(self)
  self._undo, self._redo, self._undo_bytes = {}, {}, 0
end

-- Replaces a range as a step that can be undone. `typing` joins it to the step before.
local function edit(self, line1, at1, line2, at2, text, typing)
  local before_line, before_at = self._line, self._at
  local anchor_line, anchor_at = self._anchor_line, self._anchor_at
  local removed, line, at = splice(self, line1, at1, line2, at2, text)
  local undo = self._undo
  local last = undo[#undo]
  if typing and self._typing and last and removed == "" and last.end_line == line1
    and last.end_at == at1 then
    last.text, last.end_line, last.end_at = last.text .. text, line, at
    self._undo_bytes = self._undo_bytes + #text
  elseif removed ~= "" or text ~= "" then
    undo[#undo + 1] = { line = line1, at = at1, removed = removed, text = text,
      end_line = line, end_at = at, before_line = before_line, before_at = before_at,
      anchor_line = anchor_line, anchor_at = anchor_at }
    self._undo_bytes = self._undo_bytes + #removed + #text
    while #undo > 1 and (#undo > MAX_UNDO or self._undo_bytes > MAX_UNDO_BYTES) do
      local oldest = table.remove(undo, 1)
      self._undo_bytes = self._undo_bytes - #oldest.removed - #oldest.text
    end
  end
  self._redo = {}
  move_to(self, line, at)
  self._typing = typing == true
end

-- Text as the box can hold it.
local function clean(self, text)
  if type(text) ~= "string" and type(text) ~= "number" then
    error(WHERE .. ": expected text, got " .. type(text), 0)
  end
  text = tostring(text)
  text = Sanitize.text((text:gsub("\r\n?", "\n")), true)
  if not self._multiline then text = text:gsub("\n", " ") end
  return text
end

-- As much of the text as there is room for.
local function fitting(self, text, freed_bytes, freed_length)
  local room = MAX_BYTES - self._bytes + freed_bytes
  if #text > room then
    while room > 0 and band(byte(text, room + 1), 0xC0) == 0x80 do room = room - 1 end
    text = sub(text, 1, room)
  end
  if self._max_length == nil then return text end
  local characters = self._max_length - self._length + freed_length
  if characters <= 0 then return "" end
  if #text <= characters or count_characters(text) <= characters then return text end
  local at = 0
  for _ = 1, characters do
    local _, next_i = decode_utf8(text, at + 1)
    at = next_i - 1
  end
  return sub(text, 1, at)
end

-- Puts text in place of the selection. Returns false if nothing changed.
local function replace_selection(self, text, typing)
  local line1, at1, line2, at2 = selected_range(self)
  local freed = ""
  if line1 then
    freed, typing = text_between(self, line1, at1, line2, at2), false
  else
    line1, at1, line2, at2 = self._line, self._at, self._line, self._at
  end
  text = fitting(self, text, #freed, count_characters(freed))
  if text == "" and freed == "" then return false end
  edit(self, line1, at1, line2, at2, text, typing)
  return true
end

-- Deletes the selection, or else up to the given position.
local function delete_to(self, line, at)
  if selected_range(self) then return replace_selection(self, "") end
  if line == self._line and at == self._at then return end
  if line < self._line or (line == self._line and at < self._at) then
    edit(self, line, at, self._line, self._at, "")
  else
    edit(self, self._line, self._at, line, at, "")
  end
end

-- Movement ----------------------------------------------------------------------------------

local function one_left(self)
  if self._at > 0 then return self._line, glyph_before(self._lines[self._line], self._at) end
  if self._line > 1 then return self._line - 1, #self._lines[self._line - 1] end
  return 1, 0
end

local function one_right(self)
  local text = self._lines[self._line]
  if self._at < #text then return self._line, (glyph_at(text, self._at)) end
  if self._line < #self._lines then return self._line + 1, 0 end
  return self._line, self._at
end

local function word_left(self)
  if self._at == 0 then return one_left(self) end
  if self._password then return self._line, 0 end
  return self._line, word_before(self._lines[self._line], self._at)
end

local function word_right(self)
  local text = self._lines[self._line]
  if self._at == #text then return one_right(self) end
  if self._password then return self._line, #text end
  return self._line, word_after(text, self._at)
end

-- Up or down by rows on the screen, and back to the same column after a shorter row.
local function move_rows(self, rows, extend)
  local line, at = self._line, self._at
  local text = self._lines[line]
  local first = row_start(self, text, at)
  local goal = self._goal or columns_between(text, first, at)
  for _ = 1, math.abs(rows) do
    local next_line, next_first
    if rows < 0 then next_line, next_first = previous_row(self, line, first)
    else next_line, next_first = next_row(self, line, first) end
    if next_line == nil then
      -- From the first row to its start, and from the last one to its end.
      move_to(self, line, rows < 0 and first or #self._lines[line], extend)
      return
    end
    line, first = next_line, next_first
  end
  text = self._lines[line]
  local last = self._wrap and row_end(text, first, self._row_width) or nil
  -- The end of a wrapped row is the start of the next one.
  local column_at = at_column(text, first, last or #text, goal)
  if last and column_at >= last then column_at = glyph_before(text, last) end
  move_to(self, line, column_at, extend)
  self._goal = goal
end

-- Undo --------------------------------------------------------------------------------------

-- Takes back the last change. Returns `false` if there is none.
function Textbox:undo()
  local undo = self._undo
  local step = undo[#undo]
  if step == nil then return false end
  undo[#undo] = nil
  self._undo_bytes = self._undo_bytes - #step.removed - #step.text
  splice(self, step.line, step.at, step.end_line, step.end_at, step.removed)
  move_to(self, step.before_line, step.before_at)
  self._anchor_line, self._anchor_at = step.anchor_line, step.anchor_at
  self._redo[#self._redo + 1] = step
  return true
end

-- Makes the change again that `undo` took back. Returns `false` if there is none.
function Textbox:redo()
  local step = self._redo[#self._redo]
  if step == nil then return false end
  self._redo[#self._redo] = nil
  local end_line, end_at = step.line, step.at
  for piece in step.removed:gmatch("\n") do end_line = end_line + #piece end
  if end_line == step.line then end_at = step.at + #step.removed
  else end_at = #step.removed:match("[^\n]*$") end
  local _, line, at = splice(self, step.line, step.at, end_line, end_at, step.text)
  move_to(self, line, at)
  self._undo[#self._undo + 1] = step
  self._undo_bytes = self._undo_bytes + #step.removed + #step.text
  return true
end

-- Clipboard ---------------------------------------------------------------------------------

-- Copies the selected text to the clipboard. Returns `false` if nothing is selected.
--
-- The terminal puts it on the clipboard of the computer if it allows programs to do that.
-- A password is never copied.
function Textbox:copy()
  if self._password or not selected_range(self) then return false end
  clipboard = text_between(self, selected_range(self))
  local session = require("cursed.session").current()
  if session then session:set_clipboard(clipboard) end
  return true
end

-- Copies the selected text and deletes it. Returns `false` if nothing is selected.
function Textbox:cut()
  if self._read_only or not self:copy() then return false end
  return replace_selection(self, "")
end

-- Keys --------------------------------------------------------------------------------------

local function moves(target)
  return function(self, extend)
    local line, at = target(self)
    move_to(self, line, at, extend)
  end
end

local function deletes(target)
  return function(self) delete_to(self, target(self)) end
end

local function text_start() return 1, 0 end
local function text_end(self) return #self._lines, #self._lines[#self._lines] end
local function line_start(self)
  local first = row_start(self, self._lines[self._line], self._at)
  return self._line, first
end
local function line_end(self)
  local text = self._lines[self._line]
  if not self._wrap then return self._line, #text end
  local last = row_end(text, row_start(self, text, self._at), self._row_width)
  return self._line, last and glyph_before(text, last) or #text
end

-- Without the selection, left and right go to its ends.
local function to_side(step, side)
  return function(self, extend)
    local line1, at1, line2, at2 = selected_range(self)
    if line1 and not extend then
      if side < 0 then return move_to(self, line1, at1) end
      return move_to(self, line2, at2)
    end
    local line, at = step(self)
    move_to(self, line, at, extend)
  end
end

local function page(self) return max(self._rows - 1, 1) end

local MOVES = {
  left = to_side(one_left, -1),
  right = to_side(one_right, 1),
  up = function(self, extend) move_rows(self, -1, extend) end,
  down = function(self, extend) move_rows(self, 1, extend) end,
  pageup = function(self, extend) move_rows(self, -page(self), extend) end,
  pagedown = function(self, extend) move_rows(self, page(self), extend) end,
  home = moves(line_start),
  ["end"] = moves(line_end),
}
local ONLY_MULTILINE = { up = true, down = true, pageup = true, pagedown = true }

local WORD_MOVES = {
  left = moves(word_left), right = moves(word_right),
  home = moves(text_start), ["end"] = moves(text_end),
}

local EDITS = { backspace = deletes(one_left), delete = deletes(one_right) }
local WORD_EDITS = { backspace = deletes(word_left), delete = deletes(word_right) }

local CTRL_MOVES = {
  a = function(self) self:select_all() end,
  e = moves(line_end),
  c = function(self) self:copy() end,
}

local CTRL_EDITS = {
  w = WORD_EDITS.backspace,
  -- Some terminals send this for Ctrl+Backspace.
  h = WORD_EDITS.backspace,
  u = deletes(function(self) return self._line, 0 end),
  k = deletes(function(self) return self._line, #self._lines[self._line] end),
  x = function(self) self:cut() end,
  v = function(self) self:handle_paste(clipboard) end,
  z = function(self) self:undo() end,
  y = function(self) self:redo() end,
}

-- Takes the arguments of keypressed. Returns false for keys that are not used, and then
-- whether Enter was pressed to finish.
function Textbox:handle_key(key, mods)
  key = from_love(key)
  if type(key) ~= "string" or key == "" then return false end
  local ctrl, alt, shift, super = false, false, false, false
  if type(mods) == "table" then
    ctrl, alt, shift, super = mods.ctrl, mods.alt, mods.shift, mods.super
  end
  if super then return false end
  self._follow = true

  if key == "enter" then
    if not self._multiline or ctrl or alt then return true, true end
    if self._read_only then return false end
    replace_selection(self, "\n")
    return true
  end
  local move
  if ctrl or alt then move = WORD_MOVES[key]
  elseif self._multiline or not ONLY_MULTILINE[key] then move = MOVES[key] end
  if move == nil and ctrl and not alt then move = CTRL_MOVES[key] end
  if move then
    move(self, shift)
    return true
  end

  local change
  if ctrl or alt then change = WORD_EDITS[key] else change = EDITS[key] end
  if change == nil and ctrl and not alt then
    if shift and (key == "z" or key == "Z") then
      change = CTRL_EDITS.y
    else
      change = CTRL_EDITS[key]
    end
  end
  if change then
    if not self._read_only then change(self) end
    return true
  end
  if ctrl or alt then return false end

  -- Names of keys are longer than any character.
  local cp, next_i = decode_utf8(key, 1)
  if next_i ~= #key + 1 or cp < 32 or (cp >= 0x7F and cp < 0xA0)
    or (cp == 0xFFFD and #key ~= 3) then
    return false
  end
  if not self._read_only then
    -- A new word can be undone by itself.
    if key == " " then self._typing = false end
    replace_selection(self, key, true)
  end
  return true
end

-- Returns false if the box is read only.
function Textbox:handle_paste(text)
  if type(text) ~= "string" or self._read_only then return false end
  replace_selection(self, clean(self, text))
  return true
end

-- Mouse -------------------------------------------------------------------------------------

local function position_at(self, x, y)
  local rows = self._shown_rows
  if rows == 0 then return 1, 0 end
  local row = max(1, min(floor(y) - self._y + 1, rows))
  local line, first, last = self._row_line[row], self._row_first[row], self._row_last[row]
  local text = self._lines[line]
  if text == nil then return text_end(self) end
  last = min(last, #text)
  local column = floor(x) - self._x + self._left
  if self._password then
    local at = min(first, #text)
    for _ = 1, column do
      if at >= last then break end
      at = glyph_at(text, at)
    end
    return line, at
  end
  local at = at_column(text, min(first, #text), last, max(column, 0))
  -- Behind a wrapped row is the start of the next one.
  if at == last and last < #text and at > first then at = glyph_before(text, last) end
  return line, at
end

function Textbox:handle_mouse(x, y, button)
  if button_name(button) ~= "left" then return false end
  if not (Options.is_finite(x) and Options.is_finite(y)) then return false end
  local line, at = position_at(self, x, y)
  local now = posix.monotonic_sec() or 0
  local again = self._click_time and now - self._click_time < DOUBLE_CLICK_SECONDS
    and self._click_x == x and self._click_y == y
  self._clicks = again and self._clicks % 3 + 1 or 1
  self._click_time, self._click_x, self._click_y = now, x, y
  move_to(self, line, at)
  local text = self._lines[line]
  if self._clicks == 2 and not self._password then
    local first, last = at, at
    if at < #text then
      local class = class_at(text, at)
      while first > 0 and class_at(text, first - 1) == class do first = first - 1 end
      while last < #text and class_at(text, last) == class do last = last + 1 end
    end
    self._anchor_line, self._anchor_at, self._at = line, first, last
  elseif self._clicks > 1 then
    self._anchor_line, self._anchor_at, self._at = line, 0, #text
  end
  return true
end

-- Selects from where the button went down. Above or below the box, the text scrolls.
function Textbox:handle_drag(x, y)
  if not (Options.is_finite(x) and Options.is_finite(y)) then return false end
  if self._multiline and y < self._y then move_rows(self, -1, true)
  elseif self._multiline and y >= self._y + self._rows then move_rows(self, 1, true)
  else
    local line, at = position_at(self, x, y)
    move_to(self, line, at, true)
  end
  return true
end

function Textbox:handle_wheel(_, dy)
  if not self._multiline or not Options.is_finite(dy) or dy == 0 then return false end
  local line, first = self._top, self._top_at
  local moved = false
  for _ = 1, WHEEL_ROWS do
    local next_line, next_first
    if dy > 0 then
      next_line, next_first = previous_row(self, line, first)
    else
      -- Stops when the last row is at the bottom.
      local last_line, last_first = line, first
      for _ = 1, self._rows do
        last_line, last_first = next_row(self, last_line, last_first)
        if last_line == nil then break end
      end
      if last_line then next_line, next_first = next_row(self, line, first) end
    end
    if next_line == nil then break end
    line, first, moved = next_line, next_first, true
  end
  self._top, self._top_at = line, first
  if moved then self._follow = false end
  return moved
end

function Textbox:_value() return self._version end
function Textbox:_changed_value() return self:text() end

-- Public state ------------------------------------------------------------------------------

function Textbox:text() return concat(self._lines, "\n") end

Textbox.set_text = Options.guard(function(self, text)
  text = clean(self, text == nil and "" or text)
  self._lines, self._bytes, self._length = { "" }, 0, 0
  self._top, self._top_at, self._left = 1, 0, 0
  self._line, self._at, self._anchor_line = 1, 0, nil
  local _, line, at = splice(self, 1, 0, 1, 0, fitting(self, text, 0, 0))
  move_to(self, line, at)
  forget_undo(self)
  return self
end)

Textbox.insert = Options.guard(function(self, text)
  replace_selection(self, clean(self, text))
  return self
end)

function Textbox:clear() return self:set_text("") end

function Textbox:selected_text()
  local line1, at1, line2, at2 = selected_range(self)
  if line1 == nil then return nil end
  return text_between(self, line1, at1, line2, at2)
end

function Textbox:select_all()
  local line, at = text_end(self)
  self._anchor_line, self._anchor_at = 1, 0
  self._line, self._at = line, at
  self._goal, self._typing = nil, false
  return self
end

function Textbox:cursor()
  local before = sub(self._lines[self._line], 1, self._at)
  return self._line, count_characters(before) + 1
end

Textbox.set_cursor = Options.guard(function(self, line, column)
  Options.number(WHERE, "line", line)
  Options.number(WHERE, "column", column)
  line = max(1, min(floor(line or 1), #self._lines))
  local text, at = self._lines[line], 0
  for _ = 2, min(column or 1, #text + 1) do
    if at >= #text then break end
    local _, next_i = decode_utf8(text, at + 1)
    at = next_i - 1
  end
  -- Not within a glyph that has marks.
  if at > 0 and at < #text then at = glyph_at(text, glyph_before(text, at)) end
  move_to(self, line, at)
  return self
end)

function Textbox:length() return self._length end
function Textbox:line_count() return #self._lines end
function Textbox:is_focused() return self._focused end
function Textbox:is_read_only() return self._read_only end

function Textbox:set_focused(focused)
  self._focused = focused and true or false
  return self
end

Textbox.set_read_only = Options.guard(function(self, read_only)
  self._read_only = Options.boolean(WHERE, "read_only", read_only, true)
  return self
end)

Textbox.set_placeholder = Options.guard(function(self, text)
  self._placeholder = Options.text(WHERE, "placeholder", text)
  return self
end)

-- `make_block` makes the border from the options.
Textbox.new = Options.guard(function(opts, make_block)
  if type(opts) == "string" then opts = { text = opts } elseif opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  local max_length = Options.number(WHERE, "max_length", opts.max_length, 0)
  local multiline = Options.boolean(WHERE, "multiline", opts.multiline, false)
  local password = Options.boolean(WHERE, "password", opts.password, false)
  if multiline and password then error(WHERE .. ": a password has only one line", 0) end
  local self = setmetatable({
    _multiline = multiline,
    _wrap = multiline and Options.boolean(WHERE, "wrap", opts.wrap, true),
    _password = password,
    _max_length = max_length and floor(max_length),
    _read_only = Options.boolean(WHERE, "read_only", opts.read_only, false),
    _placeholder = Options.text(WHERE, "placeholder", opts.placeholder),
    _style = Options.style(WHERE, "style", opts.style),
    _selection_style = Options.style(WHERE, "selection_style", opts.selection_style),
    _placeholder_style = Options.style(WHERE, "placeholder_style", opts.placeholder_style)
      or DEFAULT_PLACEHOLDER,
    _block = make_block and make_block(WHERE, opts) or nil,
    _inner = { x = 0, y = 0, width = 0, height = 0 },
    _focused = false,
    _lines = { "" }, _bytes = 0, _length = 0, _version = 0,
    _line = 1, _at = 0,
    -- The other end of the selection, or nil.
    _anchor_line = nil, _anchor_at = 0,
    -- The column that up and down aim for.
    _goal = nil,
    -- Whether the next character belongs to the same step of undo.
    _typing = false,
    _top = 1, _top_at = 0, _left = 0,
    -- Whether the cursor has to be in view. Not after scrolling with the wheel.
    _follow = true,
    _row_width = UNBOUNDED, _rows = 1,
    -- What was drawn last, for the mouse.
    _x = 1, _y = 1, _shown_rows = 0,
    _row_line = {}, _row_first = {}, _row_last = {}, _row_final = {},
    _row_text = {}, _drawn_width = 0,
    _clicks = 0,
  }, Textbox)
  forget_undo(self)
  if opts.text ~= nil then self:set_text(opts.text) end
  return self
end)

-- Drawing -----------------------------------------------------------------------------------

-- Scrolls so that the cursor is in view.
local function follow_cursor(self, width, height)
  local line, at = self._line, self._at
  local text = self._lines[line]
  if not self._wrap then
    local column = self._password and count_glyphs(text, 0, at)
      or columns_between(text, 0, at)
    local cursor_width = 1
    if at < #text and not self._password then
      local _, columns = glyph_at(text, at)
      cursor_width = columns
    end
    if self._left < column + cursor_width - width then
      self._left = column + cursor_width - width
    end
    if self._left > column then self._left = column end
    if self._top > line then self._top = line end
    if self._top < line - height + 1 then self._top = line - height + 1 end
    return
  end
  local first = row_start(self, text, at)
  if line < self._top or (line == self._top and first < self._top_at) then
    self._top, self._top_at = line, first
    return
  end
  -- Up from the cursor, until the top of the box or as many rows as it has.
  local top, top_at = line, first
  for _ = 2, height do
    if top == self._top and top_at <= self._top_at then return end
    local previous, previous_at = previous_row(self, top, top_at)
    if previous == nil then break end
    top, top_at = previous, previous_at
  end
  if top > self._top or (top == self._top and top_at > self._top_at) then
    self._top, self._top_at = top, top_at
  end
end

-- Draws the glyphs of a row and blanks behind them. One loop for both, so that it does not
-- end early in short rows, see has_control_or_c1 in buffer.lua.
local function draw_row(self, buffer, x, y, width, text, first, last, from, to, fg, bg, attrs,
  sel_fg, sel_bg, sel_attrs)
  local at, column, password = first, -self._left, self._password
  -- A selection that goes on in the next line includes the end of this one.
  while column < width do
    local following, columns = at + 1, 1
    local has_glyph = at < last
    if has_glyph then following, columns = glyph_at(text, at) end
    if password then columns = 1 end
    if column + columns > 0 then
      local cfg, cbg, cattrs = fg, bg, attrs
      if at >= from and at < to then cfg, cbg, cattrs = sel_fg, sel_bg, sel_attrs end
      if not has_glyph or columns > 2 or column < 0 or column + columns > width then
        -- A tab, half a glyph or nothing.
        local right = column + columns
        buffer:fill_word(x + max(column, 0), y, x + min(right, width) - 1, y, cfg, cbg, cattrs, 32, 1)
      elseif password then
        buffer:_set_cell_source(x + column, y, MASK, 1, 3, cfg, cbg, cattrs, 1)
      else
        buffer:_set_cell_source(x + column, y, text, at + 1, following - at, cfg, cbg, cattrs,
          columns)
      end
    end
    at, column = following, column + columns
  end
end

local function draw_cursor(self, buffer, x, y, width, height)
  for row = 1, self._shown_rows do
    local first = self._row_first[row]
    if self._row_line[row] == self._line and self._at >= first
      and (self._at < self._row_last[row] or self._row_final[row]) then
      local text = self._lines[self._line]
      local column = self._password and count_glyphs(text, first, self._at)
        or columns_between(text, first, self._at)
      column = column - self._left
      -- Spaces at the end of a row may stick out.
      if self._wrap and column >= width then column = width - 1 end
      if column < 0 or column >= width or row > height then return end
      local u32, stride = buffer._u32, cell.CELL_SIZE / 4
      local at = ((y + row - 2) * buffer.width + x + column - 1) * stride + 2
      u32[at] = bxor(u32[at], REVERSE * 65536) % 4294967296
      return
    end
  end
end

function Textbox:render(frame, rect)
  if type(rect) ~= "table" then return false end
  local buffer, inner = frame.buffer, rect
  if self._block then
    self._block:render(frame, rect)
    inner = self._block:inner(rect, self._inner)
  end
  local x, y, width, height = Common.clip_rect(inner, buffer)
  self._shown_rows = 0
  if width <= 0 or height <= 0 then return false end
  if not self._multiline then height = 1 end

  local lines = self._lines
  -- The last column is for the cursor behind a full row.
  local row_width = self._wrap and max(width - 1, 1) or UNBOUNDED
  if row_width ~= self._row_width then
    self._row_width = row_width
    self._top_at = row_start(self, lines[self._top], self._top_at)
  end
  if width ~= self._width or height ~= self._rows then self._follow = true end
  self._x, self._y, self._width, self._rows = x, y, width, height
  if self._follow then
    follow_cursor(self, width, height)
    self._follow = false
  end

  local fg, bg, attrs = Common.style_parts(self._style)
  local sel_fg, sel_bg, sel_attrs = fg, bg, bxor(attrs, REVERSE)
  if self._selection_style then
    sel_fg, sel_bg, sel_attrs = Common.resolve_style(self._selection_style, fg, bg, attrs)
  end
  local line1, at1, line2, at2 = selected_range(self)
  local line, first = self._top, self._top_at
  local row_line, row_first, row_last = self._row_line, self._row_first, self._row_last
  local row_final, row_text, row_of_width = self._row_final, self._row_text, self._drawn_width
  self._drawn_width = row_width
  for row = 1, height do
    if line == nil then
      buffer:fill(x, y + row - 1, x + width - 1, y + row - 1, fg, bg, attrs)
    else
      local text = lines[line]
      local following = nil
      if self._wrap then
        -- Most rows are the same as in the frame before.
        if row_text[row] == text and row_first[row] == first and row_of_width == row_width then
          following = not row_final[row] and row_last[row] or nil
        else
          following = row_end(text, first, row_width)
        end
      end
      row_text[row] = text
      local last = following or #text
      row_line[row], row_first[row], row_last[row] = line, first, last
      row_final[row] = following == nil
      self._shown_rows = row
      local from, to = -1, -1
      if line1 and line >= line1 and line <= line2 then
        from = line == line1 and at1 or 0
        to = line == line2 and at2 or (following and last or last + 1)
      end
      draw_row(self, buffer, x, y + row - 1, width, text, first, last, from, to, fg, bg, attrs,
        sel_fg, sel_bg, sel_attrs)
      if following then first = following
      elseif line < #lines then line, first = line + 1, 0
      else line = nil end
    end
  end

  if self._bytes == 0 and #lines == 1 and self._placeholder then
    local pfg, pbg, pattrs = Common.resolve_style(self._placeholder_style, fg, bg, attrs)
    buffer:set_string(x, y, self._placeholder, pfg, pbg, pattrs, width)
  end
  if self._focused then draw_cursor(self, buffer, x, y, width, height) end
  return true
end

return Textbox
