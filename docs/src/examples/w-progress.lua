--@ size: 74x7
--@ play: 5
local tui = require("cursed")

local download = tui.progress({ total = 900, label = "pong.zip",
  unit = "KB" })
local scan = tui.progress({ label = "Looking for updates",
  columns = { "spinner", "description", "bar" } })

function tui.update(dt)
  if download.completed ~= 900 then download:update(210 * dt) end
end

function tui.draw()
  tui.graphics.draw(download, 2, 2, 72, 1)
  tui.graphics.draw(scan, 2, 4, 72, 1)
end

tui.run()
