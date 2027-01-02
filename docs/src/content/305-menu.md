id: menu
title: Menu
group: Widgets
thumb: w-menu click(1,1,6,1) down right
lead: A bar at the top with menus that fold out, or a popup where the user clicks.
---
::demo w-menu

Click an entry to open it. From then on, the arrow keys and [[Enter]] work too. To open it with a key of your own, call `menu:open()`.

An item is a text, `"-"` for a line, or a table. With `items` it has a submenu, and with `action` it calls a function.

> careful: Draw the menu last. Its popups are in front of everything that was drawn before.

The `shortcut` is only shown. To make it work, look for the key in `tui.keypressed`.

## Popup

With `mode = "popup"`, the menu is invisible until you open it somewhere:

::demo w-menu-popup

## Options

::create menu

::options Cursed.MenuOptions

### An item

::options Cursed.MenuItem

## Callbacks and methods

::class Cursed.Menu menu:
