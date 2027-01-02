-- One month with a selected day. Days are counted from 1970-01-01 in here, and are text such
-- as "2027-01-31" outside.
local Common = require("cursed.widgets.common")
local Date = require("cursed.lib.date")
local Keys = require("cursed.core.keys")
local Options = require("cursed.core.options")
local posix = require("cursed.ffi.posix")

local floor = math.floor
local resolve_style = Common.resolve_style
local to_number, from_number = Date._to_number, Date._from_number

local WHERE = "tui.calendar"
local KEYS = Options.set_of("selected month min max week_start week_numbers marks month_names "
  .. "day_names style header_style day_names_style highlight_style today_style outside_style "
  .. "marked_style title border border_style")
local WEEK_STARTS = { monday = 0, sunday = 6 }
-- How often to look whether a new day has begun, in seconds.
local TODAY_INTERVAL = 30
local FIRST_DAY, LAST_DAY = to_number(1, 1, 1), to_number(9999, 12, 31)

local DAY_TEXT, WEEK_TEXT = {}, {}
for i = 1, 53 do
  DAY_TEXT[i] = string.format("%2d", i)
  WEEK_TEXT[i] = DAY_TEXT[i]
end

local Calendar = {}
Calendar.__index = Calendar

local function read_day(name, date)
  if date == nil then return nil end
  local year, month, day = Date._read(date)
  if year == nil then
    error(WHERE .. ": " .. name .. ' must be a date such as "2027-01-31"', 0)
  end
  return to_number(year, month, day)
end

local function to_text(day)
  return day and Date._to_text(from_number(day)) or nil
end

local function read_names(name, names, count, default)
  if names == nil then return default end
  if type(names) ~= "table" or #names ~= count then
    error(WHERE .. ": " .. name .. " must be an array of " .. count .. " names", 0)
  end
  local out = {}
  for i = 1, count do out[i] = Options.text(WHERE, name, names[i]) or "" end
  return out
end

-- Works out what the cells of a month show, which only changes with the month.
local function set_month(self, year, month)
  while month < 1 do year, month = year - 1, month + 12 end
  while month > 12 do year, month = year + 1, month - 12 end
  if year < 1 then year, month = 1, 1 elseif year > 9999 then year, month = 9999, 12 end
  if self._year == year and self._month == month then return end
  self._year, self._month = year, month
  local first = to_number(year, month, 1)
  self._first, self._last = first, first + Date._month_days(year, month) - 1
  -- 1970-01-01 was a Thursday.
  self._top = first - (first + 3 - self._week_start) % 7
  self._header = self._month_names[month] .. " " .. year
  self._header_width = Common.text_width(self._header)
  for i = 0, 41 do
    local _, _, day = from_number(self._top + i)
    self._texts[i] = DAY_TEXT[day]
  end
  local thursday = (3 - self._week_start) % 7
  for row = 0, 5 do
    -- The week of the Thursday, which has the same number with either start of the week.
    self._weeks[row] = WEEK_TEXT[(Date._week_of(self._top + row * 7 + thursday))]
  end
end

local function select_day(self, day)
  if day < self._min then day = self._min elseif day > self._max then day = self._max end
  self._selected = day
  local year, month = from_number(day)
  set_month(self, year, month)
end

local function set_mark(self, date, style)
  local day = read_day("marks", date)
  if style == false or style == nil then
    self._marks[day] = nil
  elseif style == true then
    self._marks[day] = self.marked_style
  else
    self._marks[day] = Options.style(WHERE, "marks", style)
  end
end

local function update_today(self)
  local now = posix.monotonic_sec() or 0
  if self._today_until ~= nil and now < self._today_until then return end
  self._today_until = now + TODAY_INTERVAL
  self._today = read_day("today", Date.today())
end

