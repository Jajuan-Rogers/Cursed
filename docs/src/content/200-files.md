id: files
title: Files, settings and other programs
nav: Files and programs
group: Learn
lead: Lua comes with little for working with the system. Cursed brings what apps need: folders, JSON, dates and processes.
---
## Read and write

```lua
local text = tui.fs.read("notes.txt")            -- nil if there is none
local ok, err = tui.fs.write("notes.txt", text)
tui.fs.append("log.txt", "one more line\n")

local folders, files = tui.fs.list("src")        -- two lists of names
local paths = tui.fs.walk("src")                 -- all files, also in the folders below
```

Functions that can fail return `nil` and a message. They do not stop your program.

## Settings in the right place

Each system has a folder for settings. `tui.fs.configDirectory("myapp")` returns it, and JSON is a good format for the file:

```lua
local path = tui.fs.join(tui.fs.configDirectory("myapp"), "settings.json")

local defaults = { theme = "dark", volume = 0.8 }
local saved = tui.json.decode(tui.fs.read(path) or "{}") or {}
local settings = tui.tbl.merge(defaults, saved)

local function save()
  return tui.fs.write(path, tui.json.encode(settings, true))
end
```

`tui.fs.write` makes the folder if it is missing. And it replaces the file in one step, so a crash never leaves half of it. The cookbook has a [settings screen](#app-settings) built on this.

## Run other programs

`tui.process.run` takes the program and its arguments as a list. No shell is involved, so a file called `; rm -rf ~` is only a strange name.

```lua
local result = tui.process.run({ "git", "status", "--short" })
if result.ok then show(result.output) else show(result.errors) end
```

Your app waits until the program is done. To show a program that keeps running, use the [terminal widget](#terminal).

## All functions

[Text](#str) · [Tables](#tbl) · [Numbers](#math) · [Dates](#date) · [Files](#fs) · [JSON](#json) · [Programs](#process) · [Classes](#class)
