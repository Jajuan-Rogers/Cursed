-- A terminal that draws sixel images, for the tests. It knows what the renderer sends, and
-- fails for anything else. Each cell is CW x CH pixels, and writing text erases its pixels.
local ffi = require("ffi")

local Screen = {}
Screen.__index = Screen
local CW, CH = 4, 8
Screen.CW, Screen.CH = CW, CH

function Screen.new(cols, rows)
  local self = setmetatable({ cols = cols, rows = rows, x = 1, y = 1, bg = "", images = 0,
    pixels = ffi.new("uint32_t[?]", cols * CW * rows * CH), cells = {}, scrolled = 0 }, Screen)
  for i = 1, cols * rows do self.cells[i] = " |" end
  return self
end

function Screen:_erase(x, y, count, text)
  for col = x, math.min(self.cols, x + count - 1) do
    self.cells[(y - 1) * self.cols + col] = text .. "|" .. self.bg
    for py = (y - 1) * CH, y * CH - 1 do
      for px = (col - 1) * CW, col * CW - 1 do self.pixels[py * self.cols * CW + px] = 0 end
    end
  end
end

-- Returns the number of pixels painted.
function Screen:_sixel(data)
  local width, height, body = data:match('^0;1;0q"1;1;(%d+);(%d+)(.*)$')
  assert(body, "unexpected sixel header: " .. data:sub(1, 30))
  width, height = tonumber(width), tonumber(height)
  local palette, color = {}, nil
  local left, top = (self.x - 1) * CW, (self.y - 1) * CH
  local x, band, painted, at = 0, 0, 0, 1
  local stride = self.cols * CW
  local function paint(bits, count)
    for column = x, x + count - 1 do
      assert(column < width, "sixel outside of the image")
      for row = 0, 5 do
        if math.floor(bits / 2 ^ row) % 2 == 1 then
          local py = band * 6 + row
          assert(py < height, "sixel below the image")
          if left + column < stride and top + py < self.rows * CH then
            self.pixels[(top + py) * stride + left + column] = palette[color]
          end
          painted = painted + 1
        end
      end
    end
    x = x + count
  end
  while at <= #body do
    local char = body:sub(at, at)
    if char == "#" then
      local index, r, g, b = body:match("^#(%d+);2;(%d+);(%d+);(%d+)", at)
      if index then
        palette[tonumber(index)] = 0xFF000000 + math.floor(b * 2.55 + 0.5) * 65536
          + math.floor(g * 2.55 + 0.5) * 256 + math.floor(r * 2.55 + 0.5)
        at = at + #body:match("^#%d+;2;%d+;%d+;%d+", at)
      else
        index = body:match("^#(%d+)", at)
        color = tonumber(index)
        assert(palette[color], "color without a definition")
        at = at + 1 + #index
      end
    elseif char == "!" then
      local count, sixel = body:match("^!(%d+)([?-~])", at)
      paint(sixel:byte() - 63, tonumber(count))
      at = at + 2 + #count
    elseif char == "$" then
      x, at = 0, at + 1
    elseif char == "-" then
      x, band, at = 0, band + 1, at + 1
    else
      assert(char:byte() >= 63 and char:byte() <= 126, "bad sixel: " .. char)
      paint(char:byte() - 63, 1)
      at = at + 1
    end
  end
  self.images = self.images + 1
  -- All of the last band counts.
  if top + math.ceil(height / 6) * 6 > self.rows * CH then self.scrolled = self.scrolled + 1 end
  -- Terminals differ in where the cursor is now.
  self.x, self.y = math.random(self.cols), math.random(self.rows)
  return painted
end

function Screen:feed(data)
  local at = 1
  while at <= #data do
    local char = data:sub(at, at)
    local params, final = data:match("^\27%[([%?%d;]*)(%a)", at)
    if params then
      at = at + 2 + #params + #final
      local n = tonumber(params)
      if final == "H" then
        local y, x = params:match("^(%d+);(%d+)$")
        self.y, self.x = tonumber(y), tonumber(x)
      elseif final == "G" then self.x = n
      elseif final == "A" then self.y = self.y - (n or 1)
      elseif final == "B" then self.y = self.y + (n or 1)
      elseif final == "X" then self:_erase(self.x, self.y, n, " ")
      elseif final == "J" then
        for y = self.y, self.rows do self:_erase(1, y, self.cols, " ") end
      elseif final == "m" then
        -- Backgrounds have two digits that begin with 4.
        for part in (params .. ";"):gmatch("(%d*);") do
          if part == "0" or part == "" or part == "49" then self.bg = "" end
        end
        self.bg = params:match("48;2;[%d;]+") or self.bg
      elseif final ~= "h" and final ~= "l" and final ~= "n" and final ~= "u" then
        error("unexpected CSI " .. params .. final)
      end
      assert(self.y >= 1 and self.y <= self.rows and self.x >= 1 and self.x <= self.cols, "outside")
    elseif data:sub(at, at + 1) == "\27P" then
      local stop = data:find("\27\\", at, true)
      self:_sixel(data:sub(at + 2, stop - 1))
      at = stop + 2
    elseif data:sub(at, at + 1) == "\0277" then
      self.saved = { self.x, self.y }
      at = at + 2
    elseif data:sub(at, at + 1) == "\0278" then
      self.x, self.y, self.bg = self.saved[1], self.saved[2], ""
      at = at + 2
    elseif char == "\r" then
      self.x, at = 1, at + 1
    elseif char == "\n" then
      self.y, at = math.min(self.rows, self.y + 1), at + 1
    elseif char == "\27" then
      error("unexpected escape sequence: ^" .. data:sub(at + 1, at + 10))
    else
      self:_erase(self.x, self.y, 1, char)
      self.x, at = math.min(self.cols, self.x + 1), at + 1
    end
  end
end

-- The color of a pixel, 0-indexed, as 0xBBGGRR, or nil.
function Screen:pixel(x, y)
  local value = self.pixels[y * self.cols * CW + x]
  if value == 0 then return nil end
  return value - 0xFF000000
end

-- A part of an image has its own palette, so that its colors can be a little different.
local function is_close(a, b)
  if a == b then return true end
  if a == 0 or b == 0 then return false end
  for shift = 0, 16, 8 do
    local difference = bit.band(bit.rshift(a, shift), 255) - bit.band(bit.rshift(b, shift), 255)
    if math.abs(difference) > 40 then return false end
  end
  return true
end

-- Whether an image hides all of a cell.
function Screen:_is_hidden(i)
  local left = (i - 1) % self.cols * CW
  local top = math.floor((i - 1) / self.cols) * CH
  for y = top, top + CH - 1 do
    for x = left, left + CW - 1 do
      if self.pixels[y * self.cols * CW + x] == 0 then return false end
    end
  end
  return true
end

-- Returns where two screens differ, or nil.
function Screen:difference(other)
  for i = 1, #self.cells do
    if self.cells[i] ~= other.cells[i] and not (self:_is_hidden(i) and other:_is_hidden(i)) then
      return ("cell %d,%d: %q and %q"):format((i - 1) % self.cols + 1,
        math.floor((i - 1) / self.cols) + 1, self.cells[i], other.cells[i])
    end
  end
  for i = 0, self.cols * CW * self.rows * CH - 1 do
    if not is_close(self.pixels[i], other.pixels[i]) then
      local x, y = i % (self.cols * CW), math.floor(i / (self.cols * CW))
      return ("pixel %d,%d in cell %d,%d: %08x and %08x"):format(x, y, math.floor(x / CW) + 1,
        math.floor(y / CH) + 1, self.pixels[i], other.pixels[i])
    end
  end
  return nil
end

return Screen
