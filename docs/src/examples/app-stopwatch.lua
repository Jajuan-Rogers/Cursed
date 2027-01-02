--@ size: 60x12
--@ play: 0.5 space 1.3 l 0.9 l 1 space 1 r 0.8
--@ fps: 8
local tui = require("cursed")

local elapsed, running, laps = 0, false, {}
local digits = tui.big_text({ align = "center" })

local function text(seconds)
  return ("%02d:%02d.%d"):format(seconds / 60, seconds % 60,
    seconds * 10 % 10)
end

function tui.update(dt)
  if running then elapsed = elapsed + dt end
end

function tui.keypressed(key)
  if key == "space" then running = not running end
  if key == "l" then table.insert(laps, 1, elapsed) end
  if key == "r" then elapsed, running, laps = 0, false, {} end
  if key == "escape" then tui.event.quit() end
end

function tui.draw()
  digits:set_text(text(elapsed))
  digits:set_color(running and "light_green" or "gray")
  tui.graphics.draw(digits, 1, 2, 60, 5)
  tui.setColor("white")
  for i, lap in ipairs(laps) do
    tui.printf("lap " .. #laps - i + 1 .. "   " .. text(lap),
      1, 7 + i, 60, "center")
  end
  tui.setColor("gray")
  tui.printf("Space: start or stop   L: lap   R: reset", 1, 12, 60, "center")
end

tui.run()
