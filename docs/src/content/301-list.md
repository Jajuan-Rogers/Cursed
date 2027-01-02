id: list
title: List
group: Widgets
thumb: w-list
lead: Rows of text with one selected. For menus, files, search results and everything else that people pick from.
---
::demo w-list

[[↑]] and [[↓]] move, [[Home]] and [[End]] jump, and the mouse works too. Long lists scroll by themselves.

```lua
local row, text = planets:selected()     -- what is selected
planets:select(1)                        -- select a row
planets:set_items({ "Ceres", "Pluto" })  -- other rows
```

## Rows with their own style

A row is a text, or a table with a text and a style:

::demo w-list-styled

## Mark several rows

With `multi_select`, a row can be marked as well as selected. [[Space]] or a click on the box marks it, [[Shift]] with an arrow marks several, and [[Ctrl+A]] marks all.

::demo w-list-multi

## Filter while typing

`tui.str.fuzzyFilter` finds `README.md` when you type `rdm`, and puts the best match first:

::demo w-list-filter

## Options

::create list

::options Cursed.ListOptions

## Callbacks and methods

::class Cursed.List list:
