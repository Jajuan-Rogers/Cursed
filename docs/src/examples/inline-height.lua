--@ size: 66x12
--@ mode: shell
--@ play: 0.5 d 1 d 1.2
--@ command: luajit details.lua
local tui = require("cursed")

local open = false

function tui.keypressed(key)
  if key == "d" then
    open = not open
    tui.window.setInlineHeight(open and 5 or 1)
  end
end

function tui.draw()
  tui.print("Uploading 42%   (d: details)", 1, 1)
  if open then
    tui.setColor("gray")
    tui.print("server   eu-2\nspeed    3.1 MB/s\nleft     12 s", 3, 2)
  end
end

tui.run({ inline = 1 })
