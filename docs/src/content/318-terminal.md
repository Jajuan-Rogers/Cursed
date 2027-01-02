id: terminal
title: Terminal
group: Widgets
thumb: w-terminal
lead: Another program inside of your app: a shell, an editor, a build that runs.
---
::demo w-terminal

Draw it, and it runs. While it has the focus it gets all keys, [[Tab]] too. A click on another widget leaves it, and so does `tui.gui.setFocus`.

> tip: Start the app with `ctrl_c_quits = false`, so that [[Ctrl+C]] goes to the program and not to your app.

```lua
local build = tui.terminal({ cmd = "make", args = { "-j8" }, cwd = "project" })

function tui.update()
  if not build:is_alive() then status = "exit code " .. tostring(build:exit_code()) end
end
```

## Options

::create terminal

::options Cursed.TerminalOptions

## Methods

::class Cursed.Terminal terminal:
