id: pixels
title: Images, video and pixels
group: Learn
lead: Some terminals can show real pixels. For the others, Cursed paints with characters. You write the same code for both.
---
## Show an image

::demo w-image

Images belong to the running app, so load them in `tui.load` and not at the top of the file. They keep their proportions; `fit = "stretch"` fills the area instead.

## One picture, four ways

This is the same file in different terminals:

::compare w-image=Real_pixels image-octant=Octants image-sextant=Sextants image-halfblock=Half_blocks

| | Dots per cell | Where |
| --- | --- | --- |
| Real pixels | as many as there are | Kitty protocol: kitty, Ghostty. Sixel: foot, WezTerm, Konsole, xterm, mlterm |
| Octants | 2 × 4 | New versions of kitty, Ghostty, foot and GNOME Terminal |
| Sextants | 2 × 3 | Most fonts of the last years |
| Half blocks | 1 × 2 | Everywhere |

Cursed finds out at startup what works best. To choose yourself: `tui.run({ blitter = "halfblock" })`.

> note: In tmux, pixels work if both tmux and the terminal around it know sixel. Ask for them with `blitter = "sixel"`.

## Play a video

::demo w-video

A video runs while it is drawn, and waits while it is not. There is no sound.

## Your own pixels

`tui.image.blank` makes an empty image, and `fill_fn` asks your function for the color of each pixel:

::demo w-image-blank

This also works for pictures that change, such as the Game of Life:

::demo w-image-life

## Charts use pixels too

[Charts](#chart) and [pies](#pie) draw with real pixels where they can, and with characters elsewhere. `backend` in their options chooses for one chart.

::demo backend-pixel
