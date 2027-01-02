---Calendar dates as text: `"2027-01-31"`.
---
---Such dates can be compared with `<` and `==`, sorted, and used as keys of a table.
---Where a function takes a date, a table with `year`, `month` and `day` works as well, such
---as that of `os.date("*t")`.
---@class Cursed.DateModule
local Date = {}

local app_error = require("cursed.core.app_error")

local floor = math.floor

local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August",
  "September", "October", "November", "December" }
local WEEKDAYS = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }
local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
Date._MONTHS, Date._WEEKDAYS = MONTHS, WEEKDAYS

local function is_integer(value) return type(value) == "number" and value == floor(value) end

local function is_leap(year) return year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0) end

local function month_days(year, month)
  return month == 2 and is_leap(year) and 29 or MONTH_DAYS[month]
end
Date._month_days = month_days

-- Days since 1970-01-01, in the Gregorian calendar.
local function to_number(year, month, day)
  if month <= 2 then year = year - 1 end
  local era = floor(year / 400)
  local of_era = year - era * 400
  local of_year = floor((153 * (month + (month > 2 and -3 or 9)) + 2) / 5) + day - 1
  return era * 146097 + of_era * 365 + floor(of_era / 4) - floor(of_era / 100) + of_year - 719468
end
Date._to_number = to_number

local function from_number(number)
  number = number + 719468
  local era = floor(number / 146097)
  local of_era = number - era * 146097
  local year = floor((of_era - floor(of_era / 1460) + floor(of_era / 36524)
    - floor(of_era / 146096)) / 365)
  local of_year = of_era - (365 * year + floor(year / 4) - floor(year / 100))
  local shifted = floor((5 * of_year + 2) / 153)
  local day = of_year - floor((153 * shifted + 2) / 5) + 1
  local month = shifted + (shifted < 10 and 3 or -9)
  return year + era * 400 + (month <= 2 and 1 or 0), month, day
end
Date._from_number = from_number

local function to_text(year, month, day)
  return string.format("%04d-%02d-%02d", year, month, day)
end
Date._to_text = to_text

local function read(date)
  local year, month, day
  if type(date) == "string" then
    year, month, day = date:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    year, month, day = tonumber(year), tonumber(month), tonumber(day)
  elseif type(date) == "table" then
    year, month, day = date.year, date.month, date.day
  end
  if not (is_integer(year) and is_integer(month) and is_integer(day)) or year < 1 or year > 9999
    or month < 1 or month > 12 or day < 1 or day > month_days(year, month) then
    return nil
  end
  return year, month, day
end
Date._read = read

local function check(name, date)
  local year, month, day = read(date)
  if year == nil then
    app_error("tui.date." .. name .. ': expected a date such as "2027-01-31", got '
      .. (type(date) == "string" and string.format("%q", date) or type(date)))
  end
  return year, month, day
end

local function checked_text(name, number)
  local year, month, day = from_number(number)
  if not (year >= 1 and year <= 9999) then
    app_error("tui.date." .. name .. ": the year must be from 1 to 9999")
  end
  return to_text(year, month, day)
end

---Returns today's date, in the time zone of the computer.
---@return string date
---@nodiscard
function Date.today()
  local now = os.date("*t")
  return to_text(now.year, now.month, now.day)
end

---Returns the parts of a date, or `nil` if there is no such date.
---
---```lua
---local year, month, day = tui.date.parse("2027-01-31")
---if not tui.date.parse(input) then status = "not a date" end
---```
---@param date any
---@return integer? year
---@return integer? month
---@return integer? day
---@nodiscard
function Date.parse(date) return read(date) end

---Makes a date from numbers. Months and days that are too large or small carry over.
---
---```lua
---tui.date.make(2027, 1, 31)  --> "2027-01-31"
---tui.date.make(2027, 3, 0)   --> "2027-02-28", the day before March 1
---```
---@param year integer
---@param month integer
---@param day integer
---@return string date
---@nodiscard
function Date.make(year, month, day)
  if not (is_integer(year) and is_integer(month) and is_integer(day))
    or math.abs(year) > 1e5 or math.abs(month) > 1e6 or math.abs(day) > 1e7 then
    app_error("tui.date.make: year, month and day must be integers")
  end
  year, month = year + floor((month - 1) / 12), (month - 1) % 12 + 1
  return checked_text("make", to_number(year, month, 1) + day - 1)
end

