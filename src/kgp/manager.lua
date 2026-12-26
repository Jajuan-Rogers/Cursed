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
  if not number or number ~= number or number == math.huge or number == -math.huge then
    return default or 0
  end
  return math.floor(number)
end

local function is_finite_nonneg(value)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
    and value >= 0
end

local function ensure_emit_buf(self, needed)
  if needed <= self._emit_cap then return self._emit_buf end
  local cap = self._emit_cap
  if cap < 256 then cap = 256 end
  while cap < needed do
    cap = cap * 2
  end
  local new_buf = ffi.new("uint8_t[?]", cap)
  self._emit_buf = new_buf
  self._emit_cap = cap
  return new_buf
end

local function emit_chunks(out, chunks, chunk_count, self)
  local count = chunk_count or (chunks and #chunks or 0)
  if not chunks or count <= 0 then
    if out == nil then return "" end
    return 0
  end

  if out == nil then
    if count == 1 then return chunks[1] end
    return table.concat(chunks, "", 1, count)
  end

  if type(out) == "function" then
    local total = 0
    for i = 1, count do
      total = total + #chunks[i]
    end
    local sink_mode = self and self.sink_mode
    if sink_mode == "ptr_len" or sink_mode == "bytes" or sink_mode == 2 then
      local buf = ensure_emit_buf(self, total > 0 and total or 1)
      local pos = 0
      for i = 1, count do
        local chunk = chunks[i]
        local len = #chunk
        if len > 0 then
          ffi.copy(buf + pos, chunk, len)
          pos = pos + len
        end
      end
      out(buf, total)
    else
      local text
      if count == 1 then
        text = chunks[1]
      elseif self then
        local buf = ensure_emit_buf(self, total > 0 and total or 1)
        local pos = 0
        for i = 1, count do
          local chunk = chunks[i]
          local len = #chunk
          if len > 0 then
            ffi.copy(buf + pos, chunk, len)
            pos = pos + len
          end
        end
        text = total > 0 and ffi.string(buf, total) or ""
      else
        text = table.concat(chunks, "", 1, count)
      end
      out(text)
    end
    return total
  end

  if type(out) == "table" then
    if type(out.append_literal) == "function" then
      local total = 0
      for i = 1, count do
        local chunk = chunks[i]
        out:append_literal(chunk)
        total = total + #chunk
      end
      return total
    end

    if type(out.append_bytes) == "function" then
      local total = 0
      for i = 1, count do
        local chunk = chunks[i]
        local len = #chunk
        if len > 0 then
          out:append_bytes(ffi.cast("const uint8_t *", chunk), len)
          total = total + len
        end
      end
      return total
    end

    if type(out.append) == "function" then
      local total = 0
      for i = 1, count do
        local chunk = chunks[i]
        out:append(chunk)
        total = total + #chunk
      end
      return total
    end

    if type(out.write) == "function" then
      local total = 0
      for i = 1, count do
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
      local cap_field = nil
      local cap_raw = nil
      if out.cap ~= nil then
        cap_field = "cap"
        cap_raw = out.cap
      elseif out.capacity ~= nil then
        cap_field = "capacity"
        cap_raw = out.capacity
      end
      if cap_field == nil or not is_finite_nonneg(tonumber(cap_raw)) then
        return nil, "sink missing capacity"
      end
      local cap = math.floor(tonumber(cap_raw))

      local has_len = out.len ~= nil
      local has_pos = out.pos ~= nil
      local has_used = out.used ~= nil
      local len = 0
      if has_len then
        local raw = tonumber(out.len)
        if not is_finite_nonneg(raw) then return nil, "invalid sink offset" end
        len = math.floor(raw)
      elseif has_pos then
        local raw = tonumber(out.pos)
        if not is_finite_nonneg(raw) then return nil, "invalid sink offset" end
        len = math.floor(raw)
      elseif has_used then
        local raw = tonumber(out.used)
        if not is_finite_nonneg(raw) then return nil, "invalid sink offset" end
        len = math.floor(raw)
      end

      local total = 0
      for i = 1, count do
        total = total + #chunks[i]
      end
      local needed = len + total
      if needed > cap then
        if out.growable == true then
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
          out[cap_field] = cap
        else
          return nil, "sink capacity exceeded"
        end
      end

      for i = 1, count do
        local chunk = chunks[i]
        local chunk_len = #chunk
        if chunk_len > 0 then
          ffi.copy(ptr + len, chunk, chunk_len)
          len = len + chunk_len
        end
      end

      if has_len or (not has_pos and not has_used) then
        out.len = len
      end
      if has_pos then
        out.pos = len
      end
      if has_used then
        out.used = len
      end
      out[cap_field] = cap
      return total
    end

    local total = 0
    for i = 1, count do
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

function ImageManager.new(opts)
  opts = opts or {}

  local start_image = to_int(opts.start_image_id or opts.image_id_start or 1, 1)
  local start_placement = to_int(opts.start_placement_id or opts.placement_id_start or 1, 1)

  local self = setmetatable({
    opts = opts,
    protocol = opts.protocol or Protocol,
    tmux_mode = opts.tmux_mode,
    sink_mode = opts.sink_mode,
    next_image_id = start_image,
    next_placement_id = start_placement,
    prev_placements = {},
    curr_placements = {},
    prev_by_pid = {},
    curr_by_pid = {},
    _auto_claim_cursor = {},
    placement_pool = {},
    placement_pool_count = 0,
    pending_uploads = {},
    _pending_upload_shms = {},
    _pending_shm = {},
    _chunks = {},
    _place_opts = {},
    _emit_buf = ffi.new("uint8_t[?]", 256),
    _emit_cap = 256,
    images = {},
    _shm_ring = {},
    _shm_ring_head = 1,
    _shm_ring_count = 0,
    _shm_ring_cap = SHM_RING_CAPACITY,
    invalidated = false,
    total_uploaded = 0,
  }, ImageManager)

  return self
end

function ImageManager:set_sink_mode(mode)
  self.sink_mode = mode
  return true
end

function ImageManager:_push_pending(sequence, shm_name)
  local idx = #self.pending_uploads + 1
  self.pending_uploads[idx] = sequence
  if type(shm_name) == "string" and #shm_name > 0 then
    self._pending_upload_shms[idx] = shm_name
    self._pending_shm[shm_name] = (self._pending_shm[shm_name] or 0) + 1
  else
    self._pending_upload_shms[idx] = false
  end
end

function ImageManager:_grow_shm_ring()
  local old_ring = self._shm_ring
  local head = self._shm_ring_head
  local count = self._shm_ring_count
  local old_cap = self._shm_ring_cap
  local new_cap = old_cap * 2
  local new_ring = {}
  for i = 1, count do
    new_ring[i] = old_ring[((head - 1 + i - 1) % old_cap) + 1]
  end
  self._shm_ring = new_ring
  self._shm_ring_head = 1
  self._shm_ring_cap = new_cap
end

function ImageManager:_track_shm_name(name)
  if type(name) ~= "string" or #name == 0 then return end
  local ring = self._shm_ring
  local head = self._shm_ring_head
  local count = self._shm_ring_count
  local cap = self._shm_ring_cap
  local index
  if count < cap then
    index = ((head - 1 + count) % cap) + 1
    count = count + 1
  else
    local old = ring[head]
    if old and (self._pending_shm[old] or 0) > 0 then
      self:_grow_shm_ring()
      ring = self._shm_ring
      head = self._shm_ring_head
      cap = self._shm_ring_cap
      index = count + 1
      count = count + 1
    else
      index = head
      if old then posix.shm_unlink(old) end
      head = (head % cap) + 1
    end
  end
  ring[index] = name
  self._shm_ring_head = head
  self._shm_ring_count = count
end

function ImageManager:_trim_shm_ring()
  local count = self._shm_ring_count
  if count <= SHM_RING_CAPACITY then return end
  local ring = self._shm_ring
  local head = self._shm_ring_head
  local cap = self._shm_ring_cap
  local pending_shm = self._pending_shm
  while count > SHM_RING_CAPACITY do
    local old = ring[head]
    if old and (pending_shm[old] or 0) > 0 then break end
    if old then pcall(posix.shm_unlink, old) end
    ring[head] = nil
    head = (head % cap) + 1
    count = count - 1
  end
  self._shm_ring_head = head
  self._shm_ring_count = count
  if count <= SHM_RING_CAPACITY and cap > SHM_RING_CAPACITY then
    local compact = {}
    for i = 1, count do
      compact[i] = ring[((head - 1 + i - 1) % cap) + 1]
    end
    self._shm_ring = compact
    self._shm_ring_head = 1
    self._shm_ring_cap = SHM_RING_CAPACITY
  end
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

  self:_push_pending(sequence, shm_name)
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

  self:_push_pending(sequence, shm_name)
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

local function filter_placements(list, id, by_pid)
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
  for k in pairs(by_pid) do
    by_pid[k] = nil
  end
  for i = 1, #list do
    local placement = list[i]
    if by_pid[placement.placement_id] == nil then
      by_pid[placement.placement_id] = placement
    end
  end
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
  self:_push_pending(sequence, nil)
  self.images[id] = nil

  filter_placements(self.prev_placements, id, self.prev_by_pid)
  filter_placements(self.curr_placements, id, self.curr_by_pid)
  self._auto_claim_cursor = {}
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
    local prev = self.prev_by_pid[placement_id]
    if prev then
      prev._claimed = true
    end
    if placement_id >= self.next_placement_id then
      self.next_placement_id = placement_id + 1
    end
  else
    local prev_list = self.prev_placements
    local prev_count = #prev_list
    local start_idx = self._auto_claim_cursor[id] or 1
    for i = start_idx, prev_count do
      local prev = prev_list[i]
      if not prev._claimed and prev.image_id == id then
        placement_id = prev.placement_id
        prev._claimed = true
        self._auto_claim_cursor[id] = i + 1
        break
      end
    end
    if placement_id == nil then
      self._auto_claim_cursor[id] = prev_count + 1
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
  if self.curr_by_pid[placement_id] == nil then
    self.curr_by_pid[placement_id] = placement
  end
  return placement
end

function ImageManager:invalidate()
  self.invalidated = true
  return true
end

function ImageManager:diff_and_emit(out_buf)
  local protocol = self.protocol
  local tmux_mode = self.tmux_mode
  local chunks = self._chunks
  local chunk_count = 0

  local pending = self.pending_uploads
  local pending_shms = self._pending_upload_shms
  local pending_shm = self._pending_shm
  local pending_count = #pending
  if pending_count > 0 then
    for i = 1, pending_count do
      local seq = pending[i]
      if seq then
        chunk_count = chunk_count + 1
        chunks[chunk_count] = seq
      end
      pending[i] = nil
      local shm_name = pending_shms[i]
      pending_shms[i] = nil
      if shm_name then
        local rc = (pending_shm[shm_name] or 0) - 1
        if rc <= 0 then
          pending_shm[shm_name] = nil
        else
          pending_shm[shm_name] = rc
        end
      end
    end
  end

  local prev = self.prev_placements
  local curr = self.curr_placements
  local prev_by_pid = self.prev_by_pid
  local curr_by_pid = self.curr_by_pid
  local place_opts = self._place_opts

  if self.invalidated then
    for i = 1, #prev do
      local old = prev[i]
      local seq = protocol.delete_placement(old.image_id, old.placement_id, tmux_mode)
      if seq then
        chunk_count = chunk_count + 1
        chunks[chunk_count] = seq
      end
    end
    for i = 1, #curr do
      local new = curr[i]
      place_opts.z = new.z
      place_opts.tmux_mode = tmux_mode
      local seq = protocol.place(
        new.image_id, new.placement_id, new.x, new.y, new.cols, new.rows, place_opts
      )
      if seq then
        chunk_count = chunk_count + 1
        chunks[chunk_count] = seq
      end
    end
    self.invalidated = false
  else
    for i = 1, #prev do
      local old = prev[i]
      local current = curr_by_pid[old.placement_id]
      if not current or not placements_equal(old, current) then
        local seq = protocol.delete_placement(old.image_id, old.placement_id, tmux_mode)
        if seq then
          chunk_count = chunk_count + 1
          chunks[chunk_count] = seq
        end
      end
    end
    for i = 1, #curr do
      local new = curr[i]
      local old = prev_by_pid[new.placement_id]
      if not old or not placements_equal(old, new) then
        place_opts.z = new.z
        place_opts.tmux_mode = tmux_mode
        local seq = protocol.place(
          new.image_id, new.placement_id, new.x, new.y, new.cols, new.rows, place_opts
        )
        if seq then
          chunk_count = chunk_count + 1
          chunks[chunk_count] = seq
        end
      end
    end
  end

  local old_prev = self.prev_placements
  self.prev_placements = self.curr_placements
  self.curr_placements = old_prev

  local old_prev_map = self.prev_by_pid
  self.prev_by_pid = self.curr_by_pid
  self.curr_by_pid = old_prev_map

  local cleared = self.curr_placements
  local cleared_map = self.curr_by_pid
  local cursor = self._auto_claim_cursor
  for i = #cleared, 1, -1 do
    local placement = cleared[i]
    cleared[i] = nil
    if placement then
      cleared_map[placement.placement_id] = nil
      cursor[placement.image_id] = nil
      local pool_count = self.placement_pool_count + 1
      self.placement_pool[pool_count] = placement
      self.placement_pool_count = pool_count
    end
  end
  local active = self.prev_placements
  for i = 1, #active do
    local placement = active[i]
    placement._claimed = false
    cursor[placement.image_id] = nil
  end

  local emitted, emit_err = emit_chunks(out_buf, chunks, chunk_count, self)
  for i = 1, chunk_count do
    chunks[i] = nil
  end
  self:_trim_shm_ring()
  return emitted, emit_err
end

function ImageManager:unlink_shm()
  local ring = self._shm_ring
  local cap = self._shm_ring_cap or SHM_RING_CAPACITY
  for i = 1, cap do
    local name = ring[i]
    if type(name) == "string" and #name > 0 then
      pcall(posix.shm_unlink, name)
    end
    ring[i] = nil
  end
  self._shm_ring_head = 1
  self._shm_ring_count = 0
  self._shm_ring_cap = SHM_RING_CAPACITY
  self._pending_shm = {}
  return true
end

function ImageManager:cleanup(out_buf)
  local sequence = self.protocol.delete_all(self.tmux_mode)
  local chunks = self._chunks
  chunks[1] = sequence

  local pending = self.pending_uploads
  local pending_shms = self._pending_upload_shms
  for i = #pending, 1, -1 do
    pending[i] = nil
    pending_shms[i] = nil
  end
  self._pending_shm = {}

  local prev = self.prev_placements
  local prev_map = self.prev_by_pid
  local cursor = self._auto_claim_cursor
  for i = #prev, 1, -1 do
    local placement = prev[i]
    prev[i] = nil
    if placement then
      prev_map[placement.placement_id] = nil
      cursor[placement.image_id] = nil
      local pool_count = self.placement_pool_count + 1
      self.placement_pool[pool_count] = placement
      self.placement_pool_count = pool_count
    end
  end
  local curr = self.curr_placements
  local curr_map = self.curr_by_pid
  for i = #curr, 1, -1 do
    local placement = curr[i]
    curr[i] = nil
    if placement then
      curr_map[placement.placement_id] = nil
      cursor[placement.image_id] = nil
      local pool_count = self.placement_pool_count + 1
      self.placement_pool[pool_count] = placement
      self.placement_pool_count = pool_count
    end
  end
  self.invalidated = false
  self.images = {}

  local emitted, emit_err = emit_chunks(out_buf, chunks, 1, self)
  chunks[1] = nil
  return emitted, emit_err
end

return ImageManager
