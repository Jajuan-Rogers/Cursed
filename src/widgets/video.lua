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

local VIDEO = {}
VIDEO.__index = VIDEO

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

local function looks_like_player(value)
  if type(value) ~= "table" then return false end
  if type(value.place) == "function" and type(value.resize) == "function" then
    return true
  end
  if value.decoder ~= nil or value.frame_interval ~= nil then
    return true
  end
  return false
end

function VIDEO.new(a, b)
  local opts
  local player = nil
  if looks_like_player(a) then
    player = a
    opts = type(b) == "table" and b or {}
  elseif type(a) == "table" then
    opts = a
    player = opts.player
  else
    opts = type(b) == "table" and b or {}
  end

  local z = opts.z
  local placement_id = opts.placement_id or opts.pid
  local self = setmetatable({
    player = player,
    blitter = opts.blitter,
    block = as_block(opts.block),
    fit = opts.fit or "contain",
    z = z,
    offset_x = Common.to_int(opts.offset_x, 0),
    offset_y = Common.to_int(opts.offset_y, 0),
    placement_id = placement_id,
    _place_opts = {
      aspect = (opts.fit or "contain") == "contain" and "contain" or "stretch",
      z = z,
      placement_id = placement_id,
      cell_w = 8,
      cell_h = 16,
    },
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
    _blit_rect = { x = 0, y = 0, width = 0, height = 0 },
    _blit_opts = { fit = "stretch" },
    _last_player = nil,
    _last_blitter = nil,
    _last_px_w = nil,
    _last_px_h = nil,
  }, VIDEO)
  return self
end

VIDEO.Video = VIDEO

function VIDEO:render(frame, rect)
  return self:render_stateful(frame, rect, self.player)
end

local function resolve_blitter(frame, widget, player)
  local mode = frame.blitter
  if mode == nil or mode == "auto" then
    local caps = frame.caps
    if type(caps) == "table" and caps.blitter and caps.blitter ~= "auto" then
      mode = caps.blitter
    end
  end
  if mode == nil or mode == "auto" then
    local mgr = frame.image_manager or widget.image_manager
    if mgr and mgr.blitter and mgr.blitter ~= "auto" then
      mode = mgr.blitter
    end
  end
  if mode == nil or mode == "auto" then
    local pb = player and player.blitter
    if pb and pb ~= "auto" then mode = pb end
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

local function player_rgba(player)
  if type(player.rgba) == "function" then
    local ptr, w, h = player:rgba()
    if ptr then return ptr, w, h end
  elseif type(player.rgba) == "cdata" or type(player.rgba) == "table" then
    local ptr = player.rgba
    local w = tonumber(player.rgba_width or player.width)
    local h = tonumber(player.rgba_height or player.height)
    return ptr, w or 0, h or 0
  end
  local ptr = player.rgba_ptr
  if not ptr and player.decoder then ptr = player.decoder.ptr end
  local w = tonumber(player.rgba_width or player.width) or 0
  local h = tonumber(player.rgba_height or player.height) or 0
  return ptr, w, h
end

local function target_cell_dims(player, iw, ih, cell_px, fit)
  local cols, rows = iw, ih
  if fit == "contain" then
    local sw = tonumber(player.src_width or player.source_width) or 0
    local sh = tonumber(player.src_height or player.source_height) or 0
    if sw > 0 and sh > 0 then
      local cw, ch = 8, 16
      if type(cell_px) == "table" then
        cw = tonumber(cell_px.w or cell_px.width) or 8
        ch = tonumber(cell_px.h or cell_px.height) or 16
      end
      if cw < 1 then cw = 1 end
      if ch < 1 then ch = 1 end
      local box_w = iw * cw
      local box_h = ih * ch
      if sw * box_h > sh * box_w then
        cols = iw
        rows = math.max(1, math.floor((box_w * sh * 2 + sw * ch)
          / (2 * sw * ch)))
        if rows > ih then rows = ih end
      else
        rows = ih
        cols = math.max(1, math.floor((box_h * sw * 2 + sh * cw)
          / (2 * sh * cw)))
        if cols > iw then cols = iw end
      end
    end
  end
  return cols, rows
end

-- Kitty scales placements itself, so pixels beyond the source only cost bandwidth.
local function cap_to_source(player, px_w, px_h, fit)
  local sw = tonumber(player.src_width or player.source_width) or 0
  local sh = tonumber(player.src_height or player.source_height) or 0
  if sw < 1 or sh < 1 or (px_w <= sw and px_h <= sh) then return px_w, px_h end
  if fit ~= "contain" then
    return math.min(px_w, sw), math.min(px_h, sh)
  end
  local scale = math.min(1, px_w / sw, px_h / sh)
  return math.max(1, math.floor(sw * scale + 0.5)),
    math.max(1, math.floor(sh * scale + 0.5))
end

function VIDEO:render_stateful(frame, rect, player)
  if not frame or type(rect) ~= "table" then return false end
  if not player then player = self.player end
  if not player then return false end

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

  local cell_px = frame.cell_px
  local cw, ch = 8, 16
  if type(cell_px) == "table" then
    cw = tonumber(cell_px.w or cell_px.width) or 8
    ch = tonumber(cell_px.h or cell_px.height) or 16
  end
  if cw < 1 then cw = 1 end
  if ch < 1 then ch = 1 end

  local mode = resolve_blitter(frame, self, player)
  if self._last_player ~= player or self._last_blitter ~= mode then
    self._last_player = player
    self._last_blitter = mode
    self._last_px_w = nil
    self._last_px_h = nil
  end

  if mode ~= "kgp" then
    local blit_cols, blit_rows = target_cell_dims(
      player, iw, ih, cell_px, self.fit
    )
    local px_w, px_h
    if mode == "halfblock" then
      px_w = blit_cols
      px_h = blit_rows * 2
    else
      px_w = blit_cols * 2
      px_h = blit_rows * 3
    end
    if px_w < 1 then px_w = 1 end
    if px_h < 1 then px_h = 1 end

    if type(player.set_blitter) == "function" and player.blitter ~= mode then
      local ok_mode, mode_err = player:set_blitter(mode)
      if not ok_mode then
        self.blitter_error = mode_err
        return nil, mode_err
      end
      self.blitter_error = nil
    end

    if self._last_px_w ~= px_w or self._last_px_h ~= px_h then
      local current_w = tonumber(player.width)
      local current_h = tonumber(player.height)
      local needs_resize = true
      if current_w ~= nil and current_h ~= nil
        and current_w == px_w and current_h == px_h then
        needs_resize = false
      end
      if needs_resize and type(player.resize) == "function" then
        local ok, err = player:resize(px_w, px_h)
        if not ok then
          self.resize_error = err
          return nil, err
        end
        self.resize_error = nil
      end
      self._last_px_w = px_w
      self._last_px_h = px_h
    end

    local rgba, rw, rh = player_rgba(player)
    if not rgba or rw <= 0 or rh <= 0 then
      return false
    end
    local blit_rect = self._blit_rect
    blit_rect.x = ix + self.offset_x
    blit_rect.y = iy + self.offset_y
    blit_rect.width = blit_cols
    blit_rect.height = blit_rows
    local blit_opts = self._blit_opts
    blit_opts.fit = "stretch"
    blit_opts.cell_px = cell_px
    local ok, cols, rows = Blitter.blit(
      mode, buffer, blit_rect, rgba, rw, rh, blit_opts
    )
    if ok then
      self._last_cols = cols
      self._last_rows = rows
    end
    return ok
  end

  local px_w = iw * cw
  local px_h = ih * ch
  if px_w < 1 then px_w = 1 end
  if px_h < 1 then px_h = 1 end
  px_w, px_h = cap_to_source(player, px_w, px_h, self.fit)

  if self._last_px_w ~= px_w or self._last_px_h ~= px_h then
    local current_w = tonumber(player.width)
    local current_h = tonumber(player.height)
    local needs_resize = true
    if current_w ~= nil and current_h ~= nil
      and current_w == px_w and current_h == px_h then
      needs_resize = false
    end
    if needs_resize and type(player.resize) == "function" then
      local ok, err = player:resize(px_w, px_h)
      if not ok then
        self.resize_error = err
        return nil, err
      end
      self.resize_error = nil
    end
    self._last_px_w = px_w
    self._last_px_h = px_h
  end

  if type(player.set_blitter) == "function" and player.blitter ~= mode then
    local ok_mode, mode_err = player:set_blitter(mode)
    if not ok_mode then
      self.blitter_error = mode_err
      return nil, mode_err
    end
    self.blitter_error = nil
  end

  local opts = self._place_opts
  if self.fit == "contain" then
    opts.aspect = "contain"
  else
    opts.aspect = "stretch"
  end
  opts.contain = nil
  opts.fit = nil
  opts.z = self.z
  opts.placement_id = self.placement_id
  opts.cell_w = cw
  opts.cell_h = ch

  if type(player.place) ~= "function" then return false end
  local result, cols, rows = player:place(
    ix + self.offset_x, iy + self.offset_y, iw, ih, opts
  )
  if not result then
    return nil, cols
  end
  self._last_cols = cols
  self._last_rows = rows
  return true
end

return VIDEO
