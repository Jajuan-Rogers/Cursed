-- Layer 1 charts: tui.chart({ series = ... }).
local function find_root()
  local script = (arg and arg[0]) or "tests/test_chart_api.lua"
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
local support = dofile(root .. "/tests/layer1_support.lua")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local run, draw_ok, count = support.run, support.draw_ok, support.count

local NAN, INF = 0 / 0, 1 / 0
local KGP_CAPS = { kgp = true, truecolor = true, blitter = "kgp" }

local function line_chart(opts)
  opts = opts or {}
  opts.series = opts.series or { { name = "a" } }
  return tui.chart(opts)
end

local function fill(n, value)
  local t = {}
  for i = 1, n do t[i] = value or i end
  return t
end

local tests = {}

tests["defaults, order and drawing"] = function()
  local chart = tui.chart({
    title = "Telemetry",
    x = { label = "time", min = 0, max = 10 },
    y = { label = "value", min = -1, max = 1 },
    series = {
      { name = "zeta", kind = "line", color = "cyan" },
      { name = "alpha", kind = "area", color = "orange", alpha = 160 },
      { name = "mid", kind = "scatter", color = "spring_green", marker = "circle", size = 2 },
    },
  })
  local raw = chart:raw()
  check(getmetatable(raw) == tui.Chart, "raw returns the Layer 2 chart")
  check(raw.show_grid and raw.show_legend, "grid and legend default to on")
  check(raw.backend == "auto" and raw.colormap == "viridis")
  check_eq(raw.series[1].color, tui.Color.cyan)
  check(chart:set("zeta", { 0, 5, 10 }, { 0, 1, 0 }) == chart, "set chains")
  chart:set("alpha", { 0.5, 0.2, 0.1 })
  chart:set("mid", { 1, 2 }, { 0, 0 })
  for _, backend in ipairs({ "auto", "kgp", "pixel", "octant", "sextant", "halfblock", "braille", "ascii" }) do
    chart:set_backend(backend)
    local text = table.concat(draw_ok(function(g) g.draw(chart, g.area) end, 60, 20), "\n")
    check(text:find("Telemetry", 1, true) and text:find("time", 1, true)
      and text:find("value", 1, true), backend .. ": labels")
    local z, a, m = text:find("zeta", 1, true), text:find("alpha", 1, true), text:find("mid", 1, true)
    check(z and a and m and z < a and a < m, backend .. ": legend order")
  end
  local plain = tui.chart({ grid = false, legend = false })
  check(not plain:raw().show_grid and not plain:raw().show_legend)
  draw_ok(function(g) g.draw(plain, g.area) g.draw(tui.chart(), g.area) end)
end

tests["constructor errors"] = function()
  local function bad(needle, opts) check_error(needle, tui.chart, opts) end
  bad("expects a table", "x")
  bad("unknown option: colour", { colour = 1 })
  bad("unknown option: 1", { "x" })
  bad("x: unknown option: lable", { x = { lable = "t" } })
  bad("x expects a table", { x = "time" })
  bad("grid must be a boolean", { grid = 1 })
  bad("legend must be a boolean", { legend = "no" })
  bad("unknown backend: vga", { backend = "vga" })
  bad("unknown colormap: jet", { colormap = "jet" })
  bad("title must be text", { title = {} })
  bad("series must be an array", { series = "x" })
  bad("series must be an array", { series = { a = { name = "a" } } })
  bad("series 1 must be a table", { series = { "a" } })
  bad("name must be a string", { series = { {} } })
  bad("name must be a string", { series = { { name = "" } } })
  bad("unknown kind: pie", { series = { { name = "a", kind = "pie" } } })
  bad("unknown kind", { series = { { name = "a", kind = {} } } })
  bad("series 2: unknown option: colr", { series = { { name = "a" }, { name = "b", colr = 1 } } })
  bad("unknown option: marker", { series = { { name = "a", kind = "line", marker = "dot" } } })
  bad("unknown marker: star", { series = { { name = "a", kind = "scatter", marker = "star" } } })
  bad("unknown color: blurple", { series = { { name = "a", color = "blurple" } } })
  bad("alpha must be from 0 to 255", { series = { { name = "a", alpha = 256 } } })
  bad("alpha must be a finite number", { series = { { name = "a", alpha = NAN } } })
  bad("unknown colormap", { series = { { name = "a", kind = "heatmap", colormap = "jet" } } })
  bad("duplicate series name: a", { series = { { name = "a" }, { name = "b" }, { name = "a" } } })
  for _, axis in ipairs({ "x", "y" }) do
    bad("must both be finite", { [axis] = { min = 0 } })
    bad("must both be finite", { [axis] = { min = NAN, max = 1 } })
    bad("must both be finite", { [axis] = { min = 0, max = INF } })
    bad("must both be finite", { [axis] = { min = "0", max = 1 } })
    bad("min must be less than max", { [axis] = { min = 1, max = 1 } })
    bad("min must be less than max", { [axis] = { min = 2, max = 1 } })
  end
  bad("min must be less", { series = { { name = "a", kind = "heatmap", min = 1, max = 0 } } })

  local many = {}
  for i = 1, 64 do many[i] = { name = "s" .. i } end
  tui.chart({ series = many })
  many[65] = { name = "s65" }
  bad("at most 64 series", { series = many })
  local _, err = pcall(function() tui.chart({ colour = 1 }) end)
  check(err:find("test_chart_api.lua", 1, true), "errors point at the caller: " .. err)
end

tests["set validates before changing anything"] = function()
  local chart = line_chart({ series = { { name = "a" }, { name = "h", kind = "heatmap" } } })
  chart:set("a", { 1, 2, 3 }, { 4, 5, 6 })
  local function bad(needle, ...) check_error(needle, chart.set, chart, ...) end
  bad("unknown series: b", "b", { 1 })
  bad("unknown series", nil, { 1 })
  bad("use chart:set_cells", "h", { 1 })
  bad("tables of numbers", "a")
  bad("tables of numbers", "a", 5)
  bad("tables of numbers", "a", "xs", { 1 })
  bad("xs has 2 samples but ys has 3", "a", { 1, 2 }, { 1, 2, 3 })
  bad("ys[2] must be a number, got string", "a", { 1, "2", 3 })
  bad("xs[3] must be a number, got boolean", "a", { 1, 2, false }, { 1, 2, 3 })
  bad("ys[3] must be a number, got nil", "a", { 1, 2, 3 }, { 1, 2 }, 3)
  bad("n needs both", "a", { 1, 2 }, nil, 1)
  for _, n in ipairs({ -1, 0.5, NAN, "1" }) do bad("n must be an integer", "a", { 1 }, { 1 }, n) end
  bad("at most 1048576", "a", { 1 }, { 1 }, 2 ^ 20 + 1)
  bad("at most 1048576", "a", { 1 }, { 1 }, INF)
  local series = chart:raw().series[1]
  check(series.count == 3 and series.x[0] == 1 and series.y[2] == 6, "data is unchanged")

  chart:set("a", { 1, 2, 3, "unused" }, { 7, 8, 9 }, 2)
  check(series.count == 2 and series.y[1] == 8, "n allows larger tables")
  chart:set("a", {})
  check_eq(series.count, 0)
  draw_ok(function(g) g.draw(chart, g.area) end, 40, 12)
end

tests["buffers are reused and grow geometrically"] = function()
  local chart = line_chart()
  local series = chart:raw().series[1]
  chart:set("a", fill(10))
  local first = series.y
  chart:set("a", fill(256))
  check(series.y == first, "small updates keep the buffer")
  chart:set("a", fill(257), fill(257))
  check_eq(chart.stores.a.cap, 512)
  check(series.x[256] == 257 and series.y[256] == 257)
  chart:set("a", fill(3, 5))
  check(series.x == nil and chart.stores.a.cap == 512, "implicit x after explicit x")
  chart:set("a", fill(2 ^ 20, 1))
  check_eq(series.count, 2 ^ 20)
end

tests["NaN and infinite samples leave gaps"] = function()
  for _, kind in ipairs({ "line", "area", "scatter", "step", "histogram" }) do
    local chart = line_chart({ series = { { name = "a", kind = kind } } })
    chart:set("a", { 1, NAN, 3, INF, 5, 6 }, { 1, 2, -INF, 4, NAN, 3 })
    for _, backend in ipairs({ "octant", "sextant", "halfblock", "braille", "ascii" }) do
      chart:set_backend(backend)
      draw_ok(function(g) g.draw(chart, g.area) end, 40, 12)
      local raw = chart:raw()
      check(raw.x_min == 1 and raw.x_max == 6, kind .. ": x bounds")
      check(raw.y_max == 3 and raw.y_min >= 0, kind .. ": y bounds")
    end
    chart:set("a", { NAN, INF, -INF })
    draw_ok(function(g) g.draw(chart, g.area) end, 40, 12)
    chart:set("a", { 1e308, -1e308, 5e-324 }, { -1e308, 1e308, 0 })
    draw_ok(function(g) g.draw(chart, g.area) end, 40, 12)
  end
  local tiny = line_chart({ x = { min = 0, max = 5e-324 }, y = { min = -1e308, max = 1e308 } })
  tiny:set("a", { 0, 1, -1 }, { 0, 1, 2 })
  draw_ok(function(g) g.draw(tiny, g.area) end, 40, 12)
end

tests["heatmaps"] = function()
  local chart = tui.chart({ series = {
    { name = "h", kind = "heatmap" }, { name = "own", kind = "heatmap", colormap = "magma" },
    { name = "line" },
  } })
  local function bad(needle, ...) check_error(needle, chart.set_cells, chart, ...) end
  bad("unknown series: x", "x", {})
  bad("use chart:set for line", "line", { { 1 } })
  bad("array of rows", "h", 1)
  bad("row 2 must be a table", "h", { { 1 }, 2 })
  bad("must not be empty", "h", { {} })
  bad("row 2 has 1 cells, expected 2", "h", { { 1, 2 }, { 3 } })
  bad("row 3 has 3 cells, expected 2", "h", { { 1, 2 }, { 3, 4 }, { 5, 6, 7 } })
  bad("cell [2][1] must be a number, got string", "h", { { 1, 2 }, { "3", 4 } })
  local wide = fill(2049, 0)
  bad("at most 4194304 cells", "h", (function()
    local rows = {}
    for i = 1, 2048 do rows[i] = wide end
    return rows
  end)())

  local series = chart:raw().series[1]
  chart:set_cells("h", { { 1, 2, 3 }, { NAN, INF, 6 } })
  check(series.cols == 3 and series.rows == 2 and series.values[5] == 6)
  check(series.values[3] ~= series.values[3] and series.values[4] ~= series.values[4], "gaps")

  -- The top left cell holds the smallest value, so it shows the first color.
  local function corner()
    local color
    draw_ok(function(g)
      g.draw(chart, g.area)
      color = support.last_buffer():get_cell(chart:raw()._plot_x, chart:raw()._plot_y).fg
    end, 40, 12)
    return color
  end
  chart:raw():set_axes(false):set_grid(false):set_legend(false)
  chart:set_cells("h", { { 0, 1 }, { 1, 1 } })
  check_eq(corner(), tui.Color.rgb(68, 1, 84), "viridis")
  chart:set_colormap("grayscale")
  check_eq(corner(), tui.Color.rgb(0, 0, 0), "set_colormap reaches the series")
  chart:set_cells("own", { { 0, 1 }, { 1, 1 } })
  check_eq(corner(), tui.Color.rgb(0, 0, 4), "an explicit colormap is kept")
  check_error("unknown colormap", chart.set_colormap, chart, "jet")
  check_error("unknown backend", chart.set_backend, chart, "vga")
  chart:set_cells("own", {})
  check_eq(corner(), tui.Color.rgb(0, 0, 0), "an empty heatmap is not drawn")
end

