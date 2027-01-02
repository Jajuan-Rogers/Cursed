--@ size: 66x12
--@ mode: shell
--@ play: 5
--@ command: luajit build.lua
local tui = require("cursed")

local files = { "main.lua", "map.lua", "player.lua", "enemy.lua", "sound.lua" }
local done, progress = 0, 0

function tui.update(dt)
  progress = progress + dt * 1.4
  if progress < 1 then return end
  done, progress = done + 1, 0
  tui.window.printAbove({ "light_green", "✓ ", "white", files[done] })
  if done == #files then tui.event.quit() end
end

function tui.draw()
  if done == #files then
    tui.print("Built " .. done .. " files.", 1, 1)
    return
  end
  tui.setColor("hot_pink")
  tui.rectangle("fill", 1, 1, 40 * (done + progress) / #files, 1)
  tui.setColor("gray")
  tui.print("compiling " .. files[done + 1], 1, 2)
end

tui.run({ inline = 2 })
