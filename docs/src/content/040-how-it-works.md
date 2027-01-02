id: how-it-works
title: How it works
group: Start
lead: Four ideas explain everything in Cursed: frames, cells, callbacks, and who gets the input.
---
## Frames: draw everything, every time

An app is a loop. Up to 60 times per second, Cursed calls `tui.update` so that you can change your variables, and then `tui.draw` so that you can show them.

::demo how-loop

The screen is **empty at the start of each frame**. You never erase or move anything: you draw what should be there now. This is how games work, and it removes a whole kind of bug, because the screen cannot disagree with your variables.

It sounds wasteful and is not. Cursed compares each frame with the one before, and only sends the cells that changed to the terminal.

> note: `dt` is the time since the last frame, in seconds. Multiply speeds by it, as in `x = x + 20 * dt`, and things move at the same speed on every computer.

## Cells: the grid you draw on

A terminal is a grid of cells. Each has room for one character, a text color and a background color. Columns go from left to right, rows from top to bottom, and both **start at 1**.

::demo how-cells

Cells are about twice as high as wide. Shapes take that into account, so a circle looks round. They also use smaller dots, two across and four down in each cell, so you can place them at positions such as `10.5`.

## Callbacks: functions that you define

You define functions with certain names, and Cursed calls them. All of them are optional but `tui.draw`.

| You define | It is called |
| --- | --- |
| `tui.load` | Once, before the first frame |
| `tui.update` | Before every frame |
| `tui.draw` | For every frame |
| `tui.keypressed` | When a key goes down |
| `tui.textinput` | When text is typed |
| `tui.pasted` | When text is pasted |
| `tui.mousepressed` | When a mouse button goes down |
| `tui.mousemoved` | When the mouse moves to another cell |
| `tui.wheelmoved` | When the wheel turns |
| `tui.resize` | When the window changes size |
| `tui.quit` | Before the app ends |

[Running an app](#run) has the whole list.

## Widgets: who gets the input

A widget that you draw with `tui.graphics.draw` handles keys and clicks by itself. What it uses **does not reach your callbacks**; everything else does. So in an app with a list, [[↓]] moves the list, and [[q]] arrives in `tui.keypressed`.

> careful: Create widgets once, outside of `tui.draw`. A widget that is made anew in each frame forgets its selection, its text and where it was scrolled to.

## Two kinds of names

Names follow LÖVE where LÖVE has something alike, and Lua's own habits elsewhere:

- Functions of `tui` use `camelCase`: `tui.setColor`, `tui.keyboard.isDown`.
- Widgets use `snake_case`, and methods take a colon: `files:set_items(names)`.
- Methods that change a widget return it, so you can chain them: `files:set_items(names):select(1)`.
