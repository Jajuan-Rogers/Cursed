local cell = require("cursed.core.cell")
local app_error = require("cursed.core.app_error")

---Helpers for text.
---
---Nothing in here changes the text that you pass in, and nothing is a pattern: a `"."` is a
---dot. "Characters" are whole UTF-8 characters, and widths are columns on the screen, where
---characters such as `"日"` take two.
---@class Cursed.StrModule
local Str = {}

local floor, max = math.floor, math.max
local decode, char_width = cell.decode_utf8, cell.char_width
local concat = table.concat

local function check(name, value, what)
  local kind = type(value)
  if kind == "string" then return value end
  if kind == "number" then return tostring(value) end
  app_error("tui.str." .. name .. ": " .. (what or "the text") .. " must be text, got " .. kind)
end

local function check_count(name, value, what, least)
  if type(value) ~= "number" or value ~= value or value < (least or 0) then
    app_error("tui.str." .. name .. ": " .. what .. " must be a number from " .. (least or 0))
  end
  return floor(value)
end

local function text_width(text)
  local width, i, len = 0, 1, #text
  while i <= len do
    local cp, next_i = decode(text, i)
    width, i = width + char_width(cp), next_i
  end
  return width
end

-- Splitting and joining ---------------------------------------------------------------

---Splits text at a separator. Without one, returns the words between spaces.
---
---```lua
---tui.str.split("a,b,,c", ",")       --> { "a", "b", "", "c" }
---tui.str.split("  two   words ")    --> { "two", "words" }
---tui.str.split("key=a=b", "=", 2)   --> { "key", "a=b" }
---```
---@param text string|number
---@param separator? string
---@param limit? integer At most this many parts. The last one has the rest.
---@return string[] parts
---@nodiscard
function Str.split(text, separator, limit)
  text = check("split", text)
  limit = limit == nil and math.huge or check_count("split", limit, "the limit", 1)
  local parts, count = {}, 0
  if separator == nil then
    local i = text:find("%S")
    while i do
      count = count + 1
      if count >= limit then
        parts[count] = text:sub(i):match("^(.-)%s*$")
        break
      end
      local stop = text:find("%s", i) or #text + 1
      parts[count] = text:sub(i, stop - 1)
      i = text:find("%S", stop)
    end
    return parts
  end
  separator = check("split", separator, "the separator")
  if separator == "" then app_error("tui.str.split: the separator is empty, see tui.str.chars") end
  local from = 1
  while true do
    count = count + 1
    local first, last
    if count < limit then first, last = text:find(separator, from, true) end
    if not first then
      parts[count] = text:sub(from)
      return parts
    end
    parts[count] = text:sub(from, first - 1)
    from = last + 1
  end
end

---Splits text into lines. A line break at the very end does not add an empty line.
---@param text string|number
---@return string[] lines
---@nodiscard
function Str.lines(text)
  text = check("lines", text)
  local lines, from = {}, 1
  while from <= #text do
    local at = text:find("\n", from, true) or #text + 1
    local stop = at - 1
    if text:byte(stop) == 13 and stop >= from then stop = stop - 1 end
    lines[#lines + 1] = text:sub(from, stop)
    from = at + 1
  end
  return lines
end

---Joins the values of an array. Unlike `table.concat`, it takes any values.
---
---```lua
---tui.str.join({ 1, true, "x" }, ", ")  --> "1, true, x"
---```
---@param list any[]
---@param separator? string Default: nothing.
---@return string text
---@nodiscard
function Str.join(list, separator)
  if type(list) ~= "table" then app_error("tui.str.join: expected an array, got " .. type(list)) end
  local parts = {}
  for i = 1, #list do parts[i] = tostring(list[i]) end
  return concat(parts, separator and check("join", separator, "the separator") or "")
end

---Returns the characters of a text.
---
---```lua
---for _, char in ipairs(tui.str.chars("añ日")) do end  -- "a", "ñ", "日"
---```
---@param text string|number
---@return string[] chars
---@nodiscard
function Str.chars(text)
  text = check("chars", text)
  local chars, i = {}, 1
  while i <= #text do
    local _, next_i = decode(text, i)
    chars[#chars + 1], i = text:sub(i, next_i - 1), next_i
  end
  return chars
end

-- Trimming and searching ----------------------------------------------------------------

---Removes spaces and line breaks at both ends.
---@param text string|number
---@return string text
---@nodiscard
function Str.trim(text)
  text = check("trim", text)
  local first = text:find("%S")
  if not first then return "" end
  local last = #text
  while text:find("^%s", last) do last = last - 1 end
  return text:sub(first, last)
end

---Removes spaces and line breaks at the start.
---@param text string|number
---@return string text
---@nodiscard
function Str.trimStart(text)
  text = check("trimStart", text)
  return text:sub(text:find("%S") or #text + 1)
end

---Removes spaces and line breaks at the end.
---@param text string|number
---@return string text
---@nodiscard
function Str.trimEnd(text)
  text = check("trimEnd", text)
  local last = #text
  while last > 0 and text:find("^%s", last) do last = last - 1 end
  return text:sub(1, last)
end

---Returns whether there is nothing but spaces and line breaks in a text.
---@param text string|number
---@return boolean blank
---@nodiscard
function Str.isBlank(text) return not check("isBlank", text):find("%S") end

---Returns whether a text begins with `start`.
---@param text string|number
---@param start string|number
---@return boolean
---@nodiscard
function Str.startsWith(text, start)
  text, start = check("startsWith", text), check("startsWith", start, "the start")
  return text:sub(1, #start) == start
end

---Returns whether a text ends with `ending`.
---@param text string|number
---@param ending string|number
---@return boolean
---@nodiscard
function Str.endsWith(text, ending)
  text, ending = check("endsWith", text), check("endsWith", ending, "the ending")
  return ending == "" or text:sub(-#ending) == ending
end

---Returns whether `part` is anywhere in a text.
---@param text string|number
---@param part string|number
---@return boolean
---@nodiscard
function Str.contains(text, part)
  return check("contains", text):find(check("contains", part, "the part"), 1, true) ~= nil
end

---Returns how often `part` is in a text, without overlaps.
---@param text string|number
---@param part string|number
---@return integer count
---@nodiscard
function Str.count(text, part)
  text, part = check("count", text), check("count", part, "the part")
  if part == "" then app_error("tui.str.count: the part is empty") end
  local count, from = 0, 1
  while true do
    local _, last = text:find(part, from, true)
    if not last then return count end
    count, from = count + 1, last + 1
  end
end

---Replaces a part of a text everywhere. Nothing is a pattern, unlike with `string.gsub`.
---
---```lua
---tui.str.replace("1.5.2", ".", "-")     --> "1-5-2"
---tui.str.replace("1.5.2", ".", "-", 1)  --> "1-5.2"
---```
---@param text string|number
---@param old string|number
---@param new string|number
---@param limit? integer Replace at most this many, from the start.
---@return string text
---@return integer count How many were replaced.
---@nodiscard
function Str.replace(text, old, new, limit)
  text, old = check("replace", text), check("replace", old, "the old part")
  new = check("replace", new, "the new part")
  if old == "" then app_error("tui.str.replace: the old part is empty") end
  limit = limit == nil and math.huge or check_count("replace", limit, "the limit")
  local parts, count, from = {}, 0, 1
  while count < limit do
    local first, last = text:find(old, from, true)
    if not first then break end
    count = count + 1
    parts[count] = text:sub(from, first - 1)
    from = last + 1
  end
  if count == 0 then return text, 0 end
  parts[count + 1] = text:sub(from)
  return concat(parts, new), count
end

---Makes a text safe for `string.find`, `gsub` and the like, where it then matches itself.
---@param text string|number
---@return string pattern
---@nodiscard
function Str.escapePattern(text)
  return (check("escapePattern", text):gsub("%W", function(char)
    if char == "\0" then return "%z" end
    return char:byte() < 128 and "%" .. char or char
  end))
end

-- Characters --------------------------------------------------------------------------

---Returns the number of characters, where `#text` is the number of bytes.
---@param text string|number
---@return integer length
---@nodiscard
function Str.length(text)
  text = check("length", text)
  local count, i = 0, 1
  while i <= #text do
    local _, next_i = decode(text, i)
    count, i = count + 1, next_i
  end
  return count
end

---Like `string.sub`, but counts characters, so it never cuts one in two.
---
---```lua
---tui.str.sub("añ日b", 2, 3)  --> "ñ日"
---tui.str.sub("añ日b", -2)    --> "日b"
---```
---@param text string|number
---@param first integer Negative numbers count from the end.
---@param last? integer Default: the end.
---@return string text
---@nodiscard
function Str.sub(text, first, last)
  text = check("sub", text)
  last = last == nil and -1 or last
  if type(first) ~= "number" or type(last) ~= "number" or first ~= first or last ~= last then
    app_error("tui.str.sub: expected the numbers of characters")
  end
  if first < 0 or last < 0 then
    local length = Str.length(text)
    if first < 0 then first = length + first + 1 end
    if last < 0 then last = length + last + 1 end
  end
  first, last = max(1, floor(first)), floor(last)
  if last < first then return "" end
  local number, i, from = 0, 1, nil
  while i <= #text do
    number = number + 1
    if number == first then from = i end
    local _, next_i = decode(text, i)
    if number >= last then return from and text:sub(from, next_i - 1) or "" end
    i = next_i
  end
  return from and text:sub(from) or ""
end

---Makes the first letter upper case. Only knows the letters A to Z.
---@param text string|number
---@return string text
---@nodiscard
function Str.capitalize(text)
  return (check("capitalize", text):gsub("^%l", string.upper))
end

---Makes the first letter of each word upper case. Only knows the letters A to Z.
---@param text string|number
---@return string text
---@nodiscard
function Str.title(text)
  text = check("title", text)
  return (text:gsub("^%l", string.upper):gsub("(%s)(%l)", function(space, letter)
    return space .. letter:upper()
  end))
end

-- Columns -----------------------------------------------------------------------------

---Returns how many columns a text takes on the screen.
---@param text string|number
---@return integer columns
---@nodiscard
function Str.width(text) return text_width(check("width", text)) end

local function padding(name, text, width, fill)
  text, width = check(name, text), check_count(name, width, "the width")
  fill = fill == nil and " " or check(name, fill, "the filling")
  if text_width(fill) ~= 1 then app_error("tui.str." .. name .. ": the filling must be one column") end
  return text, max(0, width - text_width(text)), fill
end

---Adds spaces at the end until a text is `width` columns wide. Longer text stays as it is.
---
---```lua
---tui.print(tui.str.padEnd(name, 20) .. tui.str.padStart(size, 8), 1, y)
---```
---@param text string|number
---@param width integer
---@param fill? string One character to use instead of a space.
---@return string text
---@nodiscard
function Str.padEnd(text, width, fill)
  local room
  text, room, fill = padding("padEnd", text, width, fill)
  return text .. fill:rep(room)
end

---Adds spaces at the start, so that text and numbers line up on the right.
---
---```lua
---tui.str.padStart(7, 3, "0")  --> "007"
---```
---@param text string|number
---@param width integer
---@param fill? string One character to use instead of a space.
---@return string text
---@nodiscard
function Str.padStart(text, width, fill)
  local room
  text, room, fill = padding("padStart", text, width, fill)
  return fill:rep(room) .. text
end

---Adds spaces on both sides.
---@param text string|number
---@param width integer
---@param fill? string One character to use instead of a space.
---@return string text
---@nodiscard
function Str.center(text, width, fill)
  local room
  text, room, fill = padding("center", text, width, fill)
  local left = floor(room / 2)
  return fill:rep(left) .. text .. fill:rep(room - left)
end

-- The byte after the last character that fits into `width` columns.
local function fitting(text, from, width)
  local used, i = 0, from
  while i <= #text do
    local cp, next_i = decode(text, i)
    used = used + char_width(cp)
    if used > width then break end
    i = next_i
  end
  return i
end

---Shortens a text to `width` columns, with `"…"` at the end if something was cut off.
---
---```lua
---tui.str.truncate("a long file name.txt", 10)  --> "a long fi…"
---```
---@param text string|number
---@param width integer
---@param ellipsis? string Default `"…"`.
---@return string text
---@nodiscard
function Str.truncate(text, width, ellipsis)
  text, width = check("truncate", text), check_count("truncate", width, "the width")
  ellipsis = ellipsis == nil and "…" or check("truncate", ellipsis, "the ellipsis")
  if fitting(text, 1, width) > #text then return text end
  local room = width - text_width(ellipsis)
  if room < 0 then return text:sub(1, fitting(text, 1, width) - 1) end
  return text:sub(1, fitting(text, 1, room) - 1) .. ellipsis
end

---Breaks a text into lines of at most `width` columns, between words where that is possible.
---
---To only draw wrapped text, use `tui.printf`.
---@param text string|number
---@param width integer From `1`.
---@return string[] lines
---@nodiscard
function Str.wrap(text, width)
  text, width = check("wrap", text), check_count("wrap", width, "the width", 1)
  local lines = {}
  for paragraph in (text:gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do
    local from = 1
    repeat
      local stop = fitting(paragraph, from, width)
      local next_from = stop
      if stop <= #paragraph then
        if paragraph:byte(stop) == 32 then
          next_from = stop + 1
        else
          local space = stop - 1
          while space > from and paragraph:byte(space) ~= 32 do space = space - 1 end
          if space > from then
            stop, next_from = space, space + 1
          elseif stop == from then
            -- A wide character in a single column.
            local _, next_i = decode(paragraph, from)
            stop, next_from = next_i, next_i
          end
        end
      end
      lines[#lines + 1] = paragraph:sub(from, stop - 1)
      from = next_from
    until from > #paragraph
  end
  if #lines > 1 and text:sub(-1) == "\n" then lines[#lines] = nil end
  return lines
end

---Puts `prefix` in front of every line that is not empty.
---@param text string|number
---@param prefix string|integer The text, or a number of spaces.
---@return string text
---@nodiscard
function Str.indent(text, prefix)
  text = check("indent", text)
  if type(prefix) == "number" then
    prefix = (" "):rep(check_count("indent", prefix, "the number of spaces"))
  end
  prefix = check("indent", prefix, "the prefix")
  return (text:gsub("[^\n]+", function(line) return prefix .. line end))
end

---Removes the spaces that all lines begin with. Useful for long text in `[[ ]]`.
---@param text string|number
---@return string text
---@nodiscard
function Str.dedent(text)
  text = check("dedent", text)
  local least
  for spaces, rest in text:gmatch("([ \t]*)([^\n]*)") do
    if rest ~= "" and (least == nil or #spaces < least) then least = #spaces end
  end
  if least == nil or least == 0 then return text end
  return (text:gsub("[^\n]+", function(line)
    return line:find("%S") and line:sub(least + 1) or ""
  end))
end

-- Values as text ----------------------------------------------------------------------

---Fills the `{names}` in a text with values.
---
---```lua
---tui.str.format("{name} has {1} files", { 3, name = "src" })  --> "src has 3 files"
---```
---Names without a value stay as they are.
---@param text string
---@param values table<string|integer, any>
---@return string text
---@nodiscard
function Str.format(text, values)
  text = check("format", text)
  if type(values) ~= "table" then
    app_error("tui.str.format: expected a table of values, got " .. type(values))
  end
  return (text:gsub("{([%w_]+)}", function(name)
    local value = values[name]
    if value == nil then value = values[tonumber(name)] end
    if value ~= nil then return tostring(value) end
  end))
end

---Returns a number with commas, and rounded to `digits` after the point.
---
---```lua
---tui.str.number(1234567.891)     --> "1,234,567.891"
---tui.str.number(1234567.891, 1)  --> "1,234,567.9"
---```
---@param value number
---@param digits? integer From `0` to `14`. Default: as many as the number has.
---@param separator? string Instead of `","`.
---@return string text
---@nodiscard
function Str.number(value, digits, separator)
  if type(value) ~= "number" then app_error("tui.str.number: expected a number, got " .. type(value)) end
  if value - value ~= 0 then return tostring(value) end
  separator = separator == nil and "," or check("number", separator, "the separator")
  local text
  if digits ~= nil then
    digits = check_count("number", digits, "the digits")
    if digits > 14 then app_error("tui.str.number: at most 14 digits") end
    text = ("%." .. digits .. "f"):format(value)
  elseif value == floor(value) then
    text = ("%.0f"):format(value)
  else
    text = ("%.14g"):format(value)
    if text:find("e", 1, true) then return text end
  end
  local sign, whole, rest = text:match("^(%-?)(%d+)(.*)$")
  -- No "-0".
  if sign == "-" and not text:find("[1-9]") then sign = "" end
  local first = (#whole - 1) % 3 + 1
  local groups = { whole:sub(1, first) }
  for i = first + 1, #whole, 3 do groups[#groups + 1] = whole:sub(i, i + 2) end
  return sign .. concat(groups, separator) .. rest
end

local BYTE_UNITS = { "B", "KB", "MB", "GB", "TB", "PB", "EB" }

---Returns a number of bytes in a form for people. One KB is 1024 bytes.
---
---```lua
---tui.str.bytes(1536)  --> "1.5 KB"
---```
---@param count number
---@return string text
---@nodiscard
function Str.bytes(count)
  if type(count) ~= "number" or count - count ~= 0 then
    app_error("tui.str.bytes: expected a finite number")
  end
  local sign = count < 0 and "-" or ""
  count = math.abs(count)
  local unit = 1
  -- From 1023.95 on, one digit would show 1024.0.
  while count >= (unit == 1 and 1024 or 1023.95) and unit < #BYTE_UNITS do
    count, unit = count / 1024, unit + 1
  end
  local text = unit == 1 and ("%.0f"):format(count) or ("%.1f"):format(count):gsub("%.0$", "")
  return sign .. text .. " " .. BYTE_UNITS[unit]
end

---Returns a number of seconds in a form for people.
---
---```lua
---tui.str.duration(0.25)   --> "250ms"
---tui.str.duration(75)     --> "1m 15s"
---tui.str.duration(93784)  --> "1d 2h"
---```
---@param seconds number
---@return string text
---@nodiscard
function Str.duration(seconds)
  if type(seconds) ~= "number" or seconds - seconds ~= 0 then
    app_error("tui.str.duration: expected a finite number")
  end
  local sign = seconds < 0 and "-" or ""
  seconds = math.abs(seconds)
  if seconds == 0 then return "0s" end
  if seconds < 0.9995 then return sign .. ("%.0fms"):format(seconds * 1000) end
  if seconds < 9.95 then return sign .. (("%.1f"):format(seconds):gsub("%.0$", "")) .. "s" end
  seconds = floor(seconds + 0.5)
  local days, hours = floor(seconds / 86400), floor(seconds / 3600) % 24
  local minutes = floor(seconds / 60) % 60
  local first, second
  if days > 0 then
    first, second = ("%.0fd"):format(days), hours > 0 and hours .. "h"
  elseif hours > 0 then
    first, second = hours .. "h", minutes > 0 and minutes .. "m"
  elseif minutes > 0 then
    first, second = minutes .. "m", seconds % 60 > 0 and seconds % 60 .. "s"
  else
    first = seconds .. "s"
  end
  return sign .. first .. (second and " " .. second or "")
end

-- Finding what was meant ----------------------------------------------------------------

-- Longer text is not worth the time: matching takes `#text * #query` steps.
local MAX_FUZZY = 512

local function is_word_start(text, i)
  if i == 1 then return true end
  local before, byte = text:byte(i - 1), text:byte(i)
  -- After anything but a letter or digit, and at the humps of camelCase.
  return not (before >= 48 and before <= 57 or before >= 65 and before <= 90
    or before >= 97 and before <= 122 or before >= 128)
    or byte >= 65 and byte <= 90 and before >= 97 and before <= 122
end

---Returns how well a text matches what was typed, as in the file pickers of editors, or `nil`.
---
---All letters of `query` have to be in the text, in this order. Matches at the start of words
---and next to each other score higher. Upper and lower case are the same.
---
---```lua
---tui.str.fuzzy("src/main.lua", "sml")  --> a number, higher is better
---tui.str.fuzzy("README", "x")          --> nil
---```
---@param text string|number
---@param query string|number
---@return number? score
---@return integer[]? positions The bytes of the text that matched, to highlight them.
---@nodiscard
function Str.fuzzy(text, query)
  text, query = check("fuzzy", text), check("fuzzy", query, "the query"):gsub("%s+", ""):lower()
  if query == "" then return 0, {} end
  if #text > MAX_FUZZY then text = text:sub(1, MAX_FUZZY) end
  if #query > #text then return nil end
  local lower, n = text:lower(), #text
  -- Quickly sort out what does not match at all.
  local at = 0
  for i = 1, #query do
    at = lower:find(query:sub(i, i), at + 1, true)
    if not at then return nil end
  end
  -- best[i]: the best score when the letter of this row is at `i`.
  local best, from = {}, {}
  for i = 1, #query do
    local byte, row, came = query:byte(i), {}, {}
    local reach, reach_at = nil, 0
    local last = best[i - 1]
    for j = 1, n do
      -- The best place for the letter before that is at least two to the left.
      if i > 1 and j > 2 and last[j - 2] and (reach == nil or last[j - 2] >= reach) then
        reach, reach_at = last[j - 2], j - 2
      end
      if lower:byte(j) == byte then
        local score = is_word_start(text, j) and 9 or 1
        if i == 1 then
          row[j] = score - math.min(j - 1, 10) * 0.1
        else
          local near = last[j - 1] and last[j - 1] + 6
          local far = reach and reach - math.min(j - reach_at - 1, 10) * 0.2
          if near and (far == nil or near >= far) then
            row[j], came[j] = near + score, j - 1
          elseif far then
            row[j], came[j] = far + score, reach_at
          end
        end
      end
    end
    best[i], from[i] = row, came
  end
  local score, place = nil, 0
  for j = 1, n do
    local value = best[#query][j]
    if value and (score == nil or value > score) then score, place = value, j end
  end
  if score == nil then return nil end
  local positions = {}
  for i = #query, 1, -1 do
    positions[i] = place
    place = from[i][place]
  end
  -- Of two equal matches, the shorter text is closer to what was typed.
  return score - n * 0.01, positions
end

---Returns the values of a list that match what was typed, the best one first.
---
---```lua
---local search = tui.textbox({ placeholder = "Find a file" })
---function search.changed(self, text)
---  results:set_items(tui.str.fuzzyFilter(files, text))
---end
---```
---@generic T
---@param list T[]
---@param query string|number
---@param text_of? string|fun(value: T): string Where the text of a value is: a key or a function.
---@return T[] matches
---@nodiscard
function Str.fuzzyFilter(list, query, text_of)
  if type(list) ~= "table" then app_error("tui.str.fuzzyFilter: expected an array, got " .. type(list)) end
  query = check("fuzzyFilter", query, "the query")
  local found = {}
  for i = 1, #list do
    local value = list[i]
    local text = value
    if type(text_of) == "function" then text = text_of(value)
    elseif text_of ~= nil and type(value) == "table" then text = value[text_of] end
    local score = Str.fuzzy(check("fuzzyFilter", text, "item " .. i), query)
    if score then found[#found + 1] = { value = value, score = query == "" and 0 or score, at = i } end
  end
  table.sort(found, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.at < b.at
  end)
  for i = 1, #found do found[i] = found[i].value end
  return found
end

---Returns how many letters have to be changed, added or removed to get from one text to another.
---
---Small numbers mean that one is probably a typo of the other.
---@param a string|number
---@param b string|number
---@return integer changes
---@nodiscard
function Str.distance(a, b)
  a, b = Str.chars(check("distance", a)), Str.chars(check("distance", b))
  local row = {}
  for j = 0, #b do row[j] = j end
  for i = 1, #a do
    local diagonal = row[0]
    row[0] = i
    for j = 1, #b do
      local above = row[j]
      local cost = a[i] == b[j] and 0 or 1
      row[j] = math.min(above + 1, row[j - 1] + 1, diagonal + cost)
      diagonal = above
    end
  end
  return row[#b]
end

return Str
