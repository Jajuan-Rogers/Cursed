local ffi = require("ffi")
local bit = require("bit")
local band, bor, bxor, rshift = bit.band, bit.bor, bit.bxor, bit.rshift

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

local base64 = load_relative("src.kgp.base64", "kgp.base64", "base64.lua")
local posix = load_relative("src.ffi.posix", "ffi.posix", "../ffi/posix.lua")
local OutBuf = load_relative("src.core.outbuf", "core.outbuf", "../core/outbuf.lua")

local Protocol = {}

Protocol.APC_START = "\x1b_G"
Protocol.APC_END = "\x1b\\"
Protocol.TMUX_PREFIX = "\x1bPtmux;"
Protocol.TMUX_SUFFIX = "\x1b\\"
Protocol.MAX_CHUNK_BYTES = 4096

local VALID_ACTIONS = {
  t = true,
  T = true,
  f = true,
}

local shm_seq = 0
local shm_nonce = 0
local SHM_NAME_MAX = 24

local apc_buf = ffi.new("uint8_t[?]", 512)
local apc_cap = 512
local tmux_buf = ffi.new("uint8_t[?]", 512)
local tmux_cap = 512
local num_buf = ffi.new("uint8_t[32]")
local num_buf2 = ffi.new("uint8_t[32]")
local shm_buf = ffi.new("uint8_t[32]")

local function finite(value)
  return value ~= nil and value == value and value ~= math.huge and value ~= -math.huge
end

local function u32(v)
  local n = tonumber(v)
  if not finite(n) then return 0 end
  n = math.floor(n) % 4294967296
  if n < 0 then n = n + 4294967296 end
  return n
end

local function mix_u32(x)
  x = u32(x)
  x = u32(bxor(x, rshift(x, 16)))
  local lo = band(x, 0xFFFF)
  local hi = band(rshift(x, 16), 0xFFFF)
  local p = lo * 0x352D + band(hi * 0x352D + lo * 0x7FEB, 0xFFFF) * 65536
  x = u32(p)
  x = u32(bxor(x, rshift(x, 15)))
  return x
end

local shm_entropy_seed = 0
do
  local seed = u32(os.time())
  local clock_val = os.clock()
  if finite(clock_val) then
    seed = u32(bxor(seed, u32(math.floor(clock_val * 1e6))))
  end
  if type(posix.monotonic_sec) == "function" then
    local mt = posix.monotonic_sec()
    if type(mt) == "number" and finite(mt) then
      local ft = math.floor(mt)
      seed = u32(bxor(seed, u32(ft), u32(math.floor((mt - ft) * 1e9))))
    end
  end
  local tag = tostring({})
  for i = 1, #tag do
    seed = mix_u32(bxor(seed, tag:byte(i)))
  end
  shm_entropy_seed = seed
end

local function ensure_apc(needed)
  if needed <= apc_cap then return apc_buf end
  local cap = apc_cap
  while cap < needed do cap = cap * 2 end
  local new_buf = ffi.new("uint8_t[?]", cap)
  ffi.copy(new_buf, apc_buf, apc_cap)
  apc_buf = new_buf
  apc_cap = cap
  return apc_buf
end

local function ensure_tmux(needed)
  if needed <= tmux_cap then return tmux_buf end
  local cap = tmux_cap
  while cap < needed do cap = cap * 2 end
  local new_buf = ffi.new("uint8_t[?]", cap)
  tmux_buf = new_buf
  tmux_cap = cap
  return tmux_buf
end

local function write_uint_digits(dst, value)
  local n = tonumber(value)
  if not finite(n) then
    dst[0] = 48
    return 1
  end
  n = math.floor(n)
  if n < 0 then n = 0 end
  if n == 0 then
    dst[0] = 48
    return 1
  end
  if n > 9007199254740991 then
    n = 9007199254740991
  end
  local len = 0
  while n > 0 and len < 32 do
    dst[len] = 48 + (n % 10)
    len = len + 1
    n = math.floor(n / 10)
  end
  local i, j = 0, len - 1
  while i < j do
    local tmp = dst[i]
    dst[i] = dst[j]
    dst[j] = tmp
    i = i + 1
    j = j - 1
  end
  return len
end

local function apc_byte(pos, b)
  local buf = ensure_apc(pos + 1)
  buf[pos] = b
  return pos + 1
end

local function apc_str(pos, text)
  local len = #text
  if len <= 0 then return pos end
  local buf = ensure_apc(pos + len)
  ffi.copy(buf + pos, text, len)
  return pos + len
end

local function apc_int(pos, value)
  local n = tonumber(value)
  if not finite(n) then
    return apc_byte(pos, 48)
  end
  n = math.floor(n)
  if n < 0 then
    pos = apc_byte(pos, 45)
    n = -n
  end
  if n == 0 then
    return apc_byte(pos, 48)
  end
  if n > 9007199254740991 then
    n = 9007199254740991
  end
  local buf = ensure_apc(pos + 24)
  local start = pos
  while n > 0 do
    buf[pos] = 48 + (n % 10)
    pos = pos + 1
    n = math.floor(n / 10)
  end
  local i, j = start, pos - 1
  while i < j do
    local tmp = buf[i]
    buf[i] = buf[j]
    buf[j] = tmp
    i = i + 1
    j = j - 1
  end
  return pos
end

local function format_shm_name(pid, seq, entropy)
  local pid_len = write_uint_digits(num_buf, pid)
  local max_pid_len = SHM_NAME_MAX - 6
  local pid_start = 0
  if pid_len > max_pid_len then
    pid_start = pid_len - max_pid_len
    pid_len = max_pid_len
  end

  local ent
  if entropy ~= nil then
    ent = u32(entropy)
  else
    local ns = 0
    local sec = 0
    if type(posix.monotonic_sec) == "function" then
      local t = posix.monotonic_sec()
      if type(t) == "number" and finite(t) then
        local ft = math.floor(t)
        ns = u32(math.floor((t - ft) * 1e9))
        sec = u32(ft)
      end
    end
    shm_nonce = (shm_nonce + 1) % 4294967296
    ent = mix_u32(bxor(ns, sec, shm_entropy_seed, shm_nonce))
  end

  local mixed = mix_u32(bxor(u32(seq), u32(pid), ent))
  local seq_len = write_uint_digits(num_buf2, mixed)
  local allowed_seq = (SHM_NAME_MAX - 5) - pid_len
  if allowed_seq < 1 then allowed_seq = 1 end
  local seq_start = 0
  if seq_len > allowed_seq then
    seq_start = seq_len - allowed_seq
    seq_len = allowed_seq
  end

  shm_buf[0] = 47  -- '/'
  shm_buf[1] = 108 -- 'l'
  shm_buf[2] = 116 -- 't'
  shm_buf[3] = 95  -- '_'
  local pos = 4
  for i = 0, pid_len - 1 do
    shm_buf[pos + i] = num_buf[pid_start + i]
  end
  pos = pos + pid_len
  shm_buf[pos] = 95 -- '_'
  pos = pos + 1
  for i = 0, seq_len - 1 do
    shm_buf[pos + i] = num_buf2[seq_start + i]
  end
  pos = pos + seq_len
  return ffi.string(shm_buf, pos)
end

local function resolve_action(action)
  if action == nil then return "t", nil end
  if type(action) == "string" and VALID_ACTIONS[action] then
    return action, nil
  end
  return nil, "invalid KGP transmit action"
end

function Protocol.should_use_tmux(tmux_mode)
  if tmux_mode ~= nil then
    return tmux_mode ~= false
  end
  local tmux = os.getenv("TMUX")
  return tmux ~= nil and tmux ~= ""
end

local function wrap_tmux_ptr(src_ptr, src_len)
  local prefix = Protocol.TMUX_PREFIX
  local suffix = Protocol.TMUX_SUFFIX
  local prefix_len = #prefix
  local suffix_len = #suffix
  local dst = ensure_tmux(prefix_len + src_len * 2 + suffix_len)
  ffi.copy(dst, prefix, prefix_len)
  local o = prefix_len
  for i = 0, src_len - 1 do
    local b = src_ptr[i]
    if b == 27 then
      dst[o] = 27
      dst[o + 1] = 27
      o = o + 2
    else
      dst[o] = b
      o = o + 1
    end
  end
  ffi.copy(dst + o, suffix, suffix_len)
  return ffi.string(dst, o + suffix_len)
end

function Protocol.wrap_tmux(sequence)
  if type(sequence) ~= "string" then
    sequence = tostring(sequence or "")
  end
  return wrap_tmux_ptr(ffi.cast("const uint8_t *", sequence), #sequence)
end

function Protocol.apply_tmux(sequence, tmux_mode)
  if Protocol.should_use_tmux(tmux_mode) then
    return Protocol.wrap_tmux(sequence)
  end
  return sequence
end

local function finalize_apc_buf(pos, tmux_mode)
  if Protocol.should_use_tmux(tmux_mode) then
    return wrap_tmux_ptr(apc_buf, pos)
  end
  return ffi.string(apc_buf, pos)
end

local function build_apc(control, payload, tmux_mode)
  local pos = 0
  pos = apc_str(pos, Protocol.APC_START)
  pos = apc_str(pos, control or "")
  pos = apc_byte(pos, 59)
  if payload and #payload > 0 then
    pos = apc_str(pos, payload)
  end
  pos = apc_str(pos, Protocol.APC_END)
  return finalize_apc_buf(pos, tmux_mode)
end

Protocol.build_apc = build_apc

local function normalize_args(data, width, height, opts)
  if type(data) == "table" then
    opts = opts or data
    data = opts.data or opts.ptr or opts.pixels
    width = width or opts.width or opts.w or opts.s
    height = height or opts.height or opts.h or opts.v
  end
  opts = opts or {}
  return data, tonumber(width), tonumber(height), opts
end

local function resolve_params(width, height, opts)
  local fmt_raw = tonumber(opts.fmt or opts.format or 32)
  local id_raw = tonumber(opts.id or opts.image_id or 1)
  local w_raw = tonumber(width)
  local h_raw = tonumber(height)
  if not finite(fmt_raw) then fmt_raw = 32 end
  if not finite(id_raw) then id_raw = 1 end
  if not finite(w_raw) or not finite(h_raw) then
    return nil, nil, nil, nil, "width and height are required"
  end
  local fmt = math.floor(fmt_raw)
  local id = math.floor(id_raw)
  width = math.floor(w_raw)
  height = math.floor(h_raw)
  if width < 0 or height < 0 then
    return nil, nil, nil, nil, "width and height are required"
  end
  return fmt, id, width, height
end

local function resolve_data(data, width, height, opts, fmt)
  local explicit_len = opts.byte_size or opts.len or opts.data_len
  if type(data) == "string" then
    local len = #data
    if explicit_len ~= nil then
      local n = tonumber(explicit_len)
      if not finite(n) then
        return nil, nil, "invalid byte_size for string data"
      end
      len = math.floor(n)
      if len < 0 or len > #data then
        return nil, nil, "invalid byte_size for string data"
      end
    end
    return ffi.cast("const uint8_t *", data), len
  elseif type(data) == "cdata" then
    local ptr = ffi.cast("const uint8_t *", data)
    local len = explicit_len
    if len == nil then
      local bpp = nil
      if fmt == 32 then
        bpp = 4
      elseif fmt == 24 then
        bpp = 3
      end
      if bpp and width and height then
        len = width * height * bpp
      end
    end
    if len == nil then
      return nil, nil, "byte_size is required for cdata image data"
    end
    local n = tonumber(len)
    if not finite(n) then
      return nil, nil, "invalid image data byte_size"
    end
    len = math.floor(n)
    if len < 0 then return nil, nil, "invalid image data byte_size" end
    return ptr, len
  end
  return nil, nil, "unsupported image data type: " .. type(data)
end

-- Options for a=f transfers, shared by both transports: `edit_frame` is the
-- 1-based frame to write to (without it the terminal appends a new animation
-- frame); `replace` overwrites the pixels instead of alpha blending onto them.

local function continuation_template(is_frame, use_tmux)
  local esc = use_tmux and "\x1b\x1b" or "\x1b"
  local head = (use_tmux and Protocol.TMUX_PREFIX or "") .. esc .. "_G"
    .. (is_frame and "a=f," or "") .. "m="
  local text = head .. "0;"
  local bytes = ffi.new("uint8_t[?]", #text)
  ffi.copy(bytes, text, #text)
  return { bytes = bytes, len = #text, more_at = #head }
end

local CONTINUATION = {
  [false] = { [false] = continuation_template(false, false),
              [true] = continuation_template(false, true) },
  [true] = { [false] = continuation_template(true, false),
             [true] = continuation_template(true, true) },
}

local FIRST_CHUNK_OVERHEAD = 256
local CHUNK_OVERHEAD = 32

local function append_first_header(out, action, fmt, id, w, h, more, use_tmux, opts)
  if use_tmux then out:append_literal(Protocol.TMUX_PREFIX .. "\x1b") end
  out:append_literal(Protocol.APC_START)
  out:append_literal("a=")
  out:append_literal(action)
  out:append_literal(",f=")
  out:append_uint(fmt)
  out:append_literal(",s=")
  out:append_uint(w)
  out:append_literal(",v=")
  out:append_uint(h)
  out:append_literal(",i=")
  out:append_uint(id)
  if action == "f" then
    if opts.edit_frame ~= nil then
      out:append_literal(",r=")
      out:append_uint(opts.edit_frame)
    end
    if opts.replace then out:append_literal(",X=1") end
  end
  out:append_literal(more and ",t=d,q=2,m=1;" or ",t=d,q=2,m=0;")
end

-- Writes chunks to `out`, an OutBuf. Everything after the first header is
-- written byte-wise at integer offsets so that a multi-megabyte image doesn't
-- allocate a Lua object per chunk. With `sequences`, each chunk is also
-- returned as a string and `out` is rewound in between.
local function write_direct(out, sequences, data, width, height, opts)
  data, width, height, opts = normalize_args(data, width, height, opts)

  local action, action_err = resolve_action(opts.action)
  if not action then return nil, action_err end

  local fmt, id, use_w, use_h, param_err = resolve_params(width, height, opts)
  if not fmt then return nil, param_err end

  local ptr, byte_len, data_err = resolve_data(data, use_w, use_h, opts, fmt)
  if not ptr then return nil, data_err end

  local enc_len = base64.encoded_length(byte_len)
  if enc_len > 2147483647 then
    return nil, "encoded image size exceeds maximum"
  end

  local chunk_raw = tonumber(opts.chunk_size)
  local chunk_size = finite(chunk_raw) and math.floor(chunk_raw) or Protocol.MAX_CHUNK_BYTES
  if chunk_size > Protocol.MAX_CHUNK_BYTES then chunk_size = Protocol.MAX_CHUNK_BYTES end
  if chunk_size < 4 then chunk_size = 4 end
  local raw_size = math.floor(chunk_size / 4) * 3
  local chunk_count = byte_len == 0 and 1 or math.ceil(byte_len / raw_size)

  local start = out.pos
  local needed = enc_len + FIRST_CHUNK_OVERHEAD + chunk_count * CHUNK_OVERHEAD
  if sequences then needed = Protocol.MAX_CHUNK_BYTES + FIRST_CHUNK_OVERHEAD end
  if start + needed > out.cap then
    -- Only when growing: LuaJIT can't record a return through pcall.
    local room, room_err = pcall(out.ensure, out, needed)
    if not room then return nil, tostring(room_err) end
  end

  local use_tmux = Protocol.should_use_tmux(opts.tmux_mode)
  local template = CONTINUATION[action == "f"][use_tmux]
  local head, head_len, more_at = template.bytes, template.len, template.more_at
  local buf = ffi.cast("uint8_t *", out.buf)

  for i = 0, chunk_count - 1 do
    local raw_pos = i * raw_size
    local raw_len = byte_len - raw_pos
    if raw_len > raw_size then raw_len = raw_size end
    local more = i < chunk_count - 1

    local pos
    if i == 0 then
      append_first_header(out, action, fmt, id, use_w, use_h, more, use_tmux, opts)
      pos = out.pos
    else
      pos = out.pos
      for k = 0, head_len - 1 do buf[pos + k] = head[k] end
      if more then buf[pos + more_at] = 49 end
      pos = pos + head_len
    end

    pos = base64.encode_at(ptr, raw_pos, raw_len, buf, pos)

    if use_tmux then
      buf[pos] = 27
      pos = pos + 1
    end
    buf[pos] = 27
    buf[pos + 1] = 92
    pos = pos + 2
    if use_tmux then
      buf[pos] = 27
      buf[pos + 1] = 92
      pos = pos + 2
    end

    if sequences then
      sequences[i + 1] = ffi.string(buf + start, pos - start)
      pos = start
    end
    out.pos = pos
    out.len = pos
  end
  return out.pos - start
end

-- Appends the chunked t=d transfer to `out` (an OutBuf) without creating Lua
-- strings. Returns the number of bytes written; on error nothing is written.
function Protocol.write_direct(out, data, width, height, opts)
  return write_direct(out, nil, data, width, height, opts)
end

local string_out = OutBuf.new(Protocol.MAX_CHUNK_BYTES + FIRST_CHUNK_OVERHEAD)

function Protocol.transmit_direct(data, width, height, opts)
  local sequences = {}
  string_out:reset()
  local written, err = write_direct(string_out, sequences, data, width, height, opts)
  if not written then return nil, err end
  return table.concat(sequences), sequences
end

-- Creates a shared memory segment holding a copy of `len` bytes from `ptr` and
-- returns its name. On failure nothing is left behind.
function Protocol.create_shm(ptr, len)
  local pid = posix.getpid()
  local flags = bor(posix.O_CREAT, posix.O_RDWR, posix.O_EXCL)
  local fd, name, last_err, last_errno

  for _ = 1, 16 do
    shm_seq = shm_seq + 1
    name = format_shm_name(pid, shm_seq)
    fd, last_err, last_errno = posix.shm_open(name, flags, 384)
    if fd then break end
    if last_errno ~= posix.EEXIST then return nil, last_err, last_errno end
  end
  if not fd then
    return nil, last_err or "failed to create shared memory segment", last_errno
  end

  local ok, err, errno = posix.ftruncate(fd, len)
  if ok and posix.posix_fallocate then
    -- ftruncate leaves the segment sparse, so on a full /dev/shm the copy
    -- below would die with SIGBUS. Reserving the pages fails cleanly instead.
    ok, err, errno = posix.posix_fallocate(fd, 0, len)
  end
  if ok then
    local mapped
    mapped, err, errno = posix.mmap(
      nil, len, bor(posix.PROT_READ, posix.PROT_WRITE), posix.MAP_SHARED, fd, 0
    )
    ok = mapped ~= nil
    if ok then
      ffi.copy(mapped, ptr, len)
      ok, err, errno = posix.munmap(mapped, len)
    end
  end

  local closed, close_err, close_errno = posix.close(fd)
  if ok and not closed then
    ok, err, errno = nil, close_err, close_errno
  end
  if not ok then
    posix.shm_unlink(name)
    return nil, err, errno
  end
  return name
end

-- Returns the sequence, the segment name and the segment size.
function Protocol.transmit_shm(data, width, height, opts)
  data, width, height, opts = normalize_args(data, width, height, opts)

  local action, action_err = resolve_action(opts.action)
  if not action then return nil, action_err end

  local fmt, id, use_w, use_h, param_err = resolve_params(width, height, opts)
  if not fmt then return nil, param_err end

  local data_ptr, byte_len, data_err = resolve_data(data, use_w, use_h, opts, fmt)
  if not data_ptr then return nil, data_err end
  if byte_len <= 0 then
    return nil, "cannot create shared memory image with zero bytes"
  end

  local name, shm_err, shm_errno = Protocol.create_shm(data_ptr, byte_len)
  if not name then return nil, shm_err, shm_errno end

  local encoded_name, encode_err = base64.encode(name)
  if not encoded_name then
    posix.shm_unlink(name)
    return nil, encode_err
  end

  local pos = apc_str(0, Protocol.APC_START)
  pos = apc_str(pos, "a=")
  pos = apc_str(pos, action)
  pos = apc_str(pos, ",t=s,S=")
  pos = apc_int(pos, byte_len)
  pos = apc_str(pos, ",f=")
  pos = apc_int(pos, fmt)
  pos = apc_str(pos, ",s=")
  pos = apc_int(pos, use_w)
  pos = apc_str(pos, ",v=")
  pos = apc_int(pos, use_h)
  pos = apc_str(pos, ",i=")
  pos = apc_int(pos, id)
  if action == "f" then
    if opts.edit_frame ~= nil then
      pos = apc_str(pos, ",r=")
      pos = apc_int(pos, opts.edit_frame)
    end
    if opts.replace then pos = apc_str(pos, ",X=1") end
  end
  pos = apc_str(pos, ",q=2;")
  pos = apc_str(pos, encoded_name)
  pos = apc_str(pos, Protocol.APC_END)

  return finalize_apc_buf(pos, opts.tmux_mode), name, byte_len
end

function Protocol.transmit(data, width, height, opts)
  if type(data) == "table" and opts == nil then
    opts = data
  end
  opts = opts or {}
  local mode = opts.mode or opts.transmit_mode
  if mode == "direct" or mode == "t=d" or opts.direct then
    return Protocol.transmit_direct(data, width, height, opts)
  end
  return Protocol.transmit_shm(data, width, height, opts)
end

function Protocol.place(a, b, c, d, e, f, g)
  local image_id, placement_id, x, y, cols, rows, z, tmux_mode
  if type(a) == "table" then
    image_id = a.image_id or a.id or a.i
    placement_id = a.placement_id or a.pid or a.p
    x = a.x or a.col
    y = a.y or a.row
    cols = a.cols or a.c
    rows = a.rows or a.r
    z = a.z
    tmux_mode = a.tmux_mode
  else
    image_id = a
    placement_id = b
    x = c
    y = d
    cols = e
    rows = f
    if type(g) == "table" then
      if g.image_id ~= nil then
        image_id = g.image_id
      elseif g.id ~= nil then
        image_id = g.id
      elseif g.i ~= nil then
        image_id = g.i
      end
      if g.placement_id ~= nil then
        placement_id = g.placement_id
      elseif g.pid ~= nil then
        placement_id = g.pid
      elseif g.p ~= nil then
        placement_id = g.p
      end
      if g.x ~= nil then
        x = g.x
      elseif g.col ~= nil then
        x = g.col
      end
      if g.y ~= nil then
        y = g.y
      elseif g.row ~= nil then
        y = g.row
      end
      if g.cols ~= nil then
        cols = g.cols
      elseif g.c ~= nil then
        cols = g.c
      end
      if g.rows ~= nil then
        rows = g.rows
      elseif g.r ~= nil then
        rows = g.r
      end
      z = g.z
      tmux_mode = g.tmux_mode
    elseif g ~= nil then
      z = g
    end
  end

  if image_id == nil or placement_id == nil or x == nil or y == nil
    or cols == nil or rows == nil then
    return nil, "place requires image_id, placement_id, x, y, cols, rows"
  end

  local pos = apc_str(0, Protocol.APC_START)
  pos = apc_str(pos, "a=p,i=")
  pos = apc_int(pos, image_id)
  pos = apc_str(pos, ",p=")
  pos = apc_int(pos, placement_id)
  pos = apc_str(pos, ",c=")
  pos = apc_int(pos, cols)
  pos = apc_str(pos, ",r=")
  pos = apc_int(pos, rows)
  if z ~= nil then
    pos = apc_str(pos, ",z=")
    pos = apc_int(pos, z)
  end
  pos = apc_str(pos, ",C=1,q=2;")
  pos = apc_str(pos, Protocol.APC_END)

  local apc = finalize_apc_buf(pos, tmux_mode)

  local cpos = apc_str(0, "\x1b[")
  cpos = apc_int(cpos, y)
  cpos = apc_byte(cpos, 59)
  cpos = apc_int(cpos, x)
  cpos = apc_byte(cpos, 72)
  cpos = apc_str(cpos, apc)
  return ffi.string(apc_buf, cpos)
end

local function resolve_tmux_option(arg)
  if type(arg) == "table" then return arg.tmux_mode end
  if type(arg) == "boolean" then return arg end
  return nil
end

function Protocol.delete_placement(id, placement_id, opts)
  if id == nil or placement_id == nil then
    return nil, "delete_placement requires image id and placement id"
  end
  local pos = apc_str(0, Protocol.APC_START)
  pos = apc_str(pos, "a=d,d=i,i=")
  pos = apc_int(pos, id)
  pos = apc_str(pos, ",p=")
  pos = apc_int(pos, placement_id)
  pos = apc_str(pos, ",q=2;")
  pos = apc_str(pos, Protocol.APC_END)
  return finalize_apc_buf(pos, resolve_tmux_option(opts))
end

function Protocol.delete_image(id, opts)
  if id == nil then
    return nil, "delete_image requires image id"
  end
  local pos = apc_str(0, Protocol.APC_START)
  pos = apc_str(pos, "a=d,d=I,i=")
  pos = apc_int(pos, id)
  pos = apc_str(pos, ",q=2;")
  pos = apc_str(pos, Protocol.APC_END)
  return finalize_apc_buf(pos, resolve_tmux_option(opts))
end

function Protocol.delete_all(opts)
  local pos = apc_str(0, Protocol.APC_START)
  pos = apc_str(pos, "a=d,d=A,q=2;")
  pos = apc_str(pos, Protocol.APC_END)
  return finalize_apc_buf(pos, resolve_tmux_option(opts))
end

Protocol.direct = Protocol.transmit_direct
Protocol.shm = Protocol.transmit_shm
Protocol.placement = Protocol.place

Protocol.format_shm_name = format_shm_name
Protocol.shm_name = format_shm_name

return Protocol
