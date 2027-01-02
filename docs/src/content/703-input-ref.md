id: input-ref
title: Keyboard, mouse and focus
group: Reference
lead: What is held down, where the mouse is, and which widget gets the keys.
---
## tui.keyboard

::module keyboard

## tui.mouse

::module mouse

## tui.gui

::module gui

## What every widget has

::options Cursed.WidgetBase

## Names of keys

| | |
| --- | --- |
| Letters and digits | `"a"` to `"z"`, `"0"` to `"9"`, and signs such as `"/"` and `"-"` |
| Arrows | `"up"` `"down"` `"left"` `"right"` |
| Editing | `"return"` `"escape"` `"space"` `"tab"` `"backspace"` `"delete"` `"insert"` |
| Moving | `"home"` `"end"` `"pageup"` `"pagedown"` |
| Functions | `"f1"` to `"f12"` |
| For `tui.keyboard.isDown` only | `"shift"` `"ctrl"` `"alt"`, also `"lshift"` and the like |

## Keys held with others

`tui.keypressed` gets these as its second argument:

::options Cursed.KeyMods values
