local ffi = require("ffi")

local CDEF = [[
typedef struct MediaDecoder MediaDecoder;

MediaDecoder *media_open(const char *path, int target_w, int target_h);
MediaDecoder *media_open_ex(const char *path, int target_w, int target_h,
  const char *protocol_whitelist);
int media_resize(MediaDecoder *d, int target_w, int target_h);
int media_src_width(MediaDecoder *d);
int media_src_height(MediaDecoder *d);
int media_width(MediaDecoder *d);
int media_height(MediaDecoder *d);
double media_fps(MediaDecoder *d);
double media_duration(MediaDecoder *d);
int media_next_frame(MediaDecoder *d, uint8_t *out_rgba, double *out_pts);
int media_skip_frame(MediaDecoder *d, double *out_pts);
int media_scale_current_frame(MediaDecoder *d, uint8_t *out_rgba);
int media_seek(MediaDecoder *d, double seconds);
void media_close(MediaDecoder *d);
]]
local ok_cdef, cdef_err = pcall(ffi.cdef, CDEF)
if not ok_cdef and not tostring(cdef_err):match("redefine") then
  error(cdef_err, 0)
end

-- Mirrors csrc/media_limits.h (checked by `make check-abi`).
local MAX_DIM = 16384
local MAX_RGBA_BYTES = 256 * 1024 * 1024

local function source_dir()
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  return source:match("^(.*)[/\\][^/\\]+$")
end

local function load_shim()
  local ext = ffi.os == "OSX" and ".dylib" or ".so"
  local shim_name = "libmedia_shim" .. ext
  local env_path = os.getenv("CURSED_MEDIA_SHIM")
  if env_path and env_path ~= "" then
    local ok, lib = pcall(ffi.load, env_path)
    if ok and lib then return lib end
    return nil, "failed to load CURSED_MEDIA_SHIM=" .. env_path .. ": " .. tostring(lib)
  end
  local dir = source_dir()
  local candidates = {}
  if dir then
    candidates[#candidates + 1] = dir .. "/../../" .. shim_name
    candidates[#candidates + 1] = dir .. "/../" .. shim_name
  end
  candidates[#candidates + 1] = shim_name

  local errors = {}
  local tried = {}
  for i = 1, #candidates do
    local path = candidates[i]
    if not tried[path] then
      tried[path] = true
      local ok, lib = pcall(ffi.load, path)
      if ok and lib then return lib end
      errors[#errors + 1] = path .. ": " .. tostring(lib)
    end
  end
  return nil, "failed to load " .. shim_name .. " (run `make shim`): "
    .. table.concat(errors, "; ")
end

local lib = nil

local function ensure_shim()
  if lib then return true end
  local loaded, load_err = load_shim()
  if not loaded then return nil, load_err end
  -- A stale build would silently drop the protocol restriction.
  local current = pcall(function()
    return loaded.media_open_ex, loaded.media_scale_current_frame
  end)
  if not current then
    return nil, "libmedia_shim is out of date (run `make shim`)"
  end
  lib = loaded
  return true
end

local Decoder = {}
Decoder.__index = Decoder
Decoder.CDEF = CDEF
Decoder.MAX_DIM = MAX_DIM
Decoder.MAX_RGBA_BYTES = MAX_RGBA_BYTES

local function finite_number(value)
  local number = tonumber(value)
  if not number or number ~= number
    or number == math.huge or number == -math.huge then
    return nil
  end
  return number
end

local function check_rgba_bounds(w, h)
  local fw = finite_number(w)
  local fh = finite_number(h)
  if not fw or not fh then return nil, "invalid frame dimensions" end
  fw = math.floor(fw)
  fh = math.floor(fh)
  if fw <= 0 or fh <= 0 or fw > MAX_DIM or fh > MAX_DIM then
    return nil, "frame dimensions out of bounds"
  end
  local needed = fw * fh * 4
  if needed <= 0 or needed > MAX_RGBA_BYTES then
    return nil, "frame buffer exceeds maximum size"
  end
  return needed
end

local function parse_target_dim(value)
  if value == nil then return 0 end
  local fw = finite_number(value)
  if not fw then return nil end
  return math.floor(fw)
end

function Decoder.open(path, opts, target_h_arg)
  if type(path) ~= "string" or #path == 0 then
    return nil, "media path is required"
  end
  if type(opts) == "number" then
    opts = { target_w = opts, target_h = target_h_arg }
  end
  opts = opts or {}

  local raw_w = opts.target_w
  if raw_w == nil then raw_w = opts.width end
  local raw_h = opts.target_h
  if raw_h == nil then raw_h = opts.height end
  local target_w = parse_target_dim(raw_w)
  local target_h = parse_target_dim(raw_h)
  if not target_w or not target_h then
    return nil, "invalid target dimensions"
  end
  if target_w > MAX_DIM or target_h > MAX_DIM then
    return nil, "target dimensions out of bounds"
  end
  if target_w <= 0 or target_h <= 0 then
    target_w, target_h = 0, 0
  elseif target_w * target_h * 4 > MAX_RGBA_BYTES then
    return nil, "frame buffer exceeds maximum size"
  end

  -- nil keeps the shim default ("file"); widening is always explicit.
  local protocols = opts.protocol_whitelist
  if protocols ~= nil and (type(protocols) ~= "string" or #protocols == 0) then
    return nil, "invalid protocol_whitelist"
  end

  local shim_ok, shim_err = ensure_shim()
  if not shim_ok then return nil, shim_err end

  local handle = lib.media_open_ex(path, target_w, target_h, protocols)
  if handle == nil then
    return nil, "failed to open media: " .. path
  end

  ffi.gc(handle, lib.media_close)

  local width = tonumber(lib.media_width(handle)) or 0
  local height = tonumber(lib.media_height(handle)) or 0
  local needed, bound_err = check_rgba_bounds(width, height)
  if not needed then
    ffi.gc(handle, nil)
    lib.media_close(handle)
    return nil, bound_err
  end

  local ok_alloc, buf = pcall(ffi.new, "uint8_t[?]", needed)
  if not ok_alloc or not buf then
    ffi.gc(handle, nil)
    lib.media_close(handle)
    return nil, "allocation failed"
  end
  local ptr = ffi.cast("uint8_t *", buf)
  local pts = ffi.new("double[1]")

  local self = setmetatable({
    handle = handle,
    path = path,
    buf = buf,
    ptr = ptr,
    cap = needed,
    pts = pts,
    closed = false,
    frames_decoded = 0,
  }, Decoder)

  return self
end

Decoder.new = Decoder.open

function Decoder:width()
  if self.closed or not self.handle then return 0 end
  return tonumber(lib.media_width(self.handle)) or 0
end

function Decoder:height()
  if self.closed or not self.handle then return 0 end
  return tonumber(lib.media_height(self.handle)) or 0
end

function Decoder:src_width()
  if self.closed or not self.handle then return 0 end
  return tonumber(lib.media_src_width(self.handle)) or 0
end

function Decoder:src_height()
  if self.closed or not self.handle then return 0 end
  return tonumber(lib.media_src_height(self.handle)) or 0
end

function Decoder:fps()
  if self.closed or not self.handle then return 0.0 end
  return tonumber(lib.media_fps(self.handle)) or 0.0
end

function Decoder:duration()
  if self.closed or not self.handle then return 0.0 end
  return tonumber(lib.media_duration(self.handle)) or 0.0
end

function Decoder:next_frame()
  if self.closed or not self.handle then
    return nil, "closed"
  end
  local rc = tonumber(lib.media_next_frame(self.handle, self.buf, self.pts))
  if rc == 1 then
    self.frames_decoded = self.frames_decoded + 1
    return self.ptr, tonumber(self.pts[0]) or 0.0
  elseif rc == 0 then
    return nil, "eof"
  end
  return nil, "decode error"
end

function Decoder:skip_frame()
  if self.closed or not self.handle then
    return nil, "closed"
  end
  local rc = tonumber(lib.media_skip_frame(self.handle, self.pts))
  if rc == 1 then
    self.frames_decoded = self.frames_decoded + 1
    return true, tonumber(self.pts[0]) or 0.0
  elseif rc == 0 then
    return nil, "eof"
  end
  return nil, "decode error"
end

function Decoder:scale_current_frame()
  if self.closed or not self.handle then
    return nil, "closed"
  end
  if lib.media_scale_current_frame(self.handle, self.buf) ~= 0 then
    return nil, "no decoded frame"
  end
  return self.ptr
end

function Decoder:resize(target_w, target_h)
  if self.closed or not self.handle then
    return nil, "closed"
  end
  local w = parse_target_dim(target_w)
  local h = parse_target_dim(target_h)
  if not w or not h then
    return nil, "invalid resize dimensions"
  end
  if w > MAX_DIM or h > MAX_DIM then
    return nil, "resize dimensions out of bounds"
  end
  if w <= 0 or h <= 0 then w, h = 0, 0 end
  local eff_w, eff_h = w, h
  if eff_w <= 0 or eff_h <= 0 then
    eff_w = tonumber(lib.media_src_width(self.handle)) or 0
    eff_h = tonumber(lib.media_src_height(self.handle)) or 0
  end
  local needed, bound_err = check_rgba_bounds(eff_w, eff_h)
  if not needed then
    return nil, bound_err
  end
  local next_buf, next_ptr, next_cap
  if needed > self.cap then
    local ok_alloc, alloc_buf = pcall(ffi.new, "uint8_t[?]", needed)
    if not ok_alloc or not alloc_buf then
      return nil, "allocation failed"
    end
    next_buf = alloc_buf
    next_ptr = ffi.cast("uint8_t *", alloc_buf)
    next_cap = needed
  end
  local rc = tonumber(lib.media_resize(self.handle, w, h))
  if rc ~= 0 then
    return nil, "resize failed"
  end
  local new_w = tonumber(lib.media_width(self.handle)) or 0
  local new_h = tonumber(lib.media_height(self.handle)) or 0
  local post_needed, post_err = check_rgba_bounds(new_w, new_h)
  if not post_needed then
    return nil, post_err
  end
  local final_cap = next_cap or self.cap
  if post_needed > final_cap then
    local ok_alloc, alloc_buf = pcall(ffi.new, "uint8_t[?]", post_needed)
    if not ok_alloc or not alloc_buf then
      return nil, "allocation failed"
    end
    next_buf = alloc_buf
    next_ptr = ffi.cast("uint8_t *", alloc_buf)
    next_cap = post_needed
  end
  if next_buf then
    self.buf = next_buf
    self.ptr = next_ptr
    self.cap = next_cap
  end
  return true
end

function Decoder:seek(seconds)
  if self.closed or not self.handle then
    return nil, "closed"
  end
  local sec = finite_number(seconds)
  if sec == nil then
    return nil, "invalid seek timestamp"
  end
  local rc = tonumber(lib.media_seek(self.handle, sec))
  if rc ~= 0 then
    return nil, "seek failed"
  end
  return true
end

function Decoder:rewind()
  return self:seek(0)
end

function Decoder:close()
  if self.closed or not self.handle then
    self.closed = true
    self.handle = nil
    return true
  end
  local handle = self.handle
  self.handle = nil
  self.closed = true
  self.buf = nil
  self.ptr = nil
  self.pts = nil
  self.cap = 0
  ffi.gc(handle, nil)
  lib.media_close(handle)
  return true
end

return Decoder
