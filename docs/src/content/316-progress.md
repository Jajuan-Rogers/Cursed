id: progress
title: Progress bar
group: Widgets
thumb: w-progress
lead: How far something is, how fast it goes, and how long it will take.
---
::demo w-progress

Without `total`, nobody knows the end, and the bar just moves.

```lua
download:update(1024)              -- that much more
download:set_completed(2048)       -- that much in all
download:finish()                  -- done
```

Choose the parts with `columns`: `"spinner"`, `"description"`, `"bar"`, `"percentage"`, `"count"`, `"speed"` and `"eta"`.

## Options

::create progress

::options Cursed.ProgressOptions

## Methods

::class Cursed.Progress progress:
