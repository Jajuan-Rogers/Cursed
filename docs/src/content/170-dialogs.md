id: dialogs
title: Dialogs and layers
group: Learn
lead: Ask something, show a message, or put a panel in front of the rest.
---
## What is in front

What you draw later is in front of what you draw earlier. So draw dialogs, menus and messages at the **end** of `tui.draw`.

## Ask a question

A [modal](#modal) is a dialog in the middle of the screen. Draw it always: while it is closed, it does nothing. While it is open, it keeps all input for itself.

::demo w-modal

`confirm.keypressed` gets the keys that nothing in the dialog used. [[Esc]] closes it without your help.

## A form in a dialog

Draw widgets in the body, as anywhere else. They get the focus while the dialog is open.

::demo w-modal-form

## See-through layers

A [layer](#layer) is a sheet of its own. Draw on it, then set how solid it is and where it lies.

::demo w-layer

## Messages that go away

A layer and a timer make a message that fades:

::demo w-toast

The high `z` puts it in front of everything else, no matter when it is drawn.
