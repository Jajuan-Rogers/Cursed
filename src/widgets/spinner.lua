local function source_dir_of(path)
  local i = #path
  while i > 0 do
    local b = string.byte(path, i)
    if b == 47 or b == 92 then return string.sub(path, 1, i - 1) end
    i = i - 1
  end
  return nil
end

local function load_widget(file)
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source_dir_of(source)
  if dir then
    local loader, err = loadfile(dir .. "/" .. file)
    if loader then return loader() end
    error(err, 0)
  end
  return require("src.widgets." .. string.sub(file, 1, #file - 4))
end

local function load_relative(full_name, alt_name, relative_path)
  local loaded = package.loaded[full_name]
  if loaded and loaded ~= true then return loaded end
  loaded = package.loaded[alt_name]
  if loaded and loaded ~= true then return loaded end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source_dir_of(source)
  if dir then
    local loader, err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      package.loaded[alt_name] = mod
      return mod
    end
    error(err, 0)
  end
  return require(full_name)
end

local Common = load_widget("common.lua")
local Block = load_widget("block.lua")
local posix = load_relative("src.ffi.posix", "ffi.posix", "../ffi/posix.lua")

local PRESETS = {
  dots = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
  dots2 = { "⣾", "⣽", "⣻", "⢿", "⡿", "⣟", "⣯", "⣷" },
  line = { "-", "\\", "|", "/" },
  arc = { "◜", "◠", "◝", "◞", "◡", "◟" },
  bouncing_bar = {
    "[    ]", "[=   ]", "[==  ]", "[=== ]",
    "[====]", "[ ===]", "[  ==]", "[   =]",
  },
  pulse = { "·", "•", "●", "•" },
  moon = { "🌑", "🌒", "🌓", "🌔", "🌕", "🌖", "🌗", "🌘" },
  ascii = { "|", "/", "-", "\\" },
}

local PRESET_NAMES = {
  "dots", "dots2", "line", "arc", "bouncing_bar", "pulse", "moon", "ascii",
}

local SPINNER = {}
SPINNER.__index = SPINNER

SPINNER.presets = PRESETS
SPINNER.names = PRESET_NAMES
SPINNER.PRESETS = PRESETS

function SPINNER.preset_frames(name)
  return PRESETS[name or "dots"] or PRESETS.dots
end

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

local function finite(value)
  return value ~= nil and value == value
    and value ~= math.huge and value ~= -math.huge
end

function SPINNER.new(a, b)
  local opts
  if type(a) == "string" then
    opts = type(b) == "table" and b or {}
    opts.preset = a
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local preset = opts.preset or opts.name or opts.spinner or "dots"
  local frames = opts.frames
  if frames == nil then
    frames = PRESETS[preset] or PRESETS.dots
  end
  if type(frames) == "string" then
    frames = { frames }
  end
  local ascii = opts.ascii == true or opts.utf8 == false or opts.encoding == "ascii"
  if ascii then
    frames = PRESETS.ascii
    preset = "ascii"
  elseif preset ~= "ascii" and opts.frames == nil then
    frames = PRESETS[preset] or PRESETS.dots
  end

  local raw_interval = opts.interval
  if raw_interval == nil and opts.fps ~= nil then
    local fps = tonumber(opts.fps)
    if finite(fps) and fps > 0 then raw_interval = 1 / fps end
  end
  local interval = tonumber(raw_interval)
  if not finite(interval) or interval <= 0 then interval = 0.1 end

  local fg, bg, attrs = Common.style_parts(opts.style)
  if opts.fg ~= nil then fg = tonumber(opts.fg) or fg end
  if opts.bg ~= nil then bg = tonumber(opts.bg) or bg end
  if opts.attrs ~= nil then attrs = tonumber(opts.attrs) or attrs end

  return setmetatable({
    preset = preset,
    frames = frames,
    interval = interval,
    ascii = ascii,
    style = opts.style,
    fg = fg,
    bg = bg,
    attrs = attrs,
    block = as_block(opts.block),
    now_fn = opts.now_fn,
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, SPINNER)
end

function SPINNER:get_frame(now_sec)
  local frames = self.frames
  local count = #frames
  if count == 0 then return " " end
  local now = tonumber(now_sec)
  if now == nil then
    if type(self.now_fn) == "function" then
      now = tonumber(self.now_fn())
    else
      now = posix.monotonic_sec() or 0
    end
  end
  local interval = self.interval
  local index
  if finite(now) and finite(interval) and interval > 0 then
    index = math.floor(now / interval) % count + 1
    if index ~= index or index < 1 or index > count then index = 1 end
  else
    index = 1
  end
  return frames[index]
end

SPINNER.frame = SPINNER.get_frame
SPINNER.next_frame = SPINNER.get_frame

function SPINNER:append_to(outbuf, now_sec)
  outbuf:append_literal(self:get_frame(now_sec))
  return outbuf.pos
end

function SPINNER:render(frame, rect, state)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  local buffer = frame.buffer
  local inner = rect
  if self.block then
    self.block:render(frame, rect)
    inner = self.block:inner(rect, self._inner_rect)
  end
  local ix = Common.to_int(inner.x, 1)
  local iy = Common.to_int(inner.y, 1)
  local iw = Common.non_negative(inner.width)
  local ih = Common.non_negative(inner.height)
  if iw <= 0 or ih <= 0 then return false end
  local now
  if type(state) == "table" and state.now ~= nil then now = state.now end
  local glyph = self:get_frame(now)
  buffer:set_string(ix, iy, glyph, self.fg, self.bg, self.attrs, iw)
  return true
end

SPINNER.render_stateful = SPINNER.render

return SPINNER
