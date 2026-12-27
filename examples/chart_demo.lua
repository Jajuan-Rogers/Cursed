local ffi = require("ffi")

local function find_root()
  local script = (arg and arg[0]) or "examples/chart_demo.lua"
  local dir = script
  while #dir > 0 do
    local b = string.byte(dir, #dir)
    if b == 47 or b == 92 then
      dir = string.sub(dir, 1, #dir - 1)
      break
    end
    dir = string.sub(dir, 1, #dir - 1)
  end
  if #dir == 0 then dir = "." end
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/init.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local tui = require("cursed")
local posix = tui.Posix
local Color = tui.Color

local n = 240
local xs = ffi.new("double[?]", n)
local y_line = ffi.new("double[?]", n)
local y_area = ffi.new("double[?]", n)
local y_dots = ffi.new("double[?]", n)

local function seed_data(now)
  local phase = now * 0.8
  for i = 0, n - 1 do
    local t = i * 6.2831853 / n
    xs[i] = t
    y_line[i] = math.sin(t + phase) + 0.15 * math.sin(5 * t - phase)
    y_area[i] = math.cos(t * 1.3 - phase * 0.7) * 0.55
    y_dots[i] = math.sin(t * 0.6 + phase * 1.4) * 0.7
  end
end

local backends = { "auto", "ascii", "braille", "sextant", "halfblock", "pixel" }
local backend_index = 1
local colormaps = { "viridis", "magma", "plasma", "inferno", "grayscale" }
local colormap_index = 1

local chart = tui.Chart.new({
  title = "Cursed live telemetry",
  backend = backends[backend_index],
  grid = true,
  legend = true,
  x_label = "time",
  y_label = "value",
  x_bounds = { 0, 6.2831853 },
  y_bounds = { -1.3, 1.3 },
})
  :line(xs, y_line, { count = n, name = "signal", color = "cyan" })
  :area(xs, y_area, { count = n, name = "envelope", color = "orange",
    alpha = 160 })
  :scatter(xs, y_dots, { count = n, name = "samples", marker = "circle",
    size = 2, color = "spring_green" })
  :heatmap({ { 0.1, 0.5, 0.9 }, { 0.2, 0.7, 0.3 } },
    { name = "heat", colormap = colormaps[colormap_index], cols = 3, rows = 2 })

seed_data(posix.monotonic_sec() or 0)
chart:update_series(1, xs, y_line, n)
chart:update_series(2, xs, y_area, n)
chart:update_series(3, xs, y_dots, n)

local last_mouse = nil
local status_buf = tui.OutBuf.new(256)

local app = {
  setup = function(ctx)
    ctx.dirty = true
  end,
  on_event = function(event, ctx)
    if event.type == "mouse" and type(event.x) == "number"
      and type(event.y) == "number" then
      last_mouse = { x = event.x, y = event.y }
      chart:crosshair(last_mouse)
      ctx.dirty = true
      return
    end
    local key = event.key
    if key == "q" or (key == "c" and event.ctrl) then
      ctx:quit()
    elseif key == "b" then
      backend_index = backend_index % #backends + 1
      chart:set_backend(backends[backend_index])
      ctx.dirty = true
    elseif key == "m" then
      colormap_index = colormap_index % #colormaps + 1
      chart:set_colormap(colormaps[colormap_index])
      chart.series[4].colormap = colormaps[colormap_index]
      ctx.dirty = true
    elseif key == "r" then
      last_mouse = nil
      chart:crosshair(nil)
      seed_data(posix.monotonic_sec() or 0)
      chart:update_series(1, xs, y_line, n)
      chart:update_series(2, xs, y_area, n)
      chart:update_series(3, xs, y_dots, n)
      ctx.dirty = true
    end
  end,
  on_tick = function(now, ctx)
    seed_data(now)
    chart:update_series(1, xs, y_line, n)
    chart:update_series(2, xs, y_area, n)
    chart:update_series(3, xs, y_dots, n)
    ctx.dirty = true
  end,
  draw = function(frame, ctx)
    local rects = {}
    tui.Layout.split(frame.area, "vertical", {
      tui.Constraint.fill(1),
      tui.Constraint.length(3),
    }, { spacing = 0 }, rects)
    local chart_rect = rects[1]
    local status_rect = rects[2]
    chart:render(frame, chart_rect)

    status_buf:reset()
    status_buf:append_literal("b backend: ")
    status_buf:append_literal(tostring(chart.backend))
    status_buf:append_literal("  m colormap: ")
    status_buf:append_literal(colormaps[colormap_index])
    status_buf:append_literal("  r reset  q quit")
    local width = math.max(1, status_rect.width)
    frame.buffer:set_string(status_rect.x, status_rect.y,
      status_buf:get_string(), Color.cyan, nil, 0, width)
    for row = 1, 2 do
      frame.buffer:set_string(status_rect.x, status_rect.y + row,
        string.rep(" ", width), nil, nil, 0, width)
    end
  end,
  cleanup = function(ctx)
    pcall(chart.close, chart, ctx.image_manager)
  end,
}

local ok, result, err, sig = pcall(tui.run, {
  alt_screen = true,
  mouse = true,
  target_fps = 30,
  detect_capabilities = true,
}, app)
if not ok then
  io.stderr:write(tostring(result) .. "\n")
  os.exit(1)
end
if result == false and err == "signal" then
  os.exit(128 + (tonumber(sig) or 0))
end
if not result then
  io.stderr:write(tostring(err) .. "\n")
  os.exit(1)
end
os.exit(0)
