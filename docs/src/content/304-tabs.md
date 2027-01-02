id: tabs
title: Tabs
group: Widgets
thumb: w-tabs
lead: A row of titles to switch between pages, or between a few choices.
---
::demo w-tabs

The tabs only remember which one is selected. Look at `pages.selected` in `tui.draw`, and draw that page.

```lua
pages.selected = 2                          -- go to a page
function pages.changed(self, index) end     -- the user went to one
```

## Options

::create tabs

::options Cursed.TabsOptions

## Callbacks and methods

::class Cursed.Tabs tabs:
