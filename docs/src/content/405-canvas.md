id: canvas
title: Canvas
group: Charts and media
thumb: w-canvas
lead: Draw in your own units, with y pointing up. For graphs, maps and instruments.
---
::demo w-canvas

`x` and `y` say which part of the world the canvas shows. It fits that to whatever size it is drawn in.

## Draw a function

::demo w-canvas-function

> tip: To draw in cells, you need no canvas. `tui.circle` and the others draw directly on the screen.

## Options

::create canvas

::options Cursed.CanvasOptions

### A range

::options Cursed.Range

## The painter

Your function gets a painter, which has these methods:

::class Cursed.Painter painter:
