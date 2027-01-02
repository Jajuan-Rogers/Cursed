id: layout
title: Lay out the screen
nav: Layout
group: Learn
lead: Terminals have every size, and people change it while your app runs. Say what you want, and let Cursed do the arithmetic.
---
## Rects

A rect is a table with `x`, `y`, `width` and `height`. Functions that draw in an area take one instead of four numbers, and functions that make areas return them.

::demo layout-rects

## Rows and columns

`tui.rows` cuts from top to bottom, `tui.columns` from left to right. Without a rect as the first argument, they cut up the whole screen. Cut the pieces again, and you have a layout.

::demo layout-rows

## Sizes

::demo layout-sizes

| Size | Means |
| --- | --- |
| `3` | Exactly three rows or columns |
| `"30%"` | That share of the whole |
| `"*"` | What is left, shared with the other stars |
| `"2*"` | Two parts of what is left, where `"*"` gets one |

Most screens need only fixed numbers and one `"*"`.

## Small screens

The layout is calculated in every frame, so it can depend on anything. An `if` is enough to put things below each other when there is no room side by side:

::demo layout-responsive

> tip: `tui.getWidth()` and `tui.getHeight()` work in `tui.draw`. In `tui.update` and `tui.load`, use `tui.window.getDimensions()`.

## Is the mouse in there?

`tui.math.inRect(x, y, rect)` tells whether a cell is inside of a rect. See [your own button](#input/your-own-button).

> careful: Rects from `tui.rows`, `tui.columns` and `tui.panel` are only good until the next frame. To keep one, copy its numbers: `saved = tui.Rect.new(rect.x, rect.y, rect.width, rect.height)`.
