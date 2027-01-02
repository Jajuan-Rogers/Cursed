id: console
title: Log pane
group: Widgets
thumb: w-console
lead: A place for messages. New lines appear at the bottom, and the wheel scrolls back.
---
::demo w-console

`log:print` takes any number of values, like Lua's `print`.

> note: `tui.console` is two things. Called, as in `tui.console({ title = "Log" })`, it makes this widget. Its own functions, such as `tui.console:print`, [print in color](#stdout) without an app.

## Options

::options Cursed.ConsoleOptions

## Methods

::class Cursed.LogPane log:
