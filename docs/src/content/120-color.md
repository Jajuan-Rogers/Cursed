id: color
title: Color and style
group: Learn
lead: Name a color, write it as hex, or mix it. Then make it bold, or let what is below shine through.
---
## Three ways to say a color

::demo draw-color

Anything that takes a color takes all of these: `tui.setColor`, the options of widgets, colored text.

Sixteen names, such as `"red"` and `"bright_blue"`, are the colors of the **terminal's theme**. They fit the rest of the user's desktop, and look different for everyone. All other names, and hex colors, are the same everywhere.

## Backgrounds

The second argument of `tui.setColor` is the color behind the text. Without it, text keeps the background that is already there, so you can fill a rectangle and write on it.

`tui.setBackgroundColor` colors the whole screen.

## See-through colors

A color can have an alpha: from `0`, invisible, to `1`, solid. In a hex color it is the last two digits.

::demo draw-alpha

Text below a see-through rectangle stays readable. To fade a whole group of things at once, use a [layer](#layer).

## Calculated colors

Numbers from `0` to `1` are handy when a color depends on something:

::demo draw-gradient

## Bold, underline and friends

A terminal has one font in one size. This is what you have instead:

::demo draw-styles

`tui.setStyle` replaces the styles that were set before. Without arguments, text is plain again. For large letters, there is [big text](#big-text).

## Styles of widgets

Options such as `highlight_style` take a color, or a table with what you need of it:

```lua
local files = tui.list({
  items = names,
  style = "gray",                                            -- only the text color
  highlight_style = { fg = "white", bg = "#5b2a86" },        -- text and background
  marked_style = { fg = "gold", attrs = { "bold", "italic" } },
})
```

## All names

Click one to copy it.

::colors
