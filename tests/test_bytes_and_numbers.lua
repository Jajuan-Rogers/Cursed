-- Buffer:set_bytes, OutBuf:append_int/append_float and cursed.core.sanitize.
local function find_root()
  local script = (arg and arg[0]) or "tests/test_bytes_and_numbers.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/init.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local ffi = require("ffi")
local cell = require("cursed.core.cell")
local Buffer = require("cursed.core.buffer")
local OutBuf = require("cursed.core.outbuf")
local Sanitize = require("cursed.core.sanitize")
local Console = require("cursed.core.console")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function hex(s)
  return (s:gsub(".", function(c) return string.format("%02X ", c:byte()) end))
end

-- Exact-size copy, so an out-of-bounds read is not hidden by the string's NUL.
local function to_bytes(s)
  local ptr = ffi.new("uint8_t[?]", #s + 1, 0x80)
  ffi.copy(ptr, s, #s)
  return ptr, #s
end

local PAYLOADS = {
  "Hello, world",
  "中文测试",
  "a中b文c",
  "😀 ok 🎉",
  "e\204\129a\204\128\204\129\204\130\204\131\204\132",
  "\204\129leading mark",
  "👩\226\128\141💻 zwj",
  "\194\173soft\194\160nbsp",
  "\27[31mred\27[0m",
  "\27]52;c;ZXZpbA==\7after",
  "\27_Ga=T,f=32;AAAA\27\\kgp",
  "\27P1$r\27\\dcs",
  "\15531mraw csi\1570;title\156",
  "\194\15531mutf8 csi\194\1570;x\194\156",
  "\0\1\8\9\10\13\127tail",
  "\192\175\224\128\175\240\128\128\175",
  "\237\160\128\237\191\191",
  "\244\144\128\128\245\128\128\128\255\254",
  "\194", "\228\184", "\240\159\152", "x\240\159",
  "\194\27[2J", "\228\27\155", "\191\204\129",
  "\239\191\189 real replacement char",
}

local FRAGMENTS = {
  "a", "Z", " ", "中", "😀", "\204\129", "\226\128\141", "\27", "\27[", "\27]", "\27_G",
  "\27\\", "\155", "\194\155", "\194", "\228", "\184", "\240\159", "\237\160\128", "\0", "\127",
}

local function fuzz_string(max_parts)
  local parts = {}
  for i = 1, math.random(0, max_parts) do
    if math.random(3) == 1 then
      parts[i] = string.char(math.random(0, 255))
    else
      parts[i] = FRAGMENTS[math.random(#FRAGMENTS)]
    end
  end
  return table.concat(parts)
end

-- RFC 3629 table 3-7, written independently of the decoder under test.
local function valid_span(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  local function cont(v) return v and v >= 0x80 and v <= 0xBF end
  if a < 0x80 then return 1 end
  if a >= 0xC2 and a <= 0xDF then return cont(b) and 2 or nil end
  if a >= 0xE0 and a <= 0xEF then
    if not (cont(b) and cont(c)) then return nil end
    if (a == 0xE0 and b < 0xA0) or (a == 0xED and b > 0x9F) then return nil end
    return 3
  end
  if a >= 0xF0 and a <= 0xF4 then
    if not (cont(b) and cont(c) and cont(d)) then return nil end
    if (a == 0xF0 and b < 0x90) or (a == 0xF4 and b > 0x8F) then return nil end
    return 4
  end
  return nil
end

local function reference_sanitize(s, allow_nl_tab)
  local out = {}
  local i = 1
  while i <= #s do
    local span = valid_span(s, i)
    local a, b = s:byte(i, i + 1)
    local control = a < 0x20 or a == 0x7F or (a == 0xC2 and span and b < 0xA0)
    if allow_nl_tab and (a == 9 or a == 10) then control = false end
    if span and not control then out[#out + 1] = s:sub(i, i + span - 1) end
    i = i + (span or 1)
  end
  return table.concat(out)
end

-- Buffer:set_bytes ----------------------------------------------------------

local function check_no_controls(buf, label)
  for idx = 0, buf.count - 1 do
    local c = buf.cells[idx]
    local i = 0
    while i < c.ch_len do
      local cp, next_i = Sanitize.decode(c.ch, i, c.ch_len)
      check(cp >= 0x20 and not (cp >= 0x7F and cp < 0xA0), label .. ": control byte in a cell")
      i = next_i
    end
  end
end

local function compare(s, x, y, w, h, max_width, prefill)
  local by_string, by_bytes = Buffer.new(w, h), Buffer.new(w, h)
  if prefill then
    for row = 1, h do
      by_string:set_string(1, row, prefill, 7, 8, 9)
      by_bytes:set_string(1, row, prefill, 7, 8, 9)
    end
  end
  local ptr, len = to_bytes(s)
  local expected = by_string:set_string(x, y, s, 0x02FF0000, 0x0200FF00, 5, max_width)
  local actual = by_bytes:set_bytes(x, y, ptr, len, 0x02FF0000, 0x0200FF00, 5, max_width)
  local label = string.format("[%s] x=%s y=%s w=%d max=%s", hex(s), x, y, w, tostring(max_width))
  check(actual == expected, "written columns differ: " .. label)
  local size = by_string.count * cell.CELL_SIZE
  check(ffi.string(by_string.cells, size) == ffi.string(by_bytes.cells, size),
    "cells differ: " .. label)
  check_no_controls(by_bytes, label)
end

local function test_set_bytes_parity()
  for _, s in ipairs(PAYLOADS) do
    for x = -3, 9 do
      compare(s, x, 1, 8, 2, nil)
      compare(s, x, 2, 8, 2, 3, "中中中中")
      compare(s, x, 1, 8, 1, 4, "a中中中b")
    end
    compare(s, 1, 1, 40, 1)
    compare(s, 1, 1, 1, 1)
    compare(s, 1, 1, 0, 0)
  end
  for _ = 1, 4000 do
    compare(fuzz_string(12), math.random(-4, 12), math.random(0, 3), math.random(0, 12), 2,
      math.random(2) == 1 and math.random(-1, 10) or nil,
      math.random(2) == 1 and "中文😀中文" or nil)
  end
end

local function test_set_bytes_arguments()
  local buf = Buffer.new(4, 1)
  local ptr = to_bytes("abcdef")
  check(buf:set_bytes(1, 1, nil, 3) == 0, "nil pointer")
  check(buf:set_bytes(1, 1, ffi.cast("const uint8_t *", nil), 3) == 0, "NULL pointer")
  check(buf:set_bytes(1, 1, "abc", 3) == 0, "Lua strings belong to set_string")
  for _, len in ipairs({ 0, -1, 0 / 0, math.huge, -math.huge }) do
    check(buf:set_bytes(1, 1, ptr, len) == 0, "unusable length")
  end
  check(buf:set_bytes(1, 1, ptr) == 0, "missing length")
  check(buf:set_bytes(0 / 0, math.huge, ptr, 3) == 0, "non-finite position")
  check(buf:set_bytes(1, 1, ptr, 2.9) == 2, "fractional length is floored")
  check(buf:set_bytes(1, 1, ptr, 6) == 4, "clipped to the width")

  -- A sequence cut by `len` must not be completed from the bytes behind it.
  buf:clear()
  buf:set_bytes(1, 1, (to_bytes("中")), 2)
  check(buf:get_cell(1, 1).ch_len == 1 and buf:get_cell(1, 1).width == 1, "read past len")
end

-- OutBuf numbers --------------------------------------------------------------

local function test_append_int()
  local out = OutBuf.new(16)
  local function int(v)
    out:reset()
    check(out:append_int(v) == out.pos and out.len == out.pos, "append_int must return pos")
    return out:get_string()
  end
  local cases = {
    { 0, "0" }, { -0.0, "0" }, { 7, "7" }, { 10, "10" }, { 99, "99" }, { 100, "100" },
    { -1, "-1" }, { -42, "-42" }, { -100, "-100" }, { 1.9, "1" }, { -1.5, "-2" }, { -0.5, "-1" },
    { 2147483648, "2147483648" }, { -2147483649, "-2147483649" },
    { 9007199254740991, "9007199254740991" }, { -9007199254740991, "-9007199254740991" },
    { 9007199254740992, "9007199254740992" }, { -9007199254740992, "-9007199254740992" },
    { 1e300, string.format("%.0f", 1e300) }, { -1e300, string.format("%.0f", -1e300) },
    { 0 / 0, "nan" }, { math.huge, "inf" }, { -math.huge, "-inf" },
  }
  for _, case in ipairs(cases) do
    check(int(case[1]) == case[2], "append_int " .. case[2] .. " gave " .. int(case[1]))
  end
  -- arm64 traces once wrote wrong digits for magnitudes from 2^31 up. Which loop
  -- got compiled varied between runs, so each window is swept until it is hot.
  check(int(-20127601287811) == "-20127601287811", "append_int -20127601287811")
  for _, method in ipairs({ "append_int", "append_uint", "append_float" }) do
    local append = out[method]
    for _, base in ipairs({ 2 ^ 31, 2 ^ 32, 1e13, 20127601287811, 2 ^ 52 }) do
      for d = -500, 500 do
        for sign = -1, 1, 2 do
          local v = sign * (base + d)
          out:reset()
          append(out, v, 0)
          local want = string.format("%.0f", v)
          check(out:get_string() == want, method .. " " .. want .. " gave " .. hex(out:get_string()))
        end
      end
    end
  end
  math.randomseed(20261228)
  for _ = 1, 20000 do
    local v = math.floor((math.random() - 0.5) * 10 ^ math.random(1, 16))
    if v == 0 then v = 0 end
    check(int(v) == string.format("%.0f", v), "append_int fuzz " .. string.format("%.0f", v))
  end
end

local function test_append_float()
  local out = OutBuf.new(16)
  local function float(v, d)
    out:reset()
    check(out:append_float(v, d) == out.pos and out.len == out.pos, "append_float must return pos")
    return out:get_string()
  end
  local cases = {
    { 0, 0, "0" }, { -0.0, 0, "0" }, { -0.0, 2, "0.00" }, { 1.999, 2, "2.00" },
    { 9.999, 2, "10.00" }, { 9.999, 3, "9.999" }, { -9.999, 2, "-10.00" }, { 99.95, 0, "100" },
    { 0.5, 0, "1" }, { -0.5, 0, "-1" }, { -0.4, 0, "0" }, { -0.001, 2, "0.00" },
    { 0.49999999999999994, 0, "0" }, { 0.05, 1, "0.1" }, { 1.05, 6, "1.050000" },
    { 3.14159, nil, "3.14" }, { 1.5, -3, "2" }, { 1.25, 99, "1.250000" }, { 1.25, 1.9, "1.3" },
    { 1.25, 0 / 0, "1" }, { 1.25, math.huge, "1.250000" }, { 1.25, -math.huge, "1" },
    { 4503599627370495.5, 1, "4503599627370495.5" }, { 9007199254740991, 2, "9007199254740991.00" },
    { 9007199254740992, 1, "9007199254740992.0" }, { -2 ^ 60, 0, "-1152921504606846976" },
    { 1e300, 6, string.format("%.6f", 1e300) }, { -1.7976931348623157e308, 6,
      string.format("%.6f", -1.7976931348623157e308) }, { 5e-324, 6, "0.000000" },
    { 0 / 0, 2, "nan" }, { math.huge, 2, "inf" }, { -math.huge, 0, "-inf" },
  }
  for _, case in ipairs(cases) do
    local got = float(case[1], case[2])
    check(got == case[3], "append_float " .. case[3] .. " gave " .. got)
  end
  for d = 0, 6 do
    check(float(-1.5, d) == (d == 0 and "-2" or string.format("%." .. d .. "f", -1.5)),
      "decimals " .. d)
    for _ = 1, 4000 do
      local v = (math.random() - 0.5) * 10 ^ math.random(-3, 9)
      local s = float(v, d)
      check(s:match(d == 0 and "^%-?%d+$" or "^%-?%d+%.(%d+)$"), "append_float shape " .. s)
      check(d == 0 or #s:match("%.(%d+)$") == d, "append_float width " .. s)
      check(math.abs(tonumber(s) - v) <= 0.5 * 10 ^ -d + math.abs(v) * 1e-15,
        string.format("append_float(%.17g, %d) gave %s", v, d, s))
    end
  end
end

-- Allocations -----------------------------------------------------------------

-- Compiled traces are charged to the same counter, so the smallest of several
-- windows is the steady state.
local function steady_alloc(fn)
  for _ = 1, 5000 do fn() end
  local best = math.huge
  for _ = 1, 20 do
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    for _ = 1, 1000 do fn() end
    local used = (collectgarbage("count") - before) * 1024
    collectgarbage("restart")
    if used < best then best = used end
  end
  return best
end

local function test_zero_alloc()
  local out = OutBuf.new(256)
  local tick = 0
  local used = steady_alloc(function()
    tick = tick + 1
    out:reset()
    out:append_int(-tick * 37)
    out:append_int(9007199254740991)
    out:append_float(-tick * 0.137, 3)
    out:append_float(9.999, 2)
  end)
  check(used == 0, "OutBuf number formatting allocates: " .. used .. " bytes per 1000 calls")

  for _, s in ipairs({ ("HelloWorld"):rep(8), ("中文测试"):rep(10),
    ("a中e\204\129😀\27[31m\194\155\155\224\128"):rep(6) }) do
    local buf = Buffer.new(80, 1)
    local ptr, len = to_bytes(s)
    used = steady_alloc(function() buf:set_bytes(1, 1, ptr, len, 1, 2, 3, 80) end)
    check(used == 0, "set_bytes allocates: " .. used .. " bytes per 1000 calls")
  end
end

-- Sanitizer -------------------------------------------------------------------

local function test_sanitizer()
  local function verify(s)
    for _, allow in ipairs({ false, true }) do
      local got = Sanitize.text(s, allow)
      check(got == reference_sanitize(s, allow), "sanitizer mismatch for " .. hex(s))
      check(Sanitize.text(got, allow) == got, "sanitizer must be idempotent")
    end
    local ptr, len = to_bytes(s)
    for i = 0, len - 1 do
      local cp, next_i = Sanitize.decode(ptr, i, len)
      local want, want_next = cell.decode_utf8(s, i + 1)
      check(cp == want and next_i == want_next - 1, "decoders disagree on " .. hex(s))
    end
  end
  for _, s in ipairs(PAYLOADS) do verify(s) end
  for _ = 1, 4000 do verify(fuzz_string(16)) end
  check(Sanitize.text("\237\160\128\224\128\175ok") == "ok", "surrogates and overlongs are dropped")

  -- What an application would print to stderr after a failed run.
  local ok, err = pcall(error, "bad file '\27]0;pwned\7\27_Ga=d\27\\\155\194\155.png'\n\tat x", 0)
  local safe = Sanitize.text(err, true)
  check(not ok and safe == "bad file ']0;pwned_Ga=d\\.png'\n\tat x", "error text: " .. safe)
  check(Sanitize.text(nil) == "nil" and Sanitize.text("") == "", "non-string errors")
  check(Sanitize.text(setmetatable({}, { __tostring = function() return "\27[2Jx" end })) == "[2Jx",
    "error objects")

  local out = OutBuf.new(16)
  Sanitize.append_slice(out, "x\27[y中z", 2, 7)
  check(out:get_string() == "[y中", "append_slice bounds")
end

local function test_console_uses_strict_utf8()
  local chunks = {}
  local console = Console.new({
    color_system = "none", is_tty = true, term = "xterm-256color", width = 20, height = 4,
    write_fn = function(ptr, len)
      chunks[#chunks + 1] = ffi.string(ptr, len)
      return len
    end,
  })
  console:write("a\237\160\128b\224\128\175c\244\144\128\128d中")
  check(table.concat(chunks) == "abcd中", "console must drop malformed UTF-8")

  chunks = {}
  console:rule("\239\191\189")
  local line = table.concat(chunks):gsub("\27%[[%d;]*m", ""):gsub("[\r\n]", "")
  check(cell.string_width(line) == 20, "U+FFFD in a title must be measured")
end

math.randomseed(20261228)
test_set_bytes_parity()
test_set_bytes_arguments()
test_append_int()
test_append_float()
test_zero_alloc()
test_sanitizer()
test_console_uses_strict_utf8()

print("[PASS] test_bytes_and_numbers.lua")
return true
