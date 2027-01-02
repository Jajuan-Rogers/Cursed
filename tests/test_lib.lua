-- tui.str, tbl, math, date, fs, json, process, class, and tui.timer.after and every.
package.path = "./?.lua;./?/init.lua;" .. package.path

local tui = require("cursed")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local str, tbl, tmath, date, fs, json = tui.str, tui.tbl, tui.math, tui.date, tui.fs, tui.json
local process = tui.process

local NAN, INF = 0 / 0, 1 / 0
local tests = {}

-- Compares anything as text.
local function same(actual, expected, message)
  check_eq(tbl.inspect(actual, nil, 1e9), tbl.inspect(expected, nil, 1e9), message)
end

local function in_temp_folder(fn)
  local folder = os.tmpname()
  os.remove(folder)
  assert(fs.makeDirectory(folder))
  local ok, err = xpcall(fn, debug.traceback, folder)
  os.execute("rm -rf " .. process.quote(folder))
  if not ok then error(err, 0) end
end

-- Text --------------------------------------------------------------------------------------

tests["str: splitting and joining"] = function()
  same(str.split("a,b,,c", ","), { "a", "b", "", "c" })
  same(str.split("", ","), { "" })
  same(str.split("a.b", "."), { "a", "b" }, "no pattern")
  same(str.split(",", ","), { "", "" })
  same(str.split("k=a=b", "=", 2), { "k", "a=b" })
  same(str.split("a::b", "::"), { "a", "b" })
  same(str.split("  two \t words\n"), { "two", "words" })
  same(str.split("one two three ", nil, 2), { "one", "two three" })
  same(str.split("  "), {})
  same(str.split(1.5, "."), { "1", "5" })
  check_error("empty", str.split, "a", "")
  check_error("must be text, got nil", str.split)
  check_error("the limit", str.split, "a", ",", 0)
  same(str.lines("a\r\nb\n\nc\n"), { "a", "b", "", "c" })
  same(str.lines(""), {})
  same(str.lines("\n"), { "" })
  check_eq(str.join({ 1, true, "x" }, ", "), "1, true, x")
  check_eq(str.join({}), "")
  same(str.chars("a\195\177\230\151\165"), { "a", "\195\177", "\230\151\165" })
  same(str.chars("\255a"), { "\255", "a" }, "invalid bytes")
end

tests["str: trimming and searching"] = function()
  check_eq(str.trim("  a b \n"), "a b")
  check_eq(str.trim(" \n "), "")
  check_eq(str.trimStart("  a "), "a ")
  check_eq(str.trimEnd("  a "), "  a")
  check_eq(str.trimEnd("   "), "")
  check(str.isBlank(" \t\n") and str.isBlank("") and not str.isBlank(" a"))
  check(str.startsWith("main.lua", "main") and not str.startsWith("main", "main.lua"))
  check(str.endsWith("main.lua", ".lua") and str.endsWith("a", "") and not str.endsWith("a", "ba"))
  check(str.contains("a.b", ".") and not str.contains("ab", "."))
  check_eq(str.count("aaaa", "aa"), 2)
  check_eq(str.replace("1.5.2", ".", "%1"), "1%15%12", "nothing is a pattern")
  check_eq(str.replace("1.5.2", ".", "-", 1), "1-5.2")
  check_eq(select(2, str.replace("1.5.2", ".", "")), 2)
  check_eq(str.replace("abc", "x", "y"), "abc")
  check_error("empty", str.replace, "a", "", "b")
  for _, text in ipairs({ "a.b*c", "[x]-%d+$", "^a\0b", "\195\177?" }) do
    check_eq(("<" .. text .. ">"):match(str.escapePattern(text)), text)
  end
  -- This takes forever if trimming is quadratic.
  local started = os.clock()
  str.trim((" "):rep(200000) .. "x" .. (" "):rep(200000))
  check(os.clock() - started < 1, "trimming is slow")
end

tests["str: characters and columns"] = function()
  local text = "a\195\177\230\151\165b"
  check_eq(str.length(text), 4)
  check_eq(str.width(text), 5)
  check_eq(str.sub(text, 2, 3), "\195\177\230\151\165")
  check_eq(str.sub(text, -2), "\230\151\165b")
  check_eq(str.sub(text, 3, 2), "")
  check_eq(str.sub(text, 9), "")
  check_eq(str.sub(text, -99, 1), "a")
  check_eq(str.capitalize("abc"), "Abc")
  check_eq(str.title("the quick fox"), "The Quick Fox")
  check_eq(str.padEnd("\230\151\165", 4) .. "|", "\230\151\165  |")
  check_eq(str.padStart(7, 3, "0"), "007")
  check_eq(str.padStart("long", 2), "long")
  check_eq(str.center("ab", 5, "-"), "-ab--")
  check_error("one column", str.padEnd, "a", 5, "ab")
  check_eq(str.truncate("hello", 5), "hello")
  check_eq(str.truncate("hello!", 5), "hell\226\128\166")
  check_eq(str.truncate("\230\151\165\230\151\165", 3), "\230\151\165\226\128\166")
  check_eq(str.truncate("hello", 2, "..."), "he")
  check_eq(str.truncate("hello", 0), "")
  same(str.wrap("the quick brown fox", 10), { "the quick", "brown fox" })
  same(str.wrap("abcdefgh ij", 3), { "abc", "def", "gh", "ij" })
  same(str.wrap("a\n\nb\n", 5), { "a", "", "b" })
  same(str.wrap("\230\151\165\230\151\165", 1), { "\230\151\165", "\230\151\165" })
  same(str.wrap("", 5), { "" })
  for width = 1, 12 do
    for _, line in ipairs(str.wrap("some words, a looooooooong one and 1 2 3", width)) do
      check(str.width(line) <= width, "line too long at width " .. width)
    end
  end
  check_eq(str.indent("a\n\nb", 2), "  a\n\n  b")
  check_eq(str.dedent("    a\n      b\n\n    c"), "a\n  b\n\nc")
end

tests["str: values"] = function()
  check_eq(str.format("{name} has {1} {missing} %d", { 3, name = "src" }), "src has 3 {missing} %d")
  check_eq(str.format("{a}", { a = false }), "false")
  check_eq(str.number(1234567.891), "1,234,567.891")
  check_eq(str.number(-1234567.891, 1), "-1,234,567.9")
  check_eq(str.number(999), "999")
  check_eq(str.number(1000, 0, " "), "1 000")
  check_eq(str.number(-0.001, 1), "0.0")
  check_eq(str.number(INF), "inf")
  check_eq(str.bytes(0), "0 B")
  check_eq(str.bytes(1023), "1023 B")
  check_eq(str.bytes(1536), "1.5 KB")
  check_eq(str.bytes(1024 * 1024 - 1), "1 MB")
  check_eq(str.bytes(-2048), "-2 KB")
  check_eq(str.duration(0), "0s")
  check_eq(str.duration(0.25), "250ms")
  check_eq(str.duration(0.9999), "1s")
  check_eq(str.duration(2.5), "2.5s")
  check_eq(str.duration(59.9), "1m")
  check_eq(str.duration(75), "1m 15s")
  check_eq(str.duration(3600), "1h")
  check_eq(str.duration(93784), "1d 2h")
  check_error("finite", str.duration, NAN)
end

tests["str: fuzzy matching"] = function()
  check(str.fuzzy("README", "x") == nil and str.fuzzy("ab", "abc") == nil)
  check_eq((str.fuzzy("anything", "")), 0)
  local _, positions = str.fuzzy("src/main.lua", "ml")
  same(positions, { 5, 10 }, "starts of words")
  _, positions = str.fuzzy("fooBarBaz", "bb")
  same(positions, { 4, 7 }, "camelCase")
  check(str.fuzzy("main.lua", "main") > str.fuzzy("m_a_i_n.lua", "main") - 20)
  same(str.fuzzyFilter({ "src/my_admin.lua", "docs/main.md", "main.lua", "x" }, "main"),
    { "main.lua", "docs/main.md", "src/my_admin.lua" })
  same(str.fuzzyFilter({ { n = "b" }, { n = "ab" } }, "b", "n"), { { n = "b" }, { n = "ab" } })
  same(str.fuzzyFilter({ "b", "a" }, ""), { "b", "a" }, "the order stays")
  -- Positions are always in order, and have the letters that were searched for.
  math.randomseed(3)
  for _ = 1, 300 do
    local text, query = {}, {}
    for i = 1, math.random(1, 20) do text[i] = ("abAB_/"):sub(math.random(6)):sub(1, 1) end
    for i = 1, math.random(1, 4) do query[i] = ("ab/"):sub(math.random(3)):sub(1, 1) end
    text, query = table.concat(text), table.concat(query)
    local score, at = str.fuzzy(text, query)
    local pattern = ""
    for i = 1, #query do pattern = pattern .. query:sub(i, i) .. ".*" end
    check((score ~= nil) == (text:lower():find(pattern) ~= nil), text .. " " .. query)
    for i = 1, score and #query or 0 do
      check_eq(text:sub(at[i], at[i]):lower(), query:sub(i, i))
      check(i == 1 or at[i] > at[i - 1], "order of positions")
    end
  end
  check_eq(str.distance("kitten", "sitting"), 3)
  check_eq(str.distance("", "abc"), 3)
  check_eq(str.distance("\195\177", "n"), 1)
end

-- Tables ------------------------------------------------------------------------------------

tests["tbl: any keys"] = function()
  same(tbl.keys({ b = 1, a = 2, [3] = 1, [10] = 1 }), { 3, 10, "a", "b" })
  same(tbl.values({ b = 1, a = 2 }), { 2, 1 })
  local seen = {}
  for key, value in tbl.sortedPairs({ b = false, a = 1 }) do seen[#seen + 1] = { key, value } end
  same(seen, { { "a", 1 }, { "b", false } })
  check_eq(tbl.count({ 1, x = 2 }), 2)
  check(tbl.isEmpty({}) and not tbl.isEmpty({ false }))
  check(tbl.isArray({}) and tbl.isArray({ 1, 2 }) and not tbl.isArray({ 1, x = 1 }))
  check(not tbl.isArray({ 1, [3] = 1 }) and not tbl.isArray("a"))
  same(tbl.invert({ "png", "jpg" }), { png = 1, jpg = 2 })
  local t = { 1, a = 2 }
  check(tbl.clear(t) == t and next(t) == nil)
  check_error("expected a table, got nil", tbl.keys)
end

tests["tbl: copies"] = function()
  local original = { 1, inner = { 2 } }
  original.self = original
  local copy = tbl.copy(original)
  check(copy ~= original and copy.inner == original.inner)
  local deep = tbl.deepCopy(original)
  check(deep.inner ~= original.inner and deep.self == deep and deep.inner[1] == 2)
  check(tbl.equals(original, deep))
  deep.inner[1] = 3
  check(not tbl.equals(original, deep))
  check(tbl.equals({ NAN }, { NAN }) and not tbl.equals({ 1 }, { 1, 2 }) and not tbl.equals({ 1 }, 1))
  same(tbl.merge({ a = 1, b = 1 }, nil, { b = 2 }), { a = 1, b = 2 })
  local defaults = { tabs = { width = 2, hard = false }, list = { 1, 2, 3 }, empty = {} }
  local merged = tbl.deepMerge(defaults, { tabs = { width = 4 }, list = { 9 }, empty = { a = 1 } })
  same(merged, { tabs = { width = 4, hard = false }, list = { 9 }, empty = { a = 1 } })
  check_eq(defaults.tabs.width, 2, "the defaults stay")
  check(merged.list ~= defaults.list)
  check_eq(tbl.get({ a = { { b = false } } }, "a.1.b", 5), false)
  check_eq(tbl.get({ a = 1 }, "a.b.c", 5), 5)
  check_eq(tbl.get({ a = { [1] = "x" } }, { "a", 1 }), "x")
  check_eq(tbl.get(nil, "a"), nil)
end

tests["tbl: going through arrays"] = function()
  local people = { { name = "Ada", age = 36 }, { name = "Bob", age = 20 }, { name = "Cy", age = 36 } }
  same(tbl.map(people, "name"), { "Ada", "Bob", "Cy" })
  same(tbl.map({ 1, 2, 3 }, function(value) if value ~= 2 then return value * 2 end end), { 2, 6 })
  same(tbl.filter({ 1, 2, 3, 4 }, function(value) return value % 2 == 0 end), { 2, 4 })
  local even, odd = tbl.partition({ 1, 2, 3 }, function(value) return value % 2 == 0 end)
  same({ even, odd }, { { 2 }, { 1, 3 } })
  check_eq(tbl.reduce({ 1, 2, 3 }, function(total, value) return total + value end, 0), 6)
  check_eq(select(2, tbl.find(people, function(p) return p.age == 20 end)), 2)
  check_eq(tbl.find(people, function() return false end), nil)
  check_eq(tbl.indexOf({ "a", "b" }, "b"), 2)
  check(tbl.contains({ false }, false) and not tbl.contains({}, 1))
  check(tbl.any({ 1, 2 }, function(v) return v == 2 end) and tbl.all({}, function() end))
  check(not tbl.all({ 1, 2 }, function(v) return v == 2 end))
  local groups = tbl.groupBy(people, "age")
  check_eq(#groups[36], 2)
  check_eq(tbl.minBy(people, "age").name, "Bob")
  check_eq(tbl.maxBy(people, "age").name, "Ada", "the first of equal ones")
  check_eq(tbl.maxBy({}), nil)
  check_error("expected a function, got nil", tbl.filter, {})
  check_error("is not a table", tbl.map, { 1 }, "name")
end

tests["tbl: arranging arrays"] = function()
  same(tbl.slice({ 1, 2, 3, 4 }, 2, 3), { 2, 3 })
  same(tbl.slice({ 1, 2, 3, 4 }, -2), { 3, 4 })
  same(tbl.slice({ 1 }, 2, 9), {})
  same(tbl.concat({ 1 }, {}, { 2, 3 }), { 1, 2, 3 })
  local list = { 1, 2 }
  same(tbl.append(list, list), { 1, 2, 1, 2 }, "a list and itself")
  check(tbl.remove(list, 1) and not tbl.remove(list, 7))
  same(list, { 2, 1, 2 })
  same(tbl.reverse({ 1, 2, 3 }), { 3, 2, 1 })
  same(tbl.unique({ 1, 2, 1, "1" }), { 1, 2, "1" })
  same(tbl.unique({ { id = 1 }, { id = 1 } }, "id"), { { id = 1 } })
  same(tbl.chunk({ 1, 2, 3, 4, 5 }, 2), { { 1, 2 }, { 3, 4 }, { 5 } })
  same(tbl.flatten({ 1, { 2, { 3 } } }), { 1, 2, { 3 } })
  same(tbl.flatten({ 1, { 2, { 3 } } }, INF), { 1, 2, 3 })
  same(tbl.zip({ 1, 2, 3 }, { "a", "b" }), { { 1, "a" }, { 2, "b" } })
  same(tbl.range(3), { 1, 2, 3 })
  same(tbl.range(5, 1, -2), { 5, 3, 1 })
  check_error("step", tbl.range, 1, 5, 0)
  check_error("step", tbl.range, 1, INF)
  same(tbl.fill(2, 0), { 0, 0 })
  local grid = tbl.fill(2, function() return tbl.fill(1, 0) end)
  check(grid[1] ~= grid[2])
  same(tbl.sortBy(tbl.shuffle(tbl.range(50))), tbl.range(50))
  check_eq(tbl.pick({}), nil)
  check_eq(tbl.pick({ 7 }), 7)
end

tests["tbl: sorting keeps the order of equal values"] = function()
  math.randomseed(5)
  for n = 0, 40 do
    local list = {}
    for i = 1, n do list[i] = { key = math.random(4), at = i } end
    for _, descending in ipairs({ false, true }) do
      local sorted = tbl.sortBy(list, "key", descending)
      check_eq(#sorted, n)
      for i = 2, n do
        local a, b = sorted[i - 1], sorted[i]
        if descending then a, b = { key = b.key, at = a.at }, { key = a.key, at = b.at } end
        check(a.key < b.key or a.key == b.key and a.at < b.at, "not stable")
      end
    end
  end
  -- What table.sort raises errors for.
  check_eq(#tbl.sortBy({ 3, "a", true, NAN, 1, "b", false, NAN }), 8)
  same(tbl.sortBy({ 2, "b", 1, "a" }), { 1, 2, "a", "b" })
end

tests["tbl: inspect"] = function()
  check_eq(tbl.inspect({ 1, "a\n\"", x = true, ["y z"] = {}, ["end"] = 1 }),
    '{ 1, "a\\n\\"", ["end"] = 1, x = true, ["y z"] = {} }')
  local t = { name = "x" }
  t.self = t
  check_eq(tbl.inspect(t), '{ name = "x", self = <cycle> }')
  check_eq(tbl.inspect({ { {} }, { { 1 } } }, 2), "{ { {} }, { {...} } }")
  check_eq(tbl.inspect({ a = 1, b = 2 }, nil, 5), "{\n  a = 1,\n  b = 2,\n}")
  check_eq(tbl.inspect("\27[31m"), '"\\027[31m"', "no escape codes")
  check_eq(tbl.inspect({ [1] = 1, [3] = 3, [1.5] = 2 }):find("nil"), nil)
end

-- Numbers and dates -------------------------------------------------------------------------

tests["math"] = function()
  check_eq(tmath.clamp(5, 1, 3), 3)
  check_eq(tmath.clamp(-5, 1, 3), 1)
  check_error("min and max", tmath.clamp, 5, 1)
  check_eq(tmath.round(2.5), 3)
  check_eq(tmath.round(-2.5), -3)
  check_eq(tmath.round(3.14159, 2), 3.14)
  check_eq(tmath.round(1234, -2), 1200)
  check_eq(tmath.round(INF), INF)
  check_eq(tmath.round(1e300, 20), 1e300)
  check_eq(tmath.sign(-3), -1)
  check_eq(tmath.lerp(10, 20, 0.5), 15)
  check_eq(tmath.lerp(0.1, 0.3, 1), 0.3, "exact at the end")
  check_eq(tmath.map(5, 0, 10, 100, 200), 150)
  check_eq(tmath.map(5, 1, 1, 7, 9), 7)
  check_eq(tmath.wrap(6, 1, 5), 1)
  check_eq(tmath.wrap(0, 1, 5), 5)
  check_eq(tmath.wrap(3, 1, 0), 1)
  check_eq(tmath.approach(0, 10, 3), 3)
  check_eq(tmath.approach(9, 10, 3), 10)
  check_eq(tmath.approach(0, -10, 3), -3)
  local once, twice = tmath.damp(0, 1, 5, 0.2), tmath.damp(tmath.damp(0, 1, 5, 0.1), 1, 5, 0.1)
  check(tmath.isClose(once, twice), "any frame rate")
  check_eq(tmath.smoothstep(0.5, 0, 1), 0.5)
  check_eq(tmath.smoothstep(2, 0, 1), 1)
  check_eq(tmath.smoothstep(1, 1, 1), 0)
  check_eq(tmath.snap(7, 5), 5)
  check_eq(tmath.distance(0, 0, 3, 4), 5)
  local rect = { x = 2, y = 2, width = 3, height = 1 }
  check(tmath.inRect(4, 2, rect) and not tmath.inRect(5, 2, rect) and not tmath.inRect(2, 3, rect))
  check_eq(tmath.sum({ 1, 2, 3 }), 6)
  check_eq(tmath.mean({ 1, 2 }), 1.5)
  check_eq(tmath.mean({}), nil)
  check_eq(tmath.median({ 3, 1, 2 }), 2)
  check_eq(tmath.median({ 4, 1, 2, 3 }), 2.5)
  same({ tmath.range({ 3, 1, 2 }) }, { 1, 3 })
  check_error("value 2 is not a number", tmath.sum, { 1, "x" })
  check_error("expected numbers", tmath.lerp, 1, nil, "x")
end

tests["date"] = function()
  same({ date.parse("2027-01-31") }, { 2027, 1, 31 })
  for _, bad in ipairs({ "2027-02-29", "2027-13-01", "2027-1-1", "x", "", "2027-00-10", 5,
    { year = 2027 }, { year = 2027, month = 1.5, day = 1 } }) do
    check_eq(date.parse(bad), nil, tostring(bad))
  end
  check_eq(date.make(2027, 3, 0), "2027-02-28")
  check_eq(date.make(2027, 14, 1), "2028-02-01")
  check_eq(date.make(2027, 0, 1), "2026-12-01")
  check_eq(date.add("2027-01-31", 1), "2027-02-01")
  check_eq(date.add("2027-01-31", 1, "months"), "2027-02-28")
  check_eq(date.add("2027-01-31", -11, "months"), "2026-02-28")
  check_eq(date.add("2028-02-29", 1, "years"), "2029-02-28")
  check_eq(date.add("2027-01-31", -2, "weeks"), "2027-01-17")
  check_error("the unit", date.add, "2027-01-31", 1, "day")
  check_error("the year", date.add, "9999-12-31", 1)
  check_error('got "nope"', date.add, "nope", 1)
  check_eq(date.diff("2026-12-31", "2027-03-01"), 60)
  check_eq(date.daysInMonth(2000, 2), 29)
  check_eq(date.daysInMonth(1900, 2), 28)
  check(date.isLeapYear(2028) and not date.isLeapYear(2100))
  check_eq(date.format("2027-01-03", "%a, %e %B %Y %d/%m %b %A %j %V %%"),
    "Sun, 3 January 2027 03/01 Jan Sunday 003 53 %")
  check_error("unknown code: %q", date.format, "2027-01-03", "%q")
  same({ date.week("2021-01-03") }, { 53, 2020 })
  same({ date.week("2024-12-30") }, { 1, 2025 })
  check_eq(date.today(), os.date("%Y-%m-%d"))
  -- Compare with the C library, for days of 200 years.
  for day = -20000, 50000, 97 do
    local time = os.date("!*t", day * 86400)
    local text = ("%04d-%02d-%02d"):format(time.year, time.month, time.day)
    check_eq(date.add("1970-01-01", day), text)
    check_eq(date.diff("1970-01-01", text), day)
    check_eq(date.weekday(text) % 7 + 1, time.wday)
    check_eq(date.format(text, "%V %j"), os.date("!%V %j", day * 86400))
  end
end

-- Files and programs --------------------------------------------------------------------------

tests["fs: paths"] = function()
  check_eq(fs.join("a", "b/", "c"), "a/b/c")
  check_eq(fs.join("a", "/b"), "/b")
  check_eq(fs.join("", "a", ""), "a")
  for path, parts in pairs({ ["/a/b.txt"] = { "b.txt", "/a", "txt", "b" }, ["a"] = { "a", ".", "", "a" },
    ["/a/"] = { "a", "/", "", "a" }, ["/"] = { "/", "/", "", "/" },
    ["x/.bashrc"] = { ".bashrc", "x", "", ".bashrc" }, ["a.tar.GZ"] = { "a.tar.GZ", ".", "gz", "a.tar" },
    ["a//b"] = { "b", "a", "", "b" } }) do
    same({ fs.basename(path), fs.dirname(path), fs.extension(path), fs.stem(path) }, parts, path)
  end
  check_eq(fs.normalize("/a/./b//../c/"), "/a/c")
  check_eq(fs.normalize("../a/../../b"), "../../b")
  check_eq(fs.normalize("/../a"), "/a")
  check_eq(fs.normalize("a/.."), ".")
  check_eq(fs.absolute("~/x"), fs.normalize(fs.home() .. "/x"))
  check_eq(fs.absolute("x"), fs.currentDirectory() .. "/x")
  check(str.endsWith(fs.configDirectory("app"), "/app"))
  check_error("letters", fs.configDirectory, "../x")
  check_error("letters", fs.dataDirectory, "..")
  check_error("NUL", fs.read, "a\0b")
  check_error("must be text, got nil", fs.read)
end

tests["fs: files"] = function()
  in_temp_folder(function(folder)
    local path = folder .. "/new/deep/file.txt"
    check(fs.write(path, "one\ntwo\n"))
    check_eq(fs.read(path), "one\ntwo\n")
    same(fs.lines(path), { "one", "two" })
    check(fs.append(path, 3))
    check_eq(fs.size(path), 9)
    local info = fs.info(path)
    check_eq(info.type, "file")
    check_eq(info.size, 9)
    check(math.abs(info.modified - os.time()) < 100, "modified: " .. info.modified)
    check_eq(fs.info(folder).type, "directory")
    check_eq(fs.info("/dev/null").type, "other")
    check(fs.exists(path) and fs.isFile(path) and not fs.isDirectory(path))
    check(fs.isDirectory(folder) and not fs.isFile(folder) and not fs.exists(folder .. "/nope"))
    check(fs.makeDirectory(folder .. "/new"), "it is there already")
    check(select(2, fs.makeDirectory(path)):find("exists"))
    check(fs.copy(path, folder .. "/copy.LUA") and fs.rename(path, folder .. "/b"))
    check(fs.write(folder .. "/.hidden", "") and fs.write(folder .. "/new/a", ""))
    local folders, files = fs.list(folder)
    same({ folders, files }, { { "new" }, { "b", "copy.LUA" } })
    same(select(2, fs.list(folder, true)), { ".hidden", "b", "copy.LUA" })
    same(fs.walk(folder), { "b", "copy.LUA", "new/a" })
    same(fs.walk(folder, { depth = 1, hidden = true }), { ".hidden", "b", "copy.LUA" })
    same(fs.walk(folder, { limit = 1 }), { "b" })
    for _, fn in ipairs({ "read", "write", "size" }) do
      local result, err = fs[fn](folder, "x")
      check(result == nil and err:find("directory"), fn .. " a folder: " .. tostring(err))
    end
    for _, fn in ipairs({ "read", "lines", "size", "list", "walk", "remove", "info" }) do
      local result, err = fs[fn](folder .. "/nope")
      check(result == nil and err:find("nope: No such"), fn .. ": " .. tostring(err))
    end
    check(not fs.remove(folder .. "/new"), "a folder that is not empty")
    check(fs.remove(folder .. "/b") and not fs.exists(folder .. "/b"))
  end)
end

tests["fs: write replaces safely"] = function()
  in_temp_folder(function(folder)
    local path, link = folder .. "/secret", folder .. "/link"
    check(fs.write(path, "old"))
    os.execute("chmod 600 " .. path .. " && ln -s secret " .. link)
    check(fs.write(link, "new"))
    check_eq(fs.read(path), "new", "links are followed")
    local listing = process.run({ "ls", "-l", folder }).output
    check(listing:find("%-rw%-%-%-%-%-%-%- [^\n]* secret\n"), "permissions: " .. listing)
    check(listing:find("link -> secret", 1, true), "the link is still there")
    same(select(2, fs.list(folder, true)), { "link", "secret" }, "nothing is left over")
    check(fs.write("/dev/null", "x"), "a device")
    check(fs.info("/dev/null").type == "other")
    -- A folder that cannot be written to. root can write anywhere.
    os.execute("chmod 500 " .. folder)
    if process.run({ "id", "-u" }).output ~= "0\n" then
      check(not fs.write(folder .. "/x", ""), "no permission")
      check_eq(fs.read(path), "new")
    end
    os.execute("chmod 700 " .. folder)
  end)
end

tests["process"] = function()
  local result = process.run({ "printf", "%s|", "a b", "$HOME", "'\"`x`", "*", "", 5 })
  check(result.ok and result.code == 0 and result.errors == "")
  check_eq(result.output, "a b|$HOME|'\"`x`|*||5|")
  check_eq(process.run({ "printf", "a\n" }).output, "a\n", "the last line break stays")
  result = process.run({ "sh", "-c", "echo out; echo err >&2; exit 3" })
  same({ result.ok, result.code, result.output, result.errors }, { false, 3, "out\n", "err\n" })
  result = process.run({ "cursed-no-such-program" })
  check(not result.ok and result.code == 127 and result.errors ~= "")
  check_eq(process.run({ "cat" }).output, "", "no input")
  check_eq(process.run({ "cat" }, { input = "x\0y\n5" }).output, "x\0y\n5")
  check_eq(process.run({ "pwd" }, { directory = "/" }).output, "/\n")
  result = process.run({ "pwd" }, { directory = "/nope'; echo" })
  check(not result.ok and result.output == "")
  check_error("unknown option", process.run, { "ls" }, { cwd = "/" })
  check_error("expected an array", process.run, "ls")
  check_error("NUL", process.run, { "echo", "a\0b" })
  check(process.find("sh"):find("/sh$") and process.find("cursed-nope") == nil)
  check_eq(process.find("$(echo sh)"), nil)
end

-- JSON ----------------------------------------------------------------------------------------

tests["json: writing"] = function()
  check_eq(json.encode({ b = { 1, 2.5, -3 }, a = true, c = json.null }),
    '{"a":true,"b":[1,2.5,-3],"c":null}')
  check_eq(json.encode({}), "{}")
  check_eq(json.encode(json.array()), "[]")
  check_eq(json.encode({ { {} } }, true), "[\n  [\n    {}\n  ]\n]")
  check_eq(json.encode({ a = 1, b = {} }, true), '{\n  "a": 1,\n  "b": {}\n}')
  check_eq(json.encode("\"\\\n\1\127/\195\177"), '"\\"\\\\\\n\\u0001\\u007f/\195\177"')
  check_eq(json.encode("a\255b\237\160\128"), '"a\239\191\189b' .. ("\239\191\189"):rep(3) .. '"')
  check_eq(json.encode({ [1] = "a", [3] = "c" }), '{"1":"a","3":"c"}', "gaps")
  for _, number in ipairs({ 0.1, 1 / 3, 1e300, 5e-324, 2 ^ 53, 123456789012345680, -1.5e-7 }) do
    check_eq(json.decode(json.encode(number)), number)
  end
  local cycle = {}
  cycle[1] = cycle
  check_error("contains itself", json.encode, cycle)
  check_error("not finite", json.encode, { INF })
  check_error("not finite", json.encode, { NAN })
  check_error("a function has no form", json.encode, { print })
  check_error("neither text", json.encode, { [true] = 1 })
  check_error("as text and as a number", json.encode, { [5] = 1, ["5"] = 2 })
end

tests["json: reading"] = function()
  same(json.decode(' { "a" : [ 1 , -2.5e+3, true, false ] , "b" : { } } '),
    { a = { 1, -2500, true, false }, b = {} })
  same(json.decode('{"a":null,"b":1}'), { b = 1 })
  local list = json.decode("[1,null,3]")
  check(#list == 3 and list[2] == json.null)
  check_eq(json.encode(json.decode("[[],{}]")), "[[],{}]")
  check_eq(json.decode('"\\u00f1\\ud83d\\ude00\\/\\n\127"'), "\195\177\240\159\152\128/\n\127")
  check_eq(json.decode('"\\ud83d\\u0041\\udc00"'), "\239\191\189A\239\191\189", "half of a pair")
  check_eq(json.decode("\239\187\1910"), 0)
  for text, needle in pairs({
    [""] = "column 1: the text ends", ["{"] = "expected a name", ["[1,]"] = "expected a value",
    ["[1 2]"] = "column 4: expected a comma", ['{"a" 1}'] = "expected a colon",
    ['{"a":1,}'] = "expected a name", ["01"] = "malformed", ["1."] = "malformed", ["-"] = "value",
    ["1e"] = "malformed", ["1.e5"] = "malformed", ["1-2"] = "malformed", [".5"] = "value", ["tru"] = "value",
    ["NaN"] = "value", ['"a'] = "without an end", ['"\\x"'] = "unknown escape", ['"\\u12"'] = "digits",
    ['"a\nb"'] = "line break", ["1 1"] = "more text", ["[\n1,\n  x]"] = "line 3, column 3",
    ["'a'"] = "value", [("["):rep(1e5)] = "too deeply",
  }) do
    local value, err = json.decode(text)
    check(value == nil and err and err:find(needle, 1, true), text:sub(1, 20) .. ": " .. tostring(err))
  end
  check_error("expected text, got nil", json.decode)
  -- Damaged text gives an error or a value, but never raises one.
  math.randomseed(7)
  local good = json.encode({ a = { 1, 2.5, "x\n\195\177" }, b = { c = json.null, d = false } }, true)
  for _ = 1, 3000 do
    local at = math.random(#good)
    local text = good:sub(1, at - 1) .. string.char(math.random(0, 255)) .. good:sub(at + math.random(0, 2))
    local ok, err = pcall(json.decode, text)
    check(ok, tostring(err))
  end
end

-- Classes and timers --------------------------------------------------------------------------

tests["class"] = function()
  local Animal = tui.class("Animal")
  function Animal:init(name) self.name = name end
  function Animal:speak() return self.name .. " says " .. self:sound() end
  function Animal.__eq(a, b) return a.name == b.name end
  local Dog = tui.class("Dog", Animal)
  function Dog:init(name, age)
    Dog.super.init(self, name)
    self.age = age
  end
  function Dog:sound() return "woof" end
  local Cat = tui.class("Cat", Animal)
  local rex = Dog("Rex", 3)
  check_eq(rex:speak(), "Rex says woof")
  check_eq(rex.age, 3)
  check(rex:is(Dog) and rex:is(Animal) and not rex:is(Cat))
  check(rex == Dog("Rex", 5), "__eq is inherited")
  check_eq(tostring(rex), "Dog")
  check_eq(tostring(Dog), "class Dog")
  function Animal.__tostring(self) return "<" .. self.name .. ">" end
  check_eq(tostring(tui.class("Bird", Animal)("Io")), "<Io>")
  check_eq(Cat("Tom").name, "Tom", "init is inherited")
  check(tui.class()() ~= nil)
  check_error("must be a class", tui.class, "X", {})
end

local function run_frames(app, count)
  local script = {}
  for i = 1, count do script[i] = function() tui.sleep(1 / 240) return nil end end
  app.target_fps = 240
  local _, err = support.run(app, script)
  check(err == nil, tostring(err))
end

tests["timer: after, every and cancel"] = function()
  local log = {}
  local function add(name) return function() log[#log + 1] = name end end
  tui.timer.after(0, add("before run"))
  local repeated
  run_frames({
    load = function()
      tui.timer.after(0, function()
        add("first")()
        tui.timer.after(0, add("nested"))
      end)
      tui.timer.after(100, add("never"))
      check(tui.timer.cancel(tui.timer.after(0, add("canceled"))))
      tui.timer.every(0.001, add("twice"), 2)
      repeated = tui.timer.every(0.001, function()
        add("self")()
        check(tui.timer.cancel(repeated))
      end)
    end,
  }, 20)
  table.sort(log)
  same(log, { "before run", "first", "nested", "self", "twice", "twice" })
  check(not tui.timer.cancel(repeated) and not tui.timer.cancel(nil))
  check_eq(require("cursed.core.schedule").count, 0, "forgotten after the app")
  check_error("expected a function", tui.timer.after, 1)
  check_error("more than 0", tui.timer.every, 0, print)
  check_error("finite", tui.timer.after, INF, print)
  check_error("times", tui.timer.every, 1, print, 0)
  check_error("returned", tui.timer.cancel, {})
end

tests["timer: wakes an app that only draws after input"] = function()
  local draws, called = 0, false
  local timeouts = {}
  local function step(term)
    timeouts[#timeouts + 1] = term.timeout
    tui.sleep(0.011)
    return nil
  end
  local _, err = support.run({
    auto_redraw = false, target_fps = 240,
    load = function() tui.timer.after(0.03, function() called = true end) end,
    draw = function() draws = draws + 1 end,
  }, { step, step, step, step, step, step })
  check(err == nil and called, "not called: " .. tostring(err))
  check_eq(draws, 2, "one frame at the start and one after the timer")
  check(timeouts[1] > 5 and timeouts[1] <= 31, "waits for the timer: " .. timeouts[1])
  check_eq(timeouts[#timeouts], -1, "then for input again")
end

support.run_tests("test_lib.lua", tests)
