-- Input inspector: logs every Layer 1 input callback. Ctrl+C quits, so q and Esc
-- can be inspected. Key releases need a terminal with the Kitty keyboard protocol.
--   luajit examples/raw_echo.lua
local tui = require("cursed")

local log

local function prefix(mods)
  local text = ""
  if mods.ctrl then text = text .. "ctrl+" end
  if mods.alt then text = text .. "alt+" end
  if mods.shift then text = text .. "shift+" end
  if mods.super then text = text .. "super+" end
  return text
end

local function position(x, y)
  return "x=" .. x .. " y=" .. y
end

tui.run({
  target_fps = 30,
  auto_redraw = false,

  load = function()
    log = tui.console({ title = "Input Inspector", max_lines = 500 })
  end,

  draw = function(g)
    local header, body = g.split_v(1, "*")
    g.text(header, "size: ", g.width, "x", g.height, "  Ctrl+C quits")
    g.draw(log, body)
  end,

  keypressed = function(key, mods)
    log:print("keypressed", prefix(mods) .. key, mods.is_repeat and "(repeat)" or "")
  end,
  keyreleased = function(key, mods)
    log:print("keyreleased", prefix(mods) .. key)
  end,
  mousepressed = function(x, y, button, mods)
    log:print("mousepressed", position(x, y), prefix(mods) .. tostring(button))
  end,
  mousereleased = function(x, y, button, mods)
    log:print("mousereleased", position(x, y), prefix(mods) .. tostring(button))
  end,
  mousemoved = function(x, y, dx, dy)
    log:print("mousemoved", position(x, y), "dx=" .. dx, "dy=" .. dy)
  end,
  wheelmoved = function(dx, dy)
    log:print("wheelmoved", "dx=" .. dx, "dy=" .. dy)
  end,
  resize = function(width, height)
    log:print("resize", width .. "x" .. height)
  end,
})
