id: inline
title: Small apps below the prompt
nav: Inline apps
group: Learn
lead: Not every tool needs the whole screen. Inline apps use a few rows where the cursor is, and what was there before stays.
---
## Turn it on

Give `tui.run` the number of rows. All else is the same: callbacks, widgets, colors and charts.

::demo inline-progress

Lines that you print with `print` or `tui.window.printAbove` go above the app and stay there, like the output of any program. The last frame stays too.

## Ask for something, then go on

With `exit = false`, your program goes on after the app. `inline_clear = true` removes the app from the screen when it ends. Together they make a question in a script:

::demo inline-pick

## Grow and shrink

::demo inline-height

> note: The mouse is off in inline apps, so that the wheel still scrolls the terminal. `mouse = true` turns it on.

## Only color, no app

For scripts that just print, use `tui.console`. It needs no `tui.run`:

::demo console-print

`tui.console` has the details in [Colored output](#stdout).
