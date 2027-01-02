id: layer
title: Layer
group: Widgets
thumb: w-layer
lead: A sheet of its own that you can move, fade and stack. Like a Canvas in LÖVE.
---
::demo w-layer

Draw on it with `tui.graphics.layer`. Inside the function, `1, 1` is the corner of the layer. Where you draw nothing, you see what is below.

## What is in front

Layers with a `z` are put on the finished screen, and the highest is in front. Press the numbers:

::demo w-layer-z

## Fade out

::demo w-toast

## Draw once, show often

Without a function, `tui.graphics.layer(map)` shows what the layer has. That saves work for a background that rarely changes.

```lua
local map = tui.layer({})
local drawn = false

function tui.draw()
  if drawn then
    tui.graphics.layer(map)
  else
    tui.graphics.layer(map, draw_map)
    drawn = true
  end
end
```

## Options

::create layer

::options Cursed.LayerOptions

## Methods

::class Cursed.Layer layer:
