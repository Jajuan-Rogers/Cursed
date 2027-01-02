id: cheat-sheet
title: Cheat sheet
group: Start
lead: What you use every day, on one page. Everything here is a link.
---
## Skeleton

```lua
local tui = require("cursed")

function tui.load(arg) end                       -- once, at the start
function tui.update(dt) end                      -- change your variables
function tui.draw() end                          -- show them
function tui.keypressed(key, mods) end           -- "a", "return", "escape", "up"
function tui.textinput(text) end                 -- typed text
function tui.mousepressed(x, y, button) end      -- 1 left, 2 right, 3 middle
function tui.mousemoved(x, y, dx, dy) end
function tui.wheelmoved(x, y) end                -- y: 1 up, -1 down
function tui.resize(width, height) end
function tui.quit() end                          -- return true to stay

tui.run({ target_fps = 60 })
```

## Draw

```lua
tui.setColor("hot_pink")                         -- a name
tui.setColor("#ff5ca8", "black")                 -- text and background
tui.setColor(1, 0.4, 0.7, 0.5)                   -- red, green, blue, alpha
tui.setBackgroundColor("#0c0d14")                -- the whole screen
tui.setStyle("bold", "underline")
tui.setLineStyle("rounded")                      -- "plain" "double" "thick"

tui.print("text", 2, 1)
tui.print({ "red", "Error ", "white", "text" }, 2, 1)
tui.printf("wrapped", 2, 1, 30, "center")        -- or a rect, then the alignment
tui.rectangle("fill", 2, 2, 10, 3)               -- or "line", or a rect
tui.circle("fill", 20, 8, 5)
tui.ellipse("line", 20, 8, 9, 3)
tui.line(1, 1, 20, 10)
tui.polygon("fill", 10, 1, 18, 8, 2, 8)
tui.points(5, 5)

tui.push() tui.translate(10, 2) tui.pop()
tui.setScissor(2, 2, 20, 5)                      -- draw only here
local width, height = tui.getDimensions()
```

## Lay out

```lua
local top, body, footer = tui.rows(3, "*", 1)    -- of the screen
local side, main = tui.columns(body, "30%", "*") -- of a rect
local inside = tui.panel(main, " Title ")        -- border, returns the inside
local padded = tui.inset(inside, 1)
```

## Widgets

```lua
local files = tui.list({ items = names, selected = 1 })
function files.changed(self, row) end
function files.activated(self, row) end

tui.graphics.draw(files, inside)                 -- or x, y, width, height
tui.graphics.modal(dialog, function(area) end)
tui.graphics.scrollArea(area, rect, function() end)
tui.graphics.layer(layer, function(area) end)
tui.gui.setFocus(files)
```

## Keys, mouse, time

```lua
if tui.keyboard.isDown("left", "a") then end
local x, y = tui.mouse.getPosition()
if tui.mouse.isDown(1) then end

tui.timer.after(2, function() end)               -- once, in two seconds
local timer = tui.timer.every(0.5, function() end)
tui.timer.cancel(timer)
```

## Helpers

```lua
tui.str.split("a,b", ",")      tui.str.truncate(name, 20)   tui.str.bytes(2048)
tui.tbl.map(list, fn)          tui.tbl.filter(list, fn)     tui.tbl.sortBy(list, "size")
tui.math.clamp(x, 1, 10)       tui.math.round(x)            tui.math.lerp(a, b, t)
tui.date.today()               tui.date.add(day, 1, "weeks")
tui.fs.read(path)              tui.fs.write(path, text)     tui.fs.list(folder)
tui.json.encode(value)         tui.json.decode(text)
tui.process.run({ "git", "status" })
```

## What to use for what

| You want | Use |
| --- | --- |
| Pick one of several things | `tui.list`, or `tui.menu` for commands |
| Rows with columns | `tui.table` |
| Folders and files | `tui.tree` |
| Pages | `tui.tabs` |
| Type text | `tui.textbox` |
| Yes or no | `tui.checkbox`, or a `tui.modal` to ask |
| A date | `tui.calendar` |
| More than fits | `tui.scroll_area` |
| Show messages | `tui.console` |
| How far something is | `tui.progress` or `tui.gauge` |
| Numbers over time | `tui.chart`, or a small `tui.sparkline` |
| Parts of a whole | `tui.pie` |
| Something in front | `tui.layer` |
