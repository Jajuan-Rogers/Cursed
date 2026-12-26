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

local Frame = {}
Frame.__index = Frame

local function normalize_area(area, width, height)
  if type(area) == "table" and area.x ~= nil and area.y ~= nil
    and area.width ~= nil and area.height ~= nil then
    return area
  end
  return Rect.new(1, 1, width or 0, height or 0)
end

local function normalize_cell_px(cell_px)
  if type(cell_px) == "table" then
    local w = cell_px.w
    if w == nil then w = cell_px.width end
    local h = cell_px.h
    if h == nil then h = cell_px.height end
    cell_px.w = tonumber(w) or 8
    cell_px.h = tonumber(h) or 16
    if cell_px.w < 1 then cell_px.w = 1 end
    if cell_px.h < 1 then cell_px.h = 1 end
    return cell_px
  end
  return { w = 8, h = 16 }
end

function Frame.new(a, b, c, d)
  local buffer = nil
  local image_manager = nil
  local area = nil
  local cell_px = nil
  local caps = nil
  local blitter = nil

  if type(a) == "table" and a.buffer ~= nil then
    buffer = a.buffer
    image_manager = a.image_manager
    area = a.area
    cell_px = a.cell_px
    caps = a.caps
    blitter = a.blitter
  elseif type(a) == "table" and a.curr ~= nil then
    buffer = a.curr
    image_manager = a.image_manager
    area = area or nil
    cell_px = nil
  elseif type(a) == "table" and (a.set_cell ~= nil or a.cells ~= nil
    or a.width ~= nil) then
    buffer = a
    image_manager = b
    area = c
    cell_px = d
  elseif type(a) == "table" and a.area ~= nil then
    buffer = a.buffer
    image_manager = a.image_manager
    area = a.area
    cell_px = a.cell_px
    caps = a.caps
    blitter = a.blitter
  end

  local width = 0
  local height = 0
  if type(buffer) == "table" then
    width = tonumber(buffer.width) or 0
    height = tonumber(buffer.height) or 0
  end

  local self = setmetatable({
    buffer = buffer,
    image_manager = image_manager,
    area = normalize_area(area, width, height),
    cell_px = normalize_cell_px(cell_px),
    cell_w = 0,
    cell_h = 0,
    caps = type(caps) == "table" and caps or nil,
    blitter = blitter,
  }, Frame)
  self.cell_w = self.cell_px.w
  self.cell_h = self.cell_px.h
  if self.blitter == nil and self.caps and self.caps.blitter then
    self.blitter = self.caps.blitter
  end
  return self
end

function Frame:render_widget(widget, rect)
  if widget == nil then return false end
  local target = rect or self.area
  if type(widget) == "function" then
    widget(self, target)
    return true
  end
  if type(widget) ~= "table" then return false end
  if type(widget.render) == "function" then
    widget:render(self, target)
    return true
  end
  if type(widget.render_stateful) == "function" then
    widget:render_stateful(self, target, nil)
    return true
  end
  return false
end

function Frame:render_stateful_widget(widget, rect, state)
  if widget == nil then return false end
  local target = rect or self.area
  if type(widget) ~= "table" then return false end
  if type(widget.render_stateful) == "function" then
    widget:render_stateful(self, target, state)
    return true
  end
  if type(widget.render) == "function" then
    widget:render(self, target, state)
    return true
  end
  return false
end

Frame.render = Frame.render_widget

return Frame
