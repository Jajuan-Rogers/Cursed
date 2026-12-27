local function find_root()
  local script = (arg and arg[0]) or "tests/test_raster_chart.lua"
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

local ffi = require("ffi")
local tui = require("cursed")
local Color = tui.Color
local RasterCanvas = tui.RasterCanvas
local Chart = tui.Chart
local Plot = tui.Plot
local Buffer = tui.Buffer
local Frame = tui.Frame
local Rect = tui.Rect
local cell = require("cursed.core.cell")
local posix = tui.Posix

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function contains(haystack, needle)
  return string.find(haystack, needle, 1, true) ~= nil
end

local function buffer_text(buffer)
  local rows = {}
  for y = 1, buffer.height do
    local row = {}
    local n = 0
    for x = 1, buffer.width do
      local c = buffer.cells[(y - 1) * buffer.width + x - 1]
      local clen = tonumber(c.ch_len) or 0
      if clen == 0 then
        n = n + 1; row[n] = " "
      else
        for j = 0, clen - 1 do
          n = n + 1; row[n] = string.char(c.ch[j])
        end
      end
    end
    rows[y] = table.concat(row)
  end
  return table.concat(rows, "\n")
end

local function buffer_contains(buffer, needle)
  return contains(buffer_text(buffer), needle)
end

local function snapshot_shm()
  local names = {}
  local pipe = io.popen("ls -1 /dev/shm 2>/dev/null")
  if pipe then
    for line in pipe:lines() do
      if string.match(line, "^lt_%d+_%d+$") then names[line] = true end
    end
    pipe:close()
  end
  return names
end

local function cleanup_shm(before, manager)
  if manager then
    for i = 1, manager._shm_ring_count or 0 do
      local name = manager._shm_ring[(manager._shm_ring_head - i) % 16 + 1]
      if name then posix.shm_unlink(name) end
    end
  end
  local pipe = io.popen("ls -1 /dev/shm 2>/dev/null")
  if pipe then
    for line in pipe:lines() do
      if string.match(line, "^lt_%d+_%d+$") and not before[line] then
        posix.shm_unlink("/" .. line)
      end
    end
    pipe:close()
  end
end

local function count_nonblank(buffer)
  local n = 0
  for i = 0, buffer.count - 1 do
    local c = buffer.cells[i]
    if tonumber(c.ch_len) > 0 and c.ch[0] ~= 32 then n = n + 1 end
  end
  return n
end

local function has_braille(buffer)
  for i = 0, buffer.count - 1 do
    local c = buffer.cells[i]
    local clen = tonumber(c.ch_len) or 0
    if clen >= 3 then
      local b0, b1, b2 = c.ch[0], c.ch[1], c.ch[2]
      if b0 == 0xE2 and b1 == 0xA0 and b2 >= 0x80 and b2 <= 0xBF then
        return true
      end
      if b0 == 0xE2 and b1 >= 0xA1 and b1 <= 0xA3 then return true end
    end
  end
  return false
end

local function test_raster_primitives()
  local c = RasterCanvas.new(20, 16)
  check(c.cap >= 20 * 16 * 4, "capacity is byte sized and geometric")
  local cap = c.cap
  c:resize(10, 8)
  check(c.cap == cap, "resize within capacity reuses buffer")
  c:resize(0, 0)
  check(c.width == 0 and c.height == 0, "resize 0x0")
  c:resize(20, 16)
  c:clear(Color.rgb(0, 0, 0, 255))
  local r, g, b, a = c:get_pixel(0, 0)
  check(r == 0 and g == 0 and b == 0 and a == 255, "clear with packed color")
  c:clear()

  check(c:pixel(0, 0, Color.crimson) == true, "packed pixel")
  r, g, b, a = c:get_pixel(0, 0)
  check(r == 220 and g == 20 and b == 60 and a == 255, "packed color unpacked")
  check(c:pixel(19, 15, 10, 20, 30) == true, "default alpha 255")
  local _, _, _, pa = c:get_pixel(19, 15)
  check(pa == 255, "pixel default alpha")
  check(c:pixel(20, 0, 1, 2, 3) == false, "pixel clip max x")
  check(c:pixel(-1, 0, 1, 2, 3) == false, "pixel clip min x")
  check(c:pixel(0, 16, 1, 2, 3) == false, "pixel clip max y")
  check(c:pixel(0, 0 / 0, 1, 2, 3) == false, "pixel NaN")
  check(c:pixel(math.huge, 0, 1, 2, 3) == false, "pixel Inf")

  c:clear(0, 0, 0, 255)
  check(c:blend_pixel(2, 2, 255, 255, 255, 128) == true, "blend pixel")
  r = c:get_pixel(2, 2)
  check(r >= 127 and r <= 129, "blend alpha result")
  check(c:blend_pixel(2, 2, Color.rgb(0, 0, 0), 0) == true,
    "blend packed alpha zero")
  check(c:blend_pixel(-1, 2, 255, 0, 0) == false, "blend clip")

  c:clear()
  check(c:line(-5, 5, 25, 5, Color.rgb(0, 255, 0)) == true,
    "line clipped endpoints")
  local _, gg, _, la = c:get_pixel(0, 5)
  check(gg == 255 and la == 255, "clipped line start inside")
  check(c:line(0, 0, 0 / 0, 4, 255, 0, 0) == false, "line NaN")
  check(c:line(100, 100, 110, 110, 255, 0, 0) == false, "line outside")

  c:clear()
  check(c:aa_line(0, 0, 19, 9, 255, 255, 0) == true, "aa_line")
  local partial = 0
  for y = 0, 15 do
    for x = 0, 19 do
      local _, _, _, aa = c:get_pixel(x, y)
      if aa and aa > 0 and aa < 255 then partial = partial + 1 end
    end
  end
  check(partial > 0, "aa_line produces anti-aliased pixels")
  check(c:aa_line(0, 0 / 0, 5, 5, 255, 0, 0) == false, "aa_line NaN")

  c:clear()
  check(c:rect(1, 1, 5, 4, Color.blue, true) == true, "filled rect packed")
  local _, _, rb, ra = c:get_pixel(2, 2)
  check(rb == 255 and ra == 255, "filled rect interior")
  c:clear()
  check(c:rect(-2, -2, 10, 10, 0, 255, 0, 255, false) == true,
    "outline rect clip")
  local _, og, _, oa = c:get_pixel(7, 0)
  check(og == 255 and oa == 255, "outline rect clipped edge")
  c:clear()
  check(c:rect(2, 2, 5, 5, 0, 255, 0, 255, false) == true, "outline rect")
  local _, _, _, hole_a = c:get_pixel(4, 4)
  check(hole_a == 0, "outline rect interior empty")
  check(c:rect(0, 0, 0, 5, 255, 0, 0) == false, "zero rect")
  check(c:rect(0 / 0, 0, 5, 5, 255, 0, 0) == false, "rect NaN")

  c:clear()
  check(c:circle(10, 8, 4, Color.gold, false) == true, "circle outline packed")
  local _, _, _, ca = c:get_pixel(14, 8)
  check(ca == 255, "circle cardinal")
  c:clear()
  check(c:circle(10, 8, 4, 255, 0, 0, 255, true) == true, "circle filled")
  local _, _, _, fa = c:get_pixel(10, 8)
  check(fa == 255, "circle center")
  check(c:circle(10, 8, 0 / 0, 255, 0, 0) == false, "circle NaN")
  check(c:circle(10, 8, -2, 255, 0, 0) == false, "circle negative radius")

  local kinds = { "dot", "cross", "x", "diamond", "circle", "square" }
  for i = 1, #kinds do
    c:clear()
    check(c:marker(10, 8, kinds[i], 3, Color.cyan) == true,
      "marker " .. kinds[i])
    local any = false
    for y = 0, 15 do
      for x = 0, 19 do
        local _, _, _, ma = c:get_pixel(x, y)
        if ma and ma > 0 then any = true end
      end
    end
    check(any, "marker drew pixels: " .. kinds[i])
  end
  check(c:marker(0 / 0, 1, "cross", 2, 255, 0, 0) == false, "marker NaN")

  c:clear()
  local xs = { 0, 4, 8, 12, 16 }
  local ys = { 12, 4, 12, 3, 10 }
  check(c:polyline(xs, ys, 5, Color.rgb(0, 255, 0)) == true, "polyline")
  local _, _, _, pl = c:get_pixel(16, 10)
  check(pl == 255, "polyline endpoint")
  c:clear()
  local gap_xs = { 0, 5, 10, 15 }
  local gap_ys = { 2, 0 / 0, 2, 2 }
  c:polyline(gap_xs, gap_ys, 4, 255, 0, 0)
  local _, _, _, g1 = c:get_pixel(2, 2)
  local _, _, _, g2 = c:get_pixel(12, 2)
  check(g1 ~= nil, "polyline finite segment")
  check(c:polyline({ 0, 1 }, { 0, 0 / 0 }, 2, 255, 0, 0) ~= nil,
    "polyline NaN safe")

  c:clear()
  check(c:area_fill(xs, ys, 5, 15, 0, 0, 255, 120) == true, "area_fill")
  local _, _, _, af = c:get_pixel(4, 14)
  check(af == 120, "area_fill translucent")
  check(c:area_fill(xs, ys, 5, 0 / 0, 0, 0, 255, 120) == false,
    "area_fill NaN baseline")

  c:clear()
  check(c:fill_rect_u32(2, 2, 4, 3, RasterCanvas.pack_rgba(1, 2, 3, 4)) == true,
    "fill_rect_u32")
  local fr, fg, fb, fa2 = c:get_pixel(3, 3)
  check(fr == 1 and fg == 2 and fb == 3 and fa2 == 4, "u32 values")

  local names = { "viridis", "magma", "plasma", "inferno", "grayscale" }
  for i = 1, #names do
    local lut = RasterCanvas.colormaps[names[i]]
    check(lut ~= nil, "LUT exists: " .. names[i])
    local prev = -1
    for k = 0, 255 do
      local row = lut[k]
      for ch = 0, 3 do
        local v = tonumber(row[ch])
        check(v ~= nil and v >= 0 and v <= 255, "LUT component range")
      end
      if names[i] == "grayscale" then
        local v = tonumber(row[0])
        check(v >= prev, "grayscale LUT monotonic")
        prev = v
      end
    end
  end
  c:clear()
  check(c:heatmap_tile(0, 0, 2, 2, -1, RasterCanvas.colormaps.viridis),
    "heatmap negative clamp")
  local h0r, h0g, h0b, h0a = c:get_pixel(0, 0)
  check(h0r ~= nil and h0g ~= nil and h0b ~= nil and h0a == 255,
    "heatmap low color")
  check(c:heatmap_tile(2, 0, 2, 2, 99, "grayscale"),
    "heatmap high clamp name LUT")
  local hr, hg, hb, ha = c:get_pixel(2, 0)
  check(hr == 255 and hg == 255 and hb == 255 and ha == 255,
    "heatmap high grayscale")
  check(c:heatmap_tile(4, 0, 2, 2, 0 / 0, RasterCanvas.colormaps.magma),
    "heatmap NaN safe")
  check(c:heatmap_tile(0 / 0, 0, 2, 2, 0.5) == false, "heatmap NaN coord")
