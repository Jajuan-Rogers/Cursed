--@ size: 50x9
--@ explore: tab shift+tab space click(3,2,20,1) click(3,4,20,1)
local tui = require("cursed")

local sound = tui.checkbox({ label = "Sound", checked = true })
local music = tui.checkbox({
  label = "Music",
  check_glyph = "●",
  unchecked_glyph = "○",
  style = "cyan",
})
local online = tui.checkbox({ label = "Online (soon)", disabled = true })

function tui.draw()
  tui.graphics.draw(sound, 3, 2, 30, 1)
  tui.graphics.draw(music, 3, 4, 30, 1)
  tui.graphics.draw(online, 3, 6, 30, 1)
  tui.setColor("gray")
  tui.print("sound " .. tostring(sound:is_checked())
    .. ", music " .. tostring(music:is_checked()), 3, 8)
end

tui.run()