tests["heatmaps stay under series declared before them"] = function()
  local red = tui.Color.rgb(255, 0, 0)
  local chart = tui.chart({ grid = false, legend = false,
    x = { min = 1, max = 2 }, y = { min = 0, max = 1 },
    series = {
      { name = "line", color = red },
      { name = "heat", kind = "heatmap", colormap = "grayscale" },
    } })
  local raw = chart:raw()
  raw:set_axes(false)
  chart:set("line", { 0.5, 0.5 })
  -- Dense enough to reach every braille dot, not just a few cells.
  local cells = {}
  for r = 1, 64 do
    cells[r] = {}
    for c = 1, 128 do cells[r][c] = (r + c) % 2 end
  end
  chart:set_cells("heat", cells)
  for _, backend in ipairs({ "pixel", "octant", "sextant", "halfblock", "braille", "ascii" }) do
    chart:set_backend(backend)
    local found = 0
    draw_ok(function(g)
      g.draw(chart, g.area)
      check_eq(chart:active_backend(), backend)
      if backend == "braille" or backend == "ascii" then
        local buffer = support.last_buffer()
        for y = 1, buffer.height do
          for x = 1, buffer.width do
            if buffer:get_cell(x, y).fg == red then found = found + 1 end
          end
        end
      else
        local raster = raw._raster
        local px = ffi.cast("const uint8_t*", raster.u32)
        for i = 0, (raster.width * raster.height - 1) * 4, 4 do
          if px[i] == 255 and px[i + 1] == 0 and px[i + 2] == 0 then found = found + 1 end
        end
      end
    end, 40, 12)
    check(found > 0, backend .. ": the line is hidden by the heatmap")
  end
end

tests["hover"] = function()
  local chart = line_chart({ x = { min = 1, max = 5 }, y = { min = 0, max = 10 } })
  chart:set("a", { 0, 5, 10, 5, 0 })
  local raw = chart:raw()
  chart:hover(5, 5)
  check(raw.cursor_x == nil, "nothing is shown before the first draw")
  draw_ok(function(g)
    local function shown()
      g.draw(chart, g.area)
      return raw.snapped_index
    end
    check_eq(shown(), nil)
    local x, y, w, h = raw._plot_x, raw._plot_y, raw._plot_w, raw._plot_h
    local bottom = y + h - 1
    chart:hover(x, bottom)
    check_eq(shown(), 1)
    chart:hover(x + w - 1, bottom)
    check_eq(shown(), 5)
    for _, at in ipairs({ { x - 1, y }, { x, y - 1 }, { x + w, y }, { x, y + h }, { NAN, y },
      { x, NAN }, { INF, y }, { -INF, y } }) do
      chart:hover(x, bottom)
      check_eq(shown(), 1)
      chart:hover(at[1], at[2])
      check_eq(shown(), nil, "outside")
    end
    chart:hover(x, bottom)
    check(chart:hover() == chart)
    check_eq(shown(), nil)
    check_error("expects numbers", chart.hover, chart, "1", 2)
    check_error("expects numbers", chart.hover, chart, 1)
  end, 60, 20)
end

tests["hover stays under a still pointer"] = function()
  -- No fixed y bounds, so every data update also rescales the axis.
  local chart = tui.chart({ x = { min = 1, max = 5 },
    series = { { name = "a" }, { name = "b" } } })
  chart:set_backend("ascii")
  check(chart:active_backend() == nil)
  local raw = chart:raw()
  local frames = { { { 0, 5, 10, 5, 0 }, { 8, 8, 8, 8, 8 } },
    { { 90, 2, -40, 7, 60 }, { -3, 30, 1, 30, -3 } } }
  local r = require("cursed.raw")
  local buffer = r.Buffer.new(60, 20)
  local frame = r.Frame.new({ buffer = buffer, area = r.Rect.new(1, 1, 60, 20) })
  local function draw(data)
    chart:set("a", data[1])
    chart:set("b", data[2])
    check(raw:render(frame, frame.area))
  end
  draw(frames[1])
  check_eq(chart:active_backend(), "ascii")
  local mx, my = raw._plot_x + 11, raw._plot_y + raw._plot_h - 4
  chart:hover(mx, my)
  local previous
  for i = 1, #frames do
    draw(frames[i])
    check_eq(string.char(buffer:get_cell(mx, my).ch[0]), "+", "frame " .. i)
    local x, y = raw:mouse_to_data(mx, my)
    check_eq(raw.cursor_x, x)
    check_eq(raw.cursor_y, y)
    check(y ~= previous, "the bounds changed")
    previous = y
    check(raw.snapped_index, "the readout still snaps")
  end
  chart:hover()
  draw(frames[2])
  check(raw.cursor_x == nil and not raw._has_cursor)
