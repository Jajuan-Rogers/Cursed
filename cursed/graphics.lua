-- tui.graphics: LÖVE's drawing calls on a grid of cells. Everything works on the state in
-- cursed.core.draw_state, so nothing here allocates per call.
local ffi = require("ffi")
local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local Blend = require("cursed.core.blend")
local Buffer = require("cursed.core.buffer")
local Options = require("cursed.core.options")
local S = require("cursed.core.draw_state")
local app_error = require("cursed.core.app_error")
local Scratch = require("cursed.core.scratch")
local cell = require("cursed.core.cell")
local decode = require("cursed.core.sanitize").decode
local palette = require("cursed.core.palette")

local floor, ceil, sqrt, sin, cos = math.floor, math.ceil, math.sqrt, math.sin, math.cos
local char_width = cell.char_width
local KEEP_BG = Buffer.KEEP_BG
-- Colors from here on are transparent.
local STEP = Blend.STEP
local RGB = palette.FLAG_RGB
local WHITE = palette.resolve("white")
local MAX_COORD = 1e9
local MAX_STACK = 64
-- Shapes larger than any terminal are cut to this many cells around the origin.
local MAX_SHAPE = 16384

local out = S.out

---Drawing functions, used inside of `tui.draw`.
---
---- Positions are cells. `1, 1` is the top-left one. Fractions are fine.
---- The color, style and transform start out fresh in every frame.
---- All of them except `draw` are also directly on `tui`, as in `tui.print`.
---@class Cursed.Graphics
local Graphics = {}

-- Arguments -----------------------------------------------------------------------

local function fail(name, message) app_error("tui.graphics." .. name .. ": " .. message) end

local function check_live(name)
  if S.frame == nil then fail(name, "can only be used inside of tui.draw") end
end

local function is_finite(value) return type(value) == "number" and value - value == 0 end

local function clamp(value)
  if value > MAX_COORD then return MAX_COORD end
  if value < -MAX_COORD then return -MAX_COORD end
  return value
end

-- Reads `x, y, width, height` or a rect, and applies the translation.
local function read_area(name, x, y, width, height)
  if type(x) == "table" then x, y, width, height = x.x, x.y, x.width, x.height end
  if not (is_finite(x) and is_finite(y) and is_finite(width) and is_finite(height)) then
    fail(name, "expected x, y, width, height or a rect")
  end
  x, y = clamp(x + S.tx), clamp(y + S.ty)
  local left, top = floor(x), floor(y)
  return left, top, floor(x + clamp(width)) - left, floor(y + clamp(height)) - top
end

local function read_point(name, x, y)
  if not (is_finite(x) and is_finite(y)) then fail(name, "expected finite coordinates") end
  return clamp(x + S.tx), clamp(y + S.ty)
end

local function channel(value)
  if value <= 0 then return 0 end
  if value >= 1 then return 255 end
  return floor(value * 255 + 0.5)
end

local function pack_rgb(red, green, blue)
  return RGB + channel(red) * 65536 + channel(green) * 256 + channel(blue)
end

-- "#rrggbbaa" and "#rgba". The palette knows the forms without alpha.
local function hex_with_alpha(text)
  local short = #text == 5
  local value = text:find("^#%x+$") and tonumber(text:sub(2), 16)
  if not value then return nil end
  local size = short and 16 or 256
  local alpha = value % size
  local packed = palette.resolve(text:sub(1, short and 4 or 7))
  return Blend.with_alpha(packed, alpha / (size - 1))
end

local function resolve_color(name, color)
  if color == nil then return 0 end
  local kind = type(color)
  if kind == "table" then
    local red, green, blue, alpha = color[1], color[2], color[3], color[4]
    if is_finite(red) and is_finite(green) and is_finite(blue)
      and (alpha == nil or is_finite(alpha)) then
      local packed = pack_rgb(red, green, blue)
      if alpha == nil or alpha >= 1 then return packed end
      S.blended = true
      return Blend.with_alpha(packed, alpha)
    end
    fail(name, "a color table needs three numbers from 0 to 1, and may have an alpha")
  end
  local packed
  if kind == "string" and (#color == 9 or #color == 5) and color:byte(1) == 35 then
    packed = hex_with_alpha(color)
    S.blended = true
  elseif kind == "number" and color >= STEP and color <= 0xFFFFFFFF and color == floor(color) then
    -- From getColor.
    packed = color
    S.blended = true
  else
    packed = palette.resolve(color)
  end
  if packed == nil then fail(name, "unknown color: " .. tostring(color)) end
  return packed
end

-- A transparent background is laid on the cells before the text, see lay_background.
local function text_bg()
  local bg = S.bg
  if bg == 0 or bg >= STEP then return KEEP_BG end
  return bg
end

local function lay_background(x1, y1, x2, y2)
  if S.bg >= STEP then Blend.fill(S.buffer, x1, y1, x2, y2, S.bg) end
end

-- State ---------------------------------------------------------------------------

---Sets the color of everything drawn from now on.
---
---- A name (`"red"`), a hex string (`"#ff8800"`) or a table `{1, 0.5, 0}`.
---- Three numbers from `0` to `1`, as in LÖVE.
---- No arguments: back to the terminal's own text color.
---
---A fourth number is the alpha: `0` is invisible and `1`, the default, is solid. Hex
---strings have it as well: `"#ff880080"`. What is below shows through, including text
---below a see-through rectangle.
---
---`background` is the color behind text. Without it, text keeps the background that is
---already there.
---
---```lua
---tui.setColor("orange")
---tui.setColor(1, 0.5, 0)
---tui.setColor("black", "#ffcc00")
---tui.setColor(0, 0, 0, 0.5)
---tui.rectangle("fill", 1, 1, 30, 10)
---```
---@param color? Cursed.Color|number[]
---@param background? Cursed.Color|number[]
---@param blue? number Only after two numbers.
---@param alpha? number Only after three numbers.
---@overload fun(red: number, green: number, blue: number, alpha?: number)
function Graphics.setColor(color, background, blue, alpha)
  check_live("setColor")
  if blue ~= nil then
    if not (is_finite(color) and is_finite(background) and is_finite(blue)) then
      fail("setColor", "red, green and blue must be numbers from 0 to 1")
    end
    local packed = pack_rgb(color, background, blue)
    if alpha ~= nil and alpha ~= 1 then
      if not is_finite(alpha) then fail("setColor", "alpha must be a number from 0 to 1") end
      packed, S.blended = Blend.with_alpha(packed, alpha), true
    end
    S.fg, S.bg = packed, 0
    return
  end
  S.fg, S.bg = resolve_color("setColor", color), resolve_color("setColor", background)
end

---Returns the current colors in a form that `setColor` takes back.
---@return integer color
---@return integer background `0` if text keeps the background that is there.
---@nodiscard
function Graphics.getColor()
  check_live("getColor")
  return S.fg, S.bg
end

---Sets the color of the whole screen behind everything. It stays until you change it.
---
---Works anywhere, for example in `tui.load`. Without a color, the terminal's own
---background shows.
---
---```lua
---function tui.load() tui.setBackgroundColor("#1e1e2e") end
---```
---@param color? Cursed.Color|number[]
---@param green? number Only after a number.
---@param blue? number
---@overload fun(red: number, green: number, blue: number)
function Graphics.setBackgroundColor(color, green, blue)
  if blue ~= nil then
    if not (is_finite(color) and is_finite(green) and is_finite(blue)) then
      fail("setBackgroundColor", "red, green and blue must be numbers from 0 to 1")
    end
    S.background = pack_rgb(color, green, blue)
  else
    S.background = band(resolve_color("setBackgroundColor", color), STEP - 1)
  end
  S.update_defaults()
end

---Returns the color set by `setBackgroundColor`, or `0`.
---@return integer color
---@nodiscard
function Graphics.getBackgroundColor() return S.background end

---Sets how text looks: this is what a terminal has instead of fonts.
---
---Replaces the styles set before. No arguments: plain text.
---
---```lua
---tui.setStyle("bold", "underline")
---tui.print("Title", 2, 1)
---tui.setStyle()
---```
---@param style? Cursed.Attr
---@param style2? Cursed.Attr
---@param style3? Cursed.Attr
---@param style4? Cursed.Attr
function Graphics.setStyle(style, style2, style3, style4)
  check_live("setStyle")
  local attrs, names = 0, Options.ATTRS
  for i = 1, 4 do
    local name = style
    if i == 2 then name = style2 elseif i == 3 then name = style3
    elseif i == 4 then name = style4 end
    if name ~= nil then
      local flag = names[name]
      if flag == nil then fail("setStyle", "unknown style: " .. tostring(name)) end
      attrs = bor(attrs, flag)
    end
  end
  S.attrs = attrs
end

-- Corner and edge glyphs as the words of Buffer:put_word.
local function word_of(glyph)
  local b1, b2, b3 = glyph:byte(1, 3)
  return b1 + b2 * 256 + b3 * 65536
end

local LINE_STYLES = {}
for name, glyphs in pairs({
  plain = { "┌", "┐", "└", "┘", "─", "│" },
  rounded = { "╭", "╮", "╰", "╯", "─", "│" },
  double = { "╔", "╗", "╚", "╝", "═", "║" },
  thick = { "┏", "┓", "┗", "┛", "━", "┃" },
}) do
  LINE_STYLES[name] = {}
  for i = 1, 6 do LINE_STYLES[name][i] = word_of(glyphs[i]) end
end

---Sets how `rectangle("line", ...)` and straight lines look.
---@param style Cursed.Border
function Graphics.setLineStyle(style)
  check_live("setLineStyle")
  if LINE_STYLES[style] == nil then
    fail("setLineStyle", "expected plain, rounded, double or thick")
  end
  S.line_style = style
end

-- Transform and clipping ------------------------------------------------------------

---Moves everything drawn from now on by `dx` columns and `dy` rows.
---
---```lua
---tui.push()
---tui.translate(camera_x, camera_y)
---tui.print("@", player.x, player.y)
---tui.pop()
---```
---@param dx number
---@param dy number
function Graphics.translate(dx, dy)
  check_live("translate")
  if not (is_finite(dx) and is_finite(dy)) then fail("translate", "expected finite numbers") end
  S.tx, S.ty = clamp(S.tx + dx), clamp(S.ty + dy)
end

---Undoes every `translate`.
function Graphics.origin()
  check_live("origin")
  S.tx, S.ty = 0, 0
end

local stack_x, stack_y, stack_all = {}, {}, {}
local stack_fg, stack_bg, stack_attrs, stack_line = {}, {}, {}, {}
for i = 1, MAX_STACK do
  stack_x[i], stack_y[i], stack_all[i] = 0, 0, false
  stack_fg[i], stack_bg[i], stack_attrs[i], stack_line[i] = 0, 0, 0, "plain"
end

---Remembers the transform until the matching `pop`.
---
---`push("all")` also remembers the color, text style and line style.
---@param what? "transform"|"all" Default `"transform"`.
function Graphics.push(what)
  check_live("push")
  if what ~= nil and what ~= "all" and what ~= "transform" then
    fail("push", "expected transform or all")
  end
  local n = S.stack_size + 1
  if n > MAX_STACK then fail("push", "more than " .. MAX_STACK .. " without a pop") end
  S.stack_size = n
  stack_x[n], stack_y[n], stack_all[n] = S.tx, S.ty, what == "all"
  stack_fg[n], stack_bg[n], stack_attrs[n] = S.fg, S.bg, S.attrs
  stack_line[n] = S.line_style
end

---Returns to what the last `push` remembered.
function Graphics.pop()
  check_live("pop")
  local n = S.stack_size
  if n < 1 then fail("pop", "nothing was pushed") end
  S.stack_size = n - 1
  S.tx, S.ty = stack_x[n], stack_y[n]
  if stack_all[n] then
    S.fg, S.bg, S.attrs = stack_fg[n], stack_bg[n], stack_attrs[n]
    S.line_style = stack_line[n]
  end
end

---Limits drawing to a rectangle. No arguments: no limit.
---
---```lua
---tui.setScissor(2, 2, 20, 5)
---tui.print(long_text, 2, 2)
---tui.setScissor()
---```
---@param x? number
---@param y? number
---@param width? number
---@param height? number
---@overload fun(rect: Cursed.RectLike)
function Graphics.setScissor(x, y, width, height)
  check_live("setScissor")
  if x == nil then return S.end_scissor() end
  x, y, width, height = read_area("setScissor", x, y, width, height)
  S.begin_scissor(x, y, width, height)
end

-- Text ----------------------------------------------------------------------------

local function append_value(name, value)
  local kind = type(value)
  if kind == "string" then
    out:append_text(value)
  elseif kind == "number" then
    if value == floor(value) then
      out:append_int(value)
    else
      out:append_float(value, S.decimals)
    end
  elseif kind == "boolean" then
    out:append_text(value and "true" or "false")
  else
    fail(name, "cannot print a " .. kind .. " value")
  end
end

-- Columns of the bytes `first` up to `last` (exclusive).
local function measure(first, last)
  local bytes, width, i = out.buf, 0, first
  if i >= last then return 0 end
  -- One or two characters stay out of the loop, see write_bytes.
  local cp1, second = decode(bytes, i, last)
  if second >= last then return char_width(cp1) end
  local cp2, third = decode(bytes, second, last)
  if third >= last then return char_width(cp1) + char_width(cp2) end
  while i < last do
    local b = bytes[i]
    if b >= 0x20 and b < 0x7F then
      width, i = width + 1, i + 1
    else
      local cp, next_i = decode(bytes, i, last)
      width, i = width + char_width(cp), next_i
    end
  end
  return width
end

-- Lays a transparent background below the text that write_bytes gets.
local function lay_text(x, y, left, first, len)
  for i = first, len do
    if i == len or out.buf[i] == 10 then
      lay_background(x, y, x + measure(first, i) - 1, y)
      first, x, y = i + 1, left, y + 1
    end
  end
end

-- Writes out.buf from `first` up to `len`. Returns the cell after the text.
local function write_bytes(x, y, left, first, len, fg, max_width)
  local buffer, bytes, attrs, bg = S.buffer, out.buf, S.attrs, text_bg()
  if S.bg >= STEP then lay_text(x, y, left, first, len) end
  local count = len - first
  if count < 3 and (count < 1 or bytes[first] ~= 10) and (count < 2 or bytes[first + 1] ~= 10) then
    -- One or two bytes stay out of the loop, which LuaJIT would blacklist: see aa_line_loop
    -- in raster_canvas.lua.
    buffer:set_bytes(x, y, bytes, count, fg, bg, attrs, max_width, first)
    return first, y
  end
  local start = first
  for i = first, len - 1 do
    if bytes[i] == 10 then
      buffer:set_bytes(x, y, bytes, i - start, fg, bg, attrs, max_width, start)
      start, x, y = i + 1, left, y + 1
    end
  end
  buffer:set_bytes(x, y, bytes, len - start, fg, bg, attrs, max_width, start)
  return start, y
end

-- Prints the color and the text at `i` of a table. Returns where the next text goes.
local function print_part(text, i, x, y, left)
  local color = resolve_color("print", text[i])
  out:reset()
  append_value("print", text[i + 1])
  local len = out.pos
  local start, row = write_bytes(x, y, left, 0, len, color, nil)
  return (row == y and x or left) + measure(start, len), row
end

---Prints text with its first character at `x`, `y`.
---
---- `"\n"` starts a new row below `x`. Text is not wrapped: see `printf`.
---- Numbers with a fraction show two digits, see `setDecimals`.
---- A table of colors and texts in turn prints several colors.
---
---```lua
---tui.print("Hello", 1, 1)
---tui.print({ "red", "Error: ", "white", message }, 1, 2)
---```
---@param text Cursed.Value|(Cursed.Color|number[])[]
---@param x? number Column. Default `1`.
---@param y? number Row. Default `1`.
function Graphics.print(text, x, y)
  check_live("print")
  x, y = read_point("print", x == nil and 1 or x, y == nil and 1 or y)
  x, y = floor(x), floor(y)
  out:reset()
  if type(text) ~= "table" then
    append_value("print", text)
    write_bytes(x, y, x, 0, out.pos, S.fg, nil)
    return
  end
  local left, count = x, #text
  if count < 2 then return end
  if count < 6 then
    -- One or two parts stay out of the loop, see write_bytes.
    x, y = print_part(text, 1, x, y, left)
    if count > 3 then print_part(text, 3, x, y, left) end
    return
  end
  for i = 1, count - 1, 2 do x, y = print_part(text, i, x, y, left) end
end

-- Where the line that starts at `first` ends, where the next one starts, and its width.
-- Breaks at spaces, or within a word that is longer than the line.
local function wrap_line(first, len, limit)
  local bytes = out.buf
  local width, i = 0, first
  local break_at, break_width = -1, 0
  while i < len do
    local b = bytes[i]
    if b == 10 then return i, i + 1, width end
    local next_i, columns
    if b >= 0x20 and b < 0x7F then
      next_i, columns = i + 1, 1
    else
      local cp
      cp, next_i = decode(bytes, i, len)
      columns = char_width(cp)
    end
    if b == 32 then break_at, break_width = i, width end
    if width + columns > limit and i > first then
      if b == 32 then return i, i + 1, width end
      if break_at > first then return break_at, break_at + 1, break_width end
      return i, i, width
    end
    width, i = width + columns, next_i
  end
  return len, len + 1, width
end

---Prints text wrapped to `limit` columns.
---
---Takes a rect instead of `x, y, limit` as well. Then text below the rect is cut off.
---
---```lua
---tui.printf("A long story...", 2, 2, 30, "center")
---tui.printf(story, panel, "right")
---```
---@param text Cursed.Value
---@param x number
---@param y number
---@param limit number Columns per line, `1` or more.
---@param align? Cursed.Align Default `"left"`.
---@return integer rows Rows that the text takes.
---@overload fun(text: Cursed.Value, rect: Cursed.RectLike, align?: Cursed.Align): integer
function Graphics.printf(text, x, y, limit, align)
  check_live("printf")
  local last_row = MAX_COORD
  if type(x) == "table" then
    align = y
    local height
    x, y, limit, height = read_area("printf", x)
    last_row = y + height - 1
    if limit < 1 then return 0 end
  else
    x, y = read_point("printf", x, y)
    if not is_finite(limit) or limit < 1 then fail("printf", "limit must be 1 or more") end
    x, y, limit = floor(x), floor(y), floor(limit)
  end
  if align ~= nil and align ~= "left" and align ~= "center" and align ~= "right" then
    fail("printf", "align must be left, center or right")
  end
  out:reset()
  append_value("printf", text)

  local buffer, bytes, len = S.buffer, out.buf, out.pos
  local fg, bg, attrs = S.fg, text_bg(), S.attrs
  local first, rows = 0, 0
  while first <= len do
    local last, next_first, width = wrap_line(first, len, limit)
    if y + rows <= last_row then
      local column = x
      if align == "center" then column = x + floor((limit - width) / 2)
      elseif align == "right" then column = x + limit - width end
      lay_background(column, y + rows, column + width - 1, y + rows)
      buffer:set_bytes(column, y + rows, bytes, last - first, fg, bg, attrs, nil, first)
    end
    first, rows = next_first, rows + 1
  end
  return rows
end

---Sets how many digits `print` and `printf` show after the point.
---@param digits integer From `0` to `6`. Every frame starts with `2`.
function Graphics.setDecimals(digits)
  check_live("setDecimals")
  if type(digits) ~= "number" or not (digits >= 0 and digits <= 6) or digits ~= floor(digits) then
    fail("setDecimals", "expected an integer from 0 to 6")
  end
  S.decimals = digits
end

---Returns how many columns the longest line of `text` takes. Wide characters take two.
---
---```lua
---local x = (tui.getWidth() - tui.getTextWidth(title)) / 2
---```
---@param text Cursed.Value
---@return integer columns
---@nodiscard
function Graphics.getTextWidth(text)
  out:reset()
  append_value("getTextWidth", text)
  local bytes, len, first, widest = out.buf, out.pos, 0, 0
  for i = 0, len do
    if i == len or bytes[i] == 10 then
      local width = measure(first, i)
      if width > widest then widest = width end
      first = i + 1
    end
  end
  return widest
end

-- Dots ----------------------------------------------------------------------------

-- A cell has 2 x 4 braille dots. `band(word, mask)` tells braille glyphs from others.
local BRAILLE, BRAILLE_MASK = 0x0080A0E2, 0x00C0FCFF
-- By column and row. With two dimensions, DOTS[1] would be an object, which a trace that is
-- left before it gets to the row has to create.
local DOTS = ffi.new("uint8_t[8]", { 0x01, 0x02, 0x04, 0x40, 0x08, 0x10, 0x20, 0x80 })

-- Adds dots to a cell. They join those that are already there.
local function put_dots(buffer, x, y, dots, fg, attrs)
  if x < 1 or y < 1 or x > buffer.width or y > buffer.height then return end
  local word = buffer:get_word(x, y)
  if band(word, BRAILLE_MASK) == BRAILLE then
    dots = bor(dots, lshift(band(rshift(word, 8), 3), 6), band(rshift(word, 16), 63))
  end
  buffer:put_word(x, y, bor(BRAILLE, lshift(rshift(dots, 6), 8), lshift(band(dots, 63), 16)),
    3, fg, KEEP_BG, attrs)
end

-- `px`, `py` count dots from 0. The center of cell 1, 1 is at 0.5, 1.5.
local function put_dot(buffer, px, py, fg, attrs)
  local x, y = rshift(px, 1), rshift(py, 2)
  put_dots(buffer, x + 1, y + 1, DOTS[band(px, 1) * 4 + band(py, 3)], fg, attrs)
end

local function to_dots(x, y) return (x - 1) * 2 + 0.5, (y - 1) * 4 + 1.5 end

-- Draws the part of a line between dots that can be visible.
local function dot_line(x1, y1, x2, y2, fg, attrs)
  local buffer = S.buffer
  local right, bottom = buffer.width * 2 - 1, buffer.height * 4 - 1
  -- Liang-Barsky.
  local dx, dy, from, to = x2 - x1, y2 - y1, 0, 1
  for side = 1, 4 do
    local p, q
    if side == 1 then p, q = -dx, x1
    elseif side == 2 then p, q = dx, right - x1
    elseif side == 3 then p, q = -dy, y1
    else p, q = dy, bottom - y1 end
    if p == 0 then
      if q < -0.5 then return end
    else
      local t = q / p
      if p < 0 then
        if t > from then from = t end
      elseif t < to then
        to = t
      end
    end
  end
  if from > to then return end
  local sx, sy = x1 + from * dx, y1 + from * dy
  local ex, ey = x1 + to * dx, y1 + to * dy
  local steps = ceil(math.max(math.abs(ex - sx), math.abs(ey - sy)))
  if steps < 1 then steps = 1 end
  local step_x, step_y = (ex - sx) / steps, (ey - sy) / steps
  for i = 0, steps do
    local px, py = floor(sx + i * step_x + 0.5), floor(sy + i * step_y + 0.5)
    if px >= 0 and py >= 0 then put_dot(buffer, px, py, fg, attrs) end
  end
end

-- Shapes --------------------------------------------------------------------------

local function fill_color()
  local fg = S.fg
  if fg == 0 then return WHITE end
  return fg
end

local function check_mode(name, mode)
  if mode ~= "fill" and mode ~= "line" then fail(name, 'the mode must be "fill" or "line"') end
end

---Draws a rectangle, filled or as a border around its edge.
---
---Takes a rect instead of `x, y, width, height` as well.
---
---```lua
---tui.setColor("navy")
---tui.rectangle("fill", 1, 1, 20, 5)
---tui.setColor("white")
---tui.rectangle("line", 1, 1, 20, 5)
---```
---@param mode "fill"|"line"
---@param x number
---@param y number
---@param width number
---@param height number
---@overload fun(mode: "fill"|"line", rect: Cursed.RectLike)
function Graphics.rectangle(mode, x, y, width, height)
  check_live("rectangle")
  check_mode("rectangle", mode)
  x, y, width, height = read_area("rectangle", x, y, width, height)
  if width < 1 or height < 1 then return end
  local buffer = S.buffer
  local right, bottom = x + width - 1, y + height - 1
  if mode == "fill" then
    local color = fill_color()
    if color >= STEP then return Blend.fill(buffer, x, y, right, bottom, color) end
    buffer:fill(x, y, right, bottom, 0, color, 0)
    return
  end
  if S.bg >= STEP then
    lay_background(x, y, right, y)
    if height > 1 then lay_background(x, bottom, right, bottom) end
    lay_background(x, y + 1, x, bottom - 1)
    if width > 1 then lay_background(right, y + 1, right, bottom - 1) end
  end
  local words = LINE_STYLES[S.line_style]
  local fg, bg, attrs = S.fg, text_bg(), S.attrs
  if height == 1 then
    buffer:fill_word(x, y, right, y, fg, bg, attrs, words[5], 3)
    return
  end
  if width == 1 then
    buffer:fill_word(x, y, x, bottom, fg, bg, attrs, words[6], 3)
    return
  end
  buffer:fill_word(x + 1, y, right - 1, y, fg, bg, attrs, words[5], 3)
  buffer:fill_word(x + 1, bottom, right - 1, bottom, fg, bg, attrs, words[5], 3)
  buffer:fill_word(x, y + 1, x, bottom - 1, fg, bg, attrs, words[6], 3)
  buffer:fill_word(right, y + 1, right, bottom - 1, fg, bg, attrs, words[6], 3)
  buffer:put_word(x, y, words[1], 3, fg, bg, attrs)
  buffer:put_word(right, y, words[2], 3, fg, bg, attrs)
  buffer:put_word(x, bottom, words[3], 3, fg, bg, attrs)
  buffer:put_word(right, bottom, words[4], 3, fg, bg, attrs)
end

local function segment(x1, y1, x2, y2)
  local fg, attrs = S.fg, S.attrs
  local left, top, right, bottom = floor(x1), floor(y1), floor(x2), floor(y2)
  if top == bottom or left == right then
    local words = LINE_STYLES[S.line_style]
    if left > right then left, right = right, left end
    if top > bottom then top, bottom = bottom, top end
    lay_background(left, top, right, bottom)
    S.buffer:fill_word(left, top, right, bottom, fg, text_bg(), attrs,
      words[top == bottom and 5 or 6], 3)
    return
  end
  local px1, py1 = to_dots(x1, y1)
  local px2, py2 = to_dots(x2, y2)
  dot_line(px1, py1, px2, py2, fg, attrs)
end

local points = {}
for i = 1, 8 do points[i] = 0 end

-- The points as one list of numbers, and how many numbers there are.
local function read_points(name, least, x1, y1, x2, y2, x3, y3, x4, y4)
  local list, n = points, 8
  if type(x1) == "table" then
    list, n = x1, #x1
  else
    points[1], points[2], points[3], points[4] = x1, y1, x2, y2
    points[5], points[6], points[7], points[8] = x3, y3, x4, y4
    if x3 == nil then n = 4 elseif x4 == nil then n = 6 end
  end
  if n < least * 2 or n % 2 ~= 0 then
    fail(name, "expected at least " .. least .. " points, as x1, y1, x2, y2, ...")
  end
  for i = 1, n do
    if not is_finite(list[i]) then fail(name, "expected finite coordinates") end
  end
  return list, n
end

---Draws a line through two to four points, or through all points of a table.
---
---Horizontal and vertical lines use the line style. Others are made of small dots.
---
---```lua
---tui.line(1, 3, 40, 3)
---tui.line({ 1, 10, 5, 2, 9, 10, 13, 2, 17, 10 })
---```
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param x3? number
---@param y3? number
---@param x4? number
---@param y4? number
---@overload fun(points: number[])
function Graphics.line(x1, y1, x2, y2, x3, y3, x4, y4)
  check_live("line")
  local list, n = read_points("line", 2, x1, y1, x2, y2, x3, y3, x4, y4)
  local tx, ty = S.tx, S.ty
  for i = 1, n - 3, 2 do
    segment(clamp(list[i] + tx), clamp(list[i + 1] + ty),
      clamp(list[i + 2] + tx), clamp(list[i + 3] + ty))
  end
end

---Draws one dot, or a dot for each point of a table such as `{ x1, y1, x2, y2 }`.
---
---A cell has two dots across and four down, so steps of `0.5` and `0.25` are visible.
---Whole numbers are the middle of a cell, as for lines and circles.
---@param x number
---@param y number
---@overload fun(points: number[])
function Graphics.points(x, y)
  check_live("points")
  local single = type(x) ~= "table"
  local n = single and 2 or #x
  local buffer, fg, attrs = S.buffer, S.fg, S.attrs
  for i = 1, n - 1, 2 do
    local px, py
    if single then px, py = read_point("points", x, y)
    else px, py = read_point("points", x[i], x[i + 1]) end
    px, py = to_dots(px, py)
    px, py = floor(px + 0.5), floor(py + 0.5)
    if px >= 0 and py >= 0 and px < buffer.width * 2 and py < buffer.height * 4 then
      put_dot(buffer, px, py, fg, attrs)
    end
  end
end

-- The dots of one row of a cell, from dot `first` to dot `last`, that are in the cell.
local function row_dots(row, left, first, last)
  local dots = 0
  if left >= first and left <= last then dots = DOTS[row] end
  if left + 1 >= first and left + 1 <= last then dots = bor(dots, DOTS[4 + row]) end
  return dots
end

-- Half the width, in dots, of an ellipse at the distance `dy` from its center.
local function half_width(dy, rx, ry)
  local t = 1 - (dy * dy) / (ry * ry)
  if t <= 0 then return -1 end
  return rx * sqrt(t)
end

local function fill_ellipse(cx, cy, rx, ry, fg, attrs)
  local buffer = S.buffer
  local y1, y2 = floor((cy - ry) / 4), floor((cy + ry) / 4)
  local x1, x2 = floor((cx - rx) / 2), floor((cx + rx) / 2)
  if y1 < 0 then y1 = 0 end
  if x1 < 0 then x1 = 0 end
  if y2 > buffer.height - 1 then y2 = buffer.height - 1 end
  if x2 > buffer.width - 1 then x2 = buffer.width - 1 end
  for y = y1, y2 do
    local top = y * 4 - cy
    local w0, w1 = half_width(top, rx, ry), half_width(top + 1, rx, ry)
    local w2, w3 = half_width(top + 2, rx, ry), half_width(top + 3, rx, ry)
    for x = x1, x2 do
      local left = x * 2
      local dots = bor(row_dots(0, left, cx - w0, cx + w0), row_dots(1, left, cx - w1, cx + w1),
        row_dots(2, left, cx - w2, cx + w2), row_dots(3, left, cx - w3, cx + w3))
      if dots == 255 and fg >= STEP then
        Blend.fill(buffer, x + 1, y + 1, x + 1, y + 1, fg)
      elseif dots == 255 then
        buffer:put_word(x + 1, y + 1, 32, 1, 0, fg, 0)
      elseif dots ~= 0 then
        put_dots(buffer, x + 1, y + 1, dots, fg, attrs)
      end
    end
  end
end

local function draw_ellipse(name, mode, x, y, rx, ry)
  check_mode(name, mode)
  x, y = read_point(name, x, y)
  if not (is_finite(rx) and is_finite(ry)) or rx < 0 or ry < 0 then
    fail(name, "the radius must not be negative")
  end
  local cx, cy = to_dots(x, y)
  rx, ry = rx > MAX_SHAPE and MAX_SHAPE or rx, ry > MAX_SHAPE and MAX_SHAPE or ry
  rx, ry = rx * 2, ry * 4
  if rx < 0.5 then rx = 0.5 end
  if ry < 0.5 then ry = 0.5 end
  if mode == "fill" then return fill_ellipse(cx, cy, rx, ry, fill_color(), S.attrs) end

  local buffer, fg, attrs = S.buffer, S.fg, S.attrs
  local right, bottom = buffer.width * 2, buffer.height * 4
  local steps = ceil(2 * math.pi * (rx > ry and rx or ry))
  if steps < 8 then steps = 8 end
  local angle = 2 * math.pi / steps
  for i = 0, steps - 1 do
    local px = floor(cx + cos(i * angle) * rx + 0.5)
    local py = floor(cy + sin(i * angle) * ry + 0.5)
    if px >= 0 and py >= 0 and px < right and py < bottom then
      put_dot(buffer, px, py, fg, attrs)
    end
  end
end

---Draws a circle around `x`, `y`.
---
---`radius` counts columns. Cells are twice as high as wide, so the circle covers half as
---many rows and looks round.
---
---```lua
---tui.circle("fill", 20, 10, 6)
---```
---@param mode "fill"|"line"
---@param x number
---@param y number
---@param radius number
function Graphics.circle(mode, x, y, radius)
  check_live("circle")
  if not is_finite(radius) then fail("circle", "the radius must be a finite number") end
  return draw_ellipse("circle", mode, x, y, radius, radius / 2)
end

---Draws an ellipse around `x`, `y`.
---@param mode "fill"|"line"
---@param x number
---@param y number
---@param radius_x number Columns from the center to the side.
---@param radius_y number Rows from the center to the top.
function Graphics.ellipse(mode, x, y, radius_x, radius_y)
  check_live("ellipse")
  return draw_ellipse("ellipse", mode, x, y, radius_x, radius_y)
end

local crossings = {}

local function fill_polygon(list, n, tx, ty, fg, attrs)
  local buffer = S.buffer
  local top, bottom = math.huge, -math.huge
  for i = 2, n, 2 do
    local _, py = to_dots(1, clamp(list[i] + ty))
    if py < top then top = py end
    if py > bottom then bottom = py end
  end
  local first, last = ceil(top), floor(bottom)
  if first < 0 then first = 0 end
  if last > buffer.height * 4 - 1 then last = buffer.height * 4 - 1 end
  local right = buffer.width * 2 - 1
  for row = first, last do
    local count = 0
    local ax, ay = to_dots(clamp(list[n - 1] + tx), clamp(list[n] + ty))
    for i = 1, n - 1, 2 do
      local bx, by = to_dots(clamp(list[i] + tx), clamp(list[i + 1] + ty))
      if (ay <= row) ~= (by <= row) then
        local at = ax + (row - ay) * (bx - ax) / (by - ay)
        -- Insertion sort. There are rarely more than two.
        local j = count
        while j > 0 and crossings[j] > at do
          crossings[j + 1] = crossings[j]
          j = j - 1
        end
        crossings[j + 1] = at
        count = count + 1
      end
      ax, ay = bx, by
    end
    for i = 1, count - 1, 2 do
      local from, to = ceil(crossings[i] - 0.5), floor(crossings[i + 1] + 0.5)
      if from < 0 then from = 0 end
      if to > right then to = right end
      for px = from, to do put_dot(buffer, px, row, fg, attrs) end
    end
  end
end

---Draws a closed shape with three or four corners, or with all corners of a table.
---
---```lua
---tui.polygon("line", 10, 2, 18, 9, 2, 9)
---```
---@param mode "fill"|"line"
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param x3 number
---@param y3 number
---@param x4? number
---@param y4? number
---@overload fun(mode: "fill"|"line", points: number[])
function Graphics.polygon(mode, x1, y1, x2, y2, x3, y3, x4, y4)
  check_live("polygon")
  check_mode("polygon", mode)
  local list, n = read_points("polygon", 3, x1, y1, x2, y2, x3, y3, x4, y4)
  local tx, ty = S.tx, S.ty
  if mode == "fill" then return fill_polygon(list, n, tx, ty, fill_color(), S.attrs) end
  local ax, ay = list[n - 1], list[n]
  for i = 1, n - 1, 2 do
    local bx, by = list[i], list[i + 1]
    segment(clamp(ax + tx), clamp(ay + ty), clamp(bx + tx), clamp(by + ty))
    ax, ay = bx, by
  end
end

---Erases the screen, or the part inside of the scissor or panel.
---
---Every frame starts out empty, so this is only needed to start over.
---@param color? Cursed.Color|number[] Default: the background color, or nothing in a layer.
function Graphics.clear(color)
  check_live("clear")
  local buffer = S.buffer
  local bg = resolve_color("clear", color)
  if buffer.see_through and (color == nil or bg >= STEP) then
    return Blend.clear(buffer, color and bg)
  end
  buffer:fill(1, 1, buffer.width, buffer.height, 0, bg < STEP and bg or 0, 0)
  if bg >= STEP then Blend.fill(buffer, 1, 1, buffer.width, buffer.height, bg) end
end

-- Layout --------------------------------------------------------------------------

---Returns the size of the screen in cells. Inside of `modal` and `scrollArea`, that of
---their content.
---@return integer width
---@return integer height
---@nodiscard
function Graphics.getDimensions()
  check_live("getDimensions")
  local g = S.context.g
  return g.width, g.height
end

---Returns the number of columns, see `getDimensions`.
---@return integer width
---@nodiscard
function Graphics.getWidth()
  check_live("getWidth")
  return S.context.g.width
end

---Returns the number of rows, see `getDimensions`.
---@return integer height
---@nodiscard
function Graphics.getHeight()
  check_live("getHeight")
  return S.context.g.height
end

---Splits the screen, or `rect`, into rows from top to bottom. Returns a rect for each.
---
---- A number is that many rows. `"30%"` is a share of the whole.
---- `"*"` takes what is left. `"2*"` takes twice as much as `"*"`.
---- Up to 8 sizes. The rects are only valid during this frame.
---
---```lua
---local header, body, footer = tui.rows(1, "*", 1)
---```
---@param rect Cursed.RectLike|Cursed.Size The part to split, or the first size.
---@param ... Cursed.Size
---@return Cursed.Rect first
---@return Cursed.Rect second
---@return Cursed.Rect ...
function Graphics.rows(rect, ...)
  check_live("rows")
  return S.context.g.split_v(rect, ...)
end

---Splits the screen, or `rect`, into columns from left to right. Sizes work as in `rows`.
---
---```lua
---local sidebar, main = tui.columns(body, 24, "*")
---```
---@param rect Cursed.RectLike|Cursed.Size The part to split, or the first size.
---@param ... Cursed.Size
---@return Cursed.Rect first
---@return Cursed.Rect second
---@return Cursed.Rect ...
function Graphics.columns(rect, ...)
  check_live("columns")
  return S.context.g.split_h(rect, ...)
end

---Returns `rect` made smaller by `margin` cells on every side.
---@param rect Cursed.RectLike
---@param margin number
---@return Cursed.Rect
---@nodiscard
function Graphics.inset(rect, margin)
  check_live("inset")
  return S.context.g.inset(rect, margin)
end

---Draws a border with a title around the edge of `rect`, and returns the rect inside.
---
---```lua
---tui.printf("All systems go.", tui.panel(sidebar, "Status"))
---```
---@param rect Cursed.RectLike
---@param title? Cursed.Value
---@return Cursed.Rect inside
function Graphics.panel(rect, title)
  check_live("panel")
  local inside = S.context.g.inset(rect, 1)
  Graphics.rectangle("line", rect)
  local x, y, width, height = read_area("panel", rect)
  if title ~= nil and width > 2 and height > 0 then
    out:reset()
    append_value("panel", title)
    S.buffer:set_bytes(x + 1, y, out.buf, out.pos, S.fg, text_bg(), S.attrs, width - 2)
  end
  return inside
end

-- Widgets -------------------------------------------------------------------------

local target = { x = 1, y = 1, width = 0, height = 0 }

---Draws a widget, chart, image or video.
---
---A widget drawn this way also handles the keyboard and mouse by itself: see `tui.gui`.
---
---```lua
---local files = tui.list({ "a.lua", "b.lua" })
---function tui.draw()
---  tui.graphics.draw(files, 1, 1, 20, 10)
---end
---```
---@param widget Cursed.Widget
---@param x? number Default `1`.
---@param y? number Default `1`.
---@param width? number Default: up to the right edge.
---@param height? number Default: up to the bottom edge.
---@overload fun(widget: Cursed.Widget, rect: Cursed.RectLike)
function Graphics.draw(widget, x, y, width, height)
  check_live("draw")
  local g = S.context.g
  if type(x) ~= "table" then
    x, y = x == nil and 1 or x, y == nil and 1 or y
    if width == nil and is_finite(x) then width = g.width - x + 1 end
    if height == nil and is_finite(y) then height = g.height - y + 1 end
  end
  x, y, width, height = read_area("draw", x, y, width, height)
  target.x, target.y, target.width, target.height = x, y, width, height
  local kind = type(widget)
  if kind ~= "function" and (kind ~= "table" or (type(widget.render) ~= "function"
    and type(widget.render_stateful) ~= "function")) then
    fail("draw", "expected a widget, such as one made by tui.list, got "
      .. (kind == "table" and "another table" or kind))
  end
  if kind == "table" then
    -- Programs in a terminal widget are read here.
    if widget.poll ~= nil then widget:poll() end
    if S.gui ~= nil then S.gui:add(widget, x, y, width, height) end
  end
  g.draw(widget, target)
end

local function call_body(_, area, body) return body(area) end

local function check_host(name, widget, body)
  if type(widget) ~= "table" or type(widget.begin) ~= "function" then
    fail(name, "expected a widget made by tui." .. (name == "modal" and "modal" or "scroll_area"))
  end
  if type(body) ~= "function" then fail(name, "expected a function that draws the content") end
end

---Draws an open dialog in the middle of the screen and calls `body` for its content.
---
---Does nothing while the dialog is closed. Call it last, so that it covers the rest. While
---it is open, only widgets inside of it get input, and Escape closes it. Set
---`modal.keypressed` to get other keys.
---
---```lua
---tui.graphics.modal(confirm, function(area)
---  tui.printf("Really quit?", area, "center")
---end)
---```
---@param modal Cursed.Modal
---@param body fun(area: Cursed.Rect)
---@return boolean drawn Whether `body` was called.
function Graphics.modal(modal, body)
  check_live("modal")
  check_host("modal", modal, body)
  local gui, context = S.gui, S.context
  if gui ~= nil and modal:is_open() then gui:begin_modal(modal) end
  local g = context.g
  return context.draw_inside(modal, call_body, 1, 1, g.width, g.height, body)
end

---Draws a scroll area and calls `body` for its content, which starts at `1, 1`.
---
---It scrolls as far as the size that you gave `tui.scroll_area`.
---
---```lua
---log_area:set_content_size(nil, #lines)
---tui.graphics.scrollArea(log_area, panel, function(area)
---  for i = 1, #lines do tui.print(lines[i], 1, i) end
---end)
---```
---@param scroll_area Cursed.ScrollArea
---@param rect Cursed.RectLike
---@param body fun(area: Cursed.Rect)
---@return boolean drawn Whether `body` was called.
function Graphics.scrollArea(scroll_area, rect, body)
  check_live("scrollArea")
  check_host("scrollArea", scroll_area, body)
  local x, y, width, height = read_area("scrollArea", rect)
  local gui, context = S.gui, S.context
  if gui == nil then
    return context.draw_inside(scroll_area, call_body, x, y, width, height, body)
  end
  local outer = gui:begin_container(scroll_area, x, y, width, height)
  local drawn = context.draw_inside(scroll_area, call_body, x, y, width, height, body)
  gui:end_container(outer)
  return drawn
end

---Draws on a layer: a see-through sheet on top of what is drawn so far.
---
---`body` draws on it with `1, 1` as its top-left cell. Where it draws nothing, the picture
---below stays visible. With an `opacity` below `1` everything on the layer is see-through.
---
---Without `body` the layer shows what was drawn on it last. So something that is costly to
---draw and seldom changes needs to be drawn only once. Its widgets get no input then.
---
---```lua
---local hud = tui.layer({ x = 2, y = 2, width = 24, height = 4, opacity = 0.8 })
---function tui.draw()
---  draw_world()
---  tui.graphics.layer(hud, function(area)
---    tui.clear("navy")
---    tui.printf("Score " .. score, area, "center")
---  end)
---end
---```
---@param layer Cursed.Layer
---@param body? fun(area: Cursed.Rect)
---@return boolean drawn Whether something was drawn.
function Graphics.layer(layer, body)
  check_live("layer")
  if type(layer) ~= "table" or type(layer.covers) ~= "function" then
    fail("layer", "expected a layer made by tui.layer")
  end
  local context, gui = S.context, S.gui
  local g = context.g
  local x, y = layer:position()
  local width, height = layer:size()
  -- A layer with a z is put on the whole screen at the end, wherever it is drawn.
  local raised = layer:z() ~= nil
  if not raised then x, y = floor(clamp(x + S.tx)), floor(clamp(y + S.ty)) end
  width, height = width or g.width, height or g.height
  if body == nil then
    if gui ~= nil then
      gui:end_container(gui:begin_container(layer, x, y, width, height, layer:z()))
    end
    return layer:_show(S.frame, x, y)
  end
  if type(body) ~= "function" then fail("layer", "expected a function that draws the content") end
  local outer = gui and gui:begin_container(layer, x, y, width, height, layer:z())
  local drawn = context.draw_inside(layer, call_body, x, y, width, height, body)
  if gui then gui:end_container(outer) end
  return drawn
end

return Graphics
