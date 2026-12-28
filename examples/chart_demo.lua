-- Animated telemetry chart. b backend, m colormap, r reset, mouse crosshair, q quit.
--   luajit examples/chart_demo.lua
local tui = require("cursed")

local POINTS = 240
local TWO_PI = 2 * math.pi

local backends = { "auto", "ascii", "braille", "sextant", "halfblock", "pixel" }
local backend_index = 1
local colormaps = { "viridis", "magma", "plasma", "inferno", "grayscale" }
local colormap_index = 1

local chart
local xs, signal, envelope, samples = {}, {}, {}, {}
local elapsed = 0

local function refresh()
  local phase = elapsed * 0.8
  for i = 1, POINTS do
    local t = xs[i]
    signal[i] = math.sin(t + phase) + 0.15 * math.sin(5 * t - phase)
    envelope[i] = math.cos(t * 1.3 - phase * 0.7) * 0.55
    samples[i] = math.sin(t * 0.6 + phase * 1.4) * 0.7
  end
  chart:set("signal", xs, signal, POINTS)
  chart:set("envelope", xs, envelope, POINTS)
  chart:set("samples", xs, samples, POINTS)
end

local function load()
  for i = 1, POINTS do
    xs[i] = (i - 1) * TWO_PI / POINTS
  end
  chart = tui.chart({
    title = "Cursed live telemetry",
    x = { label = "time", min = 0, max = TWO_PI },
    y = { label = "value", min = -1.3, max = 1.3 },
    series = {
      { name = "signal", kind = "line", color = "cyan" },
      { name = "envelope", kind = "area", color = "orange", alpha = 160 },
      { name = "samples", kind = "scatter", color = "spring_green",
        marker = "circle", size = 2 },
      { name = "heat", kind = "heatmap" },
    },
  })
  chart:set_cells("heat", { { 0.1, 0.5, 0.9 }, { 0.2, 0.7, 0.3 } })
  refresh()
end

local function hover(x, y)
  chart:hover(x, y)
end

tui.run({
  target_fps = 30,
  load = load,

  update = function(dt)
    elapsed = elapsed + dt
    refresh()
  end,

  draw = function(g)
    local plot, status = g.split_v("*", 1)
    g.draw(chart, plot)
    g.color("cyan")
    g.text(status, "backend: ", backends[backend_index], " (", chart:active_backend() or "-",
      ")  cmap: ", colormaps[colormap_index], "  | b m r reset q quit")
  end,

  keypressed = function(key)
    if key == "q" then
      tui.quit()
    elseif key == "b" then
      backend_index = backend_index % #backends + 1
      chart:set_backend(backends[backend_index])
    elseif key == "m" then
      colormap_index = colormap_index % #colormaps + 1
      chart:set_colormap(colormaps[colormap_index])
    elseif key == "r" then
      chart:hover()
      elapsed = 0
      refresh()
    end
  end,

  mousemoved = hover,
  mousepressed = hover,
})
