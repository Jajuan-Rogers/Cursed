local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local ENCODE_LUT = ffi.new("uint8_t[64]")
for i = 0, 63 do
  ENCODE_LUT[i] = ALPHABET:byte(i + 1)
end

local DECODE_LUT = {}
for i = 0, 63 do
  DECODE_LUT[ALPHABET:byte(i + 1)] = i
end

local PAD = 61

local M = {}

function M.encoded_length(len)
  len = math.floor(tonumber(len) or 0)
  if len <= 0 then return 0 end
  return math.floor((len + 2) / 3) * 4
end

local function source_pointer(src)
  if type(src) == "string" then
    return ffi.cast("const uint8_t *", src), #src
  elseif type(src) == "cdata" then
    return ffi.cast("const uint8_t *", src), nil
  end
  return nil, nil
end

function M.encode_into(src, src_len, dst)
  local ptr, implicit_len = source_pointer(src)
  if not ptr then
    return nil, "base64.encode_into expects a Lua string or cdata pointer"
  end

  local len = src_len
  if len == nil then len = implicit_len end
  if len == nil then
    return nil, "base64.encode_into requires a length for cdata input"
  end
  len = math.floor(tonumber(len) or 0)
  if implicit_len and len > implicit_len then
    return nil, "base64 source length exceeds Lua string length"
  end
  if len < 0 then return nil, "negative base64 source length" end

  local out = ffi.cast("uint8_t *", dst)
  local i = 0
  local o = 0
  local full = len - (len % 3)

  while i < full do
    local b0 = ptr[i]
    local b1 = ptr[i + 1]
    local b2 = ptr[i + 2]

    out[o] = ENCODE_LUT[rshift(b0, 2)]
    out[o + 1] = ENCODE_LUT[bor(lshift(band(b0, 3), 4), rshift(b1, 4))]
    out[o + 2] = ENCODE_LUT[bor(lshift(band(b1, 0x0F), 2), rshift(b2, 6))]
    out[o + 3] = ENCODE_LUT[band(b2, 0x3F)]

    i = i + 3
    o = o + 4
  end

  local rem = len - i
  if rem == 1 then
    local b0 = ptr[i]
    out[o] = ENCODE_LUT[rshift(b0, 2)]
    out[o + 1] = ENCODE_LUT[lshift(band(b0, 3), 4)]
    out[o + 2] = PAD
    out[o + 3] = PAD
    o = o + 4
  elseif rem == 2 then
    local b0 = ptr[i]
    local b1 = ptr[i + 1]
    out[o] = ENCODE_LUT[rshift(b0, 2)]
    out[o + 1] = ENCODE_LUT[bor(lshift(band(b0, 3), 4), rshift(b1, 4))]
    out[o + 2] = ENCODE_LUT[lshift(band(b1, 0x0F), 2)]
    out[o + 3] = PAD
    o = o + 4
  end

  return o
end

function M.encode(src, len)
  local ptr, implicit_len = source_pointer(src)
  if not ptr then
    return nil, "base64.encode expects a Lua string or cdata pointer"
  end

  local input_len = len
  if input_len == nil then input_len = implicit_len end
  if input_len == nil then
    return nil, "base64.encode requires a length for cdata input"
  end
  input_len = math.floor(tonumber(input_len) or 0)
  if implicit_len and input_len > implicit_len then
    return nil, "base64 source length exceeds Lua string length"
  end
  if input_len < 0 then return nil, "negative base64 source length" end

  local enc_len = M.encoded_length(input_len)
  if enc_len == 0 then return "" end

  local buf = ffi.new("uint8_t[?]", enc_len)
  local written, err = M.encode_into(ptr, input_len, buf)
  if not written then return nil, err end
  return ffi.string(buf, written)
end

function M.encode_buffer(src, len)
  local ptr, implicit_len = source_pointer(src)
  if not ptr then
    return nil, nil, "base64.encode_buffer expects a Lua string or cdata pointer"
  end
  local input_len = len
  if input_len == nil then input_len = implicit_len end
  if input_len == nil then
    return nil, nil, "base64.encode_buffer requires a length for cdata input"
  end
  input_len = math.floor(tonumber(input_len) or 0)
  local enc_len = M.encoded_length(input_len)
  local buf = ffi.new("uint8_t[?]", enc_len > 0 and enc_len or 1)
  if enc_len == 0 then return buf, 0 end
  local written, err = M.encode_into(ptr, input_len, buf)
  if not written then return nil, nil, err end
  return buf, written
end

function M.decode(str)
  if type(str) ~= "string" then
    return nil, "base64.decode expects a Lua string"
  end
  local chars = {}
  local count = 0
  local acc = 0
  local bits = 0

  for i = 1, #str do
    local byte = str:byte(i)
    if byte == PAD then break end
    local value = DECODE_LUT[byte]
    if value then
      acc = bor(lshift(acc, 6), value)
      bits = bits + 6
      if bits >= 8 then
        bits = bits - 8
        count = count + 1
        chars[count] = string.char(band(rshift(acc, bits), 0xFF))
        acc = band(acc, lshift(1, bits) - 1)
      end
    end
  end

  return table.concat(chars)
end

M.encode_string = M.encode
M.encode_cdata = M.encode
M.decode_string = M.decode

return M
