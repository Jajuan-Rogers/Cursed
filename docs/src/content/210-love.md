id: love
title: Coming from LÖVE
group: Learn
lead: If you know LÖVE, you know most of this. Write `tui` where you wrote `love`, and read this page for the rest.
---
## The same

- `load`, `update`, `draw`, `keypressed`, `mousepressed`, `wheelmoved`, `resize`, `quit` and the others, with the same arguments.
- `print`, `printf`, `rectangle`, `circle`, `ellipse`, `line`, `polygon`, `points`, `setColor`, `push`, `pop`, `translate`, `setScissor`.
- `keyboard.isDown`, `mouse.getPosition`, `mouse.isDown`, `timer.getFPS`, `event.quit`.
- The names of keys.

You may write `tui.graphics.print` or just `tui.print`.

## Different

| | LÖVE | Cursed |
| --- | --- | --- |
| Start | `love .` calls your code | You call `tui.run()` at the end of the file |
| Unit | Pixels, from `0, 0` | Cells, from `1, 1`. Shapes use 2 × 4 dots per cell |
| Width and height | The same unit | Cells are twice as high as wide. A `10, 10` rectangle is tall |
| Circles | Round | Round too. The radius counts columns |
| Fonts | `setFont` | `tui.setStyle("bold")` and `tui.big_text` |
| Colors | `setColor(r, g, b, a)` | The same, and also `"red"` and `"#ff8800"` |
| Canvases | `newCanvas` | `tui.layer` |
| Images | `love.graphics.newImage` | `tui.image(path)` in `tui.load`, drawn with `tui.graphics.draw` |
| Transforms | Move, rotate, scale | `translate` only |
| `isDown`, `keyreleased` | Exact | Exact with the Kitty keyboard protocol, else a guess |
| Mouse buttons | `1`, `2`, `3` | The same |
| Sound, physics, shaders | Yes | No |
| Widgets | From other libraries | [Built in](#widgets) |

## A game, side by side

```lua
-- LÖVE
function love.update(dt)
  if love.keyboard.isDown("right") then x = x + 200 * dt end
end

function love.draw()
  love.graphics.setColor(1, 0.4, 0.7)
  love.graphics.circle("fill", x, 300, 20)
end
```

```lua
-- Cursed
function tui.update(dt)
  if tui.keyboard.isDown("right") then x = x + 20 * dt end
end

function tui.draw()
  tui.setColor(1, 0.4, 0.7)
  tui.circle("fill", x, 10, 2)
end

tui.run()
```

The [cookbook](#app-snake) has a complete game. `examples/pong.lua` in the repository is another.
