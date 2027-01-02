id: focus
title: Use widgets
nav: Widgets and focus
group: Learn
lead: Lists, text boxes, tables and the others all work in the same way. Learn it once.
---
## Three steps

```lua
local files = tui.list({ "main.lua", "conf.lua" })     -- 1. create it once

function files.activated(self, row)                    -- 2. say what should happen
  open(self.items[row])
end

function tui.draw()
  tui.graphics.draw(files, 2, 2, 30, 10)               -- 3. draw it in every frame
end
```

Most widgets take their content directly, as here, or a table with options: `tui.list({ items = names, border = "rounded" })`.

## React to changes

There are two callbacks. You set them on the widget, and the first argument is the widget itself.

::demo widgets-callbacks

- **`changed`**: the selection, the text or the value is another one now.
- **`activated`**: it was confirmed, with [[Enter]] or a second click.

You do not have to use them. You can also ask at any time, for example in `tui.draw`: `files:selected()`, `name:text()`, `box:is_checked()`.

> note: Only the user causes these calls. When your own code calls `files:select(3)`, `changed` is not called, so the two cannot chase each other.

## Focus: who gets the keys

One widget has the focus. It is the first one that you draw, until the user presses [[Tab]] or clicks another.

::demo widgets-focus

| | |
| --- | --- |
| `tui.gui.setFocus(widget)` | Gives a widget the focus |
| `tui.gui.setFocus(false)` | No widget has it; all keys go to `tui.keypressed` |
| `tui.gui.getFocus()` | Returns the widget that has it |
| `widget.interactive = false` | Only shows the widget. It gets no keys and no clicks |

Widgets that are not drawn get no input. So for pages, draw only the widgets of the page that is open.

## Borders and titles

Most widgets can have their own border, so they need no panel around them:

```lua
tui.list({ items = names, title = " Files ", border = "rounded", border_style = "cyan" })
```

`title` alone gives a plain border. `border` is `true`, `"plain"`, `"rounded"`, `"double"` or `"thick"`.

## Change a widget later

Widgets copy their content. So when your data changes, hand it over again:

```lua
table.insert(names, "new.lua")
files:set_items(names)
```

There is a method for everything that usually changes, and they return the widget: `files:set_items(names):select(#names)`.
