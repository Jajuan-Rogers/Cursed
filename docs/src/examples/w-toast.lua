--@ size: 56x8
--@ play: 0.5 s 2.8
--@ fps: 15
local tui = require("cursed")

local toast = tui.layer({ width = 20, height = 3, z = 100, opacity = 0 })
local message = ""

local function notify(text)
  message = text
  toast:set_opacity(1)
  tui.timer.cancel(toast.timer)
  toast.timer = tui.timer.after(1.2, function() toast.fading = true end)
  toast.fading = false
end

function tui.update(dt)
  if toast.fading then
    toast:set_opacity(math.max(0, toast:opacity() - dt * 1.5))
  end
end

function tui.keypressed(key)
  if key == "s" then notify("✓ Saved") end
end

function tui.draw()
  tui.print("Press s to save.", 3, 2)
  if toast:opacity() == 0 then return end
  toast:set_position(tui.getWidth() - 21, 5)
  tui.graphics.layer(toast, function(area)
    tui.clear("#155e43")
    tui.setColor("white")
    tui.printf(message, 1, 2, area.width, "center")
  end)
end

tui.run()