end

local function test_raster_kgp_lifecycle()
  local before = snapshot_shm()
  local manager = tui.ImageManager.new({ tmux_mode = false })
  local frame = Frame.new({
    buffer = Buffer.new(20, 8),
    area = Rect.new(1, 1, 20, 8),
    image_manager = manager,
    cell_px = { w = 4, h = 8 },
    blitter = "kgp",
  })
  local rc = RasterCanvas.new()
  rc:resize(40, 32)
  rc:clear(10, 200, 30, 255)
  local rect = Rect.new(1, 1, 10, 4)
  local rects = { blitter = "kgp" }
  check(rc:render(frame, rect, rects) == true, "rc:render KGP")
  local id = rc._kgp_image_id
  check(id ~= nil and manager.images[id] ~= nil, "KGP image uploaded")
  -- switch to sextant
  check(rc:render(frame, rect, { blitter = "sextant" }) == true,
    "render sextant")
  check(rc._kgp_image_id == nil and manager.images[id] == nil,
    "KGP image deleted on switch to sextant")
  -- switch to halfblock
  check(rc:render(frame, rect, { blitter = "halfblock" }) == true,
    "render halfblock")
  check(rc._kgp_image_id == nil, "no KGP image in halfblock")
  -- switch back to KGP, then 0x0 resize must release
  check(rc:render(frame, rect, { blitter = "kgp" }) == true,
    "render KGP again")
  local id2 = rc._kgp_image_id
  check(id2 ~= nil and manager.images[id2] ~= nil, "KGP re-uploaded")
  check(rc:render(frame, Rect.new(1, 1, 0, 0), { blitter = "kgp" }) == false,
    "0x0 render")
  check(rc._kgp_image_id == nil and manager.images[id2] == nil,
    "KGP image deleted on 0x0")
  -- KGP again then explicit close
  rc:resize(40, 32)
  rc:render(frame, rect, { blitter = "kgp" })
  local id3 = rc._kgp_image_id
  check(id3 ~= nil and manager.images[id3] ~= nil, "KGP third upload")
  check(rc:close() == true, "rc close")
  check(rc._kgp_image_id == nil and manager.images[id3] == nil,
    "close deletes KGP image")
  local sink = { write = function(self, chunk) return #chunk end }
  manager:diff_and_emit(sink)
  manager:cleanup(sink)
  cleanup_shm(before, manager)
  check(rc:close() == true, "close idempotent")
  check(rc.render_widget == rc.render, "render_widget alias")
end

local function make_chart_frame(width, height, backend, manager)
  local buffer = Buffer.new(width, height)
  local frame = Frame.new({
    buffer = buffer,
    area = Rect.new(1, 1, width, height),
    cell_px = { w = 2, h = 4 },
    blitter = backend == "pixel" and "kgp" or "sextant",
    image_manager = manager,
  })
  return frame, buffer
end

local function test_chart_api_ergonomics()
  check(Plot == Chart, "Plot alias")
  local chart = Chart.new({
    title = "Telemetry", x_label = "t", y_label = "v",
    backend = "ascii", grid = true, legend = true,
    x_bounds = { 0, 10 }, y_bounds = { -2, 2 },
    colormap = "magma",
  })
  check(chart.backend == "ascii", "config backend")
  check(chart.show_grid == true and chart.show_legend == true, "config flags")
  check(chart.title == "Telemetry", "config title")
  check(chart:set_title("T2") == chart, "fluid set_title")
  check(chart:set_backend("auto") == chart, "fluid set_backend")
  check(chart:set_backend("ascii") == chart, "fluid set_backend2")
  check(chart:set_grid(false) == chart, "fluid set_grid")
  check(chart:grid(true) == chart, "fluid grid alias")
  check(chart:set_legend(false) == chart, "fluid set_legend")
  check(chart:legend(true) == chart, "fluid legend alias")
  check(chart:set_axes(true) == chart, "fluid set_axes")
  check(chart:set_colormap("viridis") == chart, "fluid set_colormap")
  check(chart:set_style({ fg = "crimson" }) == chart, "fluid set_style")
  check(chart.style.fg == Color.crimson, "style string resolved")
  check(chart:set_labels("x", "y") == chart, "fluid set_labels")
  check(chart:set_x_label("xx") == chart and chart:set_y_label("yy") == chart,
    "fluid label setters")
  check(chart:set_x_bounds(1, 5) == chart and chart:set_y_bounds(-3, 3) == chart,
    "fluid bounds setters")
  check(chart:set_bounds({ 0, 8 }, { -1, 1 }) == chart, "fluid set_bounds")

  check(chart:line({ 1, 2, 3 }) == chart, "ys shorthand line")
  check(chart.series[1].count == 3, "ys shorthand count")
  check(chart:line({ 1, 2, 3 }, { 4, 5, 6 },
    { name = "line", color = "#00ff00" }) == chart, "xs ys opts line")
  check(chart.series[2].count == 3, "xs ys count")
  check(chart.series[2]._color_resolved == Color.rgb(0, 255, 0),
    "hex color resolved on mutation")
  check(chart:area({ 1, 2, 3 }, { color = "coral" }) == chart, "area builder")
  check(chart.series[3]._color_resolved == Color.coral,
    "named color resolved on mutation")
  check(chart:scatter({ 1, 2, 3 }, 4, { marker = "cross", size = 2 }) == chart,
    "scatter xs ys opts")
  check(chart.series[4].marker_kind == 2 and chart.series[4].size == 2,
    "marker enum resolved")
  check(chart:step({ 1, 2, 2, 3 }) == chart, "step builder")
  check(chart:histogram({ 1, 2, 2, 3, 4, 4, 4 }, { bins = 4 }) == chart,
    "histogram auto bins")
  local hist = chart.series[6]
  check(hist.bins == 4 and hist.count == 4 and #hist.y == 4,
    "histogram bin count")
  check(chart:histogram({ 2, 4, 1 }, { color = "gold" }) == chart,
    "histogram pre-binned")
  check(chart.series[7].count == 3, "pre-binned histogram count")
  check(chart:heatmap({ { 0, 1 }, { 1, 0 } }, { colormap = "plasma" }) == chart,
    "heatmap 2d")
  check(chart:heatmap({ 1, 2, 3, 4 }, { cols = 2, rows = 2, min = 0,
    max = 4 }) == chart, "heatmap flat")
  check(chart.series[9].min_v == 0 and chart.series[9].max_v == 4,
    "heatmap min max")

  local n = 8
  local xs = ffi.new("double[?]", n)
  local ys = ffi.new("double[?]", n)
  local ys_f = ffi.new("float[?]", n)
  for i = 0, n - 1 do
    xs[i] = i
    ys[i] = math.sin(i)
    ys_f[i] = math.cos(i)
  end
  check(chart:heatmap(ys, { rows = 2, cols = 4 }) == chart,
    "heatmap cdata pointer")
  check(chart.series[10].count == 8, "heatmap pointer count")

  local u = Chart.new({ backend = "braille" })
  check(u:line({ 1, 2, 3 }) == u, "update chart line")
  local s1 = u.series[1]
  check(u:update_series(1, nil, { 4, 5, 6 }) == u, "update_series table")
  check(u.series[1].count == 3 and u.series[1].y[1] == 4,
    "table update values")
  check(u:update_series(1, xs, ys, n) == u, "update_series double pointer")
  check(u.series[1].count == n and u.series[1].x == xs and u.series[1].y == ys,
    "double pointer stored")
  check(u:update_series(1, nil, ys_f, n) == u, "update_series float pointer")
  check(u.series[1].y == ys_f, "float pointer stored")
  local f1, b1 = make_chart_frame(40, 12, "braille")
  check(u:render(f1, Rect.new(1, 1, 40, 12)) == true, "pointer render")
  check(count_nonblank(b1) > 0, "pointer render nonblank")
  check(u.render_widget == u.render, "chart render_widget")
  check(f1:render_widget(u, Rect.new(1, 1, 40, 12)) == true,
    "frame:render_widget")
  check(u:clear_series() == u and u.series_count == 0, "clear_series")
  check(u:line({ 1, 2, 3 }) == u and u.series[1] == s1,
    "clear_series reuses slots")
  check(u:update_series(99, nil, ys) == false, "update bad index")
  local small = Chart.new()
  check(small:line({ 1, 2, 3, 4 }, { 10, 20 }) == small,
    "mismatched lengths line")
  check(small.series[1].count == 2, "mismatched lengths clamp min")
  check(small:update_series(1, { 1, 2 }, { 3, 4, 5 }) == small,
    "update mismatched tables")
  check(small.series[1].count == 2, "update mismatched clamp")
end

local function build_all_types_chart(backend)
  return Chart.new({
    title = "All series", backend = backend,
    x_bounds = { 0, 10 }, y_bounds = { 0, 10 },
    x_label = "X", y_label = "Y",
  })
    :line({ 1, 2, 3, 4 }, { 2, 4, 3, 5 }, { name = "line", color = "cyan" })
    :area({ 1, 2, 3, 4 }, { 1, 2, 1, 2 }, { name = "area", color = "orange" })
    :scatter({ 2, 4, 6, 8 }, { 6, 7, 5, 8 }, { name = "scatter",
      marker = "diamond", size = 2, color = "gold" })
    :step({ 1, 2, 3, 4 }, { 7, 8, 6, 9 }, { name = "step" })
    :histogram({ 1, 2, 2, 5, 6 }, { bins = 4, name = "hist", color = "teal" })
    :heatmap({ { 0.2, 0.5, 0.8 }, { 0.1, 0.4, 0.9 } },
      { name = "heat", cols = 3, rows = 2, colormap = "viridis" })
end

local function test_chart_all_backends()
  local before = snapshot_shm()
  local manager = tui.ImageManager.new({ tmux_mode = false })
  local sink = { chunks = {}, write = function(self, chunk)
    self.chunks[#self.chunks + 1] = chunk
    return #chunk
  end }
  local backends = { "pixel", "sextant", "halfblock", "braille", "ascii" }
  for i = 1, #backends do
    local backend = backends[i]
    local frame, buffer = make_chart_frame(56, 16, backend, manager)
    local chart = build_all_types_chart(backend)
    check(chart:render(frame, Rect.new(1, 1, 56, 16)) == true,
      "all-types render: " .. backend)
    check(count_nonblank(buffer) > 0, "all-types nonblank: " .. backend)
    if backend == "ascii" then
      for k = 0, buffer.count - 1 do
        local c = buffer.cells[k]
        for j = 0, tonumber(c.ch_len) - 1 do
          check(c.ch[j] < 128, "ascii only output")
        end
      end
    elseif backend == "braille" then
      check(has_braille(buffer), "braille codepoints present")
    elseif backend == "pixel" then
      check(chart._raster and chart._raster._kgp_image_id ~= nil,
        "pixel KGP image id")
      manager:diff_and_emit(sink)
      check(#sink.chunks > 0, "pixel KGP first emission")
      local function emit_next(label)
        sink.chunks = {}
        check(chart:render(frame, Rect.new(1, 1, 56, 16)) == true,
          "pixel render: " .. label)
        manager:diff_and_emit(sink)
        return table.concat(sink.chunks)
      end
      check(#emit_next("unchanged") == 0, "unchanged pixel chart emits 0 bytes")
      chart.series[1].y[2] = 4.5
      check(contains(emit_next("data mutation"), "a=f"),
        "data mutation uploads a new frame")
      check(#emit_next("unchanged after mutation") == 0,
        "mutated pixel chart settles to 0 bytes")
      chart:mark_dirty()
      check(contains(emit_next("mark_dirty"), "a=f"),
        "mark_dirty uploads a new frame")
      check(#emit_next("unchanged after mark_dirty") == 0,
        "marked pixel chart settles to 0 bytes")
      sink.chunks = {}
    end
    chart:close(manager)
    if backend == "pixel" then
      check(not chart._raster or chart._raster._kgp_image_id == nil,
        "chart close releases KGP")
    end
  end
  -- auto backend resolves to pixel with KGP frame.
  local pframe = make_chart_frame(40, 12, "pixel", manager)
  local pauto = Chart.new({ backend = "auto" }):line({ 1, 2, 3 })
  check(pauto:render(pframe, Rect.new(1, 1, 40, 12)) == true,
    "auto backend render")
  check(pauto._raster and pauto._raster._kgp_image_id ~= nil,
    "auto chose pixel on KGP frame")
  pauto:close(manager)
  manager:diff_and_emit(sink)
  manager:cleanup(sink)
  cleanup_shm(before, manager)
end

local function test_chart_edge_cases()
  local manager = tui.ImageManager.new({ tmux_mode = false, use_shm = false,
    direct = true })
  local backend = "ascii"
  local empty = Chart.new({ backend = backend })
  local frame, buffer = make_chart_frame(40, 12, backend, manager)
  check(empty:render(frame, Rect.new(1, 1, 40, 12)) == true,
    "empty chart render")

  local one = Chart.new({ backend = backend }):scatter({ 5 })
  check(one:render(frame, Rect.new(1, 1, 40, 12)) == true, "one point chart")
  check(one.y_min < 5 and one.y_max > 5, "one point expands bounds")

  local const = Chart.new({ backend = backend }):line({ 5, 5, 5 })
  check(const:render(frame, Rect.new(1, 1, 40, 12)) == true,
    "constant y chart")
  check(const.y_min < 5 and const.y_max > 5, "constant y expands safely")

  local gaps = Chart.new({ backend = backend })
    :line({ 0, 1, 2, 3, 4 }, { 1, 0 / 0, 2, math.huge, 3 })
  check(gaps:render(frame, Rect.new(1, 1, 40, 12)) == true,
    "NaN/Inf gap chart")
  check(gaps.y_min >= 1 and gaps.y_max <= 3, "NaN/Inf ignored bounds")

  for _, sz in ipairs({ { 0, 0 }, { 1, 1 }, { 3, 2 }, { 8, 4 } }) do
    local w, h = sz[1], sz[2]
    local bw = math.max(1, w)
    local bh = math.max(1, h)
    local b = Buffer.new(bw, bh)
    local f = Frame.new({
      buffer = b, area = Rect.new(1, 1, bw, bh),
      cell_px = { w = 2, h = 4 }, blitter = "sextant",
      image_manager = manager,
    })
    local c = Chart.new({ backend = "ascii", title = "T" })
      :line({ 1, 2, 3 }):heatmap({ { 1, 2 }, { 3, 4 } })
    local ok = c:render(f, Rect.new(1, 1, w, h))
    if w == 0 or h == 0 then
      check(ok == false, "chart 0x0 rect")
    else
      check(ok == true, "chart tiny rect " .. w .. "x" .. h)
      for k = 0, b.count - 1 do
        local cc = b.cells[k]
        for j = 0, tonumber(cc.ch_len) - 1 do
          check(cc.ch[j] < 128, "tiny ascii output")
        end
      end
    end
    local cb = Chart.new({ backend = "braille" }):line({ 1, 2, 3 })
    check(cb:render(f, Rect.new(1, 1, w, h)) == (w > 0 and h > 0),
      "braille tiny rect")
    local cmp = Chart.new({ backend = "pixel" }):line({ 1, 2, 3 })
    check(cmp:render(f, Rect.new(1, 1, w, h)) == (w > 0 and h > 0),
      "pixel tiny rect")
    pcall(cmp.close, cmp, manager)
  end

  -- Crosshair inside, outside, and nil.
  local hbuf = Buffer.new(50, 14)
  local hframe = Frame.new({
    buffer = hbuf, area = Rect.new(1, 1, 50, 14),
    cell_px = { w = 2, h = 4 }, blitter = "sextant",
  })
  local hover = Chart.new({
    backend = "ascii", x_bounds = { 0, 10 }, y_bounds = { 0, 10 },
  }):line({ 0, 1, 2 }, { 0, 5, 10 })
  hover:render(hframe, Rect.new(1, 1, 50, 14))
  local test_mouse = {
    x = hover._plot_x + hover._plot_w - 1,
    y = hover._plot_y + math.floor((hover._plot_h - 1) / 2),
  }
  check(hover:crosshair(test_mouse) == hover, "crosshair fluent")
  check(hover:set_cursor(1, 5) == hover, "set_cursor fluent")
  hover:clear_cursor()
  check(hover.cursor_x == nil and hover.cursor_y == nil, "clear_cursor")
  hover:crosshair(test_mouse)
  check(hover:render(hframe, Rect.new(1, 1, 50, 14)) == true,
    "crosshair inside render")
  check(hover.snapped_x ~= nil and hover.snapped_y ~= nil,
    "crosshair snapped")
  check(type(hover._readout_text) == "string"
    and contains(hover._readout_text, "x=")
    and contains(hover._readout_text, "y="), "crosshair readout text")
  check(hover:crosshair({ x = -500, y = 9999 }) == hover,
    "crosshair outside clamp")
  check(hover:render(hframe, Rect.new(1, 1, 50, 14)) == true,
    "crosshair outside render")
  check(contains(buffer_text(hbuf), "x="), "readout clamped in plot")
  check(hover:crosshair(nil) == hover, "crosshair nil")
  check(hover._has_cursor == false, "crosshair nil clears")
  check(hover:render(hframe, Rect.new(1, 1, 50, 14)) == true,
    "render after nil mouse")
  hover:crosshair(nil)
  check(hover._readout_text == nil, "nil last mouse clears readout")

  -- heatmap nil/direct cleanup
  local ok_close = pcall(hover.close, hover, manager)
  check(ok_close, "chart close")
  manager:cleanup()
end

local function test_heatmap_pointer_and_histogram()
  local rows, cols = 3, 4
  local data = ffi.new("double[?]", rows * cols)
  for r = 0, rows - 1 do
    for c = 0, cols - 1 do
      data[r * cols + c] = (r + c) / 10
    end
  end
  for _, backend in ipairs({ "ascii", "braille", "sextant" }) do
    local frame, buf = make_chart_frame(40, 12, backend)
    local c = Chart.new({ backend = backend })
    c:heatmap(data, { rows = rows, cols = cols, colormap = "magma",
      min = 0, max = 1 })
    check(c:render(frame, Rect.new(1, 1, 40, 12)) == true,
      "heatmap pointer render: " .. backend)
    check(count_nonblank(buf) > 0, "heatmap pointer nonblank")
  end
  local frame, buf = make_chart_frame(40, 12, "ascii")
  local hc = Chart.new({ backend = "ascii" })
  hc:histogram({ 1, 2, 3, 4, 5, 6, 7, 8 }, { bins = 5 })
  check(hc.series[1].bins == 5 and hc.series[1].count == 5,
    "auto histogram bins")
  check(hc:render(frame, Rect.new(1, 1, 40, 12)) == true,
    "histogram render")
end

local ok, err = xpcall(function()
  test_raster_primitives()
  test_raster_kgp_lifecycle()
  test_chart_api_ergonomics()
  test_chart_all_backends()
  test_chart_edge_cases()
  test_heatmap_pointer_and_histogram()
end, debug.traceback)
if not ok then error(err, 0) end
print("[PASS] test_raster_chart.lua")
return true
