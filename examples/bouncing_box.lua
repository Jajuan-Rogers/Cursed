-- A box that bounces around the terminal and cycles colors. q quits.
--   luajit examples/bouncing_box.lua
local tui = require("cursed")

local COLORS = { "#ff5a5a", "#5aff8c", "#6eaaff", "#ffdc5a" }
local WIDTH, HEIGHT = 10, 4
local SPEED = 24

local x, y, vx, vy = 5, 3, SPEED, SPEED / 2
local bounces = 0

-- Keeps the box on the screen. Returns the position and the speed after a bounce.
local function bounce(position, speed, limit)
  if position < 1 then position, speed, bounces = 1, math.abs(speed), bounces + 1 end
  if position > limit then
    position, speed, bounces = math.max(1, limit), -math.abs(speed), bounces + 1
  end
  return position, speed
end

function tui.update(dt)
  local cols, rows = tui.window.getDimensions()
  x, vx = bounce(x + vx * dt, vx, cols - WIDTH + 1)
  y, vy = bounce(y + vy * dt, vy, rows - HEIGHT + 1)
end

function tui.draw()
  tui.setColor("#181830")
  tui.rectangle("fill", x, y, WIDTH, HEIGHT)
  tui.setColor(COLORS[bounces % #COLORS + 1])
  tui.setStyle("bold")
  tui.setLineStyle("double")
  tui.rectangle("line", x, y, WIDTH, HEIGHT)
end

function tui.keypressed(key)
  if key == "q" or key == "escape" then tui.event.quit() end
end

tui.run({ mouse = false })
