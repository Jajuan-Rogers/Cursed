id: stdout
title: Colored output
nav: tui.console
group: Reference
lead: For scripts that print and have no screen of their own. Nothing here needs `tui.run`.
---
::demo console-print

## Markup

Square brackets hold colors and attributes, and `[/]` ends the last one:

```lua
tui.console:print("[bold red]Error:[/] no such file")
tui.console:print("[white on blue] status [/] ready")
tui.console:print(text, "gold")       -- with a style, brackets are only text
```

> careful: Text from users may contain brackets. Print it with a style, and not inside of markup.

## Lines that change

A region is redrawn in place:

::demo console-region

For more than that, write an [inline app](#inline).

## Functions

::class Cursed.StdoutConsole tui.console:

## Options of a region

::options Cursed.InlineRegionOptions

## A region

::class Cursed.InlineRegion region:
