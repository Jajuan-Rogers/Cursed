local ffi = require("ffi")
local bit = require("bit")
local bor = bit.bor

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

local Protocol = {}

Protocol.APC_START = "\x1b_G"
Protocol.APC_END = "\x1b\\"
Protocol.TMUX_PREFIX = "\x1bPtmux;"
Protocol.TMUX_SUFFIX = "\x1b\\"
Protocol.MAX_CHUNK_BYTES = 4096

local shm_seq = 0

local SHM_NAME_MAX = 24

local function format_shm_name(pid, seq)
  local pid_text = string.format("%.0f", math.floor(tonumber(pid) or 0))
  local seq_text = string.format("%.0f", math.floor(tonumber(seq) or 0))
  local allowed_seq = (SHM_NAME_MAX - 4) - #pid_text - 1
  if allowed_seq < 1 then allowed_seq = 1 end
  if #seq_text > allowed_seq then
    seq_text = seq_text:sub(-allowed_seq)
  end
  return "/lt_" .. pid_text .. "_" .. seq_text
end

local function int_str(value)
  return string.format("%d", math.floor(tonumber(value) or 0))
end

function Protocol.should_use_tmux(tmux_mode)
  if tmux_mode ~= nil then
    return tmux_mode ~= false
  end
  local tmux = os.getenv("TMUX")
  return tmux ~= nil and tmux ~= ""
end

function Protocol.wrap_tmux(sequence)
  local doubled = sequence:gsub("\27", "\27\27")
  return Protocol.TMUX_PREFIX .. doubled .. Protocol.TMUX_SUFFIX
end

function Protocol.apply_tmux(sequence, tmux_mode)
  if Protocol.should_use_tmux(tmux_mode) then
    return Protocol.wrap_tmux(sequence)
  end
  return sequence
end

local function build_apc(control, payload, tmux_mode)
  local sequence = Protocol.APC_START .. control .. ";" .. (payload or "") .. Protocol.APC_END
  return Protocol.apply_tmux(sequence, tmux_mode)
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
  local fmt = math.floor(tonumber(opts.fmt or opts.format or 32) or 32)
  local id = math.floor(tonumber(opts.id or opts.image_id or 1) or 1)
  width = math.floor(tonumber(width) or -1)
  height = math.floor(tonumber(height) or -1)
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
      len = math.floor(tonumber(explicit_len) or -1)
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
    len = math.floor(tonumber(len) or -1)
    if len < 0 then return nil, nil, "invalid image data byte_size" end
    return ptr, len
  end
  return nil, nil, "unsupported image data type: " .. type(data)
end

function Protocol.transmit_direct(data, width, height, opts)
  data, width, height, opts = normalize_args(data, width, height, opts)

  local fmt, id, use_w, use_h, param_err = resolve_params(width, height, opts)
  if not fmt then return nil, param_err end

  local ptr, byte_len, data_err = resolve_data(data, use_w, use_h, opts, fmt)
  if not ptr then return nil, data_err end

  local enc_len = base64.encoded_length(byte_len)
  local enc_buf = ffi.new("uint8_t[?]", enc_len > 0 and enc_len or 1)
  if enc_len > 0 then
    local written, encode_err = base64.encode_into(ptr, byte_len, enc_buf)
    if not written then return nil, encode_err end
  end

  local chunk_size = math.floor(tonumber(opts.chunk_size) or Protocol.MAX_CHUNK_BYTES)
  if chunk_size > Protocol.MAX_CHUNK_BYTES then chunk_size = Protocol.MAX_CHUNK_BYTES end
  if chunk_size < 4 then chunk_size = 4 end
  chunk_size = chunk_size - (chunk_size % 4)
  if chunk_size < 4 then chunk_size = 4 end

  local chunk_count = enc_len == 0 and 1 or math.ceil(enc_len / chunk_size)
  local action = tostring(opts.action or "t")
  local tmux_mode = opts.tmux_mode
  local sequences = {}

  for i = 0, chunk_count - 1 do
    local offset = i * chunk_size
    local chunk_len = enc_len - offset
    if chunk_len < 0 then chunk_len = 0 end
    if chunk_len > chunk_size then chunk_len = chunk_size end

    local is_last = (i == chunk_count - 1)
    local m = is_last and 0 or 1
    local control
    if i == 0 then
      control = "a=" .. action
        .. ",f=" .. int_str(fmt)
        .. ",s=" .. int_str(use_w)
        .. ",v=" .. int_str(use_h)
        .. ",i=" .. int_str(id)
        .. ",t=d,q=2,m=" .. int_str(m)
    else
      control = "m=" .. int_str(m)
    end

    local payload = ""
    if chunk_len > 0 then
      payload = ffi.string(enc_buf + offset, chunk_len)
    end
    sequences[i + 1] = build_apc(control, payload, tmux_mode)
  end

  return table.concat(sequences), sequences
end

function Protocol.transmit_shm(data, width, height, opts)
  data, width, height, opts = normalize_args(data, width, height, opts)

  local fmt, id, use_w, use_h, param_err = resolve_params(width, height, opts)
  if not fmt then return nil, param_err end

  local data_ptr, byte_len, data_err = resolve_data(data, use_w, use_h, opts, fmt)
  if not data_ptr then return nil, data_err end
  if byte_len <= 0 then
    return nil, "cannot create shared memory image with zero bytes"
  end

  local pid = posix.getpid()
  local flags = bor(posix.O_CREAT, posix.O_RDWR, posix.O_EXCL)
  local fd, name, last_err

  for _ = 1, 16 do
    shm_seq = shm_seq + 1
    name = format_shm_name(pid, shm_seq)
    local opened, open_err, open_errno = posix.shm_open(name, flags, 384)
    if opened then
      fd = opened
      break
    end
    last_err = open_err
    if open_errno ~= posix.EEXIST then
      return nil, open_err
    end
  end

  if not fd then
    return nil, last_err or "failed to create shared memory segment"
  end

  local ok, err = posix.ftruncate(fd, byte_len)
  if not ok then
    posix.close(fd)
    posix.shm_unlink(name)
    return nil, err
  end

  local mapped, map_err = posix.mmap(
    nil, byte_len,
    bor(posix.PROT_READ, posix.PROT_WRITE),
    posix.MAP_SHARED,
    fd, 0
  )
  if not mapped then
    posix.close(fd)
    posix.shm_unlink(name)
    return nil, map_err
  end

  if type(data) == "string" then
    ffi.copy(mapped, data, byte_len)
  else
    ffi.copy(mapped, data_ptr, byte_len)
  end

  local unmapped, unmap_err = posix.munmap(mapped, byte_len)
  if not unmapped then
    posix.close(fd)
    posix.shm_unlink(name)
    return nil, unmap_err
  end

  local closed, close_err = posix.close(fd)
  if not closed then
    posix.shm_unlink(name)
    return nil, close_err
  end

  local encoded_name, encode_err = base64.encode(name)
  if not encoded_name then
    posix.shm_unlink(name)
    return nil, encode_err
  end

  local action = tostring(opts.action or "t")
  local control = "a=" .. action
    .. ",t=s,S=" .. int_str(byte_len)
    .. ",f=" .. int_str(fmt)
    .. ",s=" .. int_str(use_w)
    .. ",v=" .. int_str(use_h)
    .. ",i=" .. int_str(id)
    .. ",q=2"

  return build_apc(control, encoded_name, opts.tmux_mode), name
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
  local opts
  if type(a) == "table" then
    opts = a
  else
    opts = {
      image_id = a,
      placement_id = b,
      x = c,
      y = d,
      cols = e,
      rows = f,
    }
    if type(g) == "table" then
      for k, v in pairs(g) do
        opts[k] = v
      end
    elseif g ~= nil then
      opts.z = g
    end
  end

  local image_id = opts.image_id or opts.id or opts.i
  local placement_id = opts.placement_id or opts.pid or opts.p
  local x = opts.x or opts.col
  local y = opts.y or opts.row
  local cols = opts.cols or opts.c
  local rows = opts.rows or opts.r
  local z = opts.z

  if image_id == nil or placement_id == nil or x == nil or y == nil
    or cols == nil or rows == nil then
    return nil, "place requires image_id, placement_id, x, y, cols, rows"
  end

  local control = "a=p"
    .. ",i=" .. int_str(image_id)
    .. ",p=" .. int_str(placement_id)
    .. ",c=" .. int_str(cols)
    .. ",r=" .. int_str(rows)
  if z ~= nil then
    control = control .. ",z=" .. int_str(z)
  end
  control = control .. ",C=1,q=2"

  local cursor = "\x1b[" .. int_str(y) .. ";" .. int_str(x) .. "H"
  local apc = build_apc(control, "", opts.tmux_mode)
  return cursor .. apc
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
  local control = "a=d,d=i"
    .. ",i=" .. int_str(id)
    .. ",p=" .. int_str(placement_id)
    .. ",q=2"
  return build_apc(control, "", resolve_tmux_option(opts))
end

function Protocol.delete_image(id, opts)
  if id == nil then
    return nil, "delete_image requires image id"
  end
  local control = "a=d,d=I,i=" .. int_str(id) .. ",q=2"
  return build_apc(control, "", resolve_tmux_option(opts))
end

function Protocol.delete_all(opts)
  return build_apc("a=d,d=A,q=2", "", resolve_tmux_option(opts))
end

Protocol.direct = Protocol.transmit_direct
Protocol.shm = Protocol.transmit_shm
Protocol.placement = Protocol.place

Protocol.format_shm_name = format_shm_name
Protocol.shm_name = format_shm_name

return Protocol