end

tests["labels cannot inject escapes"] = function()
  for i, payload in ipairs(support.PAYLOADS) do
    local chart = tui.chart({
      title = payload .. "ok",
      x = { label = payload .. "ok", min = 0, max = 1 },
      y = { label = payload .. "ok", min = 0, max = 1 },
      series = { { name = payload .. "ok" }, { name = payload .. "heat", kind = "heatmap" } },
    })
    chart:set(payload .. "ok", { 0, 1 }, { 0, 1 })
    local lines, term = draw_ok(function(g)
      g.draw(chart, g.area)
      chart:hover(chart:raw()._plot_x, chart:raw()._plot_y)
      g.draw(chart, g.area)
    end, 100, 24)
    check(table.concat(lines):find("ok", 1, true), "labels are drawn")
    support.assert_no_injection(term:output(), "chart payload " .. i)
    local ok, err = pcall(chart.set, chart, payload .. "none", {})
    check(not ok and not err:find("[%z\1-\31\127]"), "error text is sanitized")
  end
end

tests["the session closes charts"] = function()
  local before = support.shm_segments()
  local early = line_chart()
  early:set("a", { 1, 3, 2 })
  for _, fail in ipairs({ "none", "load", "update", "draw" }) do
    local charts, closed = {}, {}
    local manager = tui.ImageManager.new({ mode = "shm", tmux_mode = false })
    local frames = 0
    local function watch(chart)
      local close = tui.Chart.close
      charts[#charts + 1] = chart
      chart:raw().close = function(raw, ...)
        closed[chart] = (closed[chart] or 0) + 1
        return close(raw, ...)
      end
    end
    watch(early)
    local code, err, term = run({
      caps = KGP_CAPS,
      image_manager = manager,
      load = function()
        watch(line_chart())
        charts[2]:set("a", { 1, 2, 3 })
        if fail == "load" then error("boom") end
      end,
      update = function() if fail == "update" and frames > 0 then error("boom") end end,
      draw = function(g)
        frames = frames + 1
        local left, right = g.split_h("*", "*")
        g.draw(early, left)
        g.draw(charts[2], right)
        if frames == 2 then
          check(early:raw()._raster._kgp_image_id, "the chart was uploaded")
          if fail == "draw" then error("boom") end
          tui.quit()
        end
      end,
    }, setmetatable({}, { __index = function() return function() ffi.C.poll(nil, 0, 5) end end }),
      60, 20)
    check_eq(code, fail == "none" and 0 or 1, fail .. ": " .. tostring(err))
    check_eq(closed[early], fail ~= "load" and 1 or nil, fail .. ": early chart")
    check_eq(closed[charts[2]], 1, fail .. ": chart from load")
    check(not early:raw()._raster or early:raw()._raster._kgp_image_id == nil, "image freed")
    support.check_restored(term, fail)
    check_eq(count(term:output(), "a=d,d=A"), 1, fail .. ": images deleted")
    check_eq(support.shm_segments(), before, fail .. ": leaked shm segments")
  end
end

tests["tiny and offscreen rects"] = function()
  local chart = line_chart({ title = "t", x = { label = "x" }, y = { label = "y" } })
  chart:set("a", { 1, 2, 3 })
  for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 2, 2 }, { 3, 9 }, { 40, 2 } }) do
    draw_ok(function(g)
      g.draw(chart, g.area)
      g.draw(chart, { x = -5, y = -5, width = 8, height = 8 })
      g.draw(chart, { x = 1, y = 1, width = 0, height = 0 })
    end, size[1], size[2])
  end
end

support.run_tests("test_chart_api.lua", tests)
return true
