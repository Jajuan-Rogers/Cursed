-- Draws single ASCII characters, lines and runs of them into the cells of a plot.
local Pen = {}

local CHAR_STRINGS = {}
for i = 0, 127 do CHAR_STRINGS[i] = string.char(i) end

local function ascii_map(v, min_v, scale, size)
  local idx = math.floor((v - min_v) * scale + 0.5)
  if idx ~= idx then return 0 end
  if idx < 0 then idx = 0 elseif idx >= size then idx = size - 1 end
  return idx
end

-- `pen` holds the target buffer, plot origin and base style. Coordinates are
-- 0-based plot cells. Passing one object instead of its fields keeps the number
-- of live values in the per-sample loops low enough for LuaJIT to compile them.
local function ascii_put(pen, col, row, ascii_byte, fg)
  local buffer = pen.buffer
  local x = pen.x0 + col
  local y = pen.y0 + row
  if x < 1 or y < 1 or x > buffer.width or y > buffer.height then return end
  buffer:set_cell(x, y, CHAR_STRINGS[ascii_byte], fg, pen.bg, pen.attrs, 1)
end

-- These three draw runs of one or two cells without the loop, which LuaJIT would
-- blacklist: see aa_line_loop in raster_canvas.lua.
local function ascii_hline(pen, c0, c1, row, ascii_byte, fg)
  if c1 - c0 < 2 then
    if c1 >= c0 then ascii_put(pen, c0, row, ascii_byte, fg) end
    if c1 > c0 then ascii_put(pen, c1, row, ascii_byte, fg) end
    return
  end
  for col = c0, c1 do ascii_put(pen, col, row, ascii_byte, fg) end
end

local function ascii_vline(pen, col, r0, r1, ascii_byte, fg)
  if r0 > r1 then r0, r1 = r1, r0 end
  if r1 - r0 < 2 then
    ascii_put(pen, col, r0, ascii_byte, fg)
    if r1 > r0 then ascii_put(pen, col, r1, ascii_byte, fg) end
    return
  end
  for row = r0, r1 do ascii_put(pen, col, row, ascii_byte, fg) end
end

local function ascii_line(pen, x, y, x1, y1, ascii_byte, fg)
  local dx = math.abs(x1 - x)
  local sx = x < x1 and 1 or -1
  local dy = -math.abs(y1 - y)
  local sy = y < y1 and 1 or -1
  local err = dx + dy
  if dx < 2 and dy > -2 then
    ascii_put(pen, x, y, ascii_byte, fg)
    if dx > 0 or dy < 0 then ascii_put(pen, x1, y1, ascii_byte, fg) end
    return
  end
  for _ = 1, dx - dy + 1 do
    ascii_put(pen, x, y, ascii_byte, fg)
    if x == x1 and y == y1 then break end
    local e2 = 2 * err
    if e2 >= dy then
      err = err + dy
      x = x + sx
    end
    if e2 <= dx then
      err = err + dx
      y = y + sy
    end
  end
end

Pen.map = ascii_map
Pen.put = ascii_put
Pen.hline = ascii_hline
Pen.vline = ascii_vline
Pen.line = ascii_line

return Pen