-- `make_block(where, opts)` makes the border, see WidgetsApi.block.
Calendar.new = Options.guard(function(opts, make_block)
  if type(opts) == "string" then opts = { selected = opts } end
  opts = Options.table(WHERE, opts == nil and {} or opts, KEYS)
  local week_start = opts.week_start == nil and "monday" or opts.week_start
  Options.choice(WHERE, "week_start", week_start, WEEK_STARTS)
  local short = {}
  for i = 1, 7 do short[i] = Date._WEEKDAYS[i]:sub(1, 2) end
  local self = setmetatable({
    week_numbers = Options.boolean(WHERE, "week_numbers", opts.week_numbers, false),
    style = Options.style(WHERE, "style", opts.style),
    header_style = Options.style(WHERE, "header_style", opts.header_style or { attrs = "bold" }),
    day_names_style = Options.style(WHERE, "day_names_style",
      opts.day_names_style or { attrs = "dim" }),
    highlight_style = Options.style(WHERE, "highlight_style",
      opts.highlight_style or { attrs = "reverse" }),
    today_style = Options.style(WHERE, "today_style",
      opts.today_style or { attrs = { "bold", "underline" } }),
    outside_style = Options.style(WHERE, "outside_style", opts.outside_style or { attrs = "dim" }),
    marked_style = Options.style(WHERE, "marked_style",
      opts.marked_style or { fg = "yellow", attrs = "bold" }),
    block = make_block and make_block(WHERE, opts),
    _week_start = WEEK_STARTS[week_start],
    _month_names = read_names("month_names", opts.month_names, 12, Date._MONTHS),
    _day_names = read_names("day_names", opts.day_names, 7, short),
    _min = read_day("min", opts.min) or FIRST_DAY,
    _max = read_day("max", opts.max) or LAST_DAY,
    _selected = nil,
    _marks = {},
    _texts = {},
    _weeks = {},
    _inner = { x = 0, y = 0, width = 0, height = 0 },
    -- Where the calendar was drawn last.
    _x = 0, _y = 0, _width = 0, _height = 0,
    _today = nil,
    _today_until = nil,
  }, Calendar)
  if self._min > self._max then error(WHERE .. ": min must not be after max", 0) end
  update_today(self)
  local selected = read_day("selected", opts.selected)
  if selected then
    select_day(self, selected)
  else
    local year, month = from_number(math.max(self._min, math.min(self._max, self._today)))
    set_month(self, year, month)
  end
  if opts.month ~= nil then
    local year, month = tostring(opts.month):match("^(%d%d%d%d)%-(%d%d)$")
    year, month = tonumber(year), tonumber(month)
    if not month or year < 1 or month < 1 or month > 12 then
      error(WHERE .. ': month must be text such as "2027-01"', 0)
    end
    set_month(self, year, month)
  end
  if opts.marks ~= nil then
    if type(opts.marks) ~= "table" then error(WHERE .. ": marks must be a table", 0) end
    for key, value in pairs(opts.marks) do
      if type(key) == "number" then set_mark(self, value, true) else set_mark(self, key, value) end
    end
  end
  return self
end)

function Calendar:selected() return to_text(self._selected) end

Calendar.select = Options.guard(function(self, date)
  local day = read_day("select", date)
  if day == nil then self._selected = nil else select_day(self, day) end
  return self
end)

function Calendar:month() return self._year, self._month end

Calendar.show_month = Options.guard(function(self, year, month)
  if not Options.is_finite(year) or not Options.is_finite(month)
    or math.abs(year) > 1e5 or math.abs(month) > 1e5 then
    error(WHERE .. ": show_month expects a year and a month", 0)
  end
  set_month(self, floor(year), floor(month))
  return self
end)

Calendar.mark = Options.guard(function(self, date, style)
  if date == nil then error(WHERE .. ": mark expects a date", 0) end
  if style == nil then style = true end
  set_mark(self, date, style)
  return self
end)

function Calendar:clear_marks()
  self._marks = {}
  return self
end

-- Input -----------------------------------------------------------------------------

function Calendar:_value() return self._selected end
function Calendar:_changed_value() return to_text(self._selected) end

local function move_months(self, count)
  local year, month, day = from_number(self._selected)
  month = month + count
  year, month = year + floor((month - 1) / 12), (month - 1) % 12 + 1
  if year < 1 or year > 9999 then return end
  select_day(self, to_number(year, month, math.min(day, Date._month_days(year, month))))
end

function Calendar:handle_key(key, mods)
  key = Keys.from_love(key)
  local shift = type(mods) == "table" and mods.shift
  if type(mods) == "table" and (mods.ctrl or mods.alt or mods.super) then return false end
  local selected = self._selected
  if key == "enter" then return selected ~= nil, to_text(selected) end
  local days = key == "left" and -1 or key == "right" and 1 or key == "up" and -7
    or key == "down" and 7 or nil
  local months = key == "pageup" and -1 or key == "pagedown" and 1 or nil
  if not (days or months or key == "home" or key == "end") then return false end
  if selected == nil then
    -- The first key only shows where the selection is: today, if that is in this month.
    local today = self._today
    select_day(self, today >= self._first and today <= self._last and today or self._first)
    return true
  end
  if days then
    select_day(self, selected + days)
  elseif months then
    move_months(self, shift and months * 12 or months)
  else
    local year, month = from_number(selected)
    local first = to_number(year, month, 1)
    select_day(self, key == "home" and first or first + Date._month_days(year, month) - 1)
  end
  return true
end

