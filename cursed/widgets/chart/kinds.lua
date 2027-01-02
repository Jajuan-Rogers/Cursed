-- The chart types. To add one:
--
-- 1. Write cursed/widgets/chart/kinds/<name>.lua and list it in Kinds.all below.
-- 2. Add a method of that name to cursed/widgets/chart.lua, next to Chart:line.
-- 3. Add the name to Cursed.SeriesKind in cursed/types/charts.lua, and hover docs for the
--    method to cursed/types/raw_widgets.lua.
-- 4. New options also need to be read by new_series in cursed/chart_api.lua, and to be added
--    to update_signature in raster.lua if they change what is drawn.
--
-- tests/test_chart_kinds.lua fails if one of the first three is missing.
--
-- A chart type is a table with one function per renderer. Each draws one series:
--   raster(chart, raster, series, n)     pixel, octant, sextant, halfblock. The samples are in
--     chart._map_x and _map_y as pixels, NaN for a gap. The color is in chart._raster_cr,
--     _cg, _cb and _ca, and already set for raster:aa_line_state.
--   braille(chart, ctx, series, xarr, yarr, data, n, color)     Draws in chart coordinates.
--     Read the samples with Series.point_at and skip those that are not finite.
--   ascii(chart, pen, series, n, color, glyph, base_row)     The samples are in chart._map_x
--     and _map_y as plot cells from 0, NaN for a gap. `glyph` is the byte to draw with, and
--     `base_row` the row of the baseline.
-- and these fields:
--   options          The options of tui.chart series of this type, besides name and kind.
--   includes_zero    The y axis shows 0 unless it has fixed bounds.
--   glyphs           The ASCII byte to draw with, by marker.
--   grid             Its data are rows of cells, not samples. It is drawn below the other
--     series, and gets no samples: n, xarr, yarr, data, glyph and base_row are nil.
--
-- These functions run each frame. Do not allocate in them, and read "Short loops" in AGENTS.md.
local Scale = require("cursed.widgets.chart.scale")
local Scatter = require("cursed.widgets.chart.kinds.scatter")
local Series = require("cursed.widgets.chart.series")

local finite = Scale.finite
local point_at = Series.point_at

local Kinds = {}

Kinds.all = {
  line = require("cursed.widgets.chart.kinds.line"),
  step = require("cursed.widgets.chart.kinds.step"),
  area = require("cursed.widgets.chart.kinds.area"),
  scatter = Scatter,
  histogram = require("cursed.widgets.chart.kinds.histogram"),
  heatmap = require("cursed.widgets.chart.kinds.heatmap"),
}

-- cursed.raw accepts any `type`. Unknown ones are points in text, and nothing in pixels.
local UNKNOWN = {
  raster = function() end,
  braille = function(_, ctx, _, xarr, yarr, data, n, color)
    for i = 1, n do
      local x, y = point_at(xarr, yarr, data, i)
      local fx, fy = finite(x), finite(y)
      if fx and fy then ctx:point(fx, fy, color) end
    end
  end,
  ascii = Scatter.ascii,
}

local ALL = Kinds.all

function Kinds.of(series)
  return ALL[series.type or "line"] or UNKNOWN
end

return Kinds
