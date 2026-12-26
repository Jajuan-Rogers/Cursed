local ffi = require("ffi")

local ok_cdef, cdef_err = pcall(ffi.cdef, [[
typedef struct MediaDecoder MediaDecoder;

MediaDecoder *media_open(const char *path, int target_w, int target_h);
int media_resize(MediaDecoder *d, int target_w, int target_h);
int media_src_width(MediaDecoder *d);
int media_src_height(MediaDecoder *d);
int media_width(MediaDecoder *d);
int media_height(MediaDecoder *d);
double media_fps(MediaDecoder *d);
double media_duration(MediaDecoder *d);
int media_next_frame(MediaDecoder *d, uint8_t *out_rgba, double *out_pts);
int media_seek(MediaDecoder *d, double seconds);
void media_close(MediaDecoder *d);
]])
if not ok_cdef and not tostring(cdef_err):match("redefine") then
  error(cdef_err, 0)
end

local function source_dir()
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  return source:match("^(.*)[/\\][^/\\]+$")
end

local function load_shim()
  local dir = source_dir()
  local ext = ffi.os == "OSX" and ".dylib" or ".so"
  local shim_name = "libmedia_shim" .. ext
  local candidates = {}
  local env_path = os.getenv("CURSED_MEDIA_SHIM")
  if env_path and env_path ~= "" then
    candidates[#candidates + 1] = env_path
  end
  if dir then
    candidates[#candidates + 1] = dir .. "/../../" .. shim_name
    candidates[#candidates + 1] = dir .. "/../" .. shim_name
  end
  candidates[#candidates + 1] = "./" .. shim_name
  candidates[#candidates + 1] = shim_name

  local last_err
  local tried = {}
  for i = 1, #candidates do
    local path = candidates[i]
    if not tried[path] then
      tried[path] = true
      local ok, lib = pcall(ffi.load, path)
      if ok and lib then return lib end
      last_err = lib
    end
  end
  error("failed to load " .. shim_name .. " (run `make shim`): "
    .. tostring(last_err), 2)
end

local lib = load_shim()

local Decoder = {}
Decoder.__index = Decoder

local function to_int(value, default)
  local number = tonumber(value)
  if not number then return default or 0 end
  return math.floor(number)
end

function Decoder.open(path, opts, target_h_arg)
  if type(path) ~= "string" or #path == 0 then
    return nil, "media path is required"
  end
  if type(opts) == "number" then
    opts = { target_w = opts, target_h = target_h_arg }
  end
  opts = opts or {}

  local target_w = to_int(opts.target_w or opts.width or 0, 0)
  local target_h = to_int(opts.target_h or opts.height or 0, 0)

  local handle = lib.media_open(path, target_w, target_h)
  if handle == nil then
    return nil, "failed to open media: " .. path
  end

  ffi.gc(handle, lib.media_close)

  local width = tonumber(lib.media_width(handle)) or 0
  local height = tonumber(lib.media_height(handle)) or 0
  local needed = width * height * 4
  if needed < 4 then needed = 4 end

  local buf = ffi.new("uint8_t[?]", needed)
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

function Decoder:resize(target_w, target_h)
  if self.closed or not self.handle then
    return nil, "closed"
  end
  local w = to_int(target_w, 0)
  local h = to_int(target_h, 0)
  local rc = tonumber(lib.media_resize(self.handle, w, h))
  if rc ~= 0 then
    return nil, "resize failed"
  end
  local new_w = tonumber(lib.media_width(self.handle)) or 0
  local new_h = tonumber(lib.media_height(self.handle)) or 0
  local needed = new_w * new_h * 4
  if needed > self.cap then
    local buf = ffi.new("uint8_t[?]", needed)
    self.buf = buf
    self.ptr = ffi.cast("uint8_t *", buf)
    self.cap = needed
  end
  return true
end

function Decoder:seek(seconds)
  if self.closed or not self.handle then
    return nil, "closed"
  end
  local sec = tonumber(seconds) or 0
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
