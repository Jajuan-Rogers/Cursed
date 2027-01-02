id: chart
title: Chart
group: Charts and media
thumb: chart-line
lead: Lines, areas, dots, bars and heatmaps, with axes that fit the data.
---
::demo chart-line

Create the chart with its series, then give each series numbers with `set`. One table is enough, and two are x and y.

```lua
chart:set("api", { 12, 40, 33 })                  -- y. x is 1, 2, 3
chart:set("api", { 0, 5, 9 }, { 12, 40, 33 })     -- x and y
```

Axes without `min` and `max` fit themselves to the data.

## Data that changes

Call `set` again, as often as you like. Keep the tables and change what is in them, and it costs almost nothing.

::demo chart-live

## Kinds

Each series has a `kind`, and one chart can mix them.

### Area

::demo chart-area

### Steps

::demo chart-step

### Dots

::demo chart-scatter

### Bars

A histogram draws a bar for each x. Counting is up to you:

::demo chart-histogram

### Heatmap

A table of rows of numbers becomes a picture. `colormap` is `"viridis"`, `"magma"`, `"plasma"`, `"inferno"` or `"grayscale"`.

::demo chart-heatmap

## Values under the mouse

A chart drawn with `tui.graphics.draw` shows the nearest value by itself:

::demo chart-hover

## Options

::create chart

::options Cursed.ChartOptions

### A series

::options Cursed.SeriesSpec

### An axis

::options Cursed.AxisOptions

## Methods

::class Cursed.Chart chart:
