local function load_core(short_name, relative_path)
  for _, name in ipairs({ "src.core." .. short_name, "core." .. short_name }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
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

local cell = load_core("cell", "../core/cell.lua")

local Common = {}
Common.cell = cell

function Common.to_int(value, default)
  local number = tonumber(value)
  if not number or number ~= number
    or number == math.huge or number == -math.huge then
    return default or 0
  end
  return math.floor(number)
end

function Common.non_negative(value)
  local number = Common.to_int(value, 0)
  if number < 0 then return 0 end
  return number
end

function Common.clip_rect(rect, buffer)
  if type(rect) ~= "table" or type(buffer) ~= "table" then
    return 0, 0, 0, 0
  end
  local rw = Common.to_int(rect.width, 0)
  local rh = Common.to_int(rect.height, 0)
  if rw <= 0 or rh <= 0 then return 0, 0, 0, 0 end
  local bw = Common.to_int(buffer.width, 0)
  local bh = Common.to_int(buffer.height, 0)
  if bw <= 0 or bh <= 0 then return 0, 0, 0, 0 end

  local rx = Common.to_int(rect.x, 1)
  local ry = Common.to_int(rect.y, 1)
  local x1 = rx < 1 and 1 or rx
  local y1 = ry < 1 and 1 or ry
  local x2 = rx + rw - 1
  if x2 > bw then x2 = bw end
  local y2 = ry + rh - 1
  if y2 > bh then y2 = bh end
  if x2 < x1 or y2 < y1 then return 0, 0, 0, 0 end
  return x1, y1, x2 - x1 + 1, y2 - y1 + 1
end

function Common.style_parts(style)
  if type(style) == "table" then
    local fg = style.fg
    if fg == nil then fg = style.foreground end
    local bg = style.bg
    if bg == nil then bg = style.background end
    local attrs = style.attrs
    if attrs == nil then attrs = style.attr end
    return tonumber(fg) or 0, tonumber(bg) or 0, tonumber(attrs) or 0
  elseif type(style) == "number" then
    return style, 0, 0
  end
  return 0, 0, 0
end

function Common.resolve_style(style, base_fg, base_bg, base_attrs)
  local fg = base_fg or 0
  local bg = base_bg or 0
  local attrs = base_attrs or 0
  if type(style) == "table" then
    local v = style.fg
    if v == nil then v = style.foreground end
    if v ~= nil then fg = tonumber(v) or 0 end
    v = style.bg
    if v == nil then v = style.background end
    if v ~= nil then bg = tonumber(v) or 0 end
    v = style.attrs
    if v == nil then v = style.attr end
    if v ~= nil then attrs = tonumber(v) or 0 end
  elseif type(style) == "number" then
    fg = style
  end
  return fg, bg, attrs
end

function Common.fill_rect(buffer, rect, style)
  local fg, bg, attrs = Common.style_parts(style)
  local x, y, w, h = Common.clip_rect(rect, buffer)
  if w <= 0 or h <= 0 then return end
  local y2 = y + h - 1
  local x2 = x + w - 1
  for row = y, y2 do
    for col = x, x2 do
      buffer:set_cell(col, row, " ", fg, bg, attrs, 1)
    end
  end
end

function Common.text_width(str)
  if type(str) ~= "string" or #str == 0 then return 0 end
  local width = 0
  local i = 1
  local len = #str
  while i <= len do
    local cp, next_i = cell.decode_utf8(str, i)
    if not cp then break end
    if not next_i or next_i <= i then next_i = i + 1 end
    width = width + cell.char_width(cp)
    i = next_i
  end
  return width
end

return Common
