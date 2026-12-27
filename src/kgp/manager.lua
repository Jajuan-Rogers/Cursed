local ffi = require("ffi")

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

local Protocol = load_relative("src.kgp.protocol", "kgp.protocol", "protocol.lua")
local posix = load_relative("src.ffi.posix", "ffi.posix", "../ffi/posix.lua")
local OutBuf = load_relative("src.core.outbuf", "core.outbuf", "../core/outbuf.lua")

local SHM_RING_CAPACITY = 16
local SHM_MAX_BYTES = 64 * 1024 * 1024
local NO_OPTS = {}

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

-- A frame is emitted as up to three byte runs: control sequences that must
-- precede the uploads, the uploads, and the remaining control sequences.
local function join_runs(self, pre_len)
  local tx, ctl = self._tx, self._ctl
  if ctl.pos == 0 then return tx.buf, tx.pos end
  if tx.pos == 0 then return ctl.buf, ctl.pos end
  local total = tx.pos + ctl.pos
  local buf = ensure_emit_buf(self, total)
  ffi.copy(buf, ctl.buf, pre_len)
  ffi.copy(buf + pre_len, tx.buf, tx.pos)
  ffi.copy(buf + pre_len + tx.pos, ctl.buf + pre_len, ctl.pos - pre_len)
  return buf, total
end

local function emit_raw(out, buf, total)
  local buffer_field, ptr
  if out.buf ~= nil then
    buffer_field, ptr = "buf", out.buf
  elseif out.ptr ~= nil then
    buffer_field, ptr = "ptr", out.ptr
  else
    buffer_field, ptr = "data", out.data
  end

  local cap_field = out.cap ~= nil and "cap" or "capacity"
  local cap = tonumber(out[cap_field])
  if not is_finite_nonneg(cap) then
    return nil, "sink missing capacity"
  end
  cap = math.floor(cap)

  local has_len = out.len ~= nil
  local has_pos = out.pos ~= nil
  local has_used = out.used ~= nil
  local len = 0
  if has_len or has_pos or has_used then
    if has_len then
      len = tonumber(out.len)
    elseif has_pos then
      len = tonumber(out.pos)
    else
      len = tonumber(out.used)
    end
    if not is_finite_nonneg(len) then return nil, "invalid sink offset" end
    len = math.floor(len)
  end

  local needed = len + total
  if needed > cap then
    if out.growable ~= true then return nil, "sink capacity exceeded" end
    local new_cap = cap > 0 and cap or 64
    while new_cap < needed do
      new_cap = new_cap * 2
    end
    local new_ptr = ffi.new("uint8_t[?]", new_cap)
    if len > 0 then ffi.copy(new_ptr, ptr, len) end
    ptr = new_ptr
    cap = new_cap
    out[buffer_field] = ptr
  end

  if total > 0 then ffi.copy(ptr + len, buf, total) end
  if has_len or (not has_pos and not has_used) then out.len = needed end
  if has_pos then out.pos = needed end
  if has_used then out.used = needed end
  out[cap_field] = cap
  return total
end

local function emit_runs(self, out, pre_len)
  local tx, ctl = self._tx, self._ctl
  local total = tx.pos + ctl.pos

  if type(out) == "table" and type(out.append_bytes) == "function" then
    if pre_len > 0 then out:append_bytes(ctl.buf, pre_len) end
    if tx.pos > 0 then out:append_bytes(tx.buf, tx.pos) end
    if ctl.pos > pre_len then
      out:append_bytes(ctl.buf + pre_len, ctl.pos - pre_len)
    end
    return total
  end

  if out ~= nil and type(out) ~= "function" and type(out) ~= "table" then
    return nil, "unsupported output sink"
  end
  if total == 0 then return out == nil and "" or 0 end

  local buf, len = join_runs(self, pre_len)
  if out == nil then return ffi.string(buf, len) end

  if type(out) == "function" then
    local mode = self.sink_mode
    if mode == "ptr_len" or mode == "bytes" or mode == 2 then
      out(buf, len)
    else
      out(ffi.string(buf, len))
    end
  elseif type(out.append_literal) == "function" then
    out:append_literal(ffi.string(buf, len))
  elseif type(out.append) == "function" then
    out:append(ffi.string(buf, len))
  elseif type(out.write) == "function" then
    out:write(ffi.string(buf, len))
  elseif out.buf ~= nil or out.ptr ~= nil or out.data ~= nil then
    return emit_raw(out, buf, len)
  else
    out[#out + 1] = ffi.string(buf, len)
  end
  return total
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

-- Placement ids are only unique within an image, so placements are indexed by
-- image id first. A composite number can't hold two 32-bit ids exactly.
local function index_get(index, image_id, placement_id)
  local by_pid = index[image_id]
  return by_pid and by_pid[placement_id]
end

local function index_add(index, placement)
  local by_pid = index[placement.image_id]
  if not by_pid then
    by_pid = {}
    index[placement.image_id] = by_pid
  end
  if by_pid[placement.placement_id] == nil then
    by_pid[placement.placement_id] = placement
  end
end

local function placements_equal(a, b)
  return a.x == b.x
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
    prev_index = {},
    curr_index = {},
    _auto_claim_cursor = {},
    placement_pool = {},
    placement_pool_count = 0,
    -- Capabilities.detect() result; decides whether t=s is used by default.
    -- Unless given here it is taken from the renderer on the first flush.
    caps = opts.caps,
    -- Queued transfers and deletes, in order; their bytes are in _tx.
    pending_uploads = {},
    _pending_pool = {},
    _pending_shm = {},
    _tx = OutBuf.new(256),
    _tx_opts = {},
    _ctl = OutBuf.new(256),
    _place_opts = {},
    _emit_buf = ffi.new("uint8_t[?]", 256),
    _emit_cap = 256,
    images = {},
    _shm_ring = {},
    _shm_ring_head = 1,
    _shm_ring_count = 0,
    _shm_ring_cap = SHM_RING_CAPACITY,
    _shm_bytes = {},
    _shm_total_bytes = 0,
    shm_max_bytes = tonumber(opts.shm_max_bytes) or SHM_MAX_BYTES,
    invalidated = false,
    -- The current frame was emitted but not committed: it is being written, or
    -- the write failed and it is kept for the next flush.
    _uncommitted = false,
    -- A write failed part-way, so the terminal's placements are unknown and it
    -- may be waiting for the rest of a chunked transfer.
    _resync = false,
    total_uploaded = 0,
  }, ImageManager)

  return self
end

function ImageManager:set_sink_mode(mode)
  self.sink_mode = mode
  return true
end

function ImageManager:_push_pending(kind, image_id, start, shm_name)
  local pool = self._pending_pool
  local entry = pool[#pool]
  if entry then
    pool[#pool] = nil
  else
    entry = {}
  end
  entry.kind = kind
  entry.image_id = image_id
  entry.start = start
  entry.len = self._tx.pos - start
  entry.shm_name = shm_name
  self.pending_uploads[#self.pending_uploads + 1] = entry
  if shm_name then
    self._pending_shm[shm_name] = (self._pending_shm[shm_name] or 0) + 1
  end
  return entry
end

function ImageManager:_release_pending(entry)
  local name = entry.shm_name
  if name then
    local refs = (self._pending_shm[name] or 0) - 1
    self._pending_shm[name] = refs > 0 and refs or nil
    entry.shm_name = nil
  end
  self._pending_pool[#self._pending_pool + 1] = entry
end

function ImageManager:_clear_pending()
  local pending = self.pending_uploads
  for i = #pending, 1, -1 do
    self:_release_pending(pending[i])
    pending[i] = nil
  end
  self._tx:reset()
end

-- An update overwrites the whole frame, so an earlier one of the same size that
-- hasn't been written yet is dropped. This bounds the queue while writes fail.
function ImageManager:_drop_superseded(entry)
  local pending = self.pending_uploads
  local index = #pending - 1
  while index > 0 and pending[index].image_id ~= entry.image_id do
    index = index - 1
  end
  local old = pending[index]
  if not old or old.kind ~= "update"
    or old.width ~= entry.width or old.height ~= entry.height then
    return
  end

  local tx = self._tx
  local buf, gap = tx.buf, old.len
  local dst = old.start
  local src = dst + gap
  -- Copy at most `gap` bytes at a time so that the ranges never overlap.
  while src < tx.pos do
    local n = tx.pos - src
    if n > gap then n = gap end
    ffi.copy(buf + dst, buf + src, n)
    dst = dst + n
    src = src + n
  end
  tx.pos = tx.pos - gap
  tx.len = tx.pos

  for i = index, #pending - 1 do
    local moved = pending[i + 1]
    moved.start = moved.start - gap
    pending[i] = moved
  end
  pending[#pending] = nil

  local name = old.shm_name
  self:_release_pending(old)
  if name and not self._pending_shm[name] then self:_unlink_segment(name) end
end

function ImageManager:_unlink_segment(name)
  self._shm_total_bytes = self._shm_total_bytes - (self._shm_bytes[name] or 0)
  self._shm_bytes[name] = nil
  pcall(posix.shm_unlink, name)
end

-- Makes room for a segment by unlinking the oldest flushed ones. Fails if the
-- space is taken by segments the terminal hasn't been told about yet.
function ImageManager:_reserve_shm(bytes)
  local limit = self.shm_max_bytes
  if bytes > limit then return false end
  while self._shm_total_bytes + bytes > limit and self._shm_ring_count > 0 do
    local head = self._shm_ring_head
    local old = self._shm_ring[head]
    if self._pending_shm[old] then return false end
    self:_unlink_segment(old)
    self._shm_ring[head] = nil
    self._shm_ring_head = (head % self._shm_ring_cap) + 1
    self._shm_ring_count = self._shm_ring_count - 1
  end
  return self._shm_total_bytes + bytes <= limit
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

function ImageManager:_track_shm_name(name, bytes)
  self._shm_bytes[name] = bytes
  self._shm_total_bytes = self._shm_total_bytes + bytes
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
      if old then self:_unlink_segment(old) end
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
    if old then self:_unlink_segment(old) end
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

function ImageManager:_build_tx_opts(opts, image_id, fmt, is_update)
  local tx = self._tx_opts
  tx.id = image_id
  tx.fmt = fmt
  tx.chunk_size = opts.chunk_size or self.opts.chunk_size
  tx.byte_size = opts.byte_size or opts.len or opts.data_len
  local tmux_mode = opts.tmux_mode
  if tmux_mode == nil then tmux_mode = self.tmux_mode end
  tx.tmux_mode = tmux_mode
  if is_update then
    tx.action = "f"
    tx.edit_frame = 1
    tx.replace = true
  else
    tx.action = opts.action or self.opts.action or "t"
    tx.edit_frame = nil
    tx.replace = nil
  end
  return tx
end

function ImageManager:_resolve_mode(opts)
  local defaults = self.opts
  if opts.direct or defaults.direct
    or opts.use_shm == false or defaults.use_shm == false
    or opts.prefer_shm == false or defaults.prefer_shm == false then
    return "direct"
  end
  local mode = normalize_mode(
    opts.mode or opts.transmit_mode or defaults.mode or defaults.transmit_mode
  )
  if mode ~= nil then return mode end
  if opts.use_shm or defaults.use_shm or opts.prefer_shm or defaults.prefer_shm then
    return "shm"
  end
  local caps = self.caps
  return caps and caps.kgp_shm == true and "shm" or "direct"
end

local function image_byte_size(data, w, h, tx_opts)
  local size = tonumber(tx_opts.byte_size)
  if size then return size end
  if type(data) == "string" then return #data end
  return w * h * (tx_opts.fmt == 24 and 3 or 4)
end

function ImageManager:_queue_shm(data, w, h, tx_opts)
  if not self:_reserve_shm(image_byte_size(data, w, h, tx_opts)) then
    return nil, "shared memory limit reached"
  end
  local sequence, name, bytes = self.protocol.transmit_shm(data, w, h, tx_opts)
  if not sequence then return nil, name end
  self._tx:append_literal(sequence)
  self:_track_shm_name(name, bytes or 0)
  return true, name
end

function ImageManager:_queue_direct(data, w, h, tx_opts)
  local protocol = self.protocol
  if protocol.write_direct then
    return protocol.write_direct(self._tx, data, w, h, tx_opts)
  end
  local sequence, err = protocol.transmit_direct(data, w, h, tx_opts)
  if not sequence then return nil, err end
  self._tx:append_literal(sequence)
  return true
end

-- Encodes the pixels right away, as the caller may reuse its buffer before the
-- next flush. Returns the transport used and the segment name.
function ImageManager:_queue_pixels(is_update, id, data, w, h, fmt, opts)
  local mode = self:_resolve_mode(opts)
  local tx_opts = self:_build_tx_opts(opts, id, fmt, is_update)
  local start = self._tx.pos
  local ok, shm_name, err

  if mode == "shm" then
    ok, shm_name = self:_queue_shm(data, w, h, tx_opts)
    if not ok then
      err, shm_name = shm_name, nil
      local fallback = opts.fallback_direct
      if fallback == nil then fallback = self.opts.fallback_direct end
      if fallback == nil then fallback = self.opts.fallback end
      if fallback == false then return nil, err end
      mode = "direct"
    end
  end
  if not ok then
    ok, err = self:_queue_direct(data, w, h, tx_opts)
    if not ok then return nil, err end
  end

  local entry = self:_push_pending(
    is_update and "update" or "upload", id, start, shm_name
  )
  entry.width = w
  entry.height = h
  if is_update then self:_drop_superseded(entry) end
  return mode, shm_name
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

  local mode, shm_name = self:_queue_pixels(false, image_id, ptr_or_str, w, h, fmt, opts)
  if not mode then return nil, shm_name end

  if explicit_id == nil or image_id >= self.next_image_id then
    self.next_image_id = image_id + 1
  end
  self.total_uploaded = self.total_uploaded + 1
  self.last_image_id = image_id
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
    image_id, ptr_or_str, width, height, opts =
      self.last_image_id, image_id, ptr_or_str, width, height
  end
  opts = opts or NO_OPTS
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
  local mode, shm_name = self:_queue_pixels(true, id, ptr_or_str, w, h, fmt, opts)
  if not mode then return nil, shm_name end

  if not existing then
    existing = { id = id }
    self.images[id] = existing
  end
  existing.width = w
  existing.height = h
  existing.fmt = fmt
  existing.mode = mode
  existing.shm_name = shm_name
  self.total_updated = (self.total_updated or 0) + 1
  return id
end

local function remove_placements(list, index, id)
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
  index[id] = nil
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
  local start = self._tx.pos
  self._tx:append_literal(sequence)
  self:_push_pending("delete", id, start, nil)
  self.images[id] = nil

  remove_placements(self.prev_placements, self.prev_index, id)
  remove_placements(self.curr_placements, self.curr_index, id)
  self._auto_claim_cursor = {}
  return true
end

function ImageManager:_take_placement()
  local count = self.placement_pool_count
  if count == 0 then return {} end
  local placement = self.placement_pool[count]
  self.placement_pool[count] = nil
  self.placement_pool_count = count - 1
  return placement
end

function ImageManager:_recycle_placements(list, index)
  local pool = self.placement_pool
  local count = self.placement_pool_count
  for i = #list, 1, -1 do
    local placement = list[i]
    list[i] = nil
    local by_pid = index[placement.image_id]
    if by_pid then by_pid[placement.placement_id] = nil end
    count = count + 1
    pool[count] = placement
  end
  self.placement_pool_count = count
end

function ImageManager:_reset_claims()
  local cursor = self._auto_claim_cursor
  local prev = self.prev_placements
  for i = 1, #prev do
    local placement = prev[i]
    placement._claimed = false
    cursor[placement.image_id] = nil
  end
end

-- Forgets the placements kept from a frame that couldn't be written. Called
-- when a new frame is drawn; uploads stay queued. No-op after a good flush.
function ImageManager:begin_frame()
  if not self._uncommitted then return end
  self._uncommitted = false
  local curr = self.curr_placements
  local cursor = self._auto_claim_cursor
  for i = 1, #curr do cursor[curr[i].image_id] = nil end
  self:_recycle_placements(curr, self.curr_index)
  self:_reset_claims()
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

  self:begin_frame()

  local placement_id = opts.placement_id or opts.pid
  if placement_id ~= nil then
    placement_id = to_int(placement_id, 0)
    local prev = index_get(self.prev_index, id, placement_id)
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

  local placement = self:_take_placement()
  placement.image_id = id
  placement.placement_id = placement_id
  placement.x = px
  placement.y = py
  placement.cols = cw
  placement.rows = ch
  placement.z = z
  placement._claimed = true
  self.curr_placements[#self.curr_placements + 1] = placement
  index_add(self.curr_index, placement)
  return placement
end

function ImageManager:invalidate()
  self.invalidated = true
  return true
end

function ImageManager:_stage_delete(image_id, placement_id)
  local seq = self.protocol.delete_placement(image_id, placement_id, self.tmux_mode)
  if seq then self._ctl:append_literal(seq) end
end

function ImageManager:_stage_place(placement)
  local place_opts = self._place_opts
  place_opts.z = placement.z
  place_opts.tmux_mode = self.tmux_mode
  local seq = self.protocol.place(
    placement.image_id, placement.placement_id,
    placement.x, placement.y, placement.cols, placement.rows, place_opts
  )
  if seq then self._ctl:append_literal(seq) end
end

local UNUSED_PLACEMENT_ID = 4294967295

-- Writes the placement changes to _ctl and returns how many of its bytes have
-- to be sent before the uploads.
function ImageManager:_stage_placements()
  local ctl = self._ctl:reset()
  local prev, curr = self.prev_placements, self.curr_placements
  local pre_len = 0

  if self._resync or self.invalidated then
    for i = 1, #prev do
      self:_stage_delete(prev[i].image_id, prev[i].placement_id)
    end
    if self._resync then
      -- Any delete makes the terminal abort an unfinished chunked transfer;
      -- otherwise it would take the repeated upload for its continuation.
      local first = self.pending_uploads[1]
      if #prev == 0 and first and self.protocol.delete_placement then
        self:_stage_delete(first.image_id, UNUSED_PLACEMENT_ID)
      end
      pre_len = ctl.pos
    end
    for i = 1, #curr do self:_stage_place(curr[i]) end
    return pre_len
  end

  local prev_index, curr_index = self.prev_index, self.curr_index
  for i = 1, #prev do
    local old = prev[i]
    local new = index_get(curr_index, old.image_id, old.placement_id)
    if not new or not placements_equal(old, new) then
      self:_stage_delete(old.image_id, old.placement_id)
    end
  end
  for i = 1, #curr do
    local new = curr[i]
    local old = index_get(prev_index, new.image_id, new.placement_id)
    if not old or not placements_equal(old, new) then self:_stage_place(new) end
  end
  return pre_len
end

-- Emits the queued uploads and the placement changes since the last committed
-- frame. State is only advanced once the bytes are out: right away for most
-- sinks, or, if `out.defer_commit` is set, when the owner of the sink reports
-- the outcome of its write through commit() or rollback().
function ImageManager:diff_and_emit(out)
  local deferred = false
  if type(out) == "table" then
    deferred = out.defer_commit == true
    local renderer = out.renderer
    if self.opts.caps == nil and type(renderer) == "table" and renderer.caps then
      self.caps = renderer.caps
    end
  end

  local pre_len = self:_stage_placements()
  self._uncommitted = true
  local emitted, emit_err = emit_runs(self, out, pre_len)
  if emitted == nil then return nil, emit_err end
  if not deferred then self:commit() end
  return emitted
end

function ImageManager:commit()
  if not self._uncommitted then return end
  self._uncommitted = false
  self._resync = false
  self.invalidated = false
  self:_clear_pending()

  local cursor = self._auto_claim_cursor
  local old = self.prev_placements
  for i = 1, #old do cursor[old[i].image_id] = nil end
  self.prev_placements, self.curr_placements = self.curr_placements, old
  self.prev_index, self.curr_index = self.curr_index, self.prev_index
  self:_recycle_placements(old, self.curr_index)
  self:_reset_claims()
  self:_trim_shm_ring()
end

-- Call after a failed write. Uploads and placements stay queued; an unknown
-- part of them may have reached the terminal.
function ImageManager:rollback()
  if not self._uncommitted then return end
  self._resync = true
  local prev, prev_index = self.prev_placements, self.prev_index
  local curr = self.curr_placements
  for i = 1, #curr do
    local sent = curr[i]
    if not index_get(prev_index, sent.image_id, sent.placement_id) then
      -- May be on screen now, so it has to be deleted if the next frame drops
      -- it. Being in `prev` also lets the next frame reuse its automatic id.
      local copy = self:_take_placement()
      copy.image_id = sent.image_id
      copy.placement_id = sent.placement_id
      copy._claimed = true
      prev[#prev + 1] = copy
      index_add(prev_index, copy)
    end
  end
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
  self._shm_bytes = {}
  self._shm_total_bytes = 0
  return true
end

function ImageManager:cleanup(out_buf)
  self:_clear_pending()
  self:_recycle_placements(self.prev_placements, self.prev_index)
  self:_recycle_placements(self.curr_placements, self.curr_index)
  self.prev_index = {}
  self.curr_index = {}
  self._auto_claim_cursor = {}
  self.invalidated = false
  self._uncommitted = false
  self._resync = false
  self.images = {}

  self._ctl:reset()
  self._ctl:append_literal(self.protocol.delete_all(self.tmux_mode))
  return emit_runs(self, out_buf, 0)
end

return ImageManager
