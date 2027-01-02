id: scroll-area
title: Scroll area
group: Widgets
thumb: w-scroll-area
lead: A window onto something larger. It scrolls with keys, the wheel and the bar.
---
::demo w-scroll-area

Tell it how large the content is, and draw the content as if all of it fit. `1, 1` is the corner of the content, wherever it is scrolled to.

## In both directions

::demo w-scroll-both

## Keep something in view

```lua
area:ensure_visible(1, line)           -- scroll only if it is outside
area:scroll_to(0, 0)                   -- to the start. Offsets count from 0
area:set_content_size(nil, #lines)     -- there are more lines now
```

A view that follows new lines is in the cookbook: [Log viewer](#app-log).

> tip: With thousands of lines, draw only those in view. `area:offset()` and `area:viewport()` tell which.

## Options

::create scroll_area

::options Cursed.ScrollAreaOptions

## Methods

::class Cursed.ScrollArea area:
