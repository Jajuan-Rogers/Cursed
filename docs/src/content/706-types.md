id: types
title: Colors, styles and rects
nav: Values and types
group: Reference
lead: The kinds of values that many functions take.
---
## Color

A name such as `"hot_pink"`, or a hex text: `"#f5a"`, `"#ff55aa"`, or `"#ff55aa80"` with alpha. `tui.setColor` also takes numbers from `0` to `1`. [Color and style](#color) has all names.

## Style

A color, or a table:

::options Cursed.StyleSpec

The attributes are `"bold"`, `"dim"`, `"italic"`, `"underline"`, `"blink"`, `"reverse"` and `"strike"`.

## Styled text

Where a widget takes a text, it also takes this:

::options Cursed.StyledText

## Borders and titles

Many widgets have these options as well:

::options Cursed.BlockOptions

## How images are placed

::options Cursed.DisplayOptions

## Rect

Any table with these fields is a rect:

::options Cursed.RectLike

The rects that Cursed returns also have methods:

::class Cursed.Rect rect:

### Margin

::options Cursed.Margin
