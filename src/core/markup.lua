local ffi = require("ffi")
local bit = require("bit")
local function source_dir_of(path)
  local i = #path
  while i > 0 do
    local b = string.byte(path, i)
    if b == 47 or b == 92 then return string.sub(path, 1, i - 1) end
    i = i - 1
  end
  return nil
end

local bor = bit.bor

local function load_core(short_name, relative_path)
  local full_name = "src.core." .. short_name
  local alt_name = "core." .. short_name
  local loaded = package.loaded[full_name]
  if loaded and loaded ~= true then return loaded end
  loaded = package.loaded[alt_name]
  if loaded and loaded ~= true then return loaded end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source_dir_of(source)
  if dir then
    local loader, err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded["src.core." .. short_name] = mod
      package.loaded["core." .. short_name] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.core." .. short_name)
end

local cell = load_core("cell", "cell.lua")
local palette = cell.palette or load_core("palette", "palette.lua")
local Color = cell.Color
local Style = cell.Style
local byte = string.byte

local MAX_DEPTH = 64
local MAX_TOKENS = 64

local stack_fg = {}
local stack_bg = {}
local stack_attrs = {}
local tok_s = {}
local tok_e = {}

local ATTR_NAMES = {
  "bold", "dim", "faint", "italic", "underline", "blink",
  "reverse", "inverse", "strike", "strikethrough",
}
local ATTR_VALUES = {
  Style.BOLD, Style.DIM, Style.DIM, Style.ITALIC, Style.UNDERLINE,
  Style.BLINK, Style.REVERSE, Style.REVERSE, Style.STRIKETHROUGH,
  Style.STRIKETHROUGH,
}

local function is_space(b)
  return b == 32 or b == 9
end

local function lower_byte(b)
  if b >= 65 and b <= 90 then return b + 32 end
  if b == 45 then return 95 end
  return b
end

local function bytes_equal_ci(str, s, e, literal)
  local len = e - s + 1
  if len ~= #literal then return false end
  for i = 1, len do
    if lower_byte(byte(str, s + i - 1) or 0) ~= byte(literal, i) then
      return false
    end
  end
  return true
end

local function starts_ci(str, s, e, literal)
  local len = #literal
  if e - s + 1 < len then return false end
  for i = 1, len do
    if lower_byte(byte(str, s + i - 1) or 0) ~= byte(literal, i) then
      return false
    end
  end
  return true
end

local function hex_value(b)
  if b >= 48 and b <= 57 then return b - 48 end
  if b >= 97 and b <= 102 then return b - 87 end
  if b >= 65 and b <= 70 then return b - 55 end
  return nil
end

local function parse_uint_component(str, i, last)
  while i <= last and is_space(byte(str, i)) do i = i + 1 end
  local digits = false
  local value = 0
  while i <= last do
    local b = byte(str, i)
    if b < 48 or b > 57 then break end
    digits = true
    value = value * 10 + (b - 48)
    if value > 1000000 then return nil end
    i = i + 1
  end
  if not digits then return nil end
  while i <= last and is_space(byte(str, i)) do i = i + 1 end
  return value, i
end

local function resolve_color_token(str, s, e)
  if s > e then return nil, false end
  local first = byte(str, s)
  if first == 35 then
    local len = e - s
    if len == 3 then
      local r = hex_value(byte(str, s + 1) or 0)
      local g = hex_value(byte(str, s + 2) or 0)
      local b = hex_value(byte(str, s + 3) or 0)
      if r and g and b then
        return Color.rgb(r * 17, g * 17, b * 17), true
      end
      return nil, false
    elseif len == 6 then
      local r1 = hex_value(byte(str, s + 1) or 0)
      local r2 = hex_value(byte(str, s + 2) or 0)
      local g1 = hex_value(byte(str, s + 3) or 0)
      local g2 = hex_value(byte(str, s + 4) or 0)
      local b1 = hex_value(byte(str, s + 5) or 0)
      local b2 = hex_value(byte(str, s + 6) or 0)
      if r1 and r2 and g1 and g2 and b1 and b2 then
        return Color.rgb(r1 * 16 + r2, g1 * 16 + g2, b1 * 16 + b2), true
      end
      return nil, false
    end
    return nil, false
  end

  if starts_ci(str, s, e, "rgb(") and byte(str, e) == 41 then
    local i = s + 4
    local last = e - 1
    local r, n1 = parse_uint_component(str, i, last)
    if not r or n1 > last or byte(str, n1) ~= 44 then return nil, false end
    local g, n2 = parse_uint_component(str, n1 + 1, last)
    if not g or n2 > last or byte(str, n2) ~= 44 then return nil, false end
    local b, n3 = parse_uint_component(str, n2 + 1, last)
    if not b or n3 <= last then return nil, false end
    if r > 255 or g > 255 or b > 255 then return nil, false end
    return Color.rgb(r, g, b), true
  end

  if starts_ci(str, s, e, "color(") and byte(str, e) == 41 then
    local n, next_i = parse_uint_component(str, s + 6, e - 1)
    if not n or next_i <= e - 1 or n > 255 then return nil, false end
    return Color.ansi256(n), true
  end

  if bytes_equal_ci(str, s, e, "default") or bytes_equal_ci(str, s, e, "none") then
    return 0, true
  end

  local named = palette.lookup_bytes(str, s, e)
  if named ~= nil then
    return named, true
  end
  return nil, false
end

local function tokenize_tag(str, s, e)
  local count = 0
  local i = s
  while i <= e do
    local b = byte(str, i)
    if is_space(b) then
      i = i + 1
    else
      local ts = i
      local depth = 0
      while i <= e do
        local c = byte(str, i)
        if c == 40 then
          depth = depth + 1
        elseif c == 41 then
          if depth > 0 then depth = depth - 1 end
        elseif is_space(c) and depth == 0 then
          break
        end
        i = i + 1
      end
      count = count + 1
      if count > MAX_TOKENS then return nil end
      tok_s[count] = ts
      tok_e[count] = i - 1
    end
  end
  return count
end

local function parse_tag(str, cs, ce, cur_fg, cur_bg, cur_attrs)
  if cs > ce then return nil, false end
  if byte(str, cs) == 47 then
    return "close", cur_fg, cur_bg, cur_attrs, true
  end
  local count = tokenize_tag(str, cs, ce)
  if not count or count < 1 then return nil, false end

  local fg, bg, attrs = cur_fg, cur_bg, cur_attrs
  local pending_bg = false
  for t = 1, count do
    local ts, te = tok_s[t], tok_e[t]
    if bytes_equal_ci(str, ts, te, "on") then
      if pending_bg then return nil, false end
      pending_bg = true
    elseif pending_bg then
      local color, valid = resolve_color_token(str, ts, te)
      if not valid then return nil, false end
      bg = color
      pending_bg = false
    else
      local matched = false
      for a = 1, #ATTR_NAMES do
        if bytes_equal_ci(str, ts, te, ATTR_NAMES[a]) then
          attrs = bor(attrs, ATTR_VALUES[a])
          matched = true
          break
        end
      end
      if not matched then
        local color, valid = resolve_color_token(str, ts, te)
        if not valid then return nil, false end
        fg = color
      end
    end
  end
  if pending_bg then return nil, false end
  return "open", fg, bg, attrs, true
end

local function emit_span(out_spans, count, start_i, end_i, fg, bg, attrs)
  if end_i < start_i then return count end
  count = count + 1
  local rec = out_spans[count]
  if not rec then
    rec = {}
    out_spans[count] = rec
  end
  rec.start_byte = start_i
  rec.end_byte = end_i
  rec.len = end_i - start_i + 1
  rec.fg = fg
  rec.bg = bg
  rec.attrs = attrs
  return count
end

local Markup = {
  MAX_DEPTH = MAX_DEPTH,
  MAX_TOKENS = MAX_TOKENS,
}

function Markup.parse(str, out_spans)
  if type(out_spans) ~= "table" then
    out_spans = {}
  end
  if type(str) ~= "string" or #str == 0 then
    out_spans.source = type(str) == "string" and str or ""
    out_spans.count = 0
    local j = 1
    while out_spans[j] ~= nil do
      out_spans[j] = nil
      j = j + 1
    end
    return 0, out_spans
  end

  out_spans.source = str
  local len = #str
  local depth = 1
  stack_fg[1] = 0
  stack_bg[1] = 0
  stack_attrs[1] = 0

  local count = 0
  local text_start = 1
  local i = 1
  local in_tag = false
  local tag_start = 0

  while i <= len do
    local b = byte(str, i)
    if not in_tag then
      if b == 91 then
        local b2 = (i < len) and byte(str, i + 1) or nil
        if b2 == 91 then
          if i > text_start then
            count = emit_span(out_spans, count, text_start, i - 1,
              stack_fg[depth], stack_bg[depth], stack_attrs[depth])
          end
          count = emit_span(out_spans, count, i, i,
            stack_fg[depth], stack_bg[depth], stack_attrs[depth])
          text_start = i + 2
          i = i + 2
        else
          in_tag = true
          tag_start = i
          i = i + 1
        end
      elseif b == 93 then
        local b2 = (i < len) and byte(str, i + 1) or nil
        if b2 == 93 then
          if i > text_start then
            count = emit_span(out_spans, count, text_start, i - 1,
              stack_fg[depth], stack_bg[depth], stack_attrs[depth])
          end
          count = emit_span(out_spans, count, i, i,
            stack_fg[depth], stack_bg[depth], stack_attrs[depth])
          text_start = i + 2
          i = i + 2
        else
          i = i + 1
        end
      else
        i = i + 1
      end
    else
      if b == 93 then
        local action, new_fg, new_bg, new_attrs =
          parse_tag(str, tag_start + 1, i - 1,
            stack_fg[depth], stack_bg[depth], stack_attrs[depth])
        if action == "open" then
          if depth >= MAX_DEPTH then
            in_tag = false
            i = i + 1
          else
            if tag_start > text_start then
              count = emit_span(out_spans, count, text_start, tag_start - 1,
                stack_fg[depth], stack_bg[depth], stack_attrs[depth])
            end
            depth = depth + 1
            stack_fg[depth] = new_fg
            stack_bg[depth] = new_bg
            stack_attrs[depth] = new_attrs
            text_start = i + 1
            in_tag = false
            i = i + 1
          end
        elseif action == "close" then
          if tag_start > text_start then
            count = emit_span(out_spans, count, text_start, tag_start - 1,
              stack_fg[depth], stack_bg[depth], stack_attrs[depth])
          end
          if depth > 1 then depth = depth - 1 end
          text_start = i + 1
          in_tag = false
          i = i + 1
        else
          in_tag = false
          i = i + 1
        end
      elseif b == 10 or b == 13 or (i - tag_start) > 256 then
        in_tag = false
      else
        i = i + 1
      end
    end
  end

  if text_start <= len then
    count = emit_span(out_spans, count, text_start, len,
      stack_fg[depth], stack_bg[depth], stack_attrs[depth])
  end

  out_spans.count = count
  local j = count + 1
  while out_spans[j] ~= nil do
    out_spans[j] = nil
    j = j + 1
  end
  return count, out_spans
end

function Markup.span_text(str, span)
  if type(str) ~= "string" or type(span) ~= "table" then return "" end
  local s = span.start_byte
  local e = span.end_byte
  if not s or not e then return "" end
  return string.sub(str, s, e)
end

local plain_buf = ffi.new("uint8_t[?]", 256)
local plain_cap = 256

local function ensure_plain(needed)
  if needed <= plain_cap then return plain_buf end
  local cap = plain_cap
  while cap < needed do cap = cap * 2 end
  plain_buf = ffi.new("uint8_t[?]", cap)
  plain_cap = cap
  return plain_buf
end

function Markup.plain(str, out_spans)
  local count, spans = Markup.parse(str, out_spans)
  if count <= 0 or type(str) ~= "string" then return "" end
  local str_len = #str
  if str_len == 0 then return "" end
  if count == 1 then
    local sp = spans[1]
    if type(sp) ~= "table" or not sp.start_byte or not sp.end_byte then
      return ""
    end
    return string.sub(str, sp.start_byte, sp.end_byte)
  end
  local dst = ensure_plain(str_len)
  local src = ffi.cast("const uint8_t *", str)
  local pos = 0
  for i = 1, count do
    local sp = spans[i]
    if type(sp) == "table" then
      local s = sp.start_byte
      local e = sp.end_byte
      if s and e then
        if s < 1 then s = 1 end
        if e > str_len then e = str_len end
        local n = e - s + 1
        if n > 0 then
          ffi.copy(dst + pos, src + (s - 1), n)
          pos = pos + n
        end
      end
    end
  end
  if pos == 0 then return "" end
  return ffi.string(dst, pos)
end

function Markup.append_int(outbuf, value)
  return outbuf:append_uint(value)
end

function Markup.append_float(outbuf, value, decimals)
  return outbuf:append_fixed(value, decimals)
end

function Markup.append_bytes(outbuf, value, decimals)
  return outbuf:append_human_bytes(value, decimals)
end

function Markup.append_rate(outbuf, value, decimals)
  return outbuf:append_rate(value, decimals)
end

function Markup.append_eta(outbuf, seconds)
  return outbuf:append_duration(seconds)
end

Markup.append_duration = Markup.append_eta
Markup.format_int = Markup.append_int
Markup.format_float = Markup.append_float
Markup.format_bytes = Markup.append_bytes
Markup.format_rate = Markup.append_rate
Markup.format_eta = Markup.append_eta

return Markup
