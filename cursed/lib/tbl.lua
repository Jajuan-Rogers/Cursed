local app_error = require("cursed.core.app_error")
local Sanitize = require("cursed.core.sanitize")

---Helpers for tables and arrays.
---
---They return new tables and leave yours as they are, unless it says otherwise. Where a
---function takes a `key`, that is the name of a field or a function that gets the value:
---
---```lua
---tui.tbl.sortBy(files, "size")
---tui.tbl.sortBy(files, function(file) return file.name:lower() end)
---```
---@class Cursed.TblModule
local Tbl = {}

local floor, random = math.floor, math.random
local MAX_DEPTH = 200

local function check(name, value, what)
  if type(value) ~= "table" then
    app_error("tui.tbl." .. name .. ": expected " .. (what or "a table") .. ", got " .. type(value))
  end
  return value
end

local function check_function(name, fn)
  if type(fn) ~= "function" then
    app_error("tui.tbl." .. name .. ": expected a function, got " .. type(fn))
  end
end

local function identity(value) return value end

-- A function that returns the key of a value.
local function getter(name, key)
  if key == nil then return identity end
  if type(key) == "function" then return key end
  if type(key) ~= "string" and type(key) ~= "number" then
    app_error("tui.tbl." .. name .. ": the key must be the name of a field or a function")
  end
  return function(value)
    if type(value) ~= "table" then
      app_error("tui.tbl." .. name .. ": a value is not a table, so it has no " .. key)
    end
    return value[key]
  end
end

-- Any keys in a fixed order: numbers, then text, then the rest.
local RANKS = { number = 1, string = 2, boolean = 3 }
local function key_before(a, b)
  local kind_a, kind_b = type(a), type(b)
  if kind_a == kind_b and (kind_a == "number" or kind_a == "string") then return a < b end
  local rank_a, rank_b = RANKS[kind_a] or 4, RANKS[kind_b] or 4
  if rank_a ~= rank_b then return rank_a < rank_b end
  return tostring(a) < tostring(b)
end

-- Tables with any keys ------------------------------------------------------------------

---Returns the keys of a table in order.
---@param t table
---@return any[] keys
---@nodiscard
function Tbl.keys(t)
  check("keys", t)
  local keys = {}
  for key in pairs(t) do keys[#keys + 1] = key end
  table.sort(keys, key_before)
  return keys
end

---Returns the values of a table, in the order of their keys.
---@param t table
---@return any[] values
---@nodiscard
function Tbl.values(t)
  local values = Tbl.keys(check("values", t))
  for i = 1, #values do values[i] = t[values[i]] end
  return values
end

---Like `pairs`, but always in the same order: that of the keys.
---
---```lua
---for name, score in tui.tbl.sortedPairs(scores) do print(name, score) end
---```
---@param t table
---@return fun(): any, any
---@nodiscard
function Tbl.sortedPairs(t)
  local keys, i = Tbl.keys(check("sortedPairs", t)), 0
  return function()
    i = i + 1
    local key = keys[i]
    if key ~= nil then return key, t[key] end
  end
end

---Returns how many keys a table has. For arrays, `#list` is faster.
---@param t table
---@return integer count
---@nodiscard
function Tbl.count(t)
  local count = 0
  for _ in pairs(check("count", t)) do count = count + 1 end
  return count
end

---Returns whether there is nothing in a table.
---@param t table
---@return boolean
---@nodiscard
function Tbl.isEmpty(t) return next(check("isEmpty", t)) == nil end

---Returns whether a table only has the keys `1`, `2`, `3` and so on. So does an empty one.
---@param t any
---@return boolean
---@nodiscard
function Tbl.isArray(t)
  if type(t) ~= "table" then return false end
  local count = 0
  for key in pairs(t) do
    if type(key) ~= "number" or key < 1 or key ~= floor(key) then return false end
    count = count + 1
  end
  return count == 0 or t[count] ~= nil and #t == count
end

---Returns a copy. Tables inside of it are shared: see `deepCopy`.
---@generic T: table
---@param t T
---@return T copy
---@nodiscard
function Tbl.copy(t)
  local copy = {}
  for key, value in pairs(check("copy", t)) do copy[key] = value end
  return setmetatable(copy, getmetatable(t))
end

local function deep_copy(value, seen, depth)
  if type(value) ~= "table" then return value end
  if seen[value] then return seen[value] end
  if depth > MAX_DEPTH then app_error("tui.tbl.deepCopy: the table is nested too deeply") end
  local copy = {}
  seen[value] = copy
  for key, item in next, value do
    copy[deep_copy(key, seen, depth + 1)] = deep_copy(item, seen, depth + 1)
  end
  return setmetatable(copy, getmetatable(value))
end

---Returns a copy with copies of all tables inside of it. Works with tables that contain
---themselves.
---@generic T
---@param t T
---@return T copy
---@nodiscard
function Tbl.deepCopy(t) return deep_copy(t, {}, 1) end

---Returns a new table with the fields of all tables. Later ones win.
---
---```lua
---local options = tui.tbl.merge(defaults, options)
---```
---`nil` is skipped, so that options may be missing.
---@param ... table?
---@return table merged
---@nodiscard
function Tbl.merge(...)
  local merged = {}
  for i = 1, select("#", ...) do
    local t = select(i, ...)
    if t ~= nil then
      for key, value in pairs(check("merge", t)) do merged[key] = value end
    end
  end
  return merged
end

local function is_map(value) return type(value) == "table" and not (Tbl.isArray(value) and next(value)) end

local function deep_merge(into, from, depth)
  if depth > MAX_DEPTH then app_error("tui.tbl.deepMerge: the table is nested too deeply") end
  for key, value in pairs(from) do
    if is_map(value) and is_map(into[key]) then
      deep_merge(into[key], value, depth + 1)
    else
      into[key] = deep_copy(value, {}, depth)
    end
  end
  return into
end

---Like `merge`, but tables inside of the tables are merged as well. Arrays are replaced.
---
---```lua
---local config = tui.tbl.deepMerge(default_config, user_config)
---```
---@param ... table?
---@return table merged Shares nothing with the tables that went in.
---@nodiscard
function Tbl.deepMerge(...)
  local merged = {}
  for i = 1, select("#", ...) do
    local t = select(i, ...)
    if t ~= nil then deep_merge(merged, check("deepMerge", t), 1) end
  end
  return merged
end

local function equals(a, b, seen, depth)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return a ~= a and b ~= b end
  if seen[a] == b then return true end
  if depth > MAX_DEPTH then app_error("tui.tbl.equals: the tables are nested too deeply") end
  seen[a] = b
  for key, value in pairs(a) do
    if not equals(value, b[key], seen, depth + 1) then return false end
  end
  for key in pairs(b) do
    if a[key] == nil then return false end
  end
  return true
end

---Returns whether two values are the same, comparing what is in tables.
---@param a any
---@param b any
---@return boolean
---@nodiscard
function Tbl.equals(a, b) return equals(a, b, {}, 1) end

---Returns a value from deep inside of a table, or `default` if anything on the way is missing.
---
---```lua
---tui.tbl.get(config, "editor.tabs.width", 2)
---tui.tbl.get(users, { 1, "name" })
---```
---@param t any
---@param path string|(string|integer)[] Names with dots in between, or an array of keys.
---@param default? any
---@return any value
---@nodiscard
function Tbl.get(t, path, default)
  local keys = path
  if type(path) == "string" then
    keys = {}
    for key in path:gmatch("[^%.]+") do keys[#keys + 1] = key end
  else
    check("get", path, "a path")
  end
  for i = 1, #keys do
    if type(t) ~= "table" then return default end
    local value = t[keys[i]]
    -- "list.1" means the number.
    if value == nil and type(path) == "string" then value = t[tonumber(keys[i])] end
    t = value
  end
  if t == nil then return default end
  return t
end

---Returns a table with keys and values swapped.
---
---```lua
---local is_image = tui.tbl.invert({ "png", "jpg" })
---if is_image[extension] then end
---```
---@param t table
---@return table
---@nodiscard
function Tbl.invert(t)
  local inverted = {}
  for key, value in pairs(check("invert", t)) do inverted[value] = key end
  return inverted
end

---Removes everything from a table. Changes `t`.
---@generic T: table
---@param t T
---@return T t
function Tbl.clear(t)
  for key in pairs(check("clear", t)) do t[key] = nil end
  return t
end

-- Going through arrays --------------------------------------------------------------------

---Returns an array with what `fn` returns for each value.
---
---```lua
---local names = tui.tbl.map(files, function(file) return file.name end)
---local names = tui.tbl.map(files, "name")
---```
---@generic T
---@param list T[]
---@param fn string|fun(value: T, index: integer): any A function, or the name of a field.
---@return any[]
---@nodiscard
function Tbl.map(list, fn)
  check("map", list, "an array")
  fn = getter("map", fn)
  local out, n = {}, 0
  for i = 1, #list do
    local value = fn(list[i], i)
    -- Without gaps: those would make the length of the array unclear.
    if value ~= nil then n = n + 1 out[n] = value end
  end
  return out
end

---Returns the values for which `fn` returns true.
---@generic T
---@param list T[]
---@param fn fun(value: T, index: integer): any
---@return T[]
---@nodiscard
function Tbl.filter(list, fn)
  check("filter", list, "an array")
  check_function("filter", fn)
  local out, n = {}, 0
  for i = 1, #list do
    if fn(list[i], i) then n = n + 1 out[n] = list[i] end
  end
  return out
end

---Returns the values for which `fn` returns true, and the others.
---@generic T
---@param list T[]
---@param fn fun(value: T, index: integer): any
---@return T[] matching
---@return T[] others
---@nodiscard
function Tbl.partition(list, fn)
  check("partition", list, "an array")
  check_function("partition", fn)
  local yes, no = {}, {}
  for i = 1, #list do
    local out = fn(list[i], i) and yes or no
    out[#out + 1] = list[i]
  end
  return yes, no
end

---Combines all values into one, from left to right.
---
---```lua
---tui.tbl.reduce({ 1, 2, 3 }, function(total, value) return total + value end, 0)  --> 6
---```
---@generic T, R
---@param list T[]
---@param fn fun(result: R, value: T, index: integer): R
---@param initial R
---@return R
---@nodiscard
function Tbl.reduce(list, fn, initial)
  check("reduce", list, "an array")
  check_function("reduce", fn)
  for i = 1, #list do initial = fn(initial, list[i], i) end
  return initial
end

---Returns the first value for which `fn` returns true, and its index, or `nil`.
---
---```lua
---local user, index = tui.tbl.find(users, function(user) return user.id == 7 end)
---```
---@generic T
---@param list T[]
---@param fn fun(value: T, index: integer): any
---@return T? value
---@return integer? index
---@nodiscard
function Tbl.find(list, fn)
  check("find", list, "an array")
  check_function("find", fn)
  for i = 1, #list do
    if fn(list[i], i) then return list[i], i end
  end
  return nil
end

---Returns where a value is in an array, or `nil`.
---@param list any[]
---@param value any
---@return integer? index
---@nodiscard
function Tbl.indexOf(list, value)
  check("indexOf", list, "an array")
  for i = 1, #list do
    if list[i] == value then return i end
  end
  return nil
end

---Returns whether a value is in an array.
---@param list any[]
---@param value any
---@return boolean
---@nodiscard
function Tbl.contains(list, value)
  return Tbl.indexOf(check("contains", list, "an array"), value) ~= nil
end

---Returns whether `fn` returns true for at least one value.
---@generic T
---@param list T[]
---@param fn fun(value: T, index: integer): any
---@return boolean
---@nodiscard
function Tbl.any(list, fn)
  local _, index = Tbl.find(check("any", list, "an array"), fn)
  return index ~= nil
end

---Returns whether `fn` returns true for every value. That is so for an empty array.
---@generic T
---@param list T[]
---@param fn fun(value: T, index: integer): any
---@return boolean
---@nodiscard
function Tbl.all(list, fn)
  check("all", list, "an array")
  check_function("all", fn)
  for i = 1, #list do
    if not fn(list[i], i) then return false end
  end
  return true
end

-- Arranging arrays ------------------------------------------------------------------------

---Returns a part of an array, as `string.sub` does for text.
---
---```lua
---tui.tbl.slice(lines, 1, 10)
---tui.tbl.slice(lines, -3)  -- the last three
---```
---@generic T
---@param list T[]
---@param first integer Negative numbers count from the end.
---@param last? integer Default: the end.
---@return T[]
---@nodiscard
function Tbl.slice(list, first, last)
  local n = #check("slice", list, "an array")
  last = last == nil and n or last
  if type(first) ~= "number" or type(last) ~= "number" then
    app_error("tui.tbl.slice: expected the first and the last index")
  end
  if first < 0 then first = n + first + 1 end
  if last < 0 then last = n + last + 1 end
  local out = {}
  for i = math.max(1, first), math.min(n, last) do out[#out + 1] = list[i] end
  return out
end

---Returns an array with the values of all arrays, one after the other.
---@param ... any[]
---@return any[]
---@nodiscard
function Tbl.concat(...)
  local out, n = {}, 0
  for i = 1, select("#", ...) do
    local list = check("concat", (select(i, ...)), "arrays")
    for j = 1, #list do n = n + 1 out[n] = list[j] end
  end
  return out
end

---Adds the values of `other` at the end of `list`. Changes `list`.
---@generic T
---@param list T[]
---@param other T[]
---@return T[] list
function Tbl.append(list, other)
  local n = #check("append", list, "an array")
  for i = 1, #check("append", other, "an array") do list[n + i] = other[i] end
  return list
end

---Removes the first value that is equal to `value`. Changes `list`.
---@param list any[]
---@param value any
---@return boolean removed Whether it was there.
function Tbl.remove(list, value)
  local index = Tbl.indexOf(check("remove", list, "an array"), value)
  if index then table.remove(list, index) end
  return index ~= nil
end

---Returns an array backwards.
---@generic T
---@param list T[]
---@return T[]
---@nodiscard
function Tbl.reverse(list)
  local n, out = #check("reverse", list, "an array"), {}
  for i = 1, n do out[i] = list[n - i + 1] end
  return out
end

---Returns an array without values that were there before.
---@generic T
---@param list T[]
---@param key? string|fun(value: T): any What has to be different. Default: the values.
---@return T[]
---@nodiscard
function Tbl.unique(list, key)
  check("unique", list, "an array")
  key = getter("unique", key)
  local seen, out = {}, {}
  for i = 1, #list do
    local id = key(list[i])
    if id == nil or id ~= id then
      out[#out + 1] = list[i]
    elseif not seen[id] then
      seen[id] = true
      out[#out + 1] = list[i]
    end
  end
  return out
end

local function compare(a, b)
  if type(a) ~= type(b) or type(a) == "boolean" or type(a) == "nil" then return key_before(a, b) end
  return a < b
end

-- Merge sort: unlike table.sort, it keeps the order of equal values, and survives keys such as
-- NaN, for which table.sort raises an error.
local function merge_sort(list, keys, n, descending)
  local order, other = {}, {}
  for i = 1, n do order[i] = i end
  local size = 1
  while size < n do
    for from = 1, n, size * 2 do
      local a, b, at = from, from + size, from
      local a_end, b_end = math.min(from + size, n + 1), math.min(from + size * 2, n + 1)
      while a < a_end or b < b_end do
        local take_b
        if a >= a_end then take_b = true
        elseif b >= b_end then take_b = false
        elseif descending then take_b = compare(keys[order[a]], keys[order[b]])
        else take_b = compare(keys[order[b]], keys[order[a]]) end
        if take_b then
          other[at], b = order[b], b + 1
        else
          other[at], a = order[a], a + 1
        end
        at = at + 1
      end
    end
    order, other = other, order
    size = size * 2
  end
  local out = {}
  for i = 1, n do out[i] = list[order[i]] end
  return out
end

---Returns a sorted array. Values with equal keys stay in their order.
---
---```lua
---local biggest_first = tui.tbl.sortBy(files, "size", true)
---```
---@generic T
---@param list T[]
---@param key? string|fun(value: T): any What to sort by. Default: the values.
---@param descending? boolean Largest first. Default `false`.
---@return T[]
---@nodiscard
function Tbl.sortBy(list, key, descending)
  local n = #check("sortBy", list, "an array")
  key = getter("sortBy", key)
  local keys = {}
  for i = 1, n do keys[i] = key(list[i]) end
  return merge_sort(list, keys, n, descending)
end

---Returns a table with an array of values for each key.
---
---```lua
---local by_type = tui.tbl.groupBy(files, function(file) return tui.fs.extension(file) end)
---for _, file in ipairs(by_type.lua or {}) do end
---```
---@generic T
---@param list T[]
---@param key string|fun(value: T): any
---@return table<any, T[]>
---@nodiscard
function Tbl.groupBy(list, key)
  check("groupBy", list, "an array")
  key = getter("groupBy", key)
  local groups = {}
  for i = 1, #list do
    local id = key(list[i])
    if id ~= nil and id == id then
      local group = groups[id]
      if group == nil then group = {} groups[id] = group end
      group[#group + 1] = list[i]
    end
  end
  return groups
end

local function extreme(name, list, key, sign)
  check(name, list, "an array")
  key = getter(name, key)
  local best, best_key, best_index
  for i = 1, #list do
    local value = key(list[i])
    if value ~= nil and (best_index == nil or (sign < 0 and compare(value, best_key))
      or (sign > 0 and compare(best_key, value))) then
      best, best_key, best_index = list[i], value, i
    end
  end
  return best, best_index
end

---Returns the value with the smallest key, and its index, or `nil` if the array is empty.
---@generic T
---@param list T[]
---@param key? string|fun(value: T): any
---@return T? value
---@return integer? index
---@nodiscard
function Tbl.minBy(list, key) return extreme("minBy", list, key, -1) end

---Returns the value with the largest key, and its index, or `nil` if the array is empty.
---@generic T
---@param list T[]
---@param key? string|fun(value: T): any
---@return T? value
---@return integer? index
---@nodiscard
function Tbl.maxBy(list, key) return extreme("maxBy", list, key, 1) end

---Cuts an array into arrays of `size` values. The last one may be shorter.
---@generic T
---@param list T[]
---@param size integer
---@return T[][]
---@nodiscard
function Tbl.chunk(list, size)
  check("chunk", list, "an array")
  if type(size) ~= "number" or not (size >= 1) then
    app_error("tui.tbl.chunk: the size must be a number from 1")
  end
  size = floor(size)
  local out = {}
  for i = 1, #list do
    local row = floor((i - 1) / size) + 1
    if out[row] == nil then out[row] = {} end
    out[row][#out[row] + 1] = list[i]
  end
  return out
end

local function flatten(list, depth, out)
  for i = 1, #list do
    local value = list[i]
    if depth > 0 and Tbl.isArray(value) then flatten(value, depth - 1, out)
    else out[#out + 1] = value end
  end
  return out
end

---Puts the values of arrays inside of an array directly into it.
---
---```lua
---tui.tbl.flatten({ 1, { 2, { 3 } } })  --> { 1, 2, { 3 } }
---```
---@param list any[]
---@param depth? integer How many levels. Default `1`.
---@return any[]
---@nodiscard
function Tbl.flatten(list, depth)
  check("flatten", list, "an array")
  depth = depth == nil and 1 or depth
  if type(depth) ~= "number" or depth ~= depth then
    app_error("tui.tbl.flatten: the depth must be a number")
  end
  return flatten(list, math.min(depth, MAX_DEPTH), {})
end

---Returns an array with pairs of the values at the same place. The shorter array decides how
---many.
---@param a any[]
---@param b any[]
---@return any[][]
---@nodiscard
function Tbl.zip(a, b)
  check("zip", a, "an array")
  check("zip", b, "an array")
  local out = {}
  for i = 1, math.min(#a, #b) do out[i] = { a[i], b[i] } end
  return out
end

---Returns the numbers from `first` to `last`.
---
---```lua
---tui.tbl.range(5)         --> { 1, 2, 3, 4, 5 }
---tui.tbl.range(0, 10, 5)  --> { 0, 5, 10 }
---```
---@param first number With only one argument, this is the last one and `1` the first.
---@param last? number
---@param step? number Default `1`.
---@return number[]
---@nodiscard
function Tbl.range(first, last, step)
  if last == nil then first, last = 1, first end
  step = step == nil and 1 or step
  if type(first) ~= "number" or type(last) ~= "number" or type(step) ~= "number"
    or not (math.abs((last - first) / step) < 1e8) then
    app_error("tui.tbl.range: expected finite numbers, and a step that is not 0")
  end
  local out = {}
  for value = first, last, step do out[#out + 1] = value end
  return out
end

---Returns an array with `count` times the same value, or what a function returns.
---
---```lua
---local grid = tui.tbl.fill(height, function() return tui.tbl.fill(width, 0) end)
---```
---@param count integer
---@param value any|fun(index: integer): any
---@return any[]
---@nodiscard
function Tbl.fill(count, value)
  if type(count) ~= "number" or not (count < 1e8) then
    app_error("tui.tbl.fill: expected how many values")
  end
  local out, is_function = {}, type(value) == "function"
  for i = 1, count do
    if is_function then out[i] = value(i) else out[i] = value end
  end
  return out
end

---Returns an array in random order.
---
---`math.randomseed(os.time())` in `tui.load` makes it different each time.
---@generic T
---@param list T[]
---@return T[]
---@nodiscard
function Tbl.shuffle(list)
  local n, out = #check("shuffle", list, "an array"), {}
  for i = 1, n do out[i] = list[i] end
  for i = n, 2, -1 do
    local j = random(i)
    out[i], out[j] = out[j], out[i]
  end
  return out
end

---Returns a random value of an array and its index, or `nil` if it is empty.
---@generic T
---@param list T[]
---@return T? value
---@return integer? index
---@nodiscard
function Tbl.pick(list)
  local n = #check("pick", list, "an array")
  if n == 0 then return nil end
  local index = random(n)
  return list[index], index
end

-- Looking into tables -----------------------------------------------------------------------

local WORDS = {}
for word in ([[and break do else elseif end false for function goto if in local nil not or
  repeat return then true until while]]):gmatch("%a+") do
  WORDS[word] = true
end

local function quote(text)
  return '"' .. text:gsub('[%c"\\\127]', function(char)
    if char == "\n" then return "\\n" elseif char == "\t" then return "\\t" end
    if char == '"' or char == "\\" then return "\\" .. char end
    return ("\\%03d"):format(char:byte())
  end) .. '"'
end

local function inspect(value, state, indent, depth)
  local kind = type(value)
  if kind == "string" then return quote(value) end
  if kind ~= "table" then return Sanitize.text(value) end
  if state.open[value] then return "<cycle>" end
  if next(value) == nil then return "{}" end
  if depth >= state.depth then return "{...}" end
  state.open[value] = true
  local parts, length, count = {}, 0, #value
  local function add(part)
    parts[#parts + 1], length = part, length + #part + 2
  end
  for i = 1, count do add(inspect(value[i], state, indent .. "  ", depth + 1)) end
  for key, item in Tbl.sortedPairs(value) do
    if not (type(key) == "number" and key >= 1 and key <= count and key == floor(key)) then
      local name = key
      if type(key) ~= "string" or not key:find("^[%a_][%w_]*$") or WORDS[key] then
        name = "[" .. (type(key) == "table" and "<table>" or inspect(key, state, "", depth + 1)) .. "]"
      end
      add(name .. " = " .. inspect(item, state, indent .. "  ", depth + 1))
    end
  end
  state.open[value] = nil
  local line = "{ " .. table.concat(parts, ", ") .. " }"
  if #indent + length <= state.width and not line:find("\n", 1, true) then return line end
  return "{\n" .. indent .. "  " .. table.concat(parts, ",\n" .. indent .. "  ") .. ",\n"
    .. indent .. "}"
end

---Returns what is in a value as readable text, where `print` only shows `table: 0x...`.
---
---Small tables are on one line. Keys are sorted, and tables that contain themselves are fine.
---
---```lua
---tui.print(tui.tbl.inspect(player), 1, 1)
----- { health = 3, name = "Ada", position = { 4, 7 } }
---```
---@param value any
---@param depth? integer How many levels of tables to show. Default: `10`.
---@param width? integer Longest line for a table on one line. Default `80`.
---@return string text
---@nodiscard
function Tbl.inspect(value, depth, width)
  if type(depth or 0) ~= "number" or type(width or 0) ~= "number" then
    app_error("tui.tbl.inspect: depth and width must be numbers")
  end
  return inspect(value, { open = {}, depth = math.min(depth or 10, MAX_DEPTH), width = width or 80 },
    "", 0)
end

return Tbl
