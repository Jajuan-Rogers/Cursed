local ffi = require("ffi")
local function source_dir_of(path)
  local i = #path
  while i > 0 do
    local b = string.byte(path, i)
    if b == 47 or b == 92 then return string.sub(path, 1, i - 1) end
    i = i - 1
  end
  return nil
end

local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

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

local function load_core(short_name, relative_path)
  local full_name = "src.core." .. short_name
  local alt_name = "core." .. short_name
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
      package.loaded["src.core." .. short_name] = mod
      package.loaded["core." .. short_name] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.core." .. short_name)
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
local Spinner = load_widget("spinner.lua")
local cell = load_core("cell", "../core/cell.lua")
local OutBuf = load_core("outbuf", "../core/outbuf.lua")
local Console = load_core("console", "../core/console.lua")
local posix = load_relative("src.ffi.posix", "ffi.posix", "../ffi/posix.lua")

local unpack = table.unpack or unpack

local function pack(...)
  return { n = select("#", ...), ... }
end

local FULL_BLOCK = "█"
local PARTIALS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉" }
local DEFAULT_COLUMNS = {
  "spinner", "description", "bar", "percentage", "count", "speed", "eta",
}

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
  if value == nil then return false end
  if value ~= value then return false end
  if value == math.huge or value == -math.huge then return false end
  return true
end

local ProgressTask = {}
ProgressTask.__index = ProgressTask

function ProgressTask.new(a)
  local opts = type(a) == "table" and a or {}
  if type(a) == "number" then opts = { total = a } end
  local total = tonumber(opts.total)
  if total ~= nil and (not finite(total) or total <= 0) then total = nil end
  local completed = tonumber(opts.completed) or 0
  if not finite(completed) or completed < 0 then completed = 0 end
  local start_sec = tonumber(opts.start_sec)
  if start_sec ~= nil and not finite(start_sec) then start_sec = nil end
  local ema_rate = tonumber(opts.ema_rate) or 0
  if not finite(ema_rate) or ema_rate < 0 then ema_rate = 0 end
  local alpha = tonumber(opts.ema_alpha or opts.alpha) or 0.2
  if not finite(alpha) or alpha <= 0 or alpha > 1 then alpha = 0.2 end
  local self = setmetatable({
    description = opts.description or opts.label or "",
    total = total,
    completed = completed,
    start_sec = start_sec,
    ema_rate = ema_rate,
    ema_alpha = alpha,
    finished = opts.finished == true,
    visible = opts.visible ~= false,
    unit = opts.unit or "items",
    _last_sec = start_sec,
    _last_completed = start_sec ~= nil and completed or nil,
    _has_rate = finite(tonumber(opts.ema_rate)),
  }, ProgressTask)
  return self
end

function ProgressTask:_init_clock(now)
  if self.start_sec == nil then self.start_sec = now end
  if self._last_sec == nil then self._last_sec = self.start_sec end
  if self._last_completed == nil then self._last_completed = self.completed end
end

function ProgressTask:_update_rate(now)
  local last = self._last_sec
  if last == nil or now <= last then return end
  local elapsed = now - last
  local delta = self.completed - (self._last_completed or 0)
  if delta < 0 then delta = 0 end
  local instant = delta / elapsed
  if self._has_rate then
    local alpha = self.ema_alpha
    self.ema_rate = self.ema_rate * (1 - alpha) + instant * alpha
  else
    self.ema_rate = instant
    self._has_rate = true
  end
  self._last_sec = now
  self._last_completed = self.completed
end

function ProgressTask:update(delta, now_sec)
  local amount = tonumber(delta) or 0
  if not finite(amount) or amount < 0 then amount = 0 end
  local now = tonumber(now_sec)
  if not finite(now) then now = posix.monotonic_sec() or 0 end
  self:_init_clock(now)
  self.completed = self.completed + amount
  self:_update_rate(now)
  if self.total ~= nil and self.completed >= self.total then
    self.finished = true
  end
  return self
end

function ProgressTask:set_completed(value, now_sec)
  local val = tonumber(value) or 0
  if not finite(val) or val < 0 then val = 0 end
  local now = tonumber(now_sec)
  if not finite(now) then now = posix.monotonic_sec() or 0 end
  self:_init_clock(now)
  self.completed = val
  self:_update_rate(now)
  if self.total ~= nil and self.completed >= self.total then
    self.finished = true
  end
  return self
end

function ProgressTask:set_total(total)
  local val = tonumber(total)
  if val == nil then
    self.total = nil
  elseif finite(val) and val > 0 then
    self.total = val
    if self.completed >= val then self.finished = true end
  else
    self.total = nil
  end
  return self
end

function ProgressTask:finish(now_sec)
  local now = tonumber(now_sec)
  if not finite(now) then now = posix.monotonic_sec() or 0 end
  self:_init_clock(now)
  if self.total ~= nil and self.completed < self.total then
    self.completed = self.total
  end
  self:_update_rate(now)
  self.finished = true
  return self
end

function ProgressTask:reset(now_sec)
  local now = tonumber(now_sec)
  if not finite(now) then now = posix.monotonic_sec() or 0 end
  self.completed = 0
  self.start_sec = now
  self._last_sec = now
  self._last_completed = 0
  self.ema_rate = 0
  self._has_rate = false
  self.finished = false
  return self
end

local ProgressBar = {}
ProgressBar.__index = ProgressBar

local function configure_bar(self, opts)
  opts = opts or {}
  self.columns = opts.columns or DEFAULT_COLUMNS
  self.bar_width = math.max(0, math.floor(tonumber(opts.bar_width or opts.width or 20) or 20))
  self.unit = opts.unit or opts.units or self.task.unit or "items"
  self.bytes = opts.bytes == true or self.unit == "bytes" or self.unit == "byte"
  self.ascii = opts.ascii == true or opts.utf8 == false
    or opts.encoding == "ascii"
  self.show_spinner = opts.show_spinner ~= false and opts.spinner ~= false
  self.show_description = opts.show_description ~= false
  self.show_bar = opts.show_bar ~= false
  self.show_percentage = opts.show_percentage ~= false
  self.show_count = opts.show_count ~= false
  self.show_speed = opts.show_speed ~= false
  self.show_eta = opts.show_eta ~= false
  self.style = opts.style
  local fg, bg, attrs = Common.style_parts(opts.style)
  if opts.fg ~= nil then fg = tonumber(opts.fg) or fg end
  if opts.bg ~= nil then bg = tonumber(opts.bg) or bg end
  if opts.attrs ~= nil then attrs = tonumber(opts.attrs) or attrs end
  self.fg, self.bg, self.attrs = fg, bg, attrs
  self.block = as_block(opts.block)
  self.indeterminate = self.task.total == nil
  self._inner_rect = { x = 0, y = 0, width = 0, height = 0 }
  self._out = OutBuf.new(opts.buffer_size or 256)
  local spinner = opts.spinner
  if type(spinner) == "table" and type(spinner.get_frame) == "function" then
    self.spinner = spinner
  else
    local preset = type(spinner) == "string" and spinner
      or opts.spinner_preset or opts.preset or "dots"
    self.spinner = Spinner.new({
      preset = preset,
      ascii = self.ascii or opts.spinner_ascii == true,
      interval = opts.spinner_interval,
      style = opts.spinner_style,
      now_fn = opts.now_fn,
    })
  end
  return self
end

function ProgressBar.new(a, b)
  local task
  local opts
  if type(a) == "table" and type(a.update) == "function"
    and type(a.set_completed) == "function" then
    task = a
    opts = type(b) == "table" and b or {}
  elseif type(a) == "number" then
    opts = { total = a }
    if type(b) == "table" then
      opts = b
      if opts.total == nil then opts.total = a end
    end
    task = ProgressTask.new(opts)
  else
    opts = type(a) == "table" and a or {}
    if type(b) == "table" and opts.task == nil then
      local merged = b
      if merged.total == nil then merged.total = opts.total end
      if merged.completed == nil then merged.completed = opts.completed end
      if merged.description == nil then merged.description = opts.description end
      opts = merged
    end
    task = opts.task or opts.progress
    if not (type(task) == "table" and type(task.update) == "function"
      and type(task.set_completed) == "function") then
      task = ProgressTask.new(opts)
    end
  end
  local self = setmetatable({
    task = task,
    progress = task,
  }, ProgressBar)
  configure_bar(self, opts)
  return self
end

ProgressBar.Bar = ProgressBar

function ProgressBar:_append_bar(outbuf, total, completed, now)
  local width = self.bar_width
  if width <= 0 then return end
  if total ~= nil and total > 0 then
    local ratio = completed / total
    if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
    local eighths = math.floor(ratio * width * 8 + 0.5)
    local max_eighths = width * 8
    if eighths > max_eighths then eighths = max_eighths end
    local full = math.floor(eighths / 8)
    local partial = eighths % 8
    if self.ascii then
      for i = 1, width do
        if i <= full then
          outbuf:append_byte(35)
        elseif i == full + 1 and partial > 0 then
          outbuf:append_byte(61)
        else
          outbuf:append_byte(45)
        end
      end
    else
      for i = 1, width do
        if i <= full then
          outbuf:append_literal(FULL_BLOCK)
        elseif i == full + 1 and partial > 0 then
          outbuf:append_literal(PARTIALS[partial])
        else
          outbuf:append_byte(32)
        end
      end
    end
    return
  end

  local period = width * 2
  if period < 4 then period = 4 end
  local now_val = finite(now) and now or 0
  local head = math.floor(now_val * 12) % period
  if head ~= head or head < 0 then head = 0 end
  local segment = math.floor(width / 4)
  if segment < 2 then segment = 2 end
  if segment > width then segment = width end
  for i = 0, width - 1 do
    local rel = i - head
    if rel < 0 then rel = rel + period end
    if self.ascii then
      if rel < segment then outbuf:append_byte(35) else outbuf:append_byte(45) end
    else
      if rel < segment then
        outbuf:append_literal(FULL_BLOCK)
      else
        outbuf:append_literal("░")
      end
    end
  end
end

local function column_enabled(self, col, total)
  if col == "spinner" then return self.show_spinner end
  if col == "description" then
    if not self.show_description then return false end
    local desc = self.task.description
    return type(desc) == "string" and #desc > 0
  end
  if col == "bar" then return self.show_bar and self.bar_width > 0 end
  if col == "percentage" then
    return self.show_percentage and total ~= nil and total > 0
  end
  if col == "count" then return self.show_count end
  if col == "speed" then return self.show_speed end
  if col == "eta" then return self.show_eta end
  return false
end

local function append_sanitized(outbuf, str)
  if type(str) ~= "string" then return end
  local len = #str
  if len == 0 then return end
  local i = 1
  local run_start = 1
  while i <= len do
    local b = string.byte(str, i)
    if b < 0x20 or b == 0x7F then
      if i > run_start then
        outbuf:append_string_slice(str, run_start, i - 1)
      end
      i = i + 1
      run_start = i
    elseif b == 0xC2 and i < len then
      local b2 = string.byte(str, i + 1)
      if b2 >= 0x80 and b2 <= 0x9F then
        if i > run_start then
          outbuf:append_string_slice(str, run_start, i - 1)
        end
        i = i + 2
        run_start = i
      else
        i = i + 1
      end
    else
      i = i + 1
    end
  end
  if run_start == 1 then
    outbuf:append_literal(str)
  elseif run_start <= len then
    outbuf:append_string_slice(str, run_start, len)
  end
end

local function write_column(outbuf, self, col, total, completed, now)
  local task = self.task
  local rate = task.ema_rate or 0
  if col == "spinner" then
    outbuf:append_literal(self.spinner:get_frame(now))
  elseif col == "description" then
    append_sanitized(outbuf, task.description)
  elseif col == "bar" then
    self:_append_bar(outbuf, total, completed, now)
  elseif col == "percentage" then
    local ratio = completed / total
    if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
    outbuf:append_uint(math.floor(ratio * 100))
    outbuf:append_byte(37)
  elseif col == "count" then
    if self.bytes then
      outbuf:append_human_bytes(completed)
      if total ~= nil then
        outbuf:append_byte(47)
        outbuf:append_human_bytes(total)
      end
    else
      outbuf:append_uint(completed)
      if total ~= nil then
        outbuf:append_byte(47)
        outbuf:append_uint(total)
      end
    end
  elseif col == "speed" then
    if self.bytes then
      outbuf:append_rate(rate)
    else
      outbuf:append_fixed(rate, 1)
      outbuf:append_literal("/s")
    end
  elseif col == "eta" then
    local secs = nil
    if total ~= nil and total > 0 and rate > 0 then
      secs = (total - completed) / rate
      if secs < 0 then secs = 0 end
    end
    if secs ~= nil and finite(secs) then
      local whole = math.ceil(secs - 1e-9)
      if whole < 0 then whole = 0 end
      outbuf:append_duration(whole)
    else
      outbuf:append_duration(-1)
    end
  end
end

function ProgressBar:render_to(outbuf, now_sec)
  if type(outbuf) ~= "table" then
    now_sec = outbuf
    outbuf = self._out
  end
  outbuf:reset()
  local now = tonumber(now_sec)
  if not finite(now) then now = posix.monotonic_sec() or 0 end
  local task = self.task
  local total = task.total
  local completed = task.completed or 0
  local first = true
  local columns = self.columns
  for i = 1, #columns do
    local col = columns[i]
    if column_enabled(self, col, total) then
      if not first then outbuf:append_byte(32) end
      write_column(outbuf, self, col, total, completed, now)
      first = false
    end
  end
  return outbuf
end

function ProgressBar:render_text(now_sec)
  self._out:reset()
  self:render_to(self._out, now_sec)
  return self._out:get_string()
end

ProgressBar.format = ProgressBar.render_text
ProgressBar.text = ProgressBar.render_text
ProgressBar.to_string = ProgressBar.render_text
ProgressBar.line = ProgressBar.render_text

function ProgressBar:update(delta, now_sec)
  self.task:update(delta, now_sec)
  return self
end

function ProgressBar:set_completed(value, now_sec)
  self.task:set_completed(value, now_sec)
  return self
end

function ProgressBar:set_total(total)
  self.task:set_total(total)
  return self
end

function ProgressBar:finish(now_sec)
  self.task:finish(now_sec)
  return self
end

function ProgressBar:reset(now_sec)
  self.task:reset(now_sec)
  return self
end

local function decode_buf_utf8(buf, index, len)
  if index < 0 or index >= len then return nil, index end
  local b1 = buf[index]
  if b1 < 0x80 then return b1, index + 1 end
  if b1 >= 0xC2 and b1 <= 0xDF then
    if index + 1 >= len then return 0xFFFD, index + 1 end
    local b2 = buf[index + 1]
    if band(b2, 0xC0) ~= 0x80 then return 0xFFFD, index + 1 end
    return bor(lshift(band(b1, 0x1F), 6), band(b2, 0x3F)), index + 2
  end
  if b1 >= 0xE0 and b1 <= 0xEF then
    if index + 2 >= len then return 0xFFFD, index + 1 end
    local b2 = buf[index + 1]
    local b3 = buf[index + 2]
    if band(b2, 0xC0) ~= 0x80 or band(b3, 0xC0) ~= 0x80 then
      return 0xFFFD, index + 1
    end
    local cp = bor(lshift(band(b1, 0x0F), 12),
      lshift(band(b2, 0x3F), 6), band(b3, 0x3F))
    if cp < 0x800 or (cp >= 0xD800 and cp <= 0xDFFF) then
      return 0xFFFD, index + 1
    end
    return cp, index + 3
  end
  if b1 >= 0xF0 and b1 <= 0xF4 then
    if index + 3 >= len then return 0xFFFD, index + 1 end
    local b2 = buf[index + 1]
    local b3 = buf[index + 2]
    local b4 = buf[index + 3]
    if band(b2, 0xC0) ~= 0x80
      or band(b3, 0xC0) ~= 0x80
      or band(b4, 0xC0) ~= 0x80 then
      return 0xFFFD, index + 1
    end
    local cp = bor(lshift(band(b1, 0x07), 18),
      lshift(band(b2, 0x3F), 12),
      lshift(band(b3, 0x3F), 6),
      band(b4, 0x3F))
    if cp < 0x10000 or cp > 0x10FFFF then
      return 0xFFFD, index + 1
    end
    return cp, index + 4
  end
  return 0xFFFD, index + 1
end

local function is_control_cp(cp)
  return cp < 0x20 or cp == 0x7F or (cp >= 0x80 and cp <= 0x9F)
end

local function blank_cell(c, fg, bg, attrs)
  for k = 0, 7 do c.ch[k] = 0 end
  c.ch[0] = 32
  c.ch_len = 1
  c.width = 1
  c.fg = fg or 0
  c.bg = bg or 0
  c.attrs = attrs or 0
end

local function draw_outbuf_line(buffer, ix, iy, max_w, out, fg, bg, attrs)
  if not buffer or not out or max_w <= 0 then return false end
  if iy < 1 or iy > buffer.height then return false end
  local start_x = ix < 1 and 1 or math.floor(ix)
  local limit = math.floor(ix) + max_w - 1
  if limit > buffer.width then limit = buffer.width end
  if start_x > limit then return false end
  local cells = buffer.cells
  local bw = buffer.width
  local buf = out.buf
  local len = out.pos
  local i = 0
  local x = start_x
  local cell_offset = (iy - 1) * bw
  while i < len and x <= limit do
    local cp, next_i = decode_buf_utf8(buf, i, len)
    if not cp then break end
    if is_control_cp(cp) then
      i = next_i
    else
      local span = next_i - i
      if span < 1 then span = 1 end
      local w = cell.char_width(cp)
      if w == 0 then
        i = next_i
      else
        if w > 2 then w = 2 end
        if w == 2 and x + 1 > limit then break end
        local idx = cell_offset + x - 1
        local c = cells[idx]
        if c.width == 2 and x < bw and cells[idx + 1].width == 0 then
          blank_cell(cells[idx + 1], fg, bg, attrs)
        elseif c.width == 0 and x > 1 and cells[idx - 1].width == 2 then
          blank_cell(cells[idx - 1], fg, bg, attrs)
        end
        if w == 2 and x < bw then
          local right = cells[idx + 1]
          if right.width == 2 and x + 1 < bw and cells[idx + 2].width == 0 then
            blank_cell(cells[idx + 2], fg, bg, attrs)
          end
        end
        for k = 0, 7 do c.ch[k] = 0 end
        local n = span
        if n > 8 then n = 8 end
        for k = 0, n - 1 do c.ch[k] = buf[i + k] end
        c.ch_len = n
        c.width = w
        c.fg = fg
        c.bg = bg
        c.attrs = attrs
        if w == 2 then
          local cont = cells[idx + 1]
          for k = 0, 7 do cont.ch[k] = 0 end
          cont.ch_len = 0
          cont.width = 0
          cont.fg = fg
          cont.bg = bg
          cont.attrs = attrs
        end
        x = x + w
        i = next_i
      end
    end
  end
  return true
end

function ProgressBar:_draw_to_buffer(buffer, ix, iy, max_w, now_sec)
  self._out:reset()
  self:render_to(self._out, now_sec)
  return draw_outbuf_line(buffer, ix, iy, max_w, self._out,
    self.fg, self.bg, self.attrs)
end

function ProgressBar:render(frame, rect, state)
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
  if type(state) == "number" then now = state end
  return self:_draw_to_buffer(buffer, ix, iy, iw, now)
end

ProgressBar.render_stateful = ProgressBar.render

local IndeterminateBar = {}
IndeterminateBar.__index = ProgressBar

function IndeterminateBar.new(a, b)
  local opts
  if type(a) == "table" and type(a.update) == "function"
    and type(a.set_completed) == "function" then
    a.total = nil
    opts = type(b) == "table" and b or {}
    local bar = ProgressBar.new(a, opts)
    bar.indeterminate = true
    return bar
  end
  opts = type(a) == "table" and a or {}
  if type(b) == "table" then opts = b end
  local task = opts.task or opts.progress
  if not (type(task) == "table" and type(task.update) == "function") then
    task = ProgressTask.new(opts)
  end
  task.total = nil
  local bar = ProgressBar.new(task, opts)
  bar.indeterminate = true
  return bar
end

IndeterminateBar.Bar = IndeterminateBar

local MultiProgress = {}
MultiProgress.__index = MultiProgress

function MultiProgress.new(opts)
  opts = opts or {}
  local max_hz = tonumber(opts.max_hz)
  if not finite(max_hz) or max_hz < 0 then max_hz = 20 end
  local self = setmetatable({
    opts = opts,
    console = opts.console,
    tasks = {},
    bars = {},
    task_count = 0,
    max_hz = max_hz,
    max_lines = tonumber(opts.max_lines or opts.lines),
    signals = opts.signals,
    block = as_block(opts.block),
    bar_opts = opts.bar_opts or opts.bar or opts,
    _line_buffers = {},
    _line_count = 0,
    _last_render_sec = nil,
    _region = nil,
    started = false,
    stopped = false,
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, MultiProgress)
  return self
end

function MultiProgress:add_task(a, b, c)
  local task
  local opts
  if type(a) == "table" and type(a.update) == "function"
    and type(a.set_completed) == "function" then
    task = a
    opts = type(b) == "table" and b or {}
  elseif type(a) == "string" then
    local o = {}
    if type(b) == "table" then
      o = b
    else
      o.total = b
      if type(c) == "number" then
        o.completed = c
      elseif type(c) == "table" then
        for k = 1, #c do o[k] = c[k] end
        o.completed = c.completed
        if c.total ~= nil then o.total = c.total end
        if c.unit ~= nil then o.unit = c.unit end
      end
    end
    o.description = a
    task = ProgressTask.new(o)
    opts = o
  elseif type(a) == "table" then
    opts = a
    task = opts.task or opts.progress
    if not (type(task) == "table" and type(task.update) == "function") then
      task = ProgressTask.new(opts)
    end
  else
    opts = {}
    task = ProgressTask.new(opts)
  end

  local defaults = self.bar_opts
  local task_opts = opts or {}
  local bar_opts = {
    columns = task_opts.columns,
    bar_width = task_opts.bar_width,
    spinner = task_opts.spinner,
    ascii = task_opts.ascii,
    unit = task_opts.unit or task_opts.units,
    block = task_opts.block,
    style = task_opts.style,
    spinner_preset = task_opts.spinner_preset,
    spinner_interval = task_opts.spinner_interval,
  }
  if type(defaults) == "table" then
    if bar_opts.columns == nil then bar_opts.columns = defaults.columns end
    if bar_opts.bar_width == nil then
      bar_opts.bar_width = defaults.bar_width
    end
    if bar_opts.spinner == nil then
      bar_opts.spinner = defaults.spinner or defaults.spinner_preset
    end
    if bar_opts.ascii == nil then bar_opts.ascii = defaults.ascii end
    if bar_opts.unit == nil then bar_opts.unit = defaults.unit or defaults.units end
    if bar_opts.block == nil then bar_opts.block = defaults.block end
    if bar_opts.style == nil then bar_opts.style = defaults.style end
    if bar_opts.spinner_interval == nil then
      bar_opts.spinner_interval = defaults.spinner_interval
    end
  end

  local bar = ProgressBar.new(task, bar_opts)
  local index = self.task_count + 1
  self.task_count = index
  self.tasks[index] = task
  self.bars[index] = bar
  task.id = index
  if self._region and self._region.max_lines then
    if self._region.max_lines < index then
      self._region.max_lines = index
    end
  end
  return task
end

MultiProgress.add = MultiProgress.add_task

function MultiProgress:remove_task(task_or_id)
  local index = nil
  if type(task_or_id) == "number" then
    index = task_or_id
  else
    for i = 1, self.task_count do
      if self.tasks[i] == task_or_id then index = i break end
    end
  end
  if not index or index < 1 or index > self.task_count then return false end
  table.remove(self.tasks, index)
  table.remove(self.bars, index)
  local count = self.task_count - 1
  self.task_count = count
  self.tasks[count + 1] = nil
  self.bars[count + 1] = nil
  for i = 1, count do
    local bar = self.bars[i]
    if bar and bar.task then bar.task.id = i end
  end
  return true
end

function MultiProgress:_ensure_console()
  if self.console then return self.console end
  local opts = self.opts or {}
  self.console = Console.new({
    fd = opts.fd or opts.fd_out or 1,
    write_fn = opts.write_fn,
    color_system = opts.color_system or "auto",
    env = opts.env,
    term = opts.term,
    colorterm = opts.colorterm,
    no_color = opts.no_color,
    is_tty = opts.is_tty,
    width = opts.width or opts.cols,
    height = opts.height or opts.rows,
    sync_output = opts.sync_output,
  })
  return self.console
end

function MultiProgress:start()
  if self.started and self._region then return true end
  self.started = true
  self.stopped = false
  local console = self:_ensure_console()
  local max_lines = self.max_lines
  if max_lines == nil then
    max_lines = self.task_count > 0 and self.task_count or 1
  end
  local opts = self.opts or {}
  local region = console:inline_region({
    max_lines = max_lines,
    signals = opts.signals,
    sync_output = opts.sync_output,
    plain = opts.plain,
    buffer_size = opts.buffer_size,
  })
  self._region = region
  local ok, err = region:start()
  if not ok then
    self.started = false
    self._region = nil
    return nil, err
  end
  self._last_render_sec = nil
  return true
end

function MultiProgress:_render_lines(now)
  local buffers = self._line_buffers
  local count = 0
  for i = 1, self.task_count do
    local task = self.tasks[i]
    local bar = self.bars[i]
    if task and bar and task.visible ~= false then
      count = count + 1
      buffers[count] = bar._out
      bar._out:reset()
      bar:render_to(bar._out, now)
    end
  end
  local j = count + 1
  while buffers[j] ~= nil do
    buffers[j] = nil
    j = j + 1
  end
  self._line_count = count
  if self._region then
    return self._region:update(buffers)
  end
  return true
end

function MultiProgress:render(a, b, c)
  if type(a) == "table" and a.buffer then
    return self:render_stateful(a, b, c)
  end
  local now = tonumber(a)
  if not finite(now) then now = posix.monotonic_sec() or 0 end
  local force = b == true
  if not self.started then
    local ok, err = self:start()
    if not ok then return nil, err end
  end
  local interval = self.max_hz > 0 and (1 / self.max_hz) or 0
  if not force and self._last_render_sec ~= nil and interval > 0 then
    if now - self._last_render_sec < interval - 1e-12 then
      if self._region and not self._region.plain then
        self._region:_poll_signals()
      end
      return false
    end
  end
  self._last_render_sec = now
  return self:_render_lines(now)
end

function MultiProgress:render_stateful(frame, rect, state)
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
  if type(state) == "number" then now = state end
  local row = iy
  local bottom = iy + ih - 1
  for i = 1, self.task_count do
    local task = self.tasks[i]
    local bar = self.bars[i]
    if task and bar and task.visible ~= false then
      if row > bottom then break end
      bar:_draw_to_buffer(buffer, ix, row, iw, now)
      row = row + 1
    end
  end
  return true
end

function MultiProgress:stop()
  if self._region then
    local region = self._region
    self._region = nil
    pcall(region.stop, region)
  end
  self.started = false
  self.stopped = true
  self._last_render_sec = nil
  return true
end

MultiProgress.close = MultiProgress.stop

function MultiProgress:with_progress(fn, ...)
  if type(fn) ~= "function" then return nil, "callback must be a function" end
  local started, err = self:start()
  if not started then return nil, err end
  local now = posix.monotonic_sec() or 0
  self:render(now, true)
  local args = pack(...)
  local results
  if args.n > 1 then
    results = pack(xpcall(function()
      return fn(unpack(args, 2, args.n))
    end, debug.traceback))
  else
    results = pack(xpcall(fn, debug.traceback))
  end
  local stop_ok, stop_err = self:stop()
  if not results[1] then
    error(results[2], 0)
  end
  if not stop_ok then return nil, stop_err end
  if results.n == 1 then return true end
  return unpack(results, 2, results.n)
end

MultiProgress.run = MultiProgress.with_progress

local Progress = {
  ProgressTask = ProgressTask,
  Task = ProgressTask,
  ProgressBar = ProgressBar,
  Bar = ProgressBar,
  IndeterminateBar = IndeterminateBar,
  MultiProgress = MultiProgress,
  Spinner = Spinner,
}

return Progress
