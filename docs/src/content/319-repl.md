id: repl
title: Prompt
group: Widgets
thumb: w-repl
lead: A line to type commands in, with history. It runs Lua in a sandbox, or calls your function.
---
::demo w-repl

The sandbox keeps users away from files and from `os.exit`, and stops endless loops. `env` adds what they may use:

```lua
local prompt = tui.repl({ env = { player = player, spawn = spawn } })
```

## Your own commands

::demo w-repl-custom

## Options

::create repl

::options Cursed.ReplOptions

## Methods

::class Cursed.Repl repl:
