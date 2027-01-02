-- LuaJIT cannot compile a loop that ends while it is being recorded. It tries about ten
-- times and then blacklists the loop for the rest of the process, together with every loop
-- around it. A drawing function whose inner loop often runs only once or twice can so make
-- a whole app run in the interpreter, ten times slower, depending on what it drew before.
--
-- Each case draws a lot of tiny things, in a process of its own, and then looks for
-- blacklisted loops in the bytecode of cursed. That does not depend on the machine's speed.
-- What only happens after other drawing is found by `mixed` in tests/bench_audit.lua.
--   luajit tests/test_short_loops.lua [case]
local SELF = "test_short_loops.lua"
local script = (arg and arg[0]) or ""
local is_main = script:sub(-#SELF) == SELF
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]+$") or "."
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

-- jit.off also shows up as blacklisted bytecode, but is meant.
local switched_off = {}
local jit_off = jit.off
if is_main and arg[1] == "--case" then
  jit.off = function(f, ...)
    if type(f) == "function" then switched_off[f] = true end
    return jit_off(f, ...)
  end
end

local ffi = require("ffi")
local jitu = require("jit.util")
local vmdef = require("jit.vmdef")
local tui = require("cursed")

-- Only loops. Small functions are also blacklisted now and then, by chance and whatever their
-- code: cursed/core/jit_guard.lua takes care of those.
local BLACKLISTED = { IFORL = true, IITERL = true, ILOOP = true }

local function blacklisted_code()
  local found, seen = {}, {}
  local visit
  local function visit_proto(proto)
    local info = jitu.funcinfo(proto)
    if not info.bytecodes or not info.source:find("cursed", 1, true) then return end
    for pc = 0, info.bytecodes - 1 do
      local op = bit.band(jitu.funcbc(proto, pc), 0xFF)
      local name = vmdef.bcnames:sub(op * 6 + 1, op * 6 + 6):gsub(" ", "")
      if BLACKLISTED[name] then
        found[#found + 1] = name .. " " .. jitu.funcinfo(proto, pc).loc
      end
    end
  end
  function visit(value)
    local kind = type(value)
    if (kind ~= "function" and kind ~= "table") or seen[value] then return end
    seen[value] = true
    if kind == "function" then
      if not switched_off[value] then visit_proto(value) end
      for i = 1, 255 do
        local name, upvalue = debug.getupvalue(value, i)
        if not name then break end
        visit(upvalue)
      end
    else
      for _, item in next, value do visit(item) end
      visit(getmetatable(value))
    end
  end
  for name, module in pairs(package.loaded) do
    if name:find("^cursed") then visit(module) end
  end
  table.sort(found)
  return found
end

local cases, names = {}, {}
local function case(name, make)
  names[#names + 1] = name
  cases[name] = make
end

local CALLS = 60
local WHITE = tui.Color.rgb(255, 255, 255)

-- fn(buffer, i) is called with i = 0 .. CALLS - 1 in each frame.
local function buffer_case(name, fn)
  case(name, function()
    local buffer = tui.Buffer.new(80, 24)
    return function()
      for i = 0, CALLS - 1 do fn(buffer, i) end
    end
  end)
end

buffer_case("set_cell border glyph", function(b, i) b:set_cell(i + 1, 1, "─", WHITE, 0, 0, 1) end)
buffer_case("set_cell combining", function(b, i) b:set_cell(i + 1, 1, "e\204\129", WHITE, 0, 0, 1) end)
buffer_case("set_string one letter", function(b, i) b:set_string(i + 1, 1, "x", WHITE, 0, 0) end)
buffer_case("set_string one glyph", function(b, i) b:set_string(i + 1, 1, "●", WHITE, 0, 0) end)
buffer_case("set_string wide glyph", function(b, i) b:set_string(i + 1, 1, "中", WHITE, 0, 0) end)
buffer_case("set_string two letters", function(b, i) b:set_string(i + 1, 1, "ok", WHITE, 0, 0) end)
buffer_case("set_string cut to one", function(b, i) b:set_string(i + 1, 1, "hello", WHITE, 0, 0, 1) end)
buffer_case("fill one cell", function(b, i) b:fill(i + 1, 1, i + 1, 1, WHITE, 0, 0) end)
buffer_case("fill one column", function(b, i) b:fill(i + 1, 1, i + 1, 10, WHITE, 0, 0) end)
do
  local bytes = ffi.new("uint8_t[8]", 120, 0xE2, 0x97, 0x8F)
  buffer_case("set_bytes one letter", function(b, i) b:set_bytes(i + 1, 1, bytes, 1, WHITE, 0, 0) end)
  buffer_case("set_bytes one glyph", function(b, i) b:set_bytes(i + 1, 1, bytes, 3, WHITE, 0, 0, nil, 1) end)
end

-- fn(canvas, i), on a raster of 64x32 pixels.
local function raster_case(name, fn)
  case(name, function()
    local canvas = tui.RasterCanvas.new(64, 32)
    return function()
      for i = 0, CALLS - 1 do fn(canvas, i) end
    end
  end)
end

for length = 0, 3 do
  raster_case("raster aa_line " .. length, function(c, i)
    c:aa_line(i, 4, i + length, 4 + length * 0.4, 255, 255, 255, 255)
  end)
  raster_case("raster line " .. length, function(c, i)
    c:line(i, 4, i + length, 4, 255, 255, 255, 255)
  end)
end
raster_case("raster rect 1x1", function(c, i) c:rect(i, 4, 1, 1, 255, 255, 255, 255, true) end)
raster_case("raster rect 1x9", function(c, i) c:rect(i, 4, 1, 9, 255, 255, 255, 255, true) end)
raster_case("raster circle 1", function(c, i) c:circle(i, 9, 1, 255, 255, 255, 255, true) end)
raster_case("raster marker 1", function(c, i) c:marker(i, 9, "cross", 1, 255, 255, 255, 255) end)

case("canvas short lines", function()
  local frame = tui.Frame.new({ buffer = tui.Buffer.new(40, 10), area = tui.Rect.new(1, 1, 40, 10) })
  local canvas = tui.Canvas.new({ x_bounds = { 0, 79 }, y_bounds = { 0, 39 } })
  local function paint(ctx)
    for i = 0, CALLS - 1 do
      ctx:line(i, 5, i + i % 3, 5, WHITE)
      ctx:circle(i, 20, 1, WHITE)
      ctx:point(i, 30, WHITE)
    end
  end
  return function() canvas:render(frame, frame.area, paint) end
end)

-- Few samples make long segments, many make segments shorter than a pixel.
for _, backend in ipairs({ "pixel", "octant", "sextant", "halfblock", "braille", "ascii" }) do
  for _, kind in ipairs({ "line", "area", "step", "scatter", "histogram" }) do
    for _, count in ipairs({ 8, 400 }) do
      case(("chart %s %s %d"):format(backend, kind, count), function()
        local buffer = tui.Buffer.new(40, 12)
        local frame = tui.Frame.new({ buffer = buffer, area = tui.Rect.new(1, 1, 40, 12),
          cell_px = { w = 4, h = 8 }, blitter = backend == "pixel" and "kgp" or "sextant" })
        local sink = { write = function(_, chunk) return #chunk end }
        if backend == "pixel" then
          frame.image_manager = tui.ImageManager.new({ tmux_mode = false, use_shm = false, direct = true })
        end
        local xs, ys = ffi.new("double[?]", count), ffi.new("double[?]", count)
        for i = 0, count - 1 do xs[i], ys[i] = i * 8 / count, math.sin(i * 8 / count) end
        local chart = tui.Chart.new({ backend = backend, x_bounds = { 0, 8 }, y_bounds = { -1, 1 } })
        if kind == "histogram" then
          chart:histogram(ys, { count = count, name = "a" })
        else
          chart[kind](chart, xs, ys, { count = count, name = "a" })
        end
        local tick = 0
        return function()
          tick = tick + 1
          ys[tick % count] = math.sin(tick * 0.1)
          chart:render(frame, frame.area)
          if frame.image_manager then frame.image_manager:diff_and_emit(sink) end
        end
      end)
    end
  end
end

-- fn(i) draws with tui.graphics in a real session.
local function graphics_case(name, fn)
  case(name, function()
    local session = require("cursed.session").new({
      terminal = {
        get_size = function() return 36, 120, 960, 576 end,
        poll_events = function() return nil end,
      },
      write_fn = function(_, len) return len end,
      detect_capabilities = false,
      image_manager_opts = { tmux_mode = false },
      draw = function()
        for i = 1, CALLS do fn(i) end
      end,
    })
    session:start()
    local now = 0
    return function()
      now = now + 0.02
      session:step(now)
    end, function() session:close() end
  end)
end

local two_colors = { "red", "a", "blue", "b" }
graphics_case("print one letter", function(i) tui.print("@", i, 2) end)
graphics_case("print one digit", function(i) tui.print(i % 10, i, 2) end)
graphics_case("print one glyph", function(i) tui.print("●", i, 2) end)
graphics_case("print two colors", function(i) tui.print(two_colors, i, 2) end)
graphics_case("printf one letter", function(i) tui.printf("a", i, 2, 3, "center") end)
graphics_case("rectangle 1x1", function(i) tui.rectangle("fill", i, 2, 1, 1) end)
graphics_case("rectangle 3x3", function(i) tui.rectangle("line", i, 2, 3, 3) end)
graphics_case("see-through 1x1", function(i)
  tui.setColor(1, 0, 0, 0.5)
  tui.rectangle("fill", i, 2, 1, 1)
  tui.setColor("white", "#00ff0080")
  tui.print("ab", i, 3)
  tui.setColor(1, 1, 1, 0.5)
  tui.circle("fill", i, 8, 2)
end)
for size = 1, 3 do
  local tiny = tui.layer({ width = size, height = size, opacity = 0.5 })
  local function content() tui.print("x", 1, 1) end
  graphics_case("layer of " .. size, function(i)
    tiny:set_position(i, 4)
    tui.graphics.layer(tiny, content)
  end)
end
graphics_case("line of one cell", function(i) tui.line(i, 2, i + 0.5, 2) end)
graphics_case("circle fill 1", function(i) tui.circle("fill", i, 5, 1) end)
graphics_case("circle line 1", function(i) tui.circle("line", i, 5, 1) end)
graphics_case("polygon tiny", function(i) tui.polygon("fill", i, 5, i + 1, 5, i, 6) end)

-- make() returns a widget, drawn CALLS times in rects of the size. If it `stays`, at one place.
local function widget_case(name, width, height, make, stays)
  case(name, function()
    local frame = tui.Frame.new({ buffer = tui.Buffer.new(80, 24), area = tui.Rect.new(1, 1, 80, 24),
      cell_px = { w = 8, h = 16 }, blitter = "sextant" })
    local widget = make()
    local rect = tui.Rect.new(1, 1, width, height)
    return function()
      for i = 0, CALLS - 1 do
        if not stays then rect.x = i + 1 end
        widget:render(frame, rect)
      end
    end
  end)
end

for height = 1, 4 do
  for _, pixels in ipairs({ 1, 3, 8 }) do
    case(("picture octant %d %d"):format(height, pixels), function()
      local buffer, rect = tui.Buffer.new(80, 24), tui.Rect.new(1, 1, height, height)
      local data = ffi.new("uint8_t[?]", pixels * pixels * 4)
      for i = 0, pixels * pixels * 4 - 1 do data[i] = i * 77 % 256 end
      local options, Blitter = { fit = "stretch" }, require("cursed.media.blitter")
      return function()
        for i = 0, CALLS - 1 do
          rect.x = i + 1
          Blitter.octant(buffer, rect, data, pixels, pixels, options)
        end
      end
    end)
  end
  widget_case("block 3x" .. height, 3, height, function() return tui.Block.new({ title = "a" }) end)
end
widget_case("paragraph one letter", 3, 1, function() return tui.Paragraph.new({ text = "a", wrap = true }) end)
for width = 1, 3 do
  for _, text in ipairs({ "", "a", "ab\n\nc", "\228\184\173" }) do
    widget_case("textbox " .. width .. " " .. #text, width, 3, function()
      return tui.textbox({ multiline = true, text = text }):set_focused(true):select_all()
    end)
  end
end
-- Images of one or two cells, and cells of one or two pixels.
for size = 1, 3 do
  for _, kind in ipairs({ "plain", "mixed", "holes" }) do
    case("sixel " .. size .. " " .. kind, function()
      local manager = require("cursed.sixel.manager").new({})
      local renderer = tui.Renderer.new({ width = 80, height = 24, blitter = "sixel",
        caps = { blitter = "sixel" }, image_manager = manager,
        write_fn = function(_, len) return len end })
      local screen = { cols = 80, rows = 24, xpixel = 80 * size, ypixel = 24 * size * 2 }
      local pixels, ids = {}, {}
      for i = 0, 1 do
        local data = ffi.new("uint32_t[?]", 64)
        for at = 0, 63 do
          data[at] = kind == "plain" and 0xFF0000FF + i * 256 or 0xFF000000 + at * 77777 + i
          if kind == "holes" and at % 3 == i then data[at] = 0x40FFFFFF * (at % 2) end
        end
        pixels[i] = data
      end
      for i = 1, 20 do ids[i] = manager:upload_rgba(pixels[0], size, size) end
      local ticks = 0
      return function()
        ticks = ticks + 1
        for i = 1, 20 do manager:update_rgba(ids[i], pixels[(ticks + i) % 2], size, size) end
        renderer:draw(screen, function(frame)
          for i = 1, 20 do
            frame.buffer:set_string(i * 4, 3, ticks % 3 == 0 and "a" or " ", 0, 0, 0)
            manager:place(ids[i], i * 4 - (ticks % 5 == 0 and 1 or 0), 3, size, size, { z = -1 })
          end
        end)
      end
    end)
  end
end
widget_case("gauge 3x1", 3, 1, function() return tui.Gauge.new({ ratio = 0.4, label = "a" }) end)
widget_case("sparkline 3x1", 3, 1, function() return tui.Sparkline.new({ data = { 1, 2, 3 }, max = 3 }) end)
widget_case("barchart 3x2", 3, 2, function()
  return tui.BarChart.new({ bars = { { label = "a", value = 2 } }, max = 3, bar_width = 1 })
end)
widget_case("list one item", 8, 1, function() return tui.List.new({ items = { { text = "a" } } }) end)
for height = 1, 3 do
  widget_case("marked list " .. height, 8, height, function()
    return tui.list({ items = { "a", "b", "c" }, multi_select = true, marked = { 2 } })
  end)
  for _, selection in ipairs({ "row", "cell", "column" }) do
    widget_case("table " .. selection .. " " .. height, 4, height, function()
      return tui.table({ rows = { { "a", "b" }, { "c" } }, selection = selection,
        selected_column = selection ~= "row" and 1 or nil })
    end, true)
  end
end
for size = 1, 8 do
  widget_case("calendar " .. size, size, size, function()
    return tui.calendar({ selected = "2027-02-01", week_numbers = size % 2 == 0 })
  end)
end
widget_case("tabs one letter", 8, 1, function() return tui.Tabs.new({ titles = { "a", "b" }, selected = 1 }) end)

if is_main and arg[1] == "--case" then
  local make = cases[arg[2]]
  check(make, "no such case: " .. tostring(arg[2]))
  local frame, close = make()
  for _ = 1, 600 do frame() end
  local found = blacklisted_code()
  if close then close() end
  for i = 1, #found do print("  " .. arg[2] .. ": blacklisted " .. found[i]) end
  os.exit(#found == 0 and 0 or 1)
end

if not jit.status() then
  print("[PASS] tests/" .. SELF .. " (skipped: the JIT compiler is off)")
  return true
end

local function quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end
local failed = {}
local only = is_main and arg[1]
local luajit = quote((arg and arg[-1]) or "luajit")
local path = is_main and script or (package.path:match("^(.-)%?") or "./") .. "tests/" .. SELF
for i = 1, #names do
  if not only or names[i]:find(only, 1, true) then
    local command = luajit .. " " .. quote(path) .. " --case " .. quote(names[i])
    -- A loop around such a function can be blacklisted by chance as well. A loop that is too
    -- short is blacklisted each time.
    local passed = false
    for _ = 1, 3 do
      local status = os.execute(command)
      passed = status == 0 or status == true
      if passed then break end
    end
    if not passed then failed[#failed + 1] = names[i] end
  end
end
check(#failed == 0, "short loops were blacklisted in: " .. table.concat(failed, ", "))
print("[PASS] tests/" .. SELF)
return true
