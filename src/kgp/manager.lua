local ffi = require("ffi")

local function load_protocol()
  for _, name in ipairs({ "src.kgp.protocol", "kgp.protocol" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end

  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, load_err = loadfile(dir .. "/protocol.lua")
    if loader then
      local mod = loader()
      package.loaded["src.kgp.protocol"] = mod
      package.loaded["kgp.protocol"] = mod
      return mod
    end
    error(load_err, 0)
  end

  return require("src.kgp.protocol")
end

local Protocol = load_protocol()

local function load_posix()
  for _, name in ipairs({ "src.ffi.posix", "ffi.posix" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, load_err = loadfile(dir .. "/../ffi/posix.lua")
    if loader then
      local mod = loader()
      package.loaded["src.ffi.posix"] = mod
      package.loaded["ffi.posix"] = mod
      return mod
    end
    error(load_err, 0)
  end
  return require("src.ffi.posix")
end

local posix = load_posix()

local SHM_RING_CAPACITY = 16

local ImageManager = {}
ImageManager.__index = ImageManager

local function to_int(value, default)
  local number = tonumber(value)
  if not number then return default or 0 end
  return math.floor(number)
end

local function push_chunk(chunks, sequence)
  if not sequence then return chunks end
  if not chunks then chunks = {} end
  chunks[#chunks + 1] = sequence
  return chunks
end

local function emit_chunks(out, chunks)
  if not chunks or #chunks == 0 then
    if out == nil then return "" end
    return 0
  end

  if out == nil then
    return table.concat(chunks)
  end

  if type(out) == "function" then
    local text = table.concat(chunks)
    local nparams = 2
    local ok_info, info = pcall(debug.getinfo, out, "u")
    if ok_info and info and info.nparams and info.nparams > 0 then
      nparams = info.nparams
    end
    if nparams == 1 then
      out(text)
    else
      local len = #text
      local buf = ffi.new("uint8_t[?]", len > 0 and len or 1)
      if len > 0 then
        ffi.copy(buf, text, len)
      end
      out(buf, len)
    end
    return #text
  end

  if type(out) == "table" then
    if type(out.append) == "function" then
      local total = 0
      for i = 1, #chunks do
        local chunk = chunks[i]
        out:append(chunk)
        total = total + #chunk
      end
      return total
    end

    if type(out.write) == "function" then
      local total = 0
      for i = 1, #chunks do
        local chunk = chunks[i]
        out:write(chunk)
        total = total + #chunk
      end
      return total
    end

    local buffer_field = nil
    local ptr = nil
    if out.buf ~= nil then
      buffer_field = "buf"
      ptr = out.buf
    elseif out.ptr ~= nil then
      buffer_field = "ptr"
      ptr = out.ptr
    elseif out.data ~= nil then
      buffer_field = "data"
      ptr = out.data
    end

    if ptr ~= nil then
      local len_field = nil
      local len = 0
      if out.len ~= nil then
        len_field = "len"
        len = to_int(out.len, 0)
      elseif out.used ~= nil then
        len_field = "used"
        len = to_int(out.used, 0)
      elseif out.pos ~= nil then
        len_field = "pos"
        len = to_int(out.pos, 0)
      end

      local cap_field = nil
      local cap = nil
      if out.cap ~= nil then
        cap_field = "cap"
        cap = to_int(out.cap, 0)
      elseif out.capacity ~= nil then
        cap_field = "capacity"
        cap = to_int(out.capacity, 0)
      end

      local total = 0
      for i = 1, #chunks do
        local chunk = chunks[i]
        local chunk_len = #chunk
        local needed = len + chunk_len
        if cap and needed > cap then
          local new_cap = cap > 0 and cap or 64
          while new_cap < needed do
            new_cap = new_cap * 2
          end
          local new_ptr = ffi.new("uint8_t[?]", new_cap)
          if len > 0 then
            ffi.copy(new_ptr, ptr, len)
          end
          ptr = new_ptr
          cap = new_cap
          out[buffer_field] = ptr
          if cap_field then out[cap_field] = cap end
        end
        ffi.copy(ptr + len, chunk, chunk_len)
        len = len + chunk_len
        total = total + chunk_len
      end

      if len_field then
        out[len_field] = len
      else
        out.len = len
      end
      if cap_field then out[cap_field] = cap end
      return total
    end

    local total = 0
    for i = 1, #chunks do
      local chunk = chunks[i]
      out[#out + 1] = chunk
      total = total + #chunk
    end
    return total
  end

  return nil, "unsupported output sink"
end

local function normalize_mode(mode)
  if mode == nil then return nil end
  mode = string.lower(tostring(mode))
  if mode == "direct" or mode == "t=d" or mode == "d" then return "direct" end
  if mode == "shm" or mode == "t=s" or mode == "s"
    or mode == "shared" or mode == "shared_memory" then
    return "shm"
  end
  return mode
end

local function placements_equal(a, b)
  return a.image_id == b.image_id
    and a.x == b.x
    and a.y == b.y
    and a.cols == b.cols
    and a.rows == b.rows
    and a.z == b.z
end

local function find_by_pid(list, placement_id)
  for i = 1, #list do
    if list[i].placement_id == placement_id then
      return list[i]
    end
  end
  return nil
end

function ImageManager.new(opts)
  opts = opts or {}

  local start_image = to_int(opts.start_image_id or opts.image_id_start or 1, 1)
  local start_placement = to_int(opts.start_placement_id or opts.placement_id_start or 1, 1)

  local self = setmetatable({
    opts = opts,
    protocol = opts.protocol or Protocol,
    tmux_mode = opts.tmux_mode,
    next_image_id = start_image,
    next_placement_id = start_placement,
    prev_placements = {},
    curr_placements = {},
    placement_pool = {},
    placement_pool_count = 0,
    pending_uploads = {},
    images = {},
    _shm_ring = {},
    _shm_ring_head = 1,
    _shm_ring_count = 0,
    invalidated = false,
    total_uploaded = 0,
  }, ImageManager)

  return self
end

function ImageManager:_track_shm_name(name)
  if type(name) ~= "string" or #name == 0 then return end
  local ring = self._shm_ring
  local head = self._shm_ring_head
  local count = self._shm_ring_count
  local index
  if count < SHM_RING_CAPACITY then
    index = ((head - 1 + count) % SHM_RING_CAPACITY) + 1
    count = count + 1
  else
    index = head
    local old = ring[index]
    if old then posix.shm_unlink(old) end
    head = (head % SHM_RING_CAPACITY) + 1
  end
  ring[index] = name
  self._shm_ring_head = head
  self._shm_ring_count = count
end

function ImageManager:_build_tx_opts(opts, image_id, fmt)
  local tx = {
    id = image_id,
    image_id = image_id,
    fmt = fmt,
    format = fmt,
    action = opts.action or self.opts.action or "t",
    chunk_size = opts.chunk_size or self.opts.chunk_size,
    byte_size = opts.byte_size or opts.len or opts.data_len,
  }
  local tmux_mode = opts.tmux_mode
  if tmux_mode == nil then tmux_mode = self.tmux_mode end
  tx.tmux_mode = tmux_mode
  return tx
end

function ImageManager:upload_rgba(ptr_or_str, width, height, opts)
  opts = opts or {}
  local w = to_int(width, -1)
  local h = to_int(height, -1)
  if w <= 0 or h <= 0 then
    return nil, "invalid image dimensions"
  end

  local fmt = to_int(opts.fmt or opts.format or self.opts.fmt or 32, 32)
  local explicit_id = opts.image_id or opts.id
  local image_id
  if explicit_id ~= nil then
    image_id = to_int(explicit_id, 0)
  else
    image_id = self.next_image_id
  end

  local mode = normalize_mode(
    opts.mode or opts.transmit_mode or self.opts.mode or self.opts.transmit_mode
  )
  if opts.direct or self.opts.direct then
    mode = "direct"
  end
  if opts.use_shm == false or self.opts.use_shm == false
    or opts.prefer_shm == false or self.opts.prefer_shm == false then
    mode = "direct"
  end
  if mode == nil then
    mode = "shm"
  end

  local tx_opts = self:_build_tx_opts(opts, image_id, fmt)
  local sequence, err, shm_name

  if mode == "shm" then
    local name_or_err
    sequence, name_or_err = self.protocol.transmit_shm(
      ptr_or_str, w, h, tx_opts
    )
    if sequence then
      shm_name = name_or_err
    else
      err = name_or_err
      local fallback = opts.fallback_direct
      if fallback == nil then fallback = self.opts.fallback_direct end
      if fallback == nil then fallback = self.opts.fallback end
      if fallback then
        local sequences
        sequence, sequences = self.protocol.transmit_direct(
          ptr_or_str, w, h, tx_opts
        )
        if sequence then
          mode = "direct"
          err = nil
        else
          err = sequences
        end
      end
    end
  else
    local sequences
    sequence, sequences = self.protocol.transmit_direct(
      ptr_or_str, w, h, tx_opts
    )
    if not sequence then
      err = sequences
    end
  end

  if not sequence then
    return nil, err
  end

  if explicit_id ~= nil then
    if image_id >= self.next_image_id then
      self.next_image_id = image_id + 1
    end
  else
    self.next_image_id = image_id + 1
  end

  self.pending_uploads[#self.pending_uploads + 1] = sequence
  self.total_uploaded = self.total_uploaded + 1
  self.last_image_id = image_id
  self:_track_shm_name(shm_name)

  self.images[image_id] = {
    id = image_id,
    width = w,
    height = h,
    fmt = fmt,
    mode = mode,
    shm_name = shm_name,
  }

  return image_id
end

function ImageManager:update_rgba(image_id, ptr_or_str, width, height, opts)
  if type(image_id) ~= "number" then
    local actual_ptr = image_id
    local actual_w = ptr_or_str
    local actual_h = width
    local actual_opts = height
    image_id = self.last_image_id
    ptr_or_str = actual_ptr
    width = actual_w
    height = actual_h
    opts = actual_opts
  end
  opts = opts or {}
  local id = to_int(image_id, -1)
  local w = to_int(width, -1)
  local h = to_int(height, -1)
  if id < 0 or w <= 0 or h <= 0 then
    return nil, "invalid image update parameters"
  end

  local existing = self.images[id]
  local fmt = to_int(
    opts.fmt or opts.format or (existing and existing.fmt) or self.opts.fmt or 32,
    32
  )
  local mode = normalize_mode(
    opts.mode or opts.transmit_mode or self.opts.mode or self.opts.transmit_mode
  )
  if opts.direct or self.opts.direct then
    mode = "direct"
  end
  if opts.use_shm == false or self.opts.use_shm == false
    or opts.prefer_shm == false or self.opts.prefer_shm == false then
    mode = "direct"
  end
  if mode == nil then
    mode = "shm"
  end

  local tx_opts = self:_build_tx_opts(opts, id, fmt)
  tx_opts.action = "f"
  local sequence, err, shm_name

  if mode == "shm" then
    local name_or_err
    sequence, name_or_err = self.protocol.transmit_shm(
      ptr_or_str, w, h, tx_opts
    )
    if sequence then
      shm_name = name_or_err
    else
      err = name_or_err
      local fallback = opts.fallback_direct
      if fallback == nil then fallback = self.opts.fallback_direct end
      if fallback == nil then fallback = self.opts.fallback end
      if fallback then
        local second
        sequence, second = self.protocol.transmit_direct(
          ptr_or_str, w, h, tx_opts
        )
        if sequence then
          mode = "direct"
          err = nil
        else
          err = second
        end
      end
    end
  else
    local second
    sequence, second = self.protocol.transmit_direct(
      ptr_or_str, w, h, tx_opts
    )
    if not sequence then
      err = second
    end
  end

  if not sequence then
    return nil, err
  end

  self.pending_uploads[#self.pending_uploads + 1] = sequence
  self:_track_shm_name(shm_name)
  if existing then
    existing.width = w
    existing.height = h
    existing.fmt = fmt
    existing.mode = mode
    existing.shm_name = shm_name
  else
    self.images[id] = {
      id = id,
      width = w,
      height = h,
      fmt = fmt,
      mode = mode,
      shm_name = shm_name,
    }
  end
  self.total_updated = (self.total_updated or 0) + 1
  return id
end

function ImageManager:free_image(image_id)
  local id = to_int(image_id, -1)
  if id < 0 then
    return nil, "invalid image id"
  end
  local sequence, err = self.protocol.delete_image(id, self.tmux_mode)
  if not sequence then
    return nil, err
  end
  self.pending_uploads[#self.pending_uploads + 1] = sequence
  self.images[id] = nil

  local function filter(list)
    local write = 0
    for i = 1, #list do
      local placement = list[i]
      if placement.image_id ~= id then
        write = write + 1
        if write ~= i then list[write] = placement end
      end
    end
    for i = #list, write + 1, -1 do
      list[i] = nil
    end
  end
  filter(self.prev_placements)
  filter(self.curr_placements)
  return true
end

function ImageManager:place(image_id, x, y, cols, rows, opts)
  opts = opts or {}
  local id = to_int(image_id, -1)
  local px = to_int(x, 0)
  local py = to_int(y, 0)
  local cw = to_int(cols, 0)
  local ch = to_int(rows, 0)

  if id < 0 or px < 1 or py < 1 or cw <= 0 or ch <= 0 then
    return nil, "invalid placement parameters"
  end

  local placement_id = opts.placement_id or opts.pid
  if placement_id ~= nil then
    placement_id = to_int(placement_id, 0)
    for i = 1, #self.prev_placements do
      local prev = self.prev_placements[i]
      if prev.placement_id == placement_id then
        prev._claimed = true
      end
    end
    if placement_id >= self.next_placement_id then
      self.next_placement_id = placement_id + 1
    end
  else
    for i = 1, #self.prev_placements do
      local prev = self.prev_placements[i]
      if not prev._claimed and prev.image_id == id then
        placement_id = prev.placement_id
        prev._claimed = true
        break
      end
    end
    if placement_id == nil then
      placement_id = self.next_placement_id
      self.next_placement_id = placement_id + 1
    end
  end

  local z = nil
  if opts.z ~= nil then
    z = to_int(opts.z, 0)
  end

  local placement
  local pool_count = self.placement_pool_count
  if pool_count > 0 then
    placement = self.placement_pool[pool_count]
    self.placement_pool[pool_count] = nil
    self.placement_pool_count = pool_count - 1
  else
    placement = {}
  end
  placement.image_id = id
  placement.placement_id = placement_id
  placement.x = px
  placement.y = py
  placement.cols = cw
  placement.rows = ch
  placement.z = z
  placement._claimed = true
  self.curr_placements[#self.curr_placements + 1] = placement
  return placement
end

function ImageManager:invalidate()
  self.invalidated = true
  return true
end

function ImageManager:diff_and_emit(out_buf)
  local protocol = self.protocol
  local tmux_mode = self.tmux_mode
  local chunks = nil

  local pending = self.pending_uploads
  if #pending > 0 then
    local pending_count = #pending
    for i = 1, pending_count do
      chunks = push_chunk(chunks, pending[i])
      pending[i] = nil
    end
  end

  local prev = self.prev_placements
  local curr = self.curr_placements

  if self.invalidated then
    for i = 1, #prev do
      local old = prev[i]
      chunks = push_chunk(chunks, protocol.delete_placement(
        old.image_id, old.placement_id, tmux_mode
      ))
    end
    for i = 1, #curr do
      local new = curr[i]
      chunks = push_chunk(chunks, protocol.place({
        image_id = new.image_id,
        placement_id = new.placement_id,
        x = new.x,
        y = new.y,
        cols = new.cols,
        rows = new.rows,
        z = new.z,
        tmux_mode = tmux_mode,
      }))
    end
    self.invalidated = false
  else
    for i = 1, #prev do
      local old = prev[i]
      local current = find_by_pid(curr, old.placement_id)
      if not current or not placements_equal(old, current) then
        chunks = push_chunk(chunks, protocol.delete_placement(
          old.image_id, old.placement_id, tmux_mode
        ))
      end
    end
    for i = 1, #curr do
      local new = curr[i]
      local old = find_by_pid(prev, new.placement_id)
      if not old or not placements_equal(old, new) then
        chunks = push_chunk(chunks, protocol.place({
          image_id = new.image_id,
          placement_id = new.placement_id,
          x = new.x,
          y = new.y,
          cols = new.cols,
          rows = new.rows,
          z = new.z,
          tmux_mode = tmux_mode,
        }))
      end
    end
  end

  local old_prev = self.prev_placements
  self.prev_placements = self.curr_placements
  self.curr_placements = old_prev

  local cleared = self.curr_placements
  for i = #cleared, 1, -1 do
    local placement = cleared[i]
    cleared[i] = nil
    if placement then
      local pool_count = self.placement_pool_count + 1
      self.placement_pool[pool_count] = placement
      self.placement_pool_count = pool_count
    end
  end
  local active = self.prev_placements
  for i = 1, #active do
    active[i]._claimed = false
  end

  return emit_chunks(out_buf, chunks)
end

function ImageManager:unlink_shm()
  local ring = self._shm_ring
  for i = 1, SHM_RING_CAPACITY do
    local name = ring[i]
    if type(name) == "string" and #name > 0 then
      pcall(posix.shm_unlink, name)
    end
    ring[i] = nil
  end
  self._shm_ring_head = 1
  self._shm_ring_count = 0
  return true
end

function ImageManager:cleanup(out_buf)
  local sequence = self.protocol.delete_all(self.tmux_mode)
  local chunks = { sequence }

  local pending = self.pending_uploads
  for i = #pending, 1, -1 do
    pending[i] = nil
  end
  local prev = self.prev_placements
  for i = #prev, 1, -1 do
    local placement = prev[i]
    prev[i] = nil
    if placement then
      local pool_count = self.placement_pool_count + 1
      self.placement_pool[pool_count] = placement
      self.placement_pool_count = pool_count
    end
  end
  local curr = self.curr_placements
  for i = #curr, 1, -1 do
    local placement = curr[i]
    curr[i] = nil
    if placement then
      local pool_count = self.placement_pool_count + 1
      self.placement_pool[pool_count] = placement
      self.placement_pool_count = pool_count
    end
  end
  self.invalidated = false
  self.images = {}

  return emit_chunks(out_buf, chunks)
end

return ImageManager
