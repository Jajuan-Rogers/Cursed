local cell = require("cursed.core.cell")
local app_error = require("cursed.core.app_error")

---Reads and writes JSON.
---@class Cursed.JsonModule
local Json = {}

local decode_utf8 = cell.decode_utf8
local floor, concat = math.floor, table.concat
local MAX_DEPTH = 200

local ARRAY = { __name = "json.array" }

---Stands for `null`, which `nil` in a table cannot do: a field that is `nil` is not there.
---@type table
Json.null = setmetatable({}, {
  __tostring = function() return "null" end,
  __newindex = function() error("tui.json.null is read-only", 2) end,
})
local null = Json.null

---Marks a table as an array, so that it is written as `[]` even when it is empty.
---@generic T: table
---@param list? T
---@return T list
function Json.array(list)
  if list ~= nil and type(list) ~= "table" then
    app_error("tui.json.array: expected an array, got " .. type(list))
  end
  return setmetatable(list or {}, ARRAY)
end

-- Writing -----------------------------------------------------------------------------

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
  ["\b"] = "\\b", ["\f"] = "\\f" }

local function escape(char) return ESCAPES[char] or ("\\u%04x"):format(char:byte()) end

-- Replaces bytes that are not UTF-8, which JSON has to be.
local function valid_utf8(text)
  if not text:find("[\128-\255]") then return text end
  local parts, i, from = {}, 1, 1
  while i <= #text do
    local _, next_i = decode_utf8(text, i)
    if next_i == i + 1 and text:byte(i) >= 128 then
      parts[#parts + 1] = text:sub(from, i - 1) .. "\239\191\189"
      from = next_i
    end
    i = next_i
  end
  if from == 1 then return text end
  return concat(parts) .. text:sub(from)
end

local function write_text(text)
  return '"' .. valid_utf8(text):gsub('[%c"\\\127]', escape) .. '"'
end

local function write_number(value)
  if value - value ~= 0 then return nil, "a number is not finite" end
  if value == floor(value) and value > -1e15 and value < 1e15 then return ("%.0f"):format(value) end
  for digits = 14, 17 do
    local text = ("%." .. digits .. "g"):format(value)
    if tonumber(text) == value then return text end
  end
end

-- Returns the number of values if all keys are 1 to n.
local function array_length(t)
  local count, largest = 0, 0
  for key in pairs(t) do
    if type(key) ~= "number" or key < 1 or key ~= floor(key) then return nil end
    count = count + 1
    if key > largest then largest = key end
  end
  return largest == count and count or nil
end

-- Returns nil and the reason if a value has no form in JSON.
local function write(value, out, open, indent, depth)
  local kind = type(value)
  local text, err
  if value == nil or value == null then text = "null"
  elseif kind == "boolean" then text = tostring(value)
  elseif kind == "string" then text = write_text(value)
  elseif kind == "number" then
    text, err = write_number(value)
    if err then return nil, err end
  elseif kind ~= "table" then return nil, "a " .. kind .. " has no form in JSON" end
  if text then
    out[#out + 1] = text
    return true
  end
  if open[value] then return nil, "a table contains itself" end
  if depth > MAX_DEPTH then return nil, "the table is nested too deeply" end
  open[value] = true
  local length = array_length(value)
  if getmetatable(value) == ARRAY then
    if length == nil then return nil, "an array has other keys than 1, 2, 3, ..." end
  elseif length == 0 then
    length = nil
  end
  local inner = indent and indent .. "  "
  local separator = indent and ",\n" .. inner or ","
  local first = indent and "\n" .. inner or ""
  out[#out + 1] = length and "[" or "{"
  local empty = true
  if length then
    for i = 1, length do
      out[#out + 1] = empty and first or separator
      empty = false
      local ok, why = write(value[i], out, open, inner, depth + 1)
      if not ok then return nil, why end
    end
  else
    local keys, values = {}, {}
    for key, item in pairs(value) do
      if type(key) ~= "string" and type(key) ~= "number" then
        return nil, "a key is neither text nor a number"
      end
      local name = tostring(key)
      if values[name] ~= nil then return nil, "the key " .. name .. " is there as text and as a number" end
      keys[#keys + 1], values[name] = name, item
    end
    table.sort(keys)
    for i = 1, #keys do
      out[#out + 1] = empty and first or separator
      empty = false
      out[#out + 1] = write_text(keys[i])
      out[#out + 1] = indent and ": " or ":"
      local ok, why = write(values[keys[i]], out, open, inner, depth + 1)
      if not ok then return nil, why end
    end
  end
  if indent and not empty then out[#out + 1] = "\n" .. indent end
  out[#out + 1] = length and "]" or "}"
  open[value] = nil
  return true
end

---Returns a value as JSON. Keys are sorted, so that equal tables give equal text.
---
---A table with the keys `1`, `2`, `3` and so on becomes an array. An empty table becomes
---`{}`, see `tui.json.array`.
---
---```lua
---tui.fs.write("save.json", tui.json.encode(state, true))
---```
---@param value any
---@param pretty? boolean On many lines, with indentation. Default `false`.
---@return string text
---@nodiscard
function Json.encode(value, pretty)
  local out = {}
  local ok, err = write(value, out, {}, pretty and "" or nil, 1)
  if not ok then app_error("tui.json.encode: " .. err) end
  return concat(out)
end

-- Reading -----------------------------------------------------------------------------

local UNESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n",
  r = "\r", t = "\t" }

local function utf8_char(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then return string.char(0xC0 + floor(cp / 64), 0x80 + cp % 64) end
  if cp < 0x10000 then
    return string.char(0xE0 + floor(cp / 4096), 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
  end
  return string.char(0xF0 + floor(cp / 262144), 0x80 + floor(cp / 4096) % 64,
    0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
end

local function fail(at, message) error({ at = at, message = message }, 0) end

-- Returns the text that begins after the quote at `i`, and where it goes on after it.
local function read_text(text, i)
  local from = i + 1
  local parts = nil
  while true do
    local at = text:find('[%c"\\]', from)
    if not at then fail(i, "text without an end") end
    local byte = text:byte(at)
    if byte == 34 then
      local rest = text:sub(from, at - 1)
      if parts == nil then return rest, at + 1 end
      parts[#parts + 1] = rest
      return concat(parts), at + 1
    end
    if byte == 127 then
      parts = parts or {}
      parts[#parts + 1] = text:sub(from, at)
      from = at + 1
    elseif byte ~= 92 then
      fail(at, "a line break or control character in text")
    else
      parts = parts or {}
      parts[#parts + 1] = text:sub(from, at - 1)
      local code = text:sub(at + 1, at + 1)
      if code == "u" then
        local hex = text:match("^%x%x%x%x", at + 2)
        if not hex then fail(at, "expected four digits after \\u") end
        local cp = tonumber(hex, 16)
        from = at + 6
        if cp >= 0xD800 and cp <= 0xDBFF then
          local low = text:match("^\\u([dD][c-fC-F]%x%x)", from)
          if low then
            cp, from = 0x10000 + (cp - 0xD800) * 1024 + tonumber(low, 16) - 0xDC00, from + 6
          end
        end
        -- Half of a pair has no form in UTF-8.
        if cp >= 0xD800 and cp <= 0xDFFF then cp = 0xFFFD end
        parts[#parts + 1] = utf8_char(cp)
      else
        local char = UNESCAPES[code]
        if not char then fail(at, "unknown escape: \\" .. code) end
        parts[#parts + 1] = char
        from = at + 2
      end
    end
  end
end

local LITERALS = { t = { "true", true }, f = { "false", false }, n = { "null", null } }

local function skip(text, i) return text:find("[^ \t\r\n]", i) or #text + 1 end

local read_value

local function read_array(text, i, depth)
  local out, n = setmetatable({}, ARRAY), 0
  i = skip(text, i + 1)
  if text:byte(i) == 93 then return out, i + 1 end
  while true do
    n = n + 1
    out[n], i = read_value(text, i, depth)
    i = skip(text, i)
    local byte = text:byte(i)
    if byte == 93 then return out, i + 1 end
    if byte ~= 44 then fail(i, "expected a comma or ]") end
    i = skip(text, i + 1)
  end
end

local function read_object(text, i, depth)
  local out = {}
  i = skip(text, i + 1)
  if text:byte(i) == 125 then return out, i + 1 end
  while true do
    if text:byte(i) ~= 34 then fail(i, "expected a name in quotes") end
    local key, value
    key, i = read_text(text, i)
    i = skip(text, i)
    if text:byte(i) ~= 58 then fail(i, "expected a colon") end
    value, i = read_value(text, skip(text, i + 1), depth)
    if value == null then value = nil end
    out[key] = value
    i = skip(text, i)
    local byte = text:byte(i)
    if byte == 125 then return out, i + 1 end
    if byte ~= 44 then fail(i, "expected a comma or }") end
    i = skip(text, i + 1)
  end
end

function read_value(text, i, depth)
  local char = text:sub(i, i)
  if char == '"' then return read_text(text, i) end
  if char == "{" or char == "[" then
    if depth >= MAX_DEPTH then fail(i, "nested too deeply") end
    return (char == "{" and read_object or read_array)(text, i, depth + 1)
  end
  local literal = LITERALS[char]
  if literal and text:sub(i, i + #literal[1] - 1) == literal[1] then
    return literal[2], i + #literal[1]
  end
  local number = text:match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*", i)
  if number then
    local digits = number:match("^%-?(%d+)")
    if (digits == "0" or digits:byte() ~= 48) and not number:find("%.%D") and not number:find("%.$")
      and not number:find("[%+%-eE]$") and not number:find("%d[%+%-]") then
      return tonumber(number), i + #number
    end
    fail(i, "malformed number")
  end
  if char == "" then fail(i, "the text ends too early") end
  fail(i, "expected a value")
end

---Reads JSON. Returns `nil` and what is wrong with it if it is not valid.
---
---A field that is `null` is left out. In an array, `null` is `tui.json.null`, so that the
---values after it keep their places.
---
---```lua
---local config, err = tui.json.decode(text)
---if not config then status = err end  -- line 3, column 7: expected a comma or }
---```
---@param text string
---@return any value
---@return string? err
---@nodiscard
function Json.decode(text)
  if type(text) ~= "string" then
    app_error("tui.json.decode: expected text, got " .. type(text))
  end
  local ok, value = pcall(function()
    -- Some editors put a mark in front of the text.
    local from = text:sub(1, 3) == "\239\187\191" and 4 or 1
    local result, i = read_value(text, skip(text, from), 0)
    i = skip(text, i)
    if i <= #text then fail(i, "there is more text after the value") end
    return result
  end)
  if ok then return value end
  if type(value) ~= "table" then error(value, 0) end
  local line, start = 1, 0
  for at in text:sub(1, value.at - 1):gmatch("()\n") do line, start = line + 1, at end
  return nil, ("line %d, column %d: %s"):format(line, value.at - start, value.message)
end

return Json
