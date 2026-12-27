local function load_relative(full_name, alt_name, relative_path)
  for _, name in ipairs({ full_name, alt_name }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end

  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, load_err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      package.loaded[alt_name] = mod
      return mod
    end
    error(load_err, 0)
  end

  return require(full_name)
end

local Decoder = load_relative("src.media.decoder", "media.decoder", "decoder.lua")
local posix = load_relative("src.ffi.posix", "ffi.posix", "../ffi/posix.lua")

local EPSILON = 1e-6
local MAX_SEEK_ADVANCE = 10000
local MAX_SEEK_ATTEMPTS = 16

local Media = {}
local VideoPlayer = {}
VideoPlayer.__index = VideoPlayer

local function to_number(value, default)
  local number = tonumber(value)
  if number == nil then return default end
  return number
end

local function finite_number(value)
  local number = tonumber(value)
  if not number or number ~= number
    or number == math.huge or number == -math.huge then
    return nil
  end
  return number
end

function Media.load_image(path, image_manager, opts)
  opts = opts or {}
  local blitter = opts.blitter
  if blitter == nil and image_manager then
    blitter = image_manager.blitter
  end
  local upload = true
  if opts.upload ~= nil then
    upload = opts.upload ~= false
  elseif opts.defer_upload then
    upload = false
  elseif blitter ~= nil and blitter ~= "auto" and blitter ~= "kgp" then
    upload = false
  end
  if not image_manager and upload then
    return nil, "image_manager is required"
  end

  local decoder, err = Decoder.open(path, opts)
  if not decoder then
    return nil, err
  end

  local ok, image_id, width, height, src_w, src_h, rgba_ptr, rgba_buf =
    pcall(function()
      local ptr, frame_err = decoder:next_frame()
      if not ptr then
        error(frame_err or "decode error", 0)
      end
      local w = decoder:width()
      local h = decoder:height()
      local sw = decoder:src_width()
      local sh = decoder:src_height()
      local retained_buf = decoder.buf
      local retained_ptr = decoder.ptr
      local id = nil
      if upload then
        local upload_err
        id, upload_err = image_manager:upload_rgba(ptr, w, h, opts)
        if not id then
          error(upload_err or "upload failed", 0)
        end
      end
      return id, w, h, sw, sh, retained_ptr, retained_buf
    end)

  decoder:close()
  if not ok then
    return nil, image_id
  end
  return image_id, width, height, src_w, src_h, rgba_ptr, rgba_buf, width, height, upload
end

local function normalize_blitter_mode(mode)
  if mode == nil or mode == "auto" then return nil end
  if mode == "kgp" or mode == "sextant" or mode == "halfblock" then
    return mode
  end
  return nil
end

function VideoPlayer.open(path, image_manager, opts)
  opts = opts or {}
  local blitter = normalize_blitter_mode(opts.blitter)
  if blitter == nil and image_manager then
    blitter = normalize_blitter_mode(image_manager.blitter)
  end
  if blitter == nil then blitter = "kgp" end
  if blitter == "kgp" and not image_manager then
    return nil, "image_manager is required"
  end

  local target_w = to_number(opts.target_w or opts.width, 0)
  local target_h = to_number(opts.target_h or opts.height, 0)
  local decoder, err = Decoder.open(path, {
    target_w = target_w,
    target_h = target_h,
    protocol_whitelist = opts.protocol_whitelist,
  })
  if not decoder then
    return nil, err
  end

  local ptr, first_pts = decoder:next_frame()
  if not ptr then
    decoder:close()
    return nil, first_pts or "no frames"
  end

  local width = decoder:width()
  local height = decoder:height()
  local src_w = decoder:src_width()
  local src_h = decoder:src_height()
  local fps = decoder:fps()
  local duration = decoder:duration()

  local image_id = nil
  if blitter == "kgp" then
    local upload_err
    image_id, upload_err = image_manager:upload_rgba(ptr, width, height, opts)
    if not image_id then
      decoder:close()
      return nil, upload_err
    end
  end

  local interval = fps > 0 and (1.0 / fps) or 0.0
  local self = setmetatable({
    path = path,
    decoder = decoder,
    image_manager = image_manager,
    opts = opts,
    image_id = image_id,
    blitter = blitter,
    rgba_ptr = ptr,
    rgba_width = width,
    rgba_height = height,
    width = width,
    height = height,
    src_width = src_w,
    src_height = src_h,
    fps = fps,
    duration = duration,
    frame_interval = interval,
    loop = opts.loop ~= false,
    playing = opts.playing ~= false,
    update_mode = opts.update_mode or "frame",
    max_frame_skip = math.max(0, math.floor(to_number(opts.max_frame_skip, 3))),
    current_pts = first_pts or 0.0,
    pending = false,
    pending_pts = 0.0,
    pending_unscaled = false,
    origin_wall = nil,
    origin_media = first_pts or 0.0,
    opened_at = posix.monotonic_sec() or 0.0,
    last_now = nil,
    at_eof = false,
    closed = false,
    error = nil,
    frames_updated = 0,
    dropped_frames = 0,
    placed = nil,
    place_cols = nil,
    place_rows = nil,
    cell_w = to_number(opts.cell_w or opts.cell_width, 8),
    cell_h = to_number(opts.cell_h or opts.cell_height, 16),
  }, VideoPlayer)

  return self
end

VideoPlayer.new = VideoPlayer.open

local function resolve_now(now_sec)
  if now_sec ~= nil then return tonumber(now_sec) end
  return posix.monotonic_sec()
end

function VideoPlayer:_ensure_origin(now_sec)
  if self.origin_wall ~= nil then return end
  local opened = self.opened_at or now_sec
  local use_open = now_sec >= opened and (now_sec - opened) <= 10.0
  self.origin_wall = use_open and opened or now_sec
  self.origin_media = self.current_pts
end

function VideoPlayer:_handle_decode_error(pts)
  if pts == "eof" then
    if self.loop then
      local ok, seek_err = self.decoder:rewind()
      if not ok then
        self.error = seek_err
        self.playing = false
        return false, seek_err
      end
      local first, first_pts = self.decoder:next_frame()
      if first then
        return true, first_pts or 0.0, true
      end
      if first_pts == "eof" then
        self.error = "eof"
        self.playing = false
        return false, "eof"
      end
      self.error = first_pts
      self.playing = false
      return false, first_pts
    end

    self.at_eof = true
    self.playing = false
    return false, "eof"
  end

  self.error = pts
  self.playing = false
  return false, pts
end

function VideoPlayer:_decode_next(now_sec)
  local ptr, pts = self.decoder:next_frame()
  if ptr then
    return true, pts or 0.0, false
  end
  return self:_handle_decode_error(pts)
end

function VideoPlayer:_skip_next(now_sec)
  local ok, pts
  if type(self.decoder.skip_frame) == "function" then
    ok, pts = self.decoder:skip_frame()
  else
    ok, pts = self.decoder:next_frame()
  end
  if ok then
    return true, pts or 0.0, false
  end
  return self:_handle_decode_error(pts)
end

function VideoPlayer:tick(now_sec)
  if self.closed or not self.playing then return false end
  if self.frame_interval <= 0 then return false end

  local now = resolve_now(now_sec)
  if not now then return false end
  self.last_now = now
  self:_ensure_origin(now)

  local target_media = self.origin_media + (now - self.origin_wall)
  local interval = self.frame_interval
  local dropped = 0
  local last_pts = self.current_pts
  local dropped_pts = nil
  local held = false

  -- A resize can present the pre-decoded frame early; hold it until it is due.
  if not self.pending and last_pts > target_media + EPSILON then
    return false
  end

  while true do
    if not self.pending then
      local can_skip = dropped < self.max_frame_skip
        and (last_pts + interval * 2) <= target_media + EPSILON
      local ok, pts, looped
      if can_skip then
        ok, pts, looped = self:_skip_next(now)
      else
        ok, pts, looped = self:_decode_next(now)
      end
      if not ok then return false end
      if looped then
        self.origin_media = pts
        self.origin_wall = now
        target_media = pts
      end
      self.pending = true
      self.pending_pts = pts
      self.pending_unscaled = can_skip and not looped
      last_pts = pts
    end

    local pending_pts = self.pending_pts
    if pending_pts > target_media + EPSILON then
      if not dropped_pts or pending_pts <= target_media + interval then
        return false
      end
      -- The dropped frame turned out to precede a VFR gap, so it is the one due
      -- on screen until the gap ends. Decode it again.
      local ptr, held_pts = self:_decode_at(dropped_pts, true)
      if not ptr then
        self.error = held_pts
        self.playing = false
        self.pending = false
        return false
      end
      held = true
      pending_pts = held_pts
      self.pending_pts = held_pts
      self.pending_unscaled = false
      self.dropped_frames = self.dropped_frames - 1
    end

    if not held and dropped < self.max_frame_skip
      and (pending_pts + interval) <= target_media + EPSILON then
      self.pending = false
      dropped = dropped + 1
      self.dropped_frames = self.dropped_frames + 1
      last_pts = pending_pts
      dropped_pts = pending_pts
    else
      if self.pending_unscaled then
        self.pending_unscaled = false
        local scaled, scale_err = self.decoder:scale_current_frame()
        if not scaled then
          self.error = scale_err
          self.playing = false
          self.pending = false
          return false
        end
      end
      if self.blitter == "kgp" then
        local update_id, update_err = self.image_manager:update_rgba(
          self.image_id, self.decoder.ptr, self.width, self.height, self.opts
        )
        if not update_id then
          self.error = update_err
          self.playing = false
          self.pending = false
          return false
        end
      end
      self.pending = false
      self.current_pts = pending_pts
      if not held and dropped >= self.max_frame_skip
        and (pending_pts + interval) <= target_media + EPSILON then
        self.origin_media = pending_pts
        self.origin_wall = now
      end
      self.at_eof = false
      self.frames_updated = self.frames_updated + 1
      self.rgba_ptr = self.decoder.ptr
      self.rgba_width = self.width
      self.rgba_height = self.height
      return true
    end
  end
end

function VideoPlayer:next_timeout_ms(now_sec)
  if self.closed or not self.playing then return nil end
  if self.frame_interval <= 0 and not self.pending then return nil end

  local now = resolve_now(now_sec)
  if not now then return nil end
  self.last_now = now
  self:_ensure_origin(now)

  local media_now = self.origin_media + (now - self.origin_wall)
  local due_pts
  if self.pending then
    due_pts = self.pending_pts
  else
    due_pts = self.current_pts + self.frame_interval
  end

  local delta = due_pts - media_now
  if delta ~= delta or delta <= 0 then return 0 end
  if delta == math.huge then return 1000 end
  local ms = math.floor(delta * 1000.0 + 0.5)
  if ms < 0 then return 0 end
  if ms > 1000 then return 1000 end
  return ms
end

function VideoPlayer:toggle_pause(now_sec)
  if self.closed then return false end
  local now = resolve_now(now_sec)
  if not now then return self.playing end
  self.last_now = now

  if self.playing then
    if self.origin_wall ~= nil then
      self.origin_media = self.origin_media + (now - self.origin_wall)
      self.origin_wall = now
    end
    self.playing = false
  else
    self:_ensure_origin(now)
    self.origin_wall = now
    self.playing = true
  end
  return self.playing
end

-- Skip forward until a frame at or after `stop` is retained. Returns its PTS (or
-- nil, err) followed by the PTS of the frame decoded just before it.
function VideoPlayer:_advance_to(stop)
  local decoder = self.decoder
  local previous, last = nil, nil
  for _ = 1, MAX_SEEK_ADVANCE do
    local ok, pts = decoder:skip_frame()
    if not ok then return nil, pts, last end
    previous, last = last, pts
    if pts >= stop or self.frame_interval <= 0 then break end
  end
  return last, nil, previous
end

-- Decode the frame on screen at `seconds`. Returns rgba_ptr, pts; otherwise
-- nil, err, plus true when the decoder refused the initial seek. `exact` means
-- `seconds` is a known frame PTS.
function VideoPlayer:_decode_at(seconds, exact)
  local decoder = self.decoder
  local goal = seconds
  local duration = self.duration
  if duration > 0 and goal > duration then goal = duration end

  if type(decoder.scale_current_frame) ~= "function" then
    local ok, seek_err = decoder:seek(goal)
    if not ok then return nil, seek_err, true end
    return decoder:next_frame()
  end

  -- 10% of a frame absorbs container timestamp rounding.
  local slack = self.frame_interval * 0.1 + EPSILON
  local stop = exact and goal - EPSILON or goal - self.frame_interval + slack
  local from = goal
  local step = 1.0
  for attempt = 1, MAX_SEEK_ATTEMPTS do
    local ok, seek_err = decoder:seek(from)
    if not ok then return nil, seek_err, attempt == 1 end
    local pts, err, previous = self:_advance_to(stop)
    if not pts and err ~= "eof" then return nil, err end
    if pts and (pts <= goal + slack or (from <= 0 and not previous)) then
      local ptr, scale_err = decoder:scale_current_frame()
      if not ptr then return nil, scale_err end
      return ptr, pts
    end
    if previous then
      -- Ran past the goal (EOF or a VFR gap): the frame before it is the one
      -- on screen, so decode again and stop there.
      goal = previous
      stop = previous - EPSILON
    elseif from <= 0 then
      return nil, "eof"
    else
      -- Containers without a keyframe index can land after the goal.
      from = math.max(0, goal - step)
      step = step * 4
    end
  end
  return nil, "seek failed"
end

function VideoPlayer:_apply_seek(seconds, now_sec)
  local ptr, pts, refused = self:_decode_at(seconds)
  if refused then return nil, pts end

  self.pending = false
  self.pending_unscaled = false
  self.at_eof = false
  self.error = nil

  local now = now_sec
  if now == nil then now = self.last_now or self.origin_wall end
  if now == nil then now = posix.monotonic_sec() end
  now = tonumber(now) or 0.0
  self.last_now = now

  if not ptr then
    if pts == "eof" then
      self.origin_media = self.current_pts
      self.origin_wall = now
      self.at_eof = true
      if not self.loop then self.playing = false end
      return false, "eof"
    end
    self.error = pts
    return nil, pts
  end

  if self.blitter == "kgp" then
    local update_id, update_err = self.image_manager:update_rgba(
      self.image_id, ptr, self.width, self.height, self.opts
    )
    if not update_id then
      self.error = update_err
      return nil, update_err
    end
  end

  self.current_pts = pts or 0.0
  self.origin_media = self.current_pts
  self.origin_wall = now
  self.frames_updated = self.frames_updated + 1
  self.rgba_ptr = ptr
  self.rgba_width = self.width
  self.rgba_height = self.height
  return true
end

function VideoPlayer:seek(seconds, now_sec)
  if self.closed then return nil, "closed" end
  local sec = finite_number(seconds)
  if sec == nil then return nil, "invalid seek timestamp" end
  if sec < 0 then sec = 0.0 end
  return self:_apply_seek(sec, now_sec)
end

function VideoPlayer:restart(now_sec)
  if self.closed then return nil, "closed" end
  local ok, err = self:_apply_seek(0, now_sec)
  if ok then
    self.playing = true
    self.at_eof = false
  end
  return ok, err
end

function VideoPlayer:rewind(now_sec)
  return self:seek(0, now_sec)
end

function VideoPlayer:resize(target_w, target_h)
  if self.closed then return nil, "closed" end
  local ok, resize_err = self.decoder:resize(target_w, target_h)
  if not ok then return nil, resize_err end

  local new_w = self.decoder:width()
  local new_h = self.decoder:height()
  local new_src_w = self.decoder:src_width()
  local new_src_h = self.decoder:src_height()

  local now = self.last_now
  if now == nil then now = self.origin_wall end
  if now == nil then now = posix.monotonic_sec() or 0.0 end
  local resume_pts = self.pending and self.pending_pts or self.current_pts

  local ptr, pts
  local rescaled = false
  if type(self.decoder.scale_current_frame) == "function" then
    ptr = self.decoder:scale_current_frame()
  end
  if ptr then
    rescaled = true
    pts = resume_pts
  else
    -- Nothing is retained after EOF or a decode error.
    local refused
    ptr, pts, refused = self:_decode_at(resume_pts, true)
    if refused then ptr, pts = self:_decode_at(0) end
  end

  if ptr then
    if self.blitter == "kgp" then
      local new_id, upload_err = self.image_manager:upload_rgba(
        ptr, new_w, new_h, self.opts
      )
      if not new_id then
        self.rgba_ptr = self.decoder.ptr
        self.rgba_width = new_w
        self.rgba_height = new_h
        return nil, upload_err
      end
      local old_id = self.image_id
      self.image_id = new_id
      if old_id ~= nil and old_id ~= new_id and self.image_manager.free_image then
        self.image_manager:free_image(old_id)
      end
    end
    self.width = new_w
    self.height = new_h
    self.src_width = new_src_w
    self.src_height = new_src_h
    self.pending = false
    self.pending_unscaled = false
    self.pending_pts = pts or 0.0
    self.current_pts = pts or 0.0
    if not rescaled then
      self.origin_media = pts or 0.0
      self.origin_wall = now
      self.at_eof = false
    end
    self.frames_updated = self.frames_updated + 1
    self.rgba_ptr = ptr
    self.rgba_width = new_w
    self.rgba_height = new_h
  else
    self.rgba_ptr = self.decoder.ptr
    self.rgba_width = new_w
    self.rgba_height = new_h
    if self.blitter ~= "kgp" then
      self.width = new_w
      self.height = new_h
      self.src_width = new_src_w
      self.src_height = new_src_h
    end
  end

  if self.blitter == "kgp" then
    if self.placed then
      local placed = self.placed
      local place_ok, place_err = self:place(
        placed.x, placed.y, placed.cols, placed.rows, placed.opts
      )
      if not place_ok then
        if self.image_manager.invalidate then
          self.image_manager:invalidate()
        end
        return nil, place_err
      end
    end
    if self.image_manager.invalidate then
      self.image_manager:invalidate()
    end
  end
  return true
end

function VideoPlayer:rgba()
  if self.closed or not self.decoder then
    return nil, 0, 0
  end
  return self.rgba_ptr or self.decoder.ptr,
    self.rgba_width or self.width,
    self.rgba_height or self.height
end

function VideoPlayer:set_blitter(mode)
  if self.closed then return nil, "closed" end
  local next_mode = normalize_blitter_mode(mode) or "kgp"
  if self.blitter == next_mode then return true end
  local old_mode = self.blitter
  self.blitter = next_mode
  if next_mode == "kgp" then
    if not self.image_manager then
      self.blitter = old_mode
      return nil, "image_manager is required"
    end
    if self.decoder and self.decoder.ptr then
      local upload_w = self.rgba_width or self.width
      local upload_h = self.rgba_height or self.height
      local old_id = self.image_id
      self.image_id = nil
      local new_id, upload_err = self.image_manager:upload_rgba(
        self.decoder.ptr, upload_w, upload_h, self.opts
      )
      if not new_id then
        self.blitter = old_mode
        self.image_id = old_id
        return nil, upload_err
      end
      self.image_id = new_id
      if old_id ~= nil and old_id ~= new_id and self.image_manager.free_image then
        self.image_manager:free_image(old_id)
      end
      self.width = upload_w
      self.height = upload_h
      self.rgba_ptr = self.decoder.ptr
      self.rgba_width = upload_w
      self.rgba_height = upload_h
      if self.image_manager.invalidate then
        self.image_manager:invalidate()
      end
    end
  else
    self.placed = nil
    local old_id = self.image_id
    self.image_id = nil
    if old_id and self.image_manager and self.image_manager.free_image then
      self.image_manager:free_image(old_id)
    end
  end
  return true
end

function VideoPlayer:place(x, y, cols, rows, opts)
  if self.closed then return nil, "closed" end
  if not self.image_manager then
    return nil, "image_manager is required"
  end
  opts = opts or {}

  local use_cols = cols
  local use_rows = rows
  local aspect = opts.aspect or opts.fit
  if opts.contain then aspect = "contain" end

  if aspect == "contain" then
    local cell_w = to_number(opts.cell_w or opts.cell_width, self.cell_w)
    local cell_h = to_number(opts.cell_h or opts.cell_height, self.cell_h)
    local box_w = to_number(cols, 0) * cell_w
    local box_h = to_number(rows, 0) * cell_h
    if box_w > 0 and box_h > 0 and self.src_width > 0 and self.src_height > 0 then
      local src_aspect = self.src_width / self.src_height
      local box_aspect = box_w / box_h
      if src_aspect > box_aspect then
        use_cols = math.floor(to_number(cols, 1))
        use_rows = math.max(1, math.floor((box_w / src_aspect) / cell_h + 0.5))
        if use_rows > rows then use_rows = math.floor(to_number(rows, 1)) end
      else
        use_rows = math.floor(to_number(rows, 1))
        use_cols = math.max(1, math.floor((box_h * src_aspect) / cell_w + 0.5))
        if use_cols > cols then use_cols = math.floor(to_number(cols, 1)) end
      end
    end
  end

  local placement, err = self.image_manager:place(
    self.image_id, x, y, use_cols, use_rows, opts
  )
  if not placement then return nil, err end

  local placed = self.placed
  if not placed then
    placed = {}
    self.placed = placed
  end
  placed.x = x
  placed.y = y
  placed.cols = cols
  placed.rows = rows
  placed.opts = opts
  self.place_cols = use_cols
  self.place_rows = use_rows
  return placement, use_cols, use_rows
end

function VideoPlayer:close()
  if self.closed then return true end
  self.closed = true
  self.playing = false

  local decoder = self.decoder
  self.decoder = nil
  if decoder then decoder:close() end

  local image_id = self.image_id
  self.image_id = nil
  local manager = self.image_manager
  if manager and image_id and manager.free_image then
    manager:free_image(image_id)
  end
  return true
end

Media.VideoPlayer = VideoPlayer
Media.Player = VideoPlayer
Media.Decoder = Decoder
Media.load_video = VideoPlayer.open
Media.open_video = VideoPlayer.open
Media.open = VideoPlayer.open

return Media
