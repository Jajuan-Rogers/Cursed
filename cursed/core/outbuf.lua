local ffi = require("ffi")
local band = require("bit").band

local OutBuf = {}
OutBuf.__index = OutBuf

local function finite(value)
  if value == nil then return false end
  if value ~= value then return false end
  if value == math.huge or value == -math.huge then return false end
  return true
end

local MAX_OUTBUF_CAP = 536870912

function OutBuf.new(cap)
  local n = tonumber(cap)
  if not finite(n) then n = 256 end
  cap = math.floor(n)
  if cap < 16 then cap = 16 end
  if cap > MAX_OUTBUF_CAP then
    error("OutBuf capacity overflow", 2)
  end
  -- Not a tail call: LuaJIT can't record one to a builtin with side effects when it
  -- returns below the frame where the trace started (NYI: return to lower frame).
  local self = setmetatable({
    buf = ffi.new("uint8_t[?]", cap),
    cap = cap,
    pos = 0,
    len = 0,
  }, OutBuf)
  return self
end

function OutBuf:reset()
  self.pos = 0
  self.len = 0
  return self
end

-- Grows to hold `needed` (<= MAX_OUTBUF_CAP) bytes. Returns true, or nil and an error
-- when out of memory. Only the C function ffi.new runs directly under pcall; see
-- try_ensure.
local function grow(self, needed)
  local cap = self.cap
  while cap < needed do
    cap = cap * 2
    if cap > MAX_OUTBUF_CAP then
      cap = MAX_OUTBUF_CAP
      break
    end
  end
  local ok, new_buf = pcall(ffi.new, "uint8_t[?]", cap)
  if not ok then return nil, tostring(new_buf) end
  if self.pos > 0 then
    ffi.copy(new_buf, self.buf, self.pos)
  end
  self.buf = new_buf
  self.cap = cap
  return true
end

function OutBuf:ensure(extra)
  if extra == nil then return end
  if not finite(extra) then
    error("OutBuf:ensure requires finite size", 2)
  end
  if extra <= 0 then return end
  local needed = self.pos + extra
  if not finite(needed) or needed > MAX_OUTBUF_CAP then
    error("OutBuf capacity overflow", 2)
  end
  if needed <= self.cap then return end
  local ok, err = grow(self, needed)
  if not ok then error(err, 2) end
end

-- Like ensure, but returns true, or nil and an error, instead of raising. Use this
-- instead of pcall(out.ensure, ...): a trace that starts inside a Lua function called
-- by pcall can't record the return to pcall (NYI: return to lower frame).
function OutBuf:try_ensure(extra)
  if extra == nil then return true end
  if not finite(extra) then return nil, "OutBuf:ensure requires finite size" end
  if extra <= 0 then return true end
  local needed = self.pos + extra
  if not finite(needed) or needed > MAX_OUTBUF_CAP then
    return nil, "OutBuf capacity overflow"
  end
  if needed <= self.cap then return true end
  return grow(self, needed)
end

function OutBuf:append_byte(b)
  self:ensure(1)
  self.buf[self.pos] = b
  self.pos = self.pos + 1
  self.len = self.pos
  return self.pos
end

function OutBuf:append_literal(text)
  if type(text) ~= "string" or #text == 0 then return self.pos end
  local len = #text
  self:ensure(len)
  ffi.copy(self.buf + self.pos, text, len)
  self.pos = self.pos + len
  self.len = self.pos
  return self.pos
end

-- For short strings. Copies byte by byte, because append_literal needs a temporary
-- pointer whenever it runs outside a compiled trace.
function OutBuf:append_text(text)
  local len = #text
  self:ensure(len)
  local buf, pos = self.buf, self.pos
  for i = 1, len do buf[pos + i - 1] = text:byte(i) end
  self.pos = pos + len
  self.len = self.pos
  return self.pos
end

function OutBuf:append_string_slice(text, start_i, end_i)
  if type(text) ~= "string" then return self.pos end
  local tlen = #text
  if start_i == nil then start_i = 1 end
  if end_i == nil then end_i = tlen end
  if start_i < 1 then start_i = 1 end
  if end_i > tlen then end_i = tlen end
  local len = end_i - start_i + 1
  if len <= 0 then return self.pos end
  self:ensure(len)
  ffi.copy(self.buf + self.pos, ffi.cast("const uint8_t *", text) + (start_i - 1), len)
  self.pos = self.pos + len
  self.len = self.pos
  return self.pos
end

function OutBuf:append_bytes(ptr, len)
  if len == nil or len <= 0 then return self.pos end
  self:ensure(len)
  ffi.copy(self.buf + self.pos, ptr, len)
  self.pos = self.pos + len
  self.len = self.pos
  return self.pos
end

-- Doubles at or above 2^53 have no fractional part and take the string.format path.
local MAX_EXACT = 9007199254740992
local POW10 = { [0] = 1 }
for i = 1, 16 do POW10[i] = POW10[i - 1] * 10 end

-- Bytes to reserve for put_digits. A power of two above 16 + 7.
local DIGIT_SPACE = 32

-- The number of decimal digits of an integer in [0, 2^53). The logarithm can be off
-- by one next to a power of ten, which the comparisons correct.
local function digit_count(number)
  if number < 10 then return 1 end
  local n = math.floor(math.log10(number)) + 1
  if number < POW10[n - 1] then return n - 1 end
  if number >= POW10[n] then return n + 1 end
  return n
end

-- Writes the last digit of `number` at offset `at` and returns the other digits.
-- A negative offset wraps to the unused end of the reserved bytes.
-- The digit goes through math.floor before it is stored. Without it LuaJIT may
-- narrow the operands of the subtraction to int32 instead of its result, and on
-- arm64 that conversion saturates, which corrupts digits of numbers >= 2^31.
local function put_digit(buf, pos, at, number)
  local rest = math.floor(number / 10)
  buf[pos + band(at, DIGIT_SPACE - 1)] = 48 + math.floor(number - rest * 10)
  return rest
end

local function put_8_digits(buf, pos, count, number)
  number = put_digit(buf, pos, count - 1, number)
  number = put_digit(buf, pos, count - 2, number)
  number = put_digit(buf, pos, count - 3, number)
  number = put_digit(buf, pos, count - 4, number)
  number = put_digit(buf, pos, count - 5, number)
  number = put_digit(buf, pos, count - 6, number)
  number = put_digit(buf, pos, count - 7, number)
  return put_digit(buf, pos, count - 8, number)
end

-- Writes the last `count` (1..16) digits of an integer in [0, 2^53) at `pos` and
-- returns the position after them. The caller reserves DIGIT_SPACE bytes, because
-- this always writes 8 or 16 digits: a loop over `count` would compile into
-- separate traces for every length.
local function put_digits(buf, pos, count, number)
  number = put_8_digits(buf, pos, count, number)
  if count > 8 then put_8_digits(buf, pos, count - 8, number) end
  return pos + count
end

function OutBuf:append_uint(value)
  local number = tonumber(value) or 0
  if not finite(number) then
    return self:append_literal("0")
  end
  if number < 0 then
    self:append_byte(45)
    number = -number
  end
  number = math.floor(number)
  if number == 0 then
    return self:append_byte(48)
  end
  if number >= 9007199254740992 then
    return self:append_literal(string.format("%.0f", number))
  end
  self:ensure(DIGIT_SPACE)
  local pos = put_digits(self.buf, self.pos, digit_count(number), number)
  self.pos = pos
  self.len = pos
  return pos
end

local function append_non_finite(self, number)
  if number ~= number then return self:append_literal("nan") end
  if number > 0 then return self:append_literal("inf") end
  return self:append_literal("-inf")
end

-- Appends math.floor(value). Non-finite values become "nan", "inf" or "-inf".
function OutBuf:append_int(value)
  local number = tonumber(value) or 0
  if not finite(number) then return append_non_finite(self, number) end
  number = math.floor(number)
  if number >= MAX_EXACT or number <= -MAX_EXACT then
    return self:append_literal(string.format("%.0f", number))
  end
  self:ensure(1 + DIGIT_SPACE)
  local buf = self.buf
  local pos = self.pos
  if number < 0 then
    buf[pos] = 45
    pos = pos + 1
    number = -number
  end
  pos = put_digits(buf, pos, digit_count(number), number)
  self.pos = pos
  self.len = pos
  return pos
end

function OutBuf:append_fixed(value, decimals)
  local number = tonumber(value)
  if not finite(number) then
    if number == math.huge then return self:append_literal("Inf") end
    if number == -math.huge then return self:append_literal("-Inf") end
    return self:append_literal("NaN")
  end
  local places = math.floor(tonumber(decimals) or 2)
  if places < 0 then places = 0 elseif places > 9 then places = 9 end
  if number < 0 then
    self:append_byte(45)
    number = -number
  end
  local scale = 1
  for _ = 1, places do scale = scale * 10 end
  local rounded = number * scale
  if rounded >= 9e15 then
    if places == 0 then return self:append_uint(number) end
    local int_part = math.floor(number)
    self:append_uint(int_part)
    self:append_byte(46)
    local rem = number - int_part
    for _ = 1, places do
      rem = rem * 10
      local digit = math.floor(rem)
      if digit < 0 then digit = 0 elseif digit > 9 then digit = 9 end
      self:append_byte(48 + digit)
      rem = rem - digit
    end
    return self.pos
  end
  rounded = math.floor(rounded + 0.5)
  local int_part = math.floor(rounded / scale)
  local frac = rounded - int_part * scale
  self:append_uint(int_part)
  if places > 0 then
    self:append_byte(46)
    local div = scale
    for _ = 1, places do
      div = div / 10
      local digit = math.floor(frac / div)
      frac = frac - digit * div
      self:append_byte(48 + digit)
    end
  end
  return self.pos
end

-- Rounds half away from zero to `decimals` places (0..6, default 2). A value that
-- rounds to zero has no sign. Non-finite values become "nan", "inf" or "-inf".
function OutBuf:append_float(value, decimals)
  local number = tonumber(value) or 0 / 0
  if not finite(number) then return append_non_finite(self, number) end
  local places = math.floor(tonumber(decimals) or 2)
  if not (places >= 0) then places = 0 elseif places > 6 then places = 6 end

  local negative = number < 0
  if negative then number = -number end
  local int_part, frac = number, 0
  if number < MAX_EXACT then
    -- Scaling only the fraction keeps large values exact.
    int_part = math.floor(number)
    local scale = POW10[places]
    local scaled = (number - int_part) * scale
    frac = math.floor(scaled)
    -- No branches: carrying into int_part is so rare that LuaJIT would compile it, and
    -- everything after it, long after the other traces. `carry` is 0 or 1.
    frac = frac + math.floor((scaled - frac) * 2)
    local carry = math.floor(frac / scale)
    frac = frac - carry * scale
    int_part = int_part + carry
  end

  self:ensure(18 + DIGIT_SPACE)
  if negative and (int_part > 0 or frac > 0) then self:append_byte(45) end
  if int_part >= MAX_EXACT then
    self:append_literal(string.format("%.0f", int_part))
    self:ensure(1 + DIGIT_SPACE)
  else
    self.pos = put_digits(self.buf, self.pos, digit_count(int_part), int_part)
  end
  local buf = self.buf
  local pos = self.pos
  if places > 0 then
    buf[pos] = 46
    pos = put_digits(buf, pos + 1, places, frac)
  end
  self.pos = pos
  self.len = pos
  return pos
end

local BYTE_UNITS = { "B", "KiB", "MiB", "GiB", "TiB" }

function OutBuf:append_human_bytes(value, decimals)
  local number = tonumber(value)
  if not finite(number) then
    return self:append_text("--")
  end
  local negative = number < 0
  if negative then number = -number end
  local unit = 1
  while number >= 1024 and unit < #BYTE_UNITS do
    number = number / 1024
    unit = unit + 1
  end
  if negative then self:append_byte(45) end
  if decimals == nil then
    if unit == 1 then
      self:append_uint(math.floor(number + 0.5))
    else
      self:append_fixed(number, 1)
    end
  else
    self:append_fixed(number, decimals)
  end
  self:append_byte(32)
  self:append_text(BYTE_UNITS[unit])
  return self.pos
end

function OutBuf:append_rate(value, decimals)
  self:append_human_bytes(value, decimals)
  self:append_text("/s")
  return self.pos
end

function OutBuf:append_two_digits(value)
  if value < 10 then self:append_byte(48) end
  self:append_uint(value)
end

function OutBuf:append_duration(seconds)
  local number = tonumber(seconds)
  if not finite(number) or number < 0 then
    return self:append_text("--:--")
  end
  local total = math.floor(number)
  local hours = math.floor(total / 3600)
  local minutes = math.floor((total % 3600) / 60)
  local secs = total % 60
  if hours > 0 then
    self:append_two_digits(hours)
    self:append_byte(58)
    self:append_two_digits(minutes)
    self:append_byte(58)
    self:append_two_digits(secs)
  else
    self:append_two_digits(minutes)
    self:append_byte(58)
    self:append_two_digits(secs)
  end
  return self.pos
end

OutBuf.append_eta = OutBuf.append_duration

function OutBuf:get_string()
  if self.pos <= 0 then return "" end
  return ffi.string(self.buf, self.pos)
end

OutBuf.string = OutBuf.get_string

function OutBuf:__tostring()
  return self:get_string()
end

return OutBuf