---Returns the date some time later, or earlier for a negative amount.
---
---Months and years end at the last day of a shorter month: one month after January 31 is
---February 28.
---
---```lua
---tui.date.add("2027-01-31", 1)            --> "2027-02-01"
---tui.date.add("2027-01-31", 1, "months")  --> "2027-02-28"
---tui.date.add(tui.date.today(), -2, "weeks")
---```
---@param date Cursed.Date
---@param amount integer
---@param unit? "days"|"weeks"|"months"|"years" Default `"days"`.
---@return string date
---@nodiscard
function Date.add(date, amount, unit)
  local year, month, day = check("add", date)
  if not is_integer(amount) or math.abs(amount) > 1e7 then
    app_error("tui.date.add: the amount must be an integer")
  end
  if unit == nil or unit == "days" then
    return checked_text("add", to_number(year, month, day) + amount)
  elseif unit == "weeks" then
    return checked_text("add", to_number(year, month, day) + amount * 7)
  elseif unit == "years" then
    amount = amount * 12
  elseif unit ~= "months" then
    app_error("tui.date.add: the unit must be days, weeks, months or years")
  end
  month = month + amount
  year, month = year + floor((month - 1) / 12), (month - 1) % 12 + 1
  return checked_text("add", to_number(year, month, math.min(day, month_days(year, month))))
end

---Returns how many days `to` is after `from`. Negative if it is before.
---
---```lua
---local left = tui.date.diff(tui.date.today(), "2027-12-24")
---```
---@param from Cursed.Date
---@param to Cursed.Date
---@return integer days
---@nodiscard
function Date.diff(from, to)
  local year, month, day = check("diff", from)
  local first = to_number(year, month, day)
  year, month, day = check("diff", to)
  return to_number(year, month, day) - first
end

---Returns the day of the week: `1` is Monday and `7` is Sunday.
---@param date Cursed.Date
---@return integer weekday
---@return string name In English.
---@nodiscard
function Date.weekday(date)
  local weekday = (to_number(check("weekday", date)) + 3) % 7 + 1
  return weekday, WEEKDAYS[weekday]
end

-- The ISO week of a day, counted from 1970-01-01, and its year.
local function week_of(number)
  -- The Thursday of a week decides which year it belongs to.
  local thursday = number - (number + 3) % 7 + 3
  local year = from_number(thursday)
  return floor((thursday - to_number(year, 1, 1)) / 7) + 1, year
end
Date._week_of = week_of

---Returns the number of the week (ISO 8601), and the year that the week belongs to.
---@param date Cursed.Date
---@return integer week From `1` to `53`.
---@return integer year
---@nodiscard
function Date.week(date) return week_of(to_number(check("week", date))) end

---Returns how many days a month has.
---@param year integer
---@param month integer
---@return integer days
---@nodiscard
function Date.daysInMonth(year, month)
  if not (is_integer(year) and is_integer(month)) or month < 1 or month > 12 then
    app_error("tui.date.daysInMonth: expected a year and a month from 1 to 12")
  end
  return month_days(year, month)
end

---Returns whether the year has a February 29.
---@param year integer
---@return boolean leap
---@nodiscard
function Date.isLeapYear(year)
  if not is_integer(year) then app_error("tui.date.isLeapYear: expected a year") end
  return is_leap(year)
end

---Returns a date as text in another form.
---
---`%Y` year, `%m` month, `%d` day, `%e` day without a zero, `%B` and `%b` name of the month,
---`%A` and `%a` weekday, `%V` week, `%j` day of the year, `%%` a percent sign. Names are in
---English.
---
---```lua
---tui.date.format("2027-01-31", "%a, %e %B %Y")  --> "Sun, 31 January 2027"
---```
---@param date Cursed.Date
---@param pattern string
---@return string text
---@nodiscard
function Date.format(date, pattern)
  local year, month, day = check("format", date)
  if type(pattern) ~= "string" then app_error("tui.date.format: the pattern must be text") end
  local number = to_number(year, month, day)
  local weekday = WEEKDAYS[(number + 3) % 7 + 1]
  local unknown
  local text = pattern:gsub("%%(.?)", function(code)
    if code == "Y" then return string.format("%04d", year)
    elseif code == "m" then return string.format("%02d", month)
    elseif code == "d" then return string.format("%02d", day)
    elseif code == "e" then return tostring(day)
    elseif code == "B" then return MONTHS[month]
    elseif code == "b" then return MONTHS[month]:sub(1, 3)
    elseif code == "A" then return weekday
    elseif code == "a" then return weekday:sub(1, 3)
    elseif code == "V" then return string.format("%02d", (week_of(number)))
    elseif code == "j" then return string.format("%03d", number - to_number(year, 1, 1) + 1)
    elseif code == "%" then return "%" end
    unknown = unknown or code
    return ""
  end)
  if unknown then app_error("tui.date.format: unknown code: %" .. unknown) end
  return text
end

return Date
