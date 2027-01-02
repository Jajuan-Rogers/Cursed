--@ size: 66x10
--@ mode: shell
--@ realtime: yes
--@ command: luajit wait.lua
--@ play: 1
local tui = require("cursed")

tui.console:inline_region(function(region)
  for percent = 0, 100, 20 do
    region:update({
      "Downloading...",
      ("#"):rep(percent / 4) .. " " .. percent .. "%",
    })
    tui.sleep(0.02)
  end
end)
print("Done.")
