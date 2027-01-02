local app_error = require("cursed.core.app_error")

local function construct(class, ...)
  local object = setmetatable({}, class)
  local init = class.init
  if init ~= nil then init(object, ...) end
  return object
end

---A class made by `tui.class`. Define its methods with `function Enemy:draw() end`.
---@class Cursed.Class
---@field name string
---@field super? Cursed.Class The class it is based on.
---Called for each new object, with the arguments of `Enemy(...)`.
---@field init? fun(self: table, ...)
---Returns whether an object is of a class, or of one that is based on it.
---@field is fun(self: table, class: Cursed.Class): boolean
---@overload fun(...): table

-- Whether `object` was made by `class` or a class that is based on it.
local function is(object, class)
  local own = getmetatable(object)
  while own ~= nil do
    if own == class then return true end
    own = own.super
  end
  return false
end

-- Hover docs are in cursed/types/cursed.lua.
---@param name? string
---@param parent? Cursed.Class
---@return Cursed.Class class
local function class(name, parent)
  if name ~= nil and type(name) ~= "string" then
    app_error("tui.class: the name must be text, got " .. type(name))
  end
  if parent ~= nil and (type(parent) ~= "table" or parent.__index == nil) then
    app_error("tui.class: the parent must be a class")
  end
  name = name or "object"
  local new = {}
  if parent then
    for key, value in pairs(parent) do
      if type(key) == "string" and key:sub(1, 2) == "__" then new[key] = value end
    end
  end
  new.__index, new.name, new.super, new.is = new, name, parent, is
  if new.__tostring == nil or parent and new.__tostring == parent._default_tostring then
    new.__tostring = function() return name end
    new._default_tostring = new.__tostring
  end
  return setmetatable(new, {
    __index = parent,
    __call = construct,
    __tostring = function() return "class " .. name end,
  })
end

return class
