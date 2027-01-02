-- Batch 2 regressions: [F-06] [F-08] [F-12] [F-13] [F-14] [F-38]

local SELF = "test_batch2_draw_jit.lua"
local CHILD_ENV = "CURSED_BATCH2_CHILD"
local CHILD_TIMEOUT_SEC = 20

local function find_root()
  local script = (arg and arg[0]) or ("tests/" .. SELF)
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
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

local ffi = require("ffi")
local tui = require("cursed")
local Color = tui.Color
local Chart = tui.Chart
local RasterCanvas = tui.RasterCanvas
local Rect = tui.Rect

local INF = math.huge
local NAN = 0 / 0
local BACKENDS = { "pixel", "octant", "sextant", "halfblock", "braille", "ascii" }

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function new_sink()
  return {
    bytes = 0,
    data = {},
    write = function(self, chunk)
      self.bytes = self.bytes + #chunk
      self.data[#self.data + 1] = chunk
      return #chunk
    end,
    reset = function(self)
      self.bytes = 0
      self.data = {}
    end,
  }
end

local function new_manager()
  return tui.ImageManager.new({ tmux_mode = false, use_shm = false, direct = true })
end

local function new_frame(cols, rows, manager)
  return tui.Frame.new({
    buffer = tui.Buffer.new(cols, rows),
    area = Rect.new(1, 1, cols, rows),
    cell_px = { w = 4, h = 8 },
    blitter = "kgp",
    image_manager = manager,
  })
end

local function render_all_backends(label, build)
  for i = 1, #BACKENDS do
    local backend = BACKENDS[i]
    local manager = new_manager()
    local chart = build(backend)
    check(chart:render(new_frame(40, 12, manager), Rect.new(1, 1, 40, 12)) == true,
      label .. ": " .. backend)
    chart:close(manager)
  end
end

-- Hostile coordinates -------------------------------------------------------
-- Run in a child process: before the fixes these cases hung or segfaulted.

local EXTREMES = {
  INF, -INF, NAN, math.log(0), 1e308, -1e308,
  1.7976931348623157e308, -1.7976931348623157e308, 5e-324, 0, 3,
}

local function child_canvas_line()
  local canvas = tui.Canvas.new({ x_bounds = { 0, 10 }, y_bounds = { -1, 1 } })
  local non_finite_drawn = 0
  canvas:set_paint(function(ctx)
    for a = 1, #EXTREMES do
      for b = 1, #EXTREMES do
        local u, v = EXTREMES[a], EXTREMES[b]
        local drew = {
          ctx:line(u, 0, v, 0, 1), ctx:line(5, u, 5, v, 1),
          ctx:line(u, v, 5, 0, 1), ctx:line(5, 0, u, v, 1),
        }
        if u ~= u or u == INF or u == -INF then
          for k = 1, #drew do
            if drew[k] then non_finite_drawn = non_finite_drawn + 1 end
          end
        end
        ctx:point(u, v, 1)
        ctx:rect(u, v, v, u, 1)
        ctx:circle(u, v, 1, 1)
        ctx:circle(5, 0, u, 1)
      end
    end
  end)
  check(canvas:render(new_frame(20, 6), Rect.new(1, 1, 20, 6)) == true,
    "F-06: canvas render with hostile coordinates")
  check(non_finite_drawn == 0, "F-06: non-finite endpoints must be rejected")

  -- Bounds spanning the double range make projection itself non-finite.
  local wide = tui.Canvas.new({ x_bounds = { -1e308, 1e308 }, y_bounds = { -INF, INF } })
  wide:set_paint(function(ctx)
    for a = 1, #EXTREMES do
      ctx:line(EXTREMES[a], EXTREMES[a], 0, 0, 1)
      ctx:point(EXTREMES[a], EXTREMES[a], 1)
    end
  end)
  check(wide:render(new_frame(20, 6), Rect.new(1, 1, 20, 6)) == true,
    "F-06: canvas render with overflowing bounds")
end

local function child_charts()
  local datasets = {
    { 1, INF, 2, -INF, 3 },
    { 1, math.log(0), 2 },
    { NAN, NAN, NAN },
    { INF, -INF },
    { -1e308, 1e308, 0 },
    { -1.7976931348623157e308, 1.7976931348623157e308 },
    { 1e308, 1e308 },
    { 5e-324, 0 },
  }
  local kinds = { "line", "area", "step", "scatter", "histogram" }
  local bounds = { false, { -1, 1 }, { -1e308, 1e308 } }
  for d = 1, #datasets do
    for k = 1, #kinds do
      for b = 1, #bounds do
        render_all_backends("F-06: chart " .. kinds[k] .. " dataset " .. d, function(backend)
          local chart = Chart.new({ backend = backend, y_bounds = bounds[b] or nil })
          chart[kinds[k]](chart, datasets[d])
          if kinds[k] ~= "histogram" then
            chart[kinds[k]](chart, datasets[d], datasets[d])
          end
          return chart:set_cursor(1, 1e308)
        end)
      end
    end
    render_all_backends("F-06: heatmap dataset " .. d, function(backend)
      return Chart.new({ backend = backend }):heatmap({ datasets[d], datasets[d] })
    end)
  end
end

local function child_raster_primitives()
  local w, h = 16, 12
  local guard = 256
  local rc = RasterCanvas.new(w, h)
  check(rc.cap >= w * h * 4 + guard, "raster has slack to use as a guard zone")
  for i = w * h * 4, w * h * 4 + guard - 1 do rc.buf[i] = 0xA5 end

  local kinds = { "dot", "cross", "x", "diamond", "circle", "square" }
  for a = 1, #EXTREMES do
    for b = 1, #EXTREMES do
      local u, v = EXTREMES[a], EXTREMES[b]
      rc:line(u, 0, v, 0, 255, 0, 0)
      rc:line(0, u, 0, v, 255, 0, 0)
      rc:line(u, v, v, u, 255, 0, 0)
      rc:line(u, v, 3, 4, 255, 0, 0)
      rc:aa_line(u, v, v, u, 255, 0, 0, 200)
      rc:aa_line(u, v, 3, 4, 255, 0, 0, 200)
      rc:rect(u, v, v, u, 255, 0, 0, 255, true)
      rc:rect(u, v, v, u, 255, 0, 0, 255, false)
      rc:rect(3, 3, u, v, 255, 0, 0, 255, false)
      rc:fill_rect_u32(u, v, v, u, 0xFFFFFFFF)
      rc:circle(u, v, 3, 255, 0, 0, 255, true)
      rc:area_fill({ u, v, 3 }, { v, u, 4 }, 3, u, 255, 0, 0, 100)
      for k = 1, #kinds do
        rc:marker(u, v, kinds[k], 3, 255, 0, 0)
        rc:marker(3, 3, kinds[k], u, 255, 0, 0)
      end
    end
  end
  for i = w * h * 4, w * h * 4 + guard - 1 do
    check(rc.buf[i] == 0xA5, "F-13: write past the end of the raster")
  end

  rc:clear()
  check(rc:line(-1e308, 5, 1e308, 5, 9, 8, 7) == true, "F-13: huge line crosses canvas")
  for x = 0, w - 1 do
    check(rc:get_pixel(x, 5) == 9, "F-13: huge line fills its row at " .. x)
  end
  rc:clear()
  check(rc:rect(-1e308, -1e308, 1.7e308, 1.7e308, 9, 8, 7, 255, true) == true,
    "F-13: huge rect covers canvas")
  check(rc:get_pixel(0, 0) == 9 and rc:get_pixel(w - 1, h - 1) == 9,
    "F-13: huge rect fills both corners")
  check(rc:line(0, 0, INF, 0, 1, 1, 1) == false, "F-13: line rejects Inf")
  check(rc:rect(0, 0, NAN, 4, 1, 1, 1) == false, "F-13: rect rejects NaN")
  check(rc:marker(-INF, 0, "x", 3, 1, 1, 1) == false, "F-13: marker rejects -Inf")
end

local function run_child()
  ffi.cdef("unsigned int alarm(unsigned int seconds);")
  ffi.C.alarm(CHILD_TIMEOUT_SEC)
  child_canvas_line()
  child_charts()
  child_raster_primitives()
end

local function test_hostile_coordinates()
  local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
  local first = 0
  while arg and arg[first - 1] do first = first - 1 end
  local interpreter = first < 0 and arg[first] or "luajit"
  local status = os.execute(CHILD_ENV .. "=1 " .. quote(interpreter) .. " "
    .. quote(root .. "/tests/" .. SELF))
  check(status == 0 or status == true,
    "F-06/F-13: child failed, crashed or hung (status " .. tostring(status) .. ")")
end

-- F-08 ----------------------------------------------------------------------

local function test_sextant_glyph_selection()
  local buffer = tui.Buffer.new(1, 1)
  local rect = Rect.new(1, 1, 1, 1)
  local px = ffi.new("uint8_t[24]")
  local function blit()
    check(tui.Blitter.sextant(buffer, rect, px, 2, 3, { fit = "stretch" }) == true,
      "F-08: sextant blit")
    return buffer.cells[0]
  end
  local function check_glyph(c, mask)
    check(c.ch_len == tui.Blitter.SEXTANT_LENGTHS[mask], "F-08: glyph length " .. mask)
    for k = 0, c.ch_len - 1 do
      check(c.ch[k] == tui.Blitter.SEXTANT_GLYPHS[mask][k], "F-08: glyph bytes " .. mask)
    end
  end

  for mask = 1, 62 do
    for i = 0, 5 do
      local on = bit.band(bit.rshift(mask, i), 1)
      px[i * 4], px[i * 4 + 1], px[i * 4 + 2] = 10 + on * 200, 20 + on * 200, 30 + on * 200
      px[i * 4 + 3] = 255
    end
    local c = blit()
    check_glyph(c, mask)
    check(c.fg == Color.rgb(210, 220, 230) and c.bg == Color.rgb(10, 20, 30),
      "F-08: bright foreground, dark background " .. mask)

    for i = 0, 5 do
      px[i * 4 + 3] = bit.band(bit.rshift(mask, i), 1) == 1 and 128 or 127
    end
    c = blit()
    check_glyph(c, mask)
    check(c.fg == Color.rgb(210, 220, 230), "F-08: first opaque sample is foreground")
  end

  -- (-120, 72, -56) is a zero-luminance offset, so only the color differs.
  for i = 0, 5 do
    local far = i == 4
    px[i * 4] = far and 5 or 125
    px[i * 4 + 1] = far and 197 or 125
    px[i * 4 + 2] = far and 69 or 125
    px[i * 4 + 3] = 255
  end
  local c = blit()
  check_glyph(c, 16)
  check(c.fg == Color.rgb(5, 197, 69) and c.bg == Color.rgb(125, 125, 125),
    "F-08: equal luminance falls back to color distance")
end

local function check_no_nyi(label, frames, fn)
  local vmdef = require("jit.vmdef")
  local nyi = {}
  local function on_trace(what, _, func, pc, code)
    if what ~= "abort" then return end
    local reason = type(code) == "number" and vmdef.traceerr[code] or tostring(code)
    if reason:find("NYI", 1, true) then
      nyi[#nyi + 1] = reason .. " @ " .. tostring(require("jit.util").funcinfo(func, pc).loc)
    end
  end
  jit.flush()
  jit.attach(on_trace, "trace")
  local ok, err = pcall(function()
    for _ = 1, frames do fn() end
  end)
  jit.attach(on_trace)
  check(ok, err)
  check(#nyi == 0, label .. " NYI abort: " .. tostring(nyi[1]))
end

local function test_sextant_jit_clean()
  if not jit.status() then return end
  local w, h = 160, 90
  local px = ffi.new("uint8_t[?]", w * h * 4)
  for i = 0, w * h * 4 - 1 do px[i] = (i * 37 + math.floor(i / 11)) % 256 end
  local buffer = tui.Buffer.new(80, 24)
  local rect = Rect.new(1, 1, 80, 24)
  local opts = { fit = "stretch" }
  local function blit() tui.Blitter.sextant(buffer, rect, px, w, h, opts) end
  check_no_nyi("F-08: sextant", 300, blit)

  collectgarbage("collect")
  collectgarbage("stop")
  local before = collectgarbage("count")
  for _ = 1, 100 do blit() end
  local per_frame = (collectgarbage("count") - before) * 1024 / 100
  collectgarbage("restart")
  check(per_frame < 1024, "F-08: sextant allocates " .. per_frame .. " B/frame")
end

local function test_ascii_chart_jit_clean()
  if not jit.status() then return end
  local n = 1000
  local xs, ys = ffi.new("double[?]", n), ffi.new("double[?]", n)
  for i = 0, n - 1 do
    xs[i] = i * 8 / (n - 1)
    ys[i] = math.sin(xs[i] * 1.3)
  end
  local frame, rect = new_frame(24, 10), Rect.new(1, 1, 24, 10)
  for _, kind in ipairs({ "line", "area", "step", "scatter", "histogram" }) do
    local chart = Chart.new({ backend = "ascii", x_bounds = { 0, 8 }, y_bounds = { -1, 1 } })
    if kind == "histogram" then
      chart:histogram(ys, { count = 60 })
    else
      chart[kind](chart, xs, ys, { count = n })
    end
    check_no_nyi("ascii " .. kind, 200, function() chart:render(frame, rect) end)
  end
end

-- F-12 ----------------------------------------------------------------------

-- A 16-entry LUT at the start of a 256-entry block: any read past the declared
-- length returns the sentinel instead of undefined heap bytes.
local SENTINEL = 0xEE

local function guarded_lut(steps, first, last)
  local block = ffi.new("uint8_t[1024]")
  ffi.fill(block, 1024, SENTINEL)
  check(Color.gradient_into(ffi.cast("uint8_t *", block), steps, { first, last }) ~= false,
    "gradient_into")
  return block, ffi.cast("uint8_t *", block)
end

local function test_short_colormaps()
  local red, blue = Color.rgb(255, 0, 0), Color.rgb(0, 0, 255)
  local rc = RasterCanvas.new(1, 1)
  local function lookup(value, lut, steps)
    check(rc:heatmap_tile(0, 0, 1, 1, value, lut, steps) == true, "heatmap_tile")
    return rc:get_pixel(0, 0)
  end
  local function check_ends(label, lut, steps)
    local r, g, b, a = lookup(0, lut, steps)
    check(r == 255 and g == 0 and b == 0 and a == 255, label .. ": first stop at 0.0")
    r, g, b, a = lookup(1, lut, steps)
    check(r == 0 and g == 0 and b == 255 and a == 255, label .. ": last stop at 1.0")
  end

  local grad = Color.gradient({ red, blue }, 16)
  check_ends("F-12: gradient object", grad)
  check_ends("F-12: raw pointer with steps", grad.ptr, grad.steps)
  check_ends("F-12: sized array", grad._buf)
  check_ends("F-12: array caps oversized steps", grad._buf, 256)

  local block, ptr = guarded_lut(16, red, blue)
  for i = -10, 1010 do
    local r, g, b = lookup(i / 1000, ptr, 16)
    check(not (r == SENTINEL and g == SENTINEL and b == SENTINEL),
      "F-12: out-of-range LUT read at " .. i / 1000)
  end
  check(block ~= nil, "keep LUT anchored")

  local steps_of = function(...) return (select(2, RasterCanvas.resolve_lut(...))) end
  check(steps_of(ffi.new("uint8_t[2][4]")) == 2, "F-12: pointer-sized array is still an array")

  -- A pointer whose length is missing or unusable must never be read.
  local full = Color.gradient({ red, blue }, 256)
  local rejected = {
    { grad.ptr }, { full.ptr }, { { ptr = grad.ptr } },
    { ffi.cast("uint32_t *", full.ptr) }, { ffi.cast("uint8_t (*)[4]", full.ptr) },
    { ffi.cast("void *", full.ptr) },
    { grad.ptr, 0 }, { grad.ptr, -4 }, { grad.ptr, NAN }, { grad.ptr, INF },
    { Color.gradient({ red }, 0) },
  }
  rc:clear()
  for i = 1, #rejected do
    local lut, steps = rejected[i][1], rejected[i][2]
    local got, err = RasterCanvas.resolve_lut(lut, steps)
    check(got == nil and type(err) == "string", "F-12: resolve_lut rejects case " .. i)
    got, err = rc:heatmap_tile(0, 0, 1, 1, 0.5, lut, steps)
    check(not got and type(err) == "string", "F-12: heatmap_tile rejects case " .. i)
    check(select(4, rc:get_pixel(0, 0)) == 0, "F-12: rejected tile draws nothing")
    for b = 1, #BACKENDS do
      local manager = new_manager()
      local chart = Chart.new({ backend = BACKENDS[b] })
        :set_colormap(lut, steps):heatmap({ { 0, 1 } })
      got, err = chart:render(new_frame(8, 4, manager), Rect.new(1, 1, 8, 4))
      check(got == nil and type(err) == "string",
        "F-12: chart rejects case " .. i .. " on " .. BACKENDS[b])
    end
  end

  -- Series, chart and spec-table forms, through a raster backend.
  local forms = {
    { { colormap = grad }, {} },
    { { colormap = ptr, colormap_steps = 16 }, {} },
    { {}, { colormap = ptr, colormap_steps = 16 } },
    { {}, { colormap = { ptr = ptr, steps = 16 } } },
  }
  for i = 1, #forms do
    local series_opts, chart_opts = forms[i][1], forms[i][2]
    series_opts.min, series_opts.max = 0, 1
    chart_opts.backend, chart_opts.axes, chart_opts.grid = "halfblock", false, false
    local chart = Chart.new(chart_opts):heatmap({ { 0, 1 } }, series_opts)
    check(chart:render(new_frame(8, 2), Rect.new(1, 1, 8, 2)) == true, "F-12: chart render")
    local r, _, b = chart._raster:get_pixel(0, 1)
    check(r == 255 and b == 0, "F-12: chart low color, form " .. i)
    r, _, b = chart._raster:get_pixel(7, 1)
    check(r == 0 and b == 255, "F-12: chart high color, form " .. i)
  end
  local braille = Chart.new({ backend = "braille", axes = false, grid = false })
    :heatmap({ { 1 } }, { colormap = ptr, colormap_steps = 16, min = 0, max = 1 })
  local frame = new_frame(1, 1)
  check(braille:render(frame, Rect.new(1, 1, 1, 1)) == true, "F-12: braille render")
  check(frame.buffer.cells[0].fg == blue, "F-12: braille high color")
end

-- F-14 ----------------------------------------------------------------------

local function test_idle_chart_upload()
  local manager = new_manager()
  local sink = new_sink()
  local frame = new_frame(40, 12, manager)
  local rect = Rect.new(1, 1, 40, 12)
  local ys = { 1, 3, 2, 5, 4 }
  local grad = Color.gradient({ Color.rgb(0, 0, 0), Color.rgb(255, 255, 255) }, 8)
  local chart = Chart.new({ backend = "pixel", x_bounds = { 0, 6 }, y_bounds = { 0, 6 } })
    :line({ 1, 2, 3, 4, 5 }, ys, { color = Color.rgb(255, 0, 0) })
    :heatmap({ { 0, 1 }, { 1, 0 } }, { colormap = grad })

  local function draw()
    sink:reset()
    check(chart:render(frame, rect) == true, "F-14: chart render")
    manager:diff_and_emit(sink)
    return sink.bytes
  end
  local function check_uploads_once(label)
    check(draw() > 1000, "F-14: must upload after " .. label)
    check(draw() == 0, "F-14: idle again after " .. label)
  end

  check_uploads_once("first render")
  chart:mark_dirty()
  check_uploads_once("mark_dirty")
  check(chart:mark_dirty() == chart, "F-14: mark_dirty is chainable")
  draw()

  ys[3] = 2.5
  check_uploads_once("in-place sample edit")
  chart.series[2].matrix[1][1] = 0.5
  check_uploads_once("in-place heatmap edit")
  chart:update_series(1, nil, ys)
  check_uploads_once("update_series")
  chart.series[1].color = Color.rgb(0, 255, 0)
  check_uploads_once("series color change")
  chart:set_grid(false)
  check_uploads_once("grid toggle")
  chart:set_y_bounds(0, 7)
  check_uploads_once("bounds change")
  chart:set_cursor(2, 3)
  check_uploads_once("cursor snap")
  chart:set_cursor(2.1, 3)
  check_uploads_once("cursor motion within one snap point moves the crosshair")
  chart:set_cursor(2.1, 3)
  check(draw() == 0, "F-14: an unmoved cursor stays idle")
  chart.series[2].colormap = "magma"
  check_uploads_once("colormap change")
  rect = Rect.new(1, 1, 30, 10)
  check_uploads_once("resize")

  rect = Rect.new(3, 2, 30, 10)
  local moved = draw()
  check(moved > 0 and moved < 200, "F-14: moving only re-places the image, got " .. moved)

  manager:cleanup(sink)
  check_uploads_once("manager cleanup")

  -- An idle raster must still be painted into a fresh cell buffer.
  chart.backend = "sextant"
  draw()
  local fresh = new_frame(40, 12, manager)
  chart:render(fresh, rect)
  for i = 0, fresh.buffer.count - 1 do
    check(fresh.buffer.cells[i].fg == frame.buffer.cells[i].fg
      or fresh.buffer.cells[i].ch[0] == 32, "F-14: cached sextant frame matches")
  end
  local painted = 0
  for i = 0, fresh.buffer.count - 1 do
    if fresh.buffer.cells[i].ch[0] >= 0xE2 then painted = painted + 1 end
  end
  check(painted > 0, "F-14: cached sextant raster is blitted")
  chart:close(manager)
  manager:cleanup(sink)
end

-- F-38 ----------------------------------------------------------------------

local function test_area_fill_gaps()
  for _, n in ipairs({ 100, 200 }) do
    local rc = RasterCanvas.new(n, 4)
    for gap = 1, n do
      for _, hole in ipairs({ "nil", "nan" }) do
        local xs, ys = {}, {}
        for i = 1, n do xs[i], ys[i] = i - 0.5, 1 end
        if hole == "nil" then xs[gap], ys[gap] = nil, nil else ys[gap] = NAN end
        rc:clear()
        check(rc:area_fill(xs, ys, n, 3, 255, 0, 0, 255) == true, "F-38: area_fill")
        for col = 0, n - 1 do
          -- Both segments touching the gap are undrawn, as is a neighbour left
          -- isolated between the gap and the end of the data.
          local isolated = (gap == 2 and col == 0) or (gap == n - 1 and col == n - 1)
          if col < gap - 2 or (col > gap and not isolated) then
            local r = rc:get_pixel(col, 2)
            check(r == 255 or isolated, string.format(
              "F-38: n=%d %s gap=%d leaves column %d empty", n, hole, gap, col))
          end
        end
        check(rc:get_pixel(gap - 1, 2) == 0, "F-38: gap stays empty")
      end
    end
  end

  local ys = {}
  for i = 1, 100 do ys[i] = 1 end
  ys[64] = NAN
  local chart = Chart.new({
    backend = "halfblock", axes = false, grid = false,
    x_bounds = { 1, 100 }, y_bounds = { 0, 2 },
  }):area(ys, { count = 100 })
  check(chart:render(new_frame(100, 4), Rect.new(1, 1, 100, 4)) == true, "F-38: chart render")
  local _, _, _, left = chart._raster:get_pixel(20, 6)
  local _, _, _, hole = chart._raster:get_pixel(63, 6)
  local _, _, _, right = chart._raster:get_pixel(90, 6)
  check(left > 0 and right > 0 and hole == 0, "F-38: chart fills both sides of the gap")
end

if os.getenv(CHILD_ENV) then
  run_child()
  return true
end

test_hostile_coordinates()
test_sextant_glyph_selection()
test_sextant_jit_clean()
test_ascii_chart_jit_clean()
test_short_colormaps()
test_idle_chart_upload()
test_area_fill_gaps()
print("[PASS] " .. SELF)
return true
