local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local ENCODE_LUT = ffi.new("uint8_t[64]")
for i = 0, 63 do
  ENCODE_LUT[i] = ALPHABET:byte(i + 1)
end

local DECODE_LUT = ffi.new("int8_t[256]")
for i = 0, 255 do
  DECODE_LUT[i] = -1
end
for i = 0, 63 do
  DECODE_LUT[ALPHABET:byte(i + 1)] = i
end

local PAD = 61
local MAX_ENCODED_BYTES = 2147483647

local M = {}

local function finite(value)
  return value ~= nil and value == value and value ~= math.huge and value ~= -math.huge
end

local function validate_source_len(raw_len, implicit_len, fn_name)
  local len = raw_len
  if len == nil then len = implicit_len end
  if len == nil then
    return nil, fn_name .. " requires a length for cdata input"
  end
  local n = tonumber(len)
  if not finite(n) then
    return nil, fn_name .. " requires a finite length"
  end
  n = math.floor(n)
  if n < 0 then
    return nil, "negative base64 source length"
  end
  if implicit_len and n > implicit_len then
    return nil, "base64 source length exceeds Lua string length"
  end
  return n, nil
end

function M.encoded_length(len)
  local n = tonumber(len)
  if not finite(n) then return 0 end
  n = math.floor(n)
  if n <= 0 then return 0 end
  return math.floor((n + 2) / 3) * 4
end

local function source_pointer(src)
  if type(src) == "string" then
    return ffi.cast("const uint8_t *", src), #src
  elseif type(src) == "cdata" then
    return ffi.cast("const uint8_t *", src), nil
  end
  return nil, nil
end

-- Encodes ptr[src_pos .. src_pos + len) to out[dst_pos ..) and returns the end
-- position in `out`. Taking offsets rather than pointers avoids boxing a cdata
-- pointer per call. The caller provides uint8_t pointers and enough room.
function M.encode_at(ptr, src_pos, len, out, dst_pos)
  local i = src_pos
  local o = dst_pos
  local stop = src_pos + len
  local full = stop - (len % 3)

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

  local rem = stop - i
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

function M.encode_into(src, src_len, dst)
  local ptr, implicit_len = source_pointer(src)
  if not ptr then
    return nil, "base64.encode_into expects a Lua string or cdata pointer"
  end
  if dst == nil then
    return nil, "base64.encode_into requires a destination buffer"
  end

  local len, len_err = validate_source_len(src_len, implicit_len, "base64.encode_into")
  if not len then return nil, len_err end

  local out = ffi.cast("uint8_t *", dst)
  return M.encode_at(ptr, 0, len, out, 0)
end

function M.encode(src, len)
  local ptr, implicit_len = source_pointer(src)
  if not ptr then
    return nil, "base64.encode expects a Lua string or cdata pointer"
  end

  local input_len, len_err = validate_source_len(len, implicit_len, "base64.encode")
  if not input_len then return nil, len_err end

  local enc_len = M.encoded_length(input_len)
  if enc_len == 0 then return "" end
  if enc_len > MAX_ENCODED_BYTES then
    return nil, "base64 output length exceeds maximum"
  end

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
  local input_len, len_err = validate_source_len(len, implicit_len, "base64.encode_buffer")
  if not input_len then return nil, nil, len_err end

  local enc_len = M.encoded_length(input_len)
  if enc_len > MAX_ENCODED_BYTES then
    return nil, nil, "base64 output length exceeds maximum"
  end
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
  local str_len = #str
  if str_len == 0 then return "" end

  local out_cap = math.floor((str_len + 3) / 4) * 3
  local out = ffi.new("uint8_t[?]", out_cap)
  local out_pos = 0
  local acc = 0
  local bits = 0
  local seen_pad = 0

  for i = 1, str_len do
    local byte = str:byte(i)
    if byte == PAD then
      if seen_pad == 0 then
        if bits ~= 2 and bits ~= 4 then
          return nil, "invalid base64 padding"
        end
        if acc ~= 0 then
          return nil, "invalid base64 padding bits"
        end
        seen_pad = 1
      elseif seen_pad == 1 and bits == 4 then
        seen_pad = 2
      else
        return nil, "trailing garbage after base64 padding"
      end
    else
      if seen_pad > 0 then
        return nil, "trailing garbage after base64 padding"
      end
      local value = DECODE_LUT[byte]
      if value < 0 then
        return nil, "invalid base64 character"
      end
      acc = bor(lshift(acc, 6), value)
      bits = bits + 6
      if bits >= 8 then
        bits = bits - 8
        out[out_pos] = band(rshift(acc, bits), 0xFF)
        out_pos = out_pos + 1
        acc = band(acc, lshift(1, bits) - 1)
      end
    end
  end

  if seen_pad > 0 then
    if not ((bits == 2 and seen_pad == 1) or (bits == 4 and seen_pad == 2)) then
      return nil, "truncated base64 padding"
    end
  elseif bits ~= 0 then
    return nil, "truncated base64 input"
  end

  if out_pos == 0 then return "" end
  return ffi.string(out, out_pos)
end

M.encode_string = M.encode
M.encode_cdata = M.encode
M.decode_string = M.decode

return M
