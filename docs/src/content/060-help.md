id: help
title: When something is wrong
nav: Troubleshooting
group: Start
lead: The questions that come up most, and their answers.
---
## Nothing appears

- Is `tui.run()` the last line of the file? It starts the app.
- Do you draw in `tui.draw`? Drawing in `tui.update` or `tui.load` is an error.
- Is it on the screen? Columns and rows start at `1`, and what is outside is cut off.
- Is something drawn over it? What you draw later is in front.

## The selection or the text is lost all the time

The widget is created in `tui.draw`, so there is a new one in every frame. Create it once, at the top of the file.

## A key does not arrive in tui.keypressed

A widget used it. The widget with the focus gets keys first, and a [text box](#textbox) uses every letter. Take its focus with `tui.gui.setFocus(false)`, or set `widget.interactive = false` to only show it.

Some keys never reach any program, because the terminal or the desktop uses them. [[Ctrl+Shift+C]] is a common one.

## Typing capital letters or umlauts does not work

Keys are keys, and not text. Use `tui.textinput` for text, or a [text box](#textbox). See [Keys and text](#input/text).

## A held key stutters or stays down

Most terminals only repeat a held key and never say when it is released. `tui.keyboard.isDown` makes the best of it. `tui.keyboard.hasKeyRelease()` tells whether the terminal is one of those that do it right.

## The colors are wrong

- Inside tmux, add `set -ga terminal-features ",*:RGB"` to `~/.tmux.conf`.
- Over SSH, `COLORTERM=truecolor` may get lost. Set it on the other side.
- Names such as `"red"` and `"cyan"` are the terminal's own colors, and differ between themes. Use a hex color to get the same one everywhere.

## Images are made of blocks

The terminal has no way to show pixels, or Cursed could not find out. See [Images, video and pixels](#pixels). Image files need `make shim`; without it, `tui.image` says so.

## How do I debug? print makes a mess

The app has the whole screen, so `print` writes across the picture. Use one of these:

```lua
local log = tui.console({ title = "Debug" })     -- a log in the app
log:print("x is", x)

tui.fs.append("debug.log", tui.tbl.inspect(value) .. "\n")
```

Then run `tail -f debug.log` in another window. `tui.tbl.inspect` shows what is in a table.

If your code has an error, Cursed gives the terminal back and prints the message with the line.

## It is slow, or uses the processor for nothing

- Tools that only react to keys do not need 60 frames per second: `tui.run({ target_fps = 20 })`, or `auto_redraw = false` to draw only after input.
- Read files and start programs when something happens, and not in `tui.draw`.
- `tui.timer.getFPS()` shows how many frames you get.
