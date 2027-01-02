id: input
title: Keyboard and mouse
group: Learn
lead: Ask what is happening right now, or be told when something happens.
---
## Pressed keys

`tui.keypressed` gets the name of the key and what was held with it.

::demo input-keys

Keys have the names of LÖVE: letters are lower case, and the others are words such as `"return"`, `"escape"`, `"space"`, `"backspace"`, `"up"`, `"pagedown"` and `"f5"`.

```lua
function tui.keypressed(key, mods)
  if key == "s" and mods.ctrl then save() end
  if key == "tab" and mods.shift then previous() end
  if key == "delete" and not mods.is_repeat then remove() end
end
```

## Held keys

For movement, ask in `tui.update` whether a key is down. Multiply by `dt` so that the speed does not depend on the frame rate.

::demo input-held

> note: Terminals with the Kitty keyboard protocol (kitty, Ghostty, WezTerm, foot) say when a key is released, so this is exact. Others only repeat the last key. There, `isDown` guesses: a key seems down for up to half a second longer, and only one at a time.

## Keys and text {#text}

A key is not a character. [[Shift+2]] is `"` on one keyboard and `@` on another. For text, use `tui.textinput`, which gets what was really typed:

::demo input-text

`tui.str.sub` takes whole characters away. Lua's own `string.sub` counts bytes and would cut the ö in half.

> tip: For a real input field, use a [text box](#textbox). It knows selection, undo and the clipboard.

## Pasted text

A paste arrives in one piece, with its line breaks. So a pasted line break never presses Enter by accident.

::demo input-paste

If a text box has the focus, it takes the paste. Without `tui.pasted` and without a text box, pasted text arrives as keys.

## Mouse

::demo input-mouse

`tui.mouse.getPosition` and `tui.mouse.isDown` tell what is true now. Buttons are numbers: `1` left, `2` right, `3` middle.

The wheel gives `1` for up and `-1` for down.

## Your own button

All it takes is a rect, and the question whether the mouse is in it:

::demo input-button

## Who gets the input first

- An open [dialog](#modal) or [menu](#menu).
- The widget with the focus, for keys. The widget under the mouse, for clicks.
- Your callbacks, for what is left.

[Widgets and focus](#focus) has more on that.
