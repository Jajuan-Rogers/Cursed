id: modal
title: Dialog
group: Widgets
thumb: w-modal d
lead: A box in the middle that wants an answer first. What is behind it is dimmed and gets no input.
---
::demo w-modal

Draw it with `tui.graphics.modal`, at the end of `tui.draw`. The function gets the rect inside the box, and is only called while the dialog is open.

## With widgets inside

::demo w-modal-form

## Sizes

```lua
tui.modal({ width = 40, height = 8 })                      -- cells
tui.modal({ width = "60%", height = "50%" })               -- of the screen
tui.modal({ width = "80%", max_width = 70, height = 12 })  -- both
```

## Ask before the app ends

See [Unsaved changes](#app-quit) in the cookbook.

## Options

::create modal

::options Cursed.ModalOptions

## Callbacks and methods

::class Cursed.Modal modal:
