id: animation
title: Time and animation
group: Learn
lead: Movement is a number that changes a little in every frame. Here are five ways to change it, from a clock to a spring.
---
## Use dt

`tui.update` gets the time since the last frame. Add it up and you have a clock, and with `math.sin` you have a wave:

::demo anim-dt

## Glide to a value

`tui.math.damp` moves a number towards another one: fast at first, then ever slower. One line, and a jump becomes a movement.

::demo anim-damp

The third argument is how fast. `12` is quick, `4` is relaxed.

## From here to there in a fixed time

`tui.Tween` goes from one value to another in so many seconds. The easing decides how it speeds up and slows down:

::demo anim-ease

```lua
local x = tui.Tween.new(1, 40, 0.5, tui.Ease.out_cubic)

function tui.update(dt) x:step(dt) end
function tui.draw() tui.print("@", x:value(), 3) end
```

Use `out_cubic` or `out_quad` if you are not sure. They answer at once and arrive softly.

## Springs

`tui.Spring` pulls a value to a target, which you can change at any time, also halfway. Good for everything that follows the user.

::demo anim-spring

More `stiffness` is faster, and more `damping` swings less.

## Do something later

::demo anim-timers

- `tui.timer.after(seconds, fn)` calls once.
- `tui.timer.every(seconds, fn)` calls again and again, or as often as the third argument says.
- `tui.timer.cancel(handle)` stops what those two returned.

> careful: Do not use `tui.timer.sleep` in an app. Nothing is drawn and no key arrives while it waits.

## Save work when nothing moves

`tui.run({ target_fps = 30 })` halves the work. With `auto_redraw = false`, Cursed only draws after input and when you call `tui.event.redraw()`.
