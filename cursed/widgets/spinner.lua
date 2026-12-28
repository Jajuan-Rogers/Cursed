local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")
local Sanitize = require("cursed.core.sanitize")
local posix = require("cursed.ffi.posix")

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
  if opts.frames ~= nil then
    local safe = {}
    for i = 1, #frames do safe[i] = Sanitize.text(frames[i]) end
    frames = safe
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
