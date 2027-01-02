--@ cwd: docs/src/assets
--@ size: 56x16
--@ mode: halfblock
--@ realtime: yes
--@ play: 2 space 1 space 1
--@ fps: 8
local tui = require("cursed")

local clip

function tui.load() clip = tui.video("orbit.mp4") end

function tui.keypressed(key)
  if key == "space" then clip:toggle() end
  if key == "left" then clip:seek(clip:position() - 5) end
end

function tui.draw()
  tui.graphics.draw(clip, 1, 1, 56, 14)
  tui.setColor("hot_pink")
  tui.rectangle("fill", 1, 16, 56 * clip:position() / clip.duration, 1)
  tui.setColor("white")
  tui.print(clip:is_playing() and "▶" or "⏸", 2, 15)
end

tui.run()
