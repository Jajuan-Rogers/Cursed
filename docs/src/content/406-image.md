id: image
title: Image
group: Charts and media
thumb: w-image
lead: A picture from a file, or one that you make pixel by pixel.
---
::demo w-image

Load images in `tui.load`. Files need the media library, see [Install](#install/get-cursed). What they look like in which terminal is in [Images, video and pixels](#pixels).

## Make one yourself

`tui.image.blank` needs no files and no media library:

::demo w-image-blank

Channels are numbers from `0` to `255`, and pixels start at `1, 1`.

## A picture that changes

::demo w-image-life

## Create

::class Cursed.ImageConstructor tui.image.

::options Cursed.ImageOptions

## Methods

::class Cursed.Image image:
