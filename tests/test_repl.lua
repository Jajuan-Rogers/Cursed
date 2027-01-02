local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Block = require("cursed.widgets.block")
local Repl = require("cursed.widgets.repl")
local posix = require("cursed.ffi.posix")

local REVERSE = 0x20
local real_dump = string.dump

-- The output lines, oldest first.
local function output(repl)
  local lines = {}
  local count = repl:lines_count()
  for i = 1, count do lines[i] = repl._lines[(repl._last - count + i - 1) % repl._max_lines + 1] end
  return lines
end

-- What evaluating a line adds below its echo.
local function eval(repl, line)
  repl:clear()
  repl:submit(line)
  local lines = output(repl)
  table.remove(lines, 1)
  return table.concat(lines, "\n")
end

local function draw(repl, width, height, rect)
  local buffer = Buffer.new(width, height)
  buffer:fill(1, 1, width, height, 0, 0, 0, "#")
  repl:render(Frame.new({ buffer = buffer }), rect or { x = 1, y = 1, width = width, height = height })
  return buffer
end

local function cell_text(buffer, x, y)
  local c = buffer:get_cell(x, y)
  return ffi.string(c.ch, c.ch_len)
end

local function row(buffer, y)
  local parts = {}
  for x = 1, buffer.width do parts[x] = cell_text(buffer, x, y) end
  return (table.concat(parts):gsub(" +$", ""))
end

local function cursor_of(buffer)
  for y = 1, buffer.height do
    for x = 1, buffer.width do
      if buffer:get_cell(x, y).attrs == REVERSE then return x, y end
    end
  end
end

local function keys(repl, ...)
  for i = 1, select("#", ...) do check(repl:handle_key((select(i, ...))), "key " .. i) end
end

local function type_text(repl, text)
  for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do repl:handle_key(char) end
end

local CTRL = { ctrl = true }
local tests = {}

-- Evaluation

function tests.expressions_and_statements()
  local r = Repl.new()
  check_eq(eval(r, "1 + 1"), "2", "expression")
  check_eq(eval(r, "1, nil, 'x', nil"), "1    nil    x    nil", "several values")
  check_eq(eval(r, "nil"), "nil", "nil")
  check_eq(eval(r, "local a = 1"), "", "statement")
  check_eq(eval(r, "local a = 2; return a * 2"), "4", "return")
  check_eq(eval(r, "'a\\nb'"), "a\nb", "several lines")
  check_eq(eval(r, "print('a', 1, nil) print()"), "a    1    nil\n", "print")
  check_eq(eval(r, "print('a') return 'b'"), "a\nb", "print and return")
end

function tests.errors()
  local r = Repl.new()
  check(eval(r, "local"):find("^syntax error: "), "syntax error")
  check_eq(eval(r, "error('boom', 0)"), "error: boom", "runtime error")
  check(eval(r, "error({})"):find("^error: table"), "error object")
  check_eq(eval(r, "error()"), "error: nil", "nil error")
  check(eval(r, ("x"):rep(70000)):find("too long", 1, true), "long line")
  local buffer = draw(r, 20, 5)
  check(buffer:get_cell(1, 2).fg ~= 0, "errors are colored")
end

function tests.environment()
  local a = Repl.new({ env = { answer = 42, double = function(x) return x * 2 end, _G = "no" } })
  local b = Repl.new()
  eval(a, "x = 5")
  check_eq(eval(a, "x, _G.x"), "5    5", "globals persist")
  check_eq(eval(a, "double(answer)"), "84", "env")
  check_eq(eval(b, "x, answer"), "nil    nil", "separate for every REPL")
  check(rawget(_G, "x") == nil, "leaked into the host")
end

function tests.unrestricted_mode()
  local r = Repl.new({ sandbox = false })
  check_eq(eval(r, "type(os.time), type(require)"), "function    function", "globals")
  check_eq(eval(r, "print('hi')"), "hi", "print")
  check_eq(eval(r, "1, nil"), "1    nil", "trailing nil")
  check_eq(eval(Repl.new({ sandbox = false, env = { v = 1 } }), "v, os"), "1    nil", "env only")
end

function tests.custom_mode()
  local seen
  local r = Repl.new({ mode = "custom", eval = function(line, self)
    seen = line
    if line == "fail" then error("bad", 0) end
    if line == "nested" then return tostring(self:submit("x")) end
    if line == "append" then self:append("direct") return nil end
    return line:upper()
  end })
  check_eq(eval(r, "abc"), "ABC", "result")
  check_eq(seen, "abc", "argument")
  check_eq(eval(r, "fail"), "error: bad", "error")
  check_eq(eval(r, "append"), "direct", "append")
  check_eq(eval(r, "nested"), "error: already evaluating\nfalse", "nested")
  check_eq(eval(r, "abc"), "ABC", "afterwards")
end

function tests.output_is_limited()
  local r = Repl.new({ max_output_bytes = 100, max_lines = 50 })
  local text = eval(r, "print(('x'):rep(1e6))")
  check_eq(text, ("x"):rep(100) .. "\n... output truncated", "one long line")
  text = eval(r, "for i = 1, 1000 do print(i) end")
  check(text:find("output truncated$") and #text < 200, "many lines")
  text = eval(r, "for i = 1, 200 do print() end")
  check(r:lines_count() <= 50, "empty lines")
  check_eq(eval(r, "1"), "1", "the limit is per evaluation")
  for i = 1, 80 do r:append("line " .. i) end
  check_eq(r:lines_count(), 50, "max_lines")
  check_eq(output(r)[50], "line 80", "newest line")
  check_eq(output(r)[1], "line 31", "oldest line")
end

-- Sandbox

-- The host must be unchanged after every evaluation.
local function hostile(repl, line, expected)
  local start = posix.monotonic_sec()
  local text = eval(repl, line)
  local elapsed = posix.monotonic_sec() - start
  check(text:find(expected), line .. ": expected " .. expected .. ", got " .. text:sub(1, 200))
  check(elapsed < 5, line .. " took " .. elapsed .. " s")
  check(debug.gethook() == nil, line .. ": the hook is still set")
  check(("").dump == real_dump, line .. ": string methods changed")
end

function tests.sandbox_hides_dangerous_globals()
  local r = Repl.new()
  for name in ([[os io ffi debug package require dofile loadfile load loadstring getfenv setfenv
    getmetatable setmetatable rawget rawset rawequal collectgarbage newproxy module jit
    coroutine gcinfo arg]]):gmatch("%S+") do
    hostile(r, name, "^nil$")
    hostile(r, "_G." .. name, "^nil$")
  end
  hostile(r, "os.execute('true')", "^error: .*nil value")
  hostile(r, "io.open('/etc/passwd')", "^error: .*nil value")
  hostile(r, "require('ffi')", "^error: .*nil value")
  hostile(r, "debug.getinfo(1)", "^error: .*nil value")
  hostile(r, "getmetatable('')", "^error: .*nil value")
  hostile(r, "string.dump(function() end)", "^error: .*nil value")
  hostile(r, "('').dump(function() end)", "^error: .*nil value")
  hostile(r, "_G == _G._G", "^true$")
  hostile(r, "table.move, table.foreach, math.randomseed", "^nil    nil    nil$")
end

function tests.sandbox_rejects_bytecode()
  local r = Repl.new()
  hostile(r, real_dump(function() return 1 end), "^syntax error: bytecode is not allowed$")
  hostile(r, "\27LJ\2\0", "^syntax error: bytecode is not allowed$")
  hostile(r, " \27LJ", "^syntax error: bytecode is not allowed$")
end

function tests.sandbox_libraries_are_read_only()
  local r = Repl.new()
  hostile(r, "string.rep = 1", "read%-only")
  hostile(r, "math.floor = nil", "read%-only")
  hostile(r, "table.insert(string, 'x') return 1", ".")
  check_eq(eval(Repl.new(), "string[1]"), "nil", "shared between REPLs")
  check_eq(math.floor(1.5), 1, "host library")
end

function tests.endless_loops_time_out()
  local r = Repl.new({ max_instructions = 50000 })
  for _, line in ipairs({
    "while true do end",
    "repeat until false",
    "for i = 1, 1e300 do end",
    "while true do pcall(function() while true do end end) end",
    "xpcall(function() while true do end end, function() while true do end end)",
    "xpcall(function() error('x') end, function() while true do end end)",
    "local function f() pcall(f) f() end f()",
    "local function f() return f() end f()",
    "table.sort({ 3, 2, 1, 5, 4 }, function() while true do end end)",
    "('aaaa'):gsub('a', function() while true do end end)",
    "while true do print('x') end",
  }) do
    hostile(r, line, "timeout: ")
  end
  hostile(r, "1", "^1$")
end

-- One concatenation is one instruction, which the hook can't interrupt.
function tests.concatenation_bombs()
  local r = Repl.new()
  local before = collectgarbage("count")
  collectgarbage("stop")
  for _, line in ipairs({
    "local s = ('x'):rep(16e6) return #(s" .. (" .. s"):rep(90) .. ")",
    "local s = ('x'):rep(16e6) return #(s" .. ("..s"):rep(60) .. ")",
    "local s = ('x'):rep(1e6) --[[ ' ]] local q = '\\'' .. [==[ ]] ]==] return #(s"
      .. (" .. s"):rep(90) .. ")",
  }) do
    hostile(r, line, "^error: memory limit exceeded$")
  end
  local grown = collectgarbage("count") - before
  collectgarbage("restart")
  collectgarbage()
  check(grown < 3 * 131072, "a concatenation allocated " .. grown .. " KB")

  for line, expected in pairs({
    ["'a'..1 ..2 .. 'b'"] = "^a12b$",
    ["1 ..2"] = "^12$",
    ["'x..y' .. \"\\\"..\" .. [[..]] .. [=[]..]=]"] = '^x%.%.y"%.%.%.%.%]%.%.$',
    ["#(('x'):rep(9000) .. ('y'):rep(9000) .. 'z')"] = "^18001$",
    ["(function(...) return select('#', ...) .. '' end)(1, 2)"] = "^2$",
    ["'a' .. nil"] = "attempt to concatenate a nil value",
    ["'a' .. 'b' -- .. 'c'"] = "^ab$",
    ["0x1p4 .. 'a' .. 1e+2 .. .5"] = "^16a1000%.5$",
    ["__cursed_concat"] = "reserved",
    ["local a = {'b'} return a[1]..a[1]"] = "^bb$",
  }) do
    hostile(r, line, expected)
  end
end

function tests.memory_and_cpu_bombs()
  local r = Repl.new()
  hostile(r, "local s = 'x' while true do s = s .. s end", "^error: memory limit exceeded$")
  hostile(r, "local s = 'x' while true do pcall(function() s = s .. s end) end", "^error: memory limit")
  hostile(r, "('x'):rep(1e9)", "too long")
  hostile(r, "string.rep('x', 1e300)", "too long")
  hostile(r, "string.rep('x', 0/0)", "too long")
  hostile(r, "local s = ('x'):rep(1e6) local t = {} for i = 1, 100 do t[i] = s end return table.concat(t)", "too long")
  hostile(r, "('x'):rep(1e6):gsub('x', ('y'):rep(1e6))", "too long")
  hostile(r, "('a'):rep(40):find(('a*'):rep(30) .. 'b')", "too complex")
  hostile(r, "('a'):rep(1e5):match('(.-)(.-)(.-)b')", "too complex")
  hostile(r, "(''):find(('a*'):rep(80000))", "too complex")
  hostile(r, "string.find('', ('a*'):rep(1000))", "too complex")
  hostile(r, "string.match('', ('a?'):rep(1000))", "too complex")
  hostile(r, "string.gmatch('', ('a-'):rep(1000))", "too complex")
  hostile(r, "string.gsub('', ('a+'):rep(1000), '')", "too complex")
  hostile(r, "string.find('', ('a'):rep(5000))", "too complex")
  local before = collectgarbage("count")
  hostile(r, "('a'):rep(1000):gsub('.', function() return ('x'):rep(3000000) end)", "too long")
  hostile(r, "('a'):rep(1000):gsub('.', { a = ('x'):rep(3000000) })", "too long")
  hostile(r, "('a'):rep(3000000):gsub('', { [''] = 'x' })", "^timeout: ")
  hostile(Repl.new({ max_instructions = 1e9 }), "('a'):rep(3000000):gsub('', { [''] = 'x' })",
    "too many matches")
  collectgarbage()
  check(collectgarbage("count") - before < 65536, "memory is released")
  hostile(r, "string.format('%999999999s', '')", "too long")
  hostile(r, "('%.99999999f'):format(1)", "too long")
  hostile(r, "string.format(('%s'):rep(20), unpack({ ('x'):rep(1e6), ('y'):rep(16e6) }))", "too long")
  hostile(r, "string.format('%5.1f|%-3s|%%|%q|%d', 2.25, 'a', 'b', 7)", '^  2%.[23]|a  |%%|"b"|7$')
  hostile(r, "('abc'):gsub('%w', function(c) if c ~= 'b' then return c .. c end end)", "^aabcc    3$")
  hostile(r, "table.insert({}, -2147483648, 1)", "out of bounds")
  hostile(r, "#('x'):rep(100, ',')", "^199$")
  hostile(r, "('key = value'):match('^(%w+)%s*=%s*(%w+)$')", "^key    value$")
  hostile(r, "('hello world'):gsub('%w+', { hello = 'bye' })", "^bye world    2$")
  hostile(r, "table.concat({ 1, 2, 3 }, '-', 2)", "^2%-3$")
  hostile(r, "local t = { 1, 3 } table.insert(t, 2, 2) return unpack(t)", "^1    2    3$")
end

function tests.the_previous_hook_is_restored()
  local r = Repl.new()
  local function previous() end
  debug.sethook(previous, "", 1000000)
  local ok, err = pcall(function()
    for _, line in ipairs({ "1", "error('x')", "while true do end" }) do
      eval(r, line)
      local fn, _, count = debug.gethook()
      check(fn == previous and count == 1000000, line)
    end
  end)
  debug.sethook()
  if not ok then error(err, 0) end
end

-- Editing

function tests.editing()
  local r = Repl.new()
  type_text(r, "hello")
  check_eq(r:input(), "hello", "typed")
  keys(r, "left", "left", "X")
  check_eq(r:input(), "helXlo", "insert")
  keys(r, "backspace", "delete")
  check_eq(r:input(), "helo", "backspace and delete")
  keys(r, "home", "backspace", "left", "A", "end", "right", "delete", "Z")
  check_eq(r:input(), "AheloZ", "home and end")
  r:handle_key("a", CTRL)
  keys(r, "1")
  r:handle_key("e", CTRL)
  keys(r, "2")
  check_eq(r:input(), "1AheloZ2", "Ctrl+A and Ctrl+E")
  r:set_input("one two  three  ")
  r:handle_key("w", CTRL)
  check_eq(r:input(), "one two  ", "Ctrl+W")
  r:handle_key("w", CTRL)
  check_eq(r:input(), "one ", "Ctrl+W again")
  r:set_input("abcdef")
  keys(r, "left", "left")
  r:handle_key("k", CTRL)
  check_eq(r:input(), "abcd", "Ctrl+K")
  keys(r, "left")
  r:handle_key("u", CTRL)
  check_eq(r:input(), "d", "Ctrl+U")
  r:append("x")
  r:handle_key("l", CTRL)
  check_eq(r:lines_count(), 0, "Ctrl+L")
  check_eq(r:input(), "d", "Ctrl+L keeps the input")
end

function tests.unused_keys()
  local r = Repl.new()
  for _, key in ipairs({ "tab", "esc", "f1", "", "\27", "\194\155", "\255", "ab" }) do
    check_eq(r:handle_key(key), false, "key " .. key)
  end
  check_eq(r:handle_key("x", CTRL), false, "Ctrl+X")
  check_eq(r:handle_key("a", { alt = true }), false, "Alt+A")
  check_eq(r:handle_key(nil), false, "nil")
  check_eq(r:input(), "", "nothing inserted")
end

function tests.unicode_editing()
  local r = Repl.new()
  type_text(r, "\230\151\165e\204\129x")
  keys(r, "left", "backspace")
  check_eq(r:input(), "\230\151\165x", "the mark goes with its base")
  keys(r, "backspace")
  check_eq(r:input(), "x", "wide glyph")
  type_text(r, ("\230\151\165"):rep(3000))
  check(#r:input() <= 4096, "input limit")
end

function tests.history()
  local r = Repl.new({ max_history = 3 })
  for _, line in ipairs({ "1", "2", "2", "  ", "3", "4" }) do r:submit(line) end
  check_eq(table.concat(r:history(), ","), "2,3,4", "entries")
  type_text(r, "draft")
  keys(r, "up")
  check_eq(r:input(), "4", "newest")
  keys(r, "up", "up", "up", "up")
  check_eq(r:input(), "2", "oldest")
  type_text(r, "!")
  keys(r, "down", "down", "down", "down")
  check_eq(r:input(), "draft", "draft")
  check_eq(table.concat(r:history(), ","), "2,3,4", "unchanged by editing")
  r:history()[1] = "x"
  check_eq(r:history()[1], "2", "a copy")
  r:set_input("5 + 5")
  keys(r, "enter")
  check_eq(r:input(), "", "enter clears the input")
  check_eq(output(r)[r:lines_count()], "10", "enter evaluates")
end

-- Drawing

function tests.layout()
  local r = Repl.new()
  r:append("one")
  type_text(r, "ab")
  local buffer = draw(r, 10, 4)
  check_eq(row(buffer, 1), "one", "output")
  check_eq(row(buffer, 2), "> ab", "prompt")
  check_eq(row(buffer, 3), "", "blank")
  local x, y = cursor_of(buffer)
  check(x == 5 and y == 2, "cursor")
  r:set_focused(false)
  check_eq(cursor_of(draw(r, 10, 4)), nil, "no cursor without focus")
  r:set_prompt("lua: ")
  check_eq(row(draw(r, 10, 4), 2), "lua: ab", "new prompt")
end

function tests.long_input_scrolls_sideways()
  local r = Repl.new()
  r:set_input("abcdefghijklmnop")
  local buffer = draw(r, 6, 1)
  check_eq(row(buffer, 1), "lmnop", "end of the input")
  check_eq(cursor_of(buffer), 6, "cursor at the end")
  keys(r, "home")
  check_eq(cursor_of(draw(r, 6, 1)), 1, "cursor at the start")
  for _ = 1, 17 do
    check(cursor_of(draw(r, 6, 1)), "the cursor is visible")
    r:handle_key("right")
  end
  r:set_input(("\230\151\165"):rep(10))
  for width = 1, 7 do
    for _ = 1, 11 do
      check(cursor_of(draw(r, width, 1)), "cursor among wide glyphs at width " .. width)
      r:handle_key("left")
    end
    keys(r, "end")
  end
end

function tests.scrolling()
  local r = Repl.new()
  for i = 1, 20 do r:append("line " .. i) end
  local buffer = draw(r, 12, 5)
  check(row(buffer, 1):find("^line 17"), "bottom: " .. row(buffer, 1))
  check(row(buffer, 5):find("^>"), "prompt")
  check(r:handle_wheel(0, 1), "wheel")
  check(row(draw(r, 12, 5), 1):find("^line 14"), "after the wheel")
  r:append("new")
  check(row(draw(r, 12, 5), 1):find("^line 14"), "anchored")
  keys(r, "pageup")
  check(row(draw(r, 12, 5), 1):find("^line 10"), "page up")
  for _ = 1, 10 do r:handle_key("pageup") end
  check(row(draw(r, 12, 5), 1):find("^line 1 "), "top")
  check_eq(r:handle_wheel(0, 1), false, "already at the top")
  check(r:handle_mouse(12, 5, "left"), "scrollbar")
  check_eq(r:handle_mouse(1, 1, "left"), false, "click on the text")
  check_eq(r:handle_wheel(0, 0 / 0), false, "NaN")
  r:submit("1")
  check(row(draw(r, 12, 5), 5):find("^>"), "submit scrolls down")
end

function tests.clips_to_its_rect()
  local plain, framed = Repl.new(), Repl.new({ prompt = "a long prompt> " },
    Block.new({ borders = "all" }))
  for _, r in ipairs({ plain, framed }) do
    for i = 1, 10 do r:append(("\230\151\165x"):rep(i)) end
    r:set_input("some \230\151\165 input that is long")
    for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 4, 3 }, { 2, 1 }, { 1, 5 }, { 9, 20 } }) do
      for _, origin in ipairs({ { 3, 2 }, { -1, 0 }, { 11, 6 } }) do
        local rect = { x = origin[1], y = origin[2], width = size[1], height = size[2] }
        local buffer = draw(r, 12, 7, rect)
        for y = 1, 7 do
          for x = 1, 12 do
            local inside = x >= rect.x and x < rect.x + rect.width
              and y >= rect.y and y < rect.y + rect.height
            if not inside then check_eq(cell_text(buffer, x, y), "#", "outside " .. x .. "," .. y) end
          end
        end
      end
    end
  end
end

function tests.hostile_text_is_sanitized()
  local r = Repl.new({ mode = "custom", eval = function(line) return line end })
  for _, payload in ipairs(support.PAYLOADS) do
    r:clear()
    r:append(payload)
    r:submit(payload)
    r:set_input(payload)
    r:set_prompt(payload)
    local buffer = draw(r, 60, 12)
    for y = 1, 12 do
      local text = row(buffer, y)
      check(not text:find("[%z\1-\31\127]") and not text:find("\194[\128-\159]"), "control byte drawn")
    end
  end
  local lua = Repl.new()
  local text = eval(lua, "'\\27]52;c;AAAA\\7' .. string.char(27, 91, 51, 49, 109)")
  check(not text:find("[\1-\9\11-\31]"), "escape in a result")
end

function tests.options()
  check_error("unknown option: bogus", Repl.new, { bogus = 1 })
  check_error("unknown mode", Repl.new, { mode = "python" })
  check_error("needs an eval function", Repl.new, { mode = "custom" })
  check_error("eval needs mode", Repl.new, { eval = print })
  check_error("env must be a table", Repl.new, { env = 1 })
  for _, name in ipairs({ "max_instructions", "max_lines", "max_output_bytes" }) do
    check_error(name, Repl.new, { [name] = 0 })
    check_error(name, Repl.new, { [name] = 1.5 })
    check_error(name, Repl.new, { [name] = 0 / 0 })
  end
  check_error("submit expects a string", Repl.new().submit, Repl.new(), 1)
end

support.run_tests("tests/test_repl.lua", tests)
