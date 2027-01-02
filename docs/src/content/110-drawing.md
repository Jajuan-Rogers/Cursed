id: drawing
title: Draw text and shapes
nav: Drawing
group: Learn
lead: Everything you see starts with a handful of functions. They live in `tui.graphics`, and also directly in `tui`, because you need them all the time.
---
## Text

`tui.print` puts text at a column and a row. `tui.printf` wraps it to a width and aligns it.

::demo draw-text

A table of colors and texts, as in LÖVE, prints several colors in one go. Numbers are fine too: those with a fraction show two digits, which `tui.setDecimals` changes.

### Center something

`tui.printf` with `"center"` is the easy way. If you need the position itself, measure the text:

::demo draw-center

`tui.getTextWidth` counts columns and not bytes, so it is also right for `"naïve"` and `"日本"`.

## Shapes

Shapes take `"fill"` or `"line"` first. Their edges are made of small dots, so they can be anywhere, also between two cells.

::demo draw-shapes

The radius of a circle counts **columns**. Rows are twice as high, so a circle with radius 6 is about 12 columns wide and 6 rows high, and looks round.

## Borders and lines

`tui.rectangle("line", ...)` draws with the line characters of the terminal. `tui.setLineStyle` chooses which.

::demo draw-borders

`tui.panel` is the same with a title. It also returns the rect inside, see [Layout](#layout).

## Move everything

`tui.translate` moves all that you draw afterwards. Put it between `tui.push` and `tui.pop`, and the rest of your drawing stays where it is.

::demo draw-transform

This is how you draw a thing many times, and how a camera in a game works: translate by minus its position, then draw the world.

## Cut off what sticks out

`tui.setScissor` limits drawing to a rectangle. Call it without arguments to end that.

::demo g-setScissor

## Reset for each frame

Color, style, line style, scissor and translation all start anew with every frame. Only `tui.setBackgroundColor` stays until you change it.

> tip: All functions, each with a picture, are in the [graphics reference](#graphics).
