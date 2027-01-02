id: one-table
title: All callbacks in one table
nav: One-table style
group: Learn
lead: There is a second way to write an app, without functions in `tui`. You see it in older code.
---
## How it looks

`tui.run` takes a table with the callbacks. Its `draw` gets a drawing context, usually called `g`.

::demo table-style

What is different:

- Nothing is set on `tui`, so several apps can be in one program.
- Keys have the names of the terminal: `"enter"`, `"esc"` and `"backtab"`, and not `"return"` and `"escape"`.
- Widgets get **no input by themselves**. Pass it on with `handle_key`, `handle_mouse` and the other `handle_` methods, which return whether they used it.

Use the normal style for new apps. It is shorter, and everything in this guide uses it.

## The callbacks

::options Cursed.App values

## The drawing context g

Call these with a dot: `g.fill(rect)`.

::class Cursed.DrawContext g.
