local function find_widget(file)
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/" .. file)
    if loader then return loader() end
    error(err, 0)
  end
  return require("src.widgets." .. file:gsub("%.lua$", ""))
end

local bit = require("bit")
local band = bit.band
local Common = find_widget("common.lua")

local function load_rect()
  for _, name in ipairs({ "src.layout.rect", "layout.rect" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/../layout/rect.lua")
    if loader then
      local mod = loader()
      package.loaded["src.layout.rect"] = mod
      package.loaded["layout.rect"] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.layout.rect")
end

local Rect = load_rect()

local BORDER_TOP = 1
local BORDER_RIGHT = 2
local BORDER_BOTTOM = 4
local BORDER_LEFT = 8
local BORDER_ALL = 15

local BLOCK = {}
BLOCK.__index = BLOCK

BLOCK.BORDER_TOP = BORDER_TOP
BLOCK.BORDER_RIGHT = BORDER_RIGHT
BLOCK.BORDER_BOTTOM = BORDER_BOTTOM
BLOCK.BORDER_LEFT = BORDER_LEFT
BLOCK.BORDERS_ALL = BORDER_ALL
BLOCK.BORDERS_NONE = 0
BLOCK.TOP = BORDER_TOP
BLOCK.RIGHT = BORDER_RIGHT
BLOCK.BOTTOM = BORDER_BOTTOM
BLOCK.LEFT = BORDER_LEFT
BLOCK.ALL = BORDER_ALL
BLOCK.NONE = 0

local BORDER_SETS = {
  plain = { "┌", "┐", "└", "┘", "─", "│" },
  rounded = { "╭", "╮", "╰", "╯", "─", "│" },
  double = { "╔", "╗", "╚", "╝", "═", "║" },
  thick = { "┏", "┓", "┗", "┛", "━", "┃" },
}

local function normalize_borders(value)
  if value == nil then return BORDER_ALL end
  if type(value) == "number" then
    return math.floor(value) % 16
  end
  if type(value) == "table" then
    local mask = 0
    if value.top then mask = mask + BORDER_TOP end
    if value.right then mask = mask + BORDER_RIGHT end
    if value.bottom then mask = mask + BORDER_BOTTOM end
    if value.left then mask = mask + BORDER_LEFT end
    return mask
  end
  if type(value) == "string" then
    if value == "all" then return BORDER_ALL end
    if value == "none" then return 0 end
    if value == "top" then return BORDER_TOP end
    if value == "right" then return BORDER_RIGHT end
    if value == "bottom" then return BORDER_BOTTOM end
    if value == "left" then return BORDER_LEFT end
    if value == "horizontal" or value == "top_bottom" then
      return BORDER_TOP + BORDER_BOTTOM
    end
    if value == "vertical" or value == "left_right" then
      return BORDER_LEFT + BORDER_RIGHT
    end
  end
  return BORDER_ALL
end

function BLOCK.new(opts)
  if type(opts) == "string" then
    opts = { title = opts }
  elseif type(opts) ~= "table" then
    opts = {}
  end

  local border_type = opts.border_type or "plain"
  local glyphs = BORDER_SETS[border_type] or BORDER_SETS.plain

  local self = setmetatable({
    title = opts.title,
    title_align = opts.title_align or "left",
    borders = normalize_borders(opts.borders),
    border_type = border_type,
    style = opts.style,
    border_style = opts.border_style,
    title_style = opts.title_style,
    tl = glyphs[1],
    tr = glyphs[2],
    bl = glyphs[3],
    br = glyphs[4],
    h = glyphs[5],
    v = glyphs[6],
  }, BLOCK)

  return self
end

BLOCK.Block = BLOCK

function BLOCK:inner(rect, out)
  if type(out) ~= "table" then
    out = Rect.new(0, 0, 0, 0)
  end
  if type(rect) ~= "table" then
    out.x = 0
    out.y = 0
    out.width = 0
    out.height = 0
    return out
  end

  local borders = self.borders
  local left = band(borders, BORDER_LEFT) ~= 0 and 1 or 0
  local right = band(borders, BORDER_RIGHT) ~= 0 and 1 or 0
  local top = band(borders, BORDER_TOP) ~= 0 and 1 or 0
  local bottom = band(borders, BORDER_BOTTOM) ~= 0 and 1 or 0

  local x = Common.to_int(rect.x, 1)
  local y = Common.to_int(rect.y, 1)
  local w = Common.non_negative(rect.width)
  local h = Common.non_negative(rect.height)
  local iw = w - left - right
  local ih = h - top - bottom
  if iw < 0 then iw = 0 end
  if ih < 0 then ih = 0 end

  out.x = x + left
  out.y = y + top
  out.width = iw
  out.height = ih
  return out
end

local function draw_horizontal(buffer, x1, x2, y, glyph, fg, bg, attrs)
  local bw = buffer.width
  local bh = buffer.height
  if y < 1 or y > bh then return end
  if x1 < 1 then x1 = 1 end
  if x2 > bw then x2 = bw end
  if x2 < x1 then return end
  for x = x1, x2 do
    buffer:set_cell(x, y, glyph, fg, bg, attrs, 1)
  end
end

local function draw_vertical(buffer, x, y1, y2, glyph, fg, bg, attrs)
  local bw = buffer.width
  local bh = buffer.height
  if x < 1 or x > bw then return end
  if y1 < 1 then y1 = 1 end
  if y2 > bh then y2 = bh end
  if y2 < y1 then return end
  for y = y1, y2 do
    buffer:set_cell(x, y, glyph, fg, bg, attrs, 1)
  end
end

function BLOCK:render(frame, rect)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  local buffer = frame.buffer
  local rx = Common.to_int(rect.x, 1)
  local ry = Common.to_int(rect.y, 1)
  local rw = Common.non_negative(rect.width)
  local rh = Common.non_negative(rect.height)
  if rw <= 0 or rh <= 0 then return false end

  if self.style then
    Common.fill_rect(buffer, rect, self.style)
  end

  local borders = self.borders
  if borders ~= 0 then
    local bfg, bbg, battrs = Common.style_parts(self.border_style or self.style)
    local top = borders >= BORDER_TOP and (math.floor(borders / 1) % 2 == 1)
    local right = borders >= BORDER_RIGHT and (math.floor(borders / 2) % 2 == 1)
    local bottom = borders >= BORDER_BOTTOM and (math.floor(borders / 4) % 2 == 1)
    local left = borders >= BORDER_LEFT and (math.floor(borders / 8) % 2 == 1)

    if left then
      local glyph_top = top and self.tl or self.v
      local glyph_bottom = bottom and self.bl or self.v
      if rh == 1 then
        local glyph = top and self.tl or self.v
        draw_vertical(buffer, rx, ry, ry, glyph, bfg, bbg, battrs)
      else
        draw_vertical(buffer, rx, ry, ry, glyph_top, bfg, bbg, battrs)
        if rh > 2 then
          draw_vertical(buffer, rx, ry + 1, ry + rh - 2, self.v, bfg, bbg, battrs)
        end
        draw_vertical(buffer, rx, ry + rh - 1, ry + rh - 1, glyph_bottom, bfg, bbg, battrs)
      end
    end

    if right and rw >= 2 then
      local col = rx + rw - 1
      local glyph_top = top and self.tr or self.v
      local glyph_bottom = bottom and self.br or self.v
      if rh == 1 then
        local glyph = top and self.tr or self.v
        draw_vertical(buffer, col, ry, ry, glyph, bfg, bbg, battrs)
      else
        draw_vertical(buffer, col, ry, ry, glyph_top, bfg, bbg, battrs)
        if rh > 2 then
          draw_vertical(buffer, col, ry + 1, ry + rh - 2, self.v, bfg, bbg, battrs)
        end
        draw_vertical(buffer, col, ry + rh - 1, ry + rh - 1, glyph_bottom, bfg, bbg, battrs)
      end
    end

    local x_start = rx + (left and 1 or 0)
    local x_end = rx + rw - 1 - ((right and rw >= 2) and 1 or 0)
    if top then
      draw_horizontal(buffer, x_start, x_end, ry, self.h, bfg, bbg, battrs)
    end
    if bottom and (rh > 1 or not top) then
      draw_horizontal(buffer, x_start, x_end, ry + rh - 1, self.h, bfg, bbg, battrs)
    end
  end

  if type(self.title) == "string" and #self.title > 0
    and ry >= 1 and ry <= buffer.height then
    local left = band(self.borders, BORDER_LEFT) ~= 0
    local right = band(self.borders, BORDER_RIGHT) ~= 0
    local start_x = rx + (left and 1 or 0)
    local end_x = rx + rw - 1 - ((right and rw >= 2) and 1 or 0)
    local avail = end_x - start_x + 1
    if avail > 0 then
      local title_width = Common.text_width(self.title)
      local tx = start_x
      if self.title_align == "center" then
        tx = start_x + math.floor((avail - title_width) / 2)
      elseif self.title_align == "right" then
        tx = end_x - title_width + 1
      end
      if tx < start_x then tx = start_x end
      if tx <= end_x then
        local tfg, tbg, tattrs = Common.style_parts(
          self.title_style or self.border_style or self.style
        )
        buffer:set_string(tx, ry, self.title, tfg, tbg, tattrs, end_x - tx + 1)
      end
    end
  end

  return true
end

return BLOCK