function Calendar:handle_mouse(x, y, button)
  button = Keys.button_name(button)
  if button ~= nil and button ~= "left" then return false end
  if not Options.is_finite(x) or not Options.is_finite(y) then return false end
  local left, row = floor(x) - self._x, floor(y) - self._y
  if left < 0 or row < 0 or left >= self._width or row >= self._height then return false end
  if row == 0 then
    -- The arrows take two columns, so that they are easier to hit.
    local step = left < 2 and -1 or left >= self._full_width - 2 and 1 or 0
    if step == 0 then return false end
    set_month(self, self._year, self._month + step)
    return true
  end
  if self.week_numbers then left = left - 3 end
  if row < 2 or left < 0 then return false end
  local column = floor(left / 3)
  if column > 6 then return false end
  local day = self._top + (row - 2) * 7 + column
  if day < self._min or day > self._max then return false end
  local before = self._selected
  select_day(self, day)
  return true, day == before and to_text(day) or nil
end

function Calendar:handle_wheel(_, dy)
  if not Options.is_finite(dy) or dy == 0 then return false end
  set_month(self, self._year, self._month + (dy > 0 and -1 or 1))
  return true
end

-- Drawing ---------------------------------------------------------------------------

local function draw_week(self, buffer, row, x, y, right, fg, bg, attrs)
  local first, last, selected, today = self._first, self._last, self._selected, self._today
  local min_day, max_day = self._min, self._max
  local marks, texts = self._marks, self._texts
  for column = 0, 6 do
    local index = row * 7 + column
    local day = self._top + index
    local day_fg, day_bg, day_attrs = fg, bg, attrs
    if day < first or day > last or day < min_day or day > max_day then
      day_fg, day_bg, day_attrs = resolve_style(self.outside_style, day_fg, day_bg, day_attrs)
    end
    local mark = marks[day]
    if mark ~= nil then day_fg, day_bg, day_attrs = resolve_style(mark, day_fg, day_bg, day_attrs) end
    if day == today then
      day_fg, day_bg, day_attrs = resolve_style(self.today_style, day_fg, day_bg, day_attrs)
    end
    if day == selected then
      day_fg, day_bg, day_attrs = resolve_style(self.highlight_style, day_fg, day_bg, day_attrs)
    end
    local at = x + column * 3
    if at <= right then
      buffer:set_string(at, y, texts[index], day_fg, day_bg, day_attrs, right - at + 1)
    end
  end
end

function Calendar:render(frame, rect)
  self._width, self._height = 0, 0
  local buffer = frame and frame.buffer
  if not buffer or type(rect) ~= "table" then return false end
  local inner = rect
  if self.block then
    self.block:render(frame, rect)
    inner = self.block:inner(rect, self._inner)
  end
  local x, y = Common.to_int(inner.x, 1), Common.to_int(inner.y, 1)
  local width, height = Common.non_negative(inner.width), Common.non_negative(inner.height)
  if width <= 0 or height <= 0 then return false end
  if self.style then Common.fill_rect(buffer, inner, self.style) end
  update_today(self)

  local indent = self.week_numbers and 3 or 0
  local full = 20 + indent
  self._x, self._y, self._full_width = x, y, full
  self._width, self._height = width < full and width or full, height < 8 and height or 8
  width, height = self._width, self._height
  local right = x + width - 1
  local fg, bg, attrs = Common.style_parts(self.style)

  local head_fg, head_bg, head_attrs = resolve_style(self.header_style, fg, bg, attrs)
  buffer:set_string(x, y, "<", head_fg, head_bg, head_attrs, width)
  if width > 4 then
    local at = x + math.max(2, floor((full - self._header_width) / 2))
    if at < right - 1 then
      buffer:set_string(at, y, self._header, head_fg, head_bg, head_attrs, right - at - 1)
    end
  end
  if width == full then buffer:set_string(right, y, ">", head_fg, head_bg, head_attrs, 1) end

  local name_fg, name_bg, name_attrs = resolve_style(self.day_names_style, fg, bg, attrs)
  if height > 1 then
    for column = 0, 6 do
      local at = x + indent + column * 3
      if at <= right then
        local room = right - at + 1
        buffer:set_string(at, y + 1, self._day_names[(column + self._week_start) % 7 + 1],
          name_fg, name_bg, name_attrs, room < 2 and room or 2)
      end
    end
  end
  for row = 0, 5 do
    if row + 2 < height then
      if indent > 0 then
        buffer:set_string(x, y + 2 + row, self._weeks[row], name_fg, name_bg, name_attrs, width)
      end
      draw_week(self, buffer, row, x + indent, y + 2 + row, right, fg, bg, attrs)
    end
  end
  return true
end

Calendar.Calendar = Calendar

return Calendar
