id: textbox
title: Text box
group: Widgets
thumb: w-textbox-multi 5.4
lead: One line of text or a whole page, with selection, undo, the clipboard and the mouse.
---
::demo w-textbox

It does what people expect from a text field:

| | |
| --- | --- |
| [[←]] [[→]] [[Home]] [[End]] | Move. With [[Ctrl]] or [[Alt]] by words |
| [[Shift]] with these, or dragging | Select. A double click selects a word |
| [[Ctrl+A]] | Select all |
| [[Ctrl+Z]] [[Ctrl+Y]] | Undo and redo |
| [[Ctrl+X]] [[Ctrl+V]] | Cut and paste |
| [[Ctrl+W]] [[Ctrl+U]] [[Ctrl+K]] | Delete a word, to the start, to the end of the line |

[[Ctrl+C]] copies if you start the app with `tui.run({ ctrl_c_quits = false })`. Otherwise it quits, as in every other terminal program.

## Many lines

::demo w-textbox-multi

## A form

`activated` is called for [[Enter]]. Here it moves on to the next field, and `tui.gui.setFocus` does the moving.

::demo w-textbox-form

## Check what is typed

```lua
local port = tui.textbox({ text = "8080", max_length = 5 })

function port.changed(self, text)
  local number = tonumber(text)
  status = number and number < 65536 and "" or "A number below 65536"
end
```

## Options

::create textbox

::options Cursed.TextboxOptions

## Callbacks and methods

::class Cursed.Textbox textbox:
