local ffi = require("ffi")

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
  return setmetatable({
    buf = ffi.new("uint8_t[?]", cap),
    cap = cap,
    pos = 0,
    len = 0,
  }, OutBuf)
end

function OutBuf:reset()
  self.pos = 0
  self.len = 0
  return self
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
  local cap = self.cap
  while cap < needed do
    cap = cap * 2
    if cap > MAX_OUTBUF_CAP then
      cap = MAX_OUTBUF_CAP
      break
    end
  end
  local new_buf = ffi.new("uint8_t[?]", cap)
  if self.pos > 0 then
    ffi.copy(new_buf, self.buf, self.pos)
  end
  self.buf = new_buf
  self.cap = cap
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
  self:ensure(20)
  local out = self.buf
  local start = self.pos
  local pos = start
  while number >= 1 do
    local digit = number % 10
    out[pos] = 48 + digit
    pos = pos + 1
    number = math.floor(number / 10)
  end
  local i, j = start, pos - 1
  while i < j do
    local tmp = out[i]
    out[i] = out[j]
    out[j] = tmp
    i = i + 1
    j = j - 1
  end
  self.pos = pos
  self.len = pos
  return pos
end

OutBuf.append_int = OutBuf.append_uint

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

OutBuf.append_float = OutBuf.append_fixed

local BYTE_UNITS = { "B", "KiB", "MiB", "GiB", "TiB" }

function OutBuf:append_human_bytes(value, decimals)
  local number = tonumber(value)
  if not finite(number) then
    return self:append_literal("--")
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
  self:append_literal(BYTE_UNITS[unit])
  return self.pos
end

function OutBuf:append_rate(value, decimals)
  self:append_human_bytes(value, decimals)
  self:append_literal("/s")
  return self.pos
end

function OutBuf:append_two_digits(value)
  if value < 10 then self:append_byte(48) end
  self:append_uint(value)
end

function OutBuf:append_duration(seconds)
  local number = tonumber(seconds)
  if not finite(number) or number < 0 then
    return self:append_literal("--:--")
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
