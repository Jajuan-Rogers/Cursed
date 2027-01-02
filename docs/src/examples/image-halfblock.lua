--@ cwd: docs/src/assets
--@ size: 56x14
--@ mode: halfblock
--@ show: no
local tui = require("cursed")
local picture
function tui.load() picture = tui.image("sunset.png") end
function tui.draw() tui.graphics.draw(picture, 2, 1, 54, 14) end
tui.run({ blitter = "halfblock" })
