-- Shared strict UTF-8 (RFC 3629) decoding and control stripping for raw bytes.
-- Pointers must be `const uint8_t *` compatible and offsets are 0-indexed.
local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift = bit.band, bit.bor, bit.lshift

local OutBuf = require("cursed.core.outbuf")

local Sanitize = {}

-- Pointer counterpart of cell.decode_utf8. Malformed input yields U+FFFD and a
-- raw C1 byte yields its own value, both advancing by a single byte. Every valid
-- non-ASCII sequence advances by at least two.
local function decode(ptr, i, len)
  if i < 0 or i >= len then return nil, i end
  local b1 = ptr[i]
  if b1 < 0x80 then return b1, i + 1 end
  if b1 <= 0x9F then return b1, i + 1 end
  if b1 < 0xC2 or b1 > 0xF4 or i + 1 >= len then return 0xFFFD, i + 1 end

  local b2 = ptr[i + 1]
  if band(b2, 0xC0) ~= 0x80 then return 0xFFFD, i + 1 end
  if b1 <= 0xDF then
    return bor(lshift(band(b1, 0x1F), 6), band(b2, 0x3F)), i + 2
  end

  if i + 2 >= len then return 0xFFFD, i + 1 end
  local b3 = ptr[i + 2]
  if band(b3, 0xC0) ~= 0x80 then return 0xFFFD, i + 1 end
  if b1 <= 0xEF then
    local cp = bor(lshift(band(b1, 0x0F), 12), lshift(band(b2, 0x3F), 6), band(b3, 0x3F))
    if cp < 0x800 or (cp >= 0xD800 and cp <= 0xDFFF) then return 0xFFFD, i + 1 end
    return cp, i + 3
  end

  if i + 3 >= len then return 0xFFFD, i + 1 end
  local b4 = ptr[i + 3]
  if band(b4, 0xC0) ~= 0x80 then return 0xFFFD, i + 1 end
  local cp = bor(lshift(band(b1, 0x07), 18), lshift(band(b2, 0x3F), 12),
    lshift(band(b3, 0x3F), 6), band(b4, 0x3F))
  if cp < 0x10000 or cp > 0x10FFFF then return 0xFFFD, i + 1 end
  return cp, i + 4
end

Sanitize.decode = decode

-- Appends `len` bytes to `out` (an OutBuf), dropping malformed UTF-8, DEL and all
-- C0/C1 controls. `allow_nl_tab` keeps "\n" and "\t".
function Sanitize.append_ptr(out, ptr, len, allow_nl_tab)
  if len == nil or len <= 0 then return out.pos end
  out:ensure(len)
  local buf = out.buf
  local pos = out.pos
  local i = 0
  while i < len do
    local b = ptr[i]
    if b < 0x80 then
      if (b >= 0x20 and b ~= 0x7F) or (allow_nl_tab and (b == 10 or b == 9)) then
        buf[pos] = b
        pos = pos + 1
      end
      i = i + 1
    else
      local cp, next_i = decode(ptr, i, len)
      if next_i - i >= 2 and cp >= 0xA0 then
        for k = i, next_i - 1 do
          buf[pos] = ptr[k]
          pos = pos + 1
        end
      end
      i = next_i
    end
  end
  out.pos = pos
  out.len = pos
  return pos
end

function Sanitize.append_slice(out, text, start_i, end_i, allow_nl_tab)
  if type(text) ~= "string" then return out.pos end
  local len = #text
  if start_i == nil or start_i < 1 then start_i = 1 end
  if end_i == nil or end_i > len then end_i = len end
  if end_i < start_i then return out.pos end
  return Sanitize.append_ptr(out, ffi.cast("const uint8_t *", text) + (start_i - 1),
    end_i - start_i + 1, allow_nl_tab)
end

-- Allocating variant for cold paths, such as error messages bound for stderr.
function Sanitize.text(value, allow_nl_tab)
  local text = tostring(value)
  local out = OutBuf.new(#text)
  Sanitize.append_slice(out, text, 1, #text, allow_nl_tab)
  return out:get_string()
end

return Sanitize
