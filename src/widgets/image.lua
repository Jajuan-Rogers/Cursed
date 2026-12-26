local function load_widget(file)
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

local Common = load_widget("common.lua")
local Block = load_widget("block.lua")

local function load_media_blitter()
  for _, name in ipairs({ "src.media.blitter", "media.blitter" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/../media/blitter.lua")
    if loader then
      local mod = loader()
      package.loaded["src.media.blitter"] = mod
      package.loaded["media.blitter"] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.media.blitter")
end

local Blitter = load_media_blitter()

local IMAGE = {}
IMAGE.__index = IMAGE

local function as_block(value)
  if value == nil then return nil end
  if type(value) == "table" and type(value.render) == "function" then
    return value
  end
  if type(value) == "table" or type(value) == "string" then
    return Block.new(value)
  end
  return nil
end

function IMAGE.new(a, b)
  local opts
  if type(a) == "number" then
    opts = type(b) == "table" and b or {}
    opts.image_id = a
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local z = opts.z
  local placement_id = opts.placement_id or opts.pid
  local rgba_ptr = opts.rgba_ptr or opts.rgba or opts.ptr
  local rgba_buf = opts.rgba_buf
  if rgba_buf == nil and type(rgba_ptr) == "cdata" then
    rgba_buf = rgba_ptr
  end
  local self = setmetatable({
    image_id = opts.image_id,
    width = tonumber(opts.width) or 0,
    height = tonumber(opts.height) or 0,
    src_width = tonumber(opts.src_width) or 0,
    src_height = tonumber(opts.src_height) or 0,
    rgba_ptr = rgba_ptr,
    rgba_buf = rgba_buf,
    rgba = rgba_ptr,
    ptr = rgba_ptr,
    rgba_width = tonumber(opts.rgba_width or opts.rgba_w or opts.width) or 0,
    rgba_height = tonumber(opts.rgba_height or opts.rgba_h or opts.height) or 0,
    upload_opts = opts.upload_opts or opts,
    blitter = opts.blitter,
    block = as_block(opts.block),
    fit = opts.fit or "contain",
    z = z,
    crop = opts.crop,
    offset_x = Common.to_int(opts.offset_x, 0),
    offset_y = Common.to_int(opts.offset_y, 0),
    placement_id = placement_id,
    image_manager = opts.image_manager,
    _placement_opts = { z = z, placement_id = placement_id },
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
    _blit_rect = { x = 0, y = 0, width = 0, height = 0 },
    _blit_opts = { fit = opts.fit or "contain" },
  }, IMAGE)
  if self.src_width <= 0 and self.width > 0 then self.src_width = self.width end
  if self.src_height <= 0 and self.height > 0 then self.src_height = self.height end
  if self.rgba_width <= 0 and self.width > 0 then self.rgba_width = self.width end
  if self.rgba_height <= 0 and self.height > 0 then self.rgba_height = self.height end
  return self
end

IMAGE.Image = IMAGE

function IMAGE.from_file(path, image_manager, opts)
  opts = type(opts) == "table" and opts or {}
  local Media
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader = loadfile(dir .. "/../media/player.lua")
    if loader then Media = loader() end
  end
  if not Media then Media = require("src.media.player") end

  local image_id, width, height, src_w, src_h,
    rgba_ptr, rgba_buf, rgba_w, rgba_h = Media.load_image(path, image_manager, opts)
  if not image_id and not rgba_ptr then
    return nil, width
  end

  local widget = IMAGE.new(opts)
  widget.image_id = image_id
  widget.width = width or 0
  widget.height = height or 0
  widget.src_width = src_w or widget.width
  widget.src_height = src_h or widget.height
  widget.rgba_ptr = rgba_ptr
  widget.rgba_buf = rgba_buf
  widget.rgba = rgba_ptr
  widget.ptr = rgba_ptr
  widget.rgba_width = rgba_w or widget.width
  widget.rgba_height = rgba_h or widget.height
  widget.upload_opts = opts
  widget.image_manager = image_manager
  return widget
end

local function resolve_source_dimensions(self, manager)
  local sw = tonumber(self.src_width) or 0
  local sh = tonumber(self.src_height) or 0
  if (sw <= 0 or sh <= 0) and manager and manager.images then
    local metadata = manager.images[self.image_id]
    if metadata then
      sw = tonumber(metadata.width) or sw
      sh = tonumber(metadata.height) or sh
    end
  end
  if type(self.crop) == "table" then
    local cw = tonumber(self.crop.width or self.crop.w)
    local ch = tonumber(self.crop.height or self.crop.h)
    if cw and cw > 0 then sw = cw end
    if ch and ch > 0 then sh = ch end
  end
  return sw, sh
end

local function resolve_blitter(frame, widget, manager)
  local mode = frame.blitter
  if mode == nil or mode == "auto" then
    local caps = frame.caps
    if type(caps) == "table" and caps.blitter and caps.blitter ~= "auto" then
      mode = caps.blitter
    end
  end
  if mode == nil or mode == "auto" then
    local mgr = manager or widget.image_manager
    if mgr and mgr.blitter and mgr.blitter ~= "auto" then
      mode = mgr.blitter
    end
  end
  if mode == nil or mode == "auto" then
    if widget.blitter and widget.blitter ~= "auto" then
      mode = widget.blitter
    end
  end
  if mode ~= "kgp" and mode ~= "sextant" and mode ~= "halfblock" then
    mode = "kgp"
  end
  return mode
end

function IMAGE:render(frame, rect)
  if not frame or type(rect) ~= "table" then return false end
  local buffer = frame.buffer
  local inner = rect
  if self.block then
    if not buffer then return false end
    self.block:render(frame, rect)
    inner = self.block:inner(rect, self._inner_rect)
  end

  local ix = Common.to_int(inner.x, 1)
  local iy = Common.to_int(inner.y, 1)
  local iw = Common.non_negative(inner.width)
  local ih = Common.non_negative(inner.height)
  if iw <= 0 or ih <= 0 then return false end

  local manager = frame.image_manager or self.image_manager
  local mode = resolve_blitter(frame, self, manager)

  if mode ~= "kgp" then
    local rw = tonumber(self.rgba_width) or self.width
    local rh = tonumber(self.rgba_height) or self.height
    if not self.rgba_ptr or rw <= 0 or rh <= 0 then
      return false
    end
    local blit_rect = self._blit_rect
    blit_rect.x = ix + self.offset_x
    blit_rect.y = iy + self.offset_y
    blit_rect.width = iw
    blit_rect.height = ih
    local blit_opts = self._blit_opts
    blit_opts.fit = self.fit
    blit_opts.cell_px = frame.cell_px
    local ok, cols, rows = Blitter.blit(
      mode, buffer, blit_rect, self.rgba_ptr, rw, rh, blit_opts
    )
    if ok then
      self._last_cols = cols
      self._last_rows = rows
    end
    return ok
  end

  if not manager or type(manager.place) ~= "function" then return false end
  local id = self.image_id
  if id == nil then
    if self.rgba_ptr and type(manager.upload_rgba) == "function" then
      local rw = tonumber(self.rgba_width) or self.width
      local rh = tonumber(self.rgba_height) or self.height
      if rw <= 0 or rh <= 0 then return false end
      local upload_opts = self.upload_opts or {}
      local new_id, upload_err = manager:upload_rgba(
        self.rgba_ptr, rw, rh, upload_opts
      )
      if not new_id then return nil, upload_err end
      self.image_id = new_id
      id = new_id
    end
  end
  if id == nil then return false end

  local cols = iw
  local rows = ih
  if self.fit == "contain" then
    local sw, sh = resolve_source_dimensions(self, manager)
    if sw <= 0 then sw = tonumber(self.rgba_width) or self.width end
    if sh <= 0 then sh = tonumber(self.rgba_height) or self.height end
    local cell_px = frame.cell_px
    local cw = 8
    local ch = 16
    if type(cell_px) == "table" then
      cw = tonumber(cell_px.w or cell_px.width) or 8
      ch = tonumber(cell_px.h or cell_px.height) or 16
    end
    if cw < 1 then cw = 1 end
    if ch < 1 then ch = 1 end
    if sw > 0 and sh > 0 then
      local box_w = iw * cw
      local box_h = ih * ch
      if box_w > 0 and box_h > 0 then
        local src_aspect = sw / sh
        local box_aspect = box_w / box_h
        if src_aspect > box_aspect then
          cols = iw
          rows = math.max(1, math.floor((box_w / src_aspect) / ch + 0.5))
          if rows > ih then rows = ih end
        else
          rows = ih
          cols = math.max(1, math.floor((box_h * src_aspect) / cw + 0.5))
          if cols > iw then cols = iw end
        end
      end
    end
  end

  local px = ix + self.offset_x
  local py = iy + self.offset_y
  local popts = self._placement_opts
  popts.z = self.z
  popts.placement_id = self.placement_id
  local placement, err = manager:place(id, px, py, cols, rows, popts)
  if not placement then return nil, err end
  self._last_cols = cols
  self._last_rows = rows
  return true
end

return IMAGE
