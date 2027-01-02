id: table
title: Table
group: Widgets
thumb: w-table down down
lead: Rows and columns, with a header that stays while the rest scrolls.
---
::demo w-table

`widths` takes the same sizes as `tui.columns`: numbers, `"*"` and `"30%"`. A cell is a text, or a table with a text and a style, as the 97 percent here.

## Select single cells

With `selection = "cell"` the arrow keys go in all four directions. Row and column can have a style of their own, so that the eye finds its way.

::demo w-table-cell

`selection = "column"` selects whole columns.

## Sort

The table shows the rows in the order that you give it. Sort your data, then hand it over:

::demo w-table-sort

## Options

::create table

::options Cursed.TableOptions

## Callbacks and methods

::class Cursed.Table table:
