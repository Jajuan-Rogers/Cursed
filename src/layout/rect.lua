local Rect = {}
Rect.__index = Rect

local function to_int(value, default)
  local number = tonumber(value)
  if not number then return default or 0 end
  return math.floor(number)
end

local function non_negative(value)
  local number = to_int(value, 0)
  if number < 0 then return 0 end
  return number
end

function Rect.new(x, y, width, height)
  return setmetatable({
    x = to_int(x, 0),
    y = to_int(y, 0),
    width = non_negative(width),
    height = non_negative(height),
  }, Rect)
end

function Rect:right()
  return self.x + self.width
end

function Rect:bottom()
  return self.y + self.height
end

function Rect:is_empty()
  return self.width <= 0 or self.height <= 0
end

function Rect:contains(px, py)
  if self.width <= 0 or self.height <= 0 then return false end
  return px >= self.x and px < self.x + self.width
    and py >= self.y and py < self.y + self.height
end

function Rect:inner(margin)
  local top, right, bottom, left = 0, 0, 0, 0
  if type(margin) == "number" then
    local amount = non_negative(margin)
    top, right, bottom, left = amount, amount, amount, amount
  elseif type(margin) == "table" then
    top = non_negative(margin.top)
    right = non_negative(margin.right)
    bottom = non_negative(margin.bottom)
    left = non_negative(margin.left)
    if margin.horizontal ~= nil then
      local h = non_negative(margin.horizontal)
      left = left + h
      right = right + h
    end
    if margin.vertical ~= nil then
      local v = non_negative(margin.vertical)
      top = top + v
      bottom = bottom + v
    end
  end

  local width = self.width - left - right
  local height = self.height - top - bottom
  if width < 0 then width = 0 end
  if height < 0 then height = 0 end

  return Rect.new(self.x + left, self.y + top, width, height)
end

function Rect:intersection(other)
  if type(other) ~= "table" then
    return Rect.new(self.x, self.y, 0, 0)
  end
  local ox = to_int(other.x, 0)
  local oy = to_int(other.y, 0)
  local ow = non_negative(other.width)
  local oh = non_negative(other.height)

  local x1 = self.x > ox and self.x or ox
  local y1 = self.y > oy and self.y or oy
  local x2 = (self.x + self.width) < (ox + ow)
    and (self.x + self.width) or (ox + ow)
  local y2 = (self.y + self.height) < (oy + oh)
    and (self.y + self.height) or (oy + oh)

  local width = x2 - x1
  local height = y2 - y1
  if width < 0 then width = 0 end
  if height < 0 then height = 0 end
  return Rect.new(x1, y1, width, height)
end

Rect.Rect = Rect

return Rect
