-- Pong against the computer. Up and down (or w and s) move, or use the mouse. q quits.
--   luajit examples/pong.lua
local tui = require("cursed")

local PADDLE, RADIUS, PLAYER_SPEED, COMPUTER_SPEED = 5, 1.5, 30, 14

local width, height
local player, computer = { y = 1, score = 0 }, { y = 1, score = 0 }
local ball = { x = 1, y = 1, vx = 0, vy = 0 }

local function clamp(value, low, high) return math.max(low, math.min(high, value)) end

local function serve(direction)
  ball.x, ball.y = width / 2, height / 2
  ball.vx, ball.vy = 30 * direction, math.random(-10, 10)
end

function tui.load()
  width, height = tui.window.getDimensions()
  serve(1)
end

function tui.resize(new_width, new_height)
  width, height = new_width, new_height
end

-- Sends the ball back if it is at the height of the paddle.
local function hit(paddle, direction)
  local offset = ball.y - (paddle.y + PADDLE / 2)
  if math.abs(offset) > PADDLE / 2 + 1 then return false end
  ball.vx, ball.vy = direction * math.min(math.abs(ball.vx) * 1.05, 80), offset * 8
  return true
end

function tui.update(dt)
  local step = PLAYER_SPEED * dt
  if tui.keyboard.isDown("up", "w") then player.y = player.y - step end
  if tui.keyboard.isDown("down", "s") then player.y = player.y + step end
  player.y = clamp(player.y, 1, height - PADDLE + 1)

  local target = ball.y - PADDLE / 2
  computer.y = computer.y + clamp(target - computer.y, -COMPUTER_SPEED * dt, COMPUTER_SPEED * dt)
  computer.y = clamp(computer.y, 1, height - PADDLE + 1)

  ball.x, ball.y = ball.x + ball.vx * dt, ball.y + ball.vy * dt
  if ball.y < 1 or ball.y > height then
    ball.y, ball.vy = clamp(ball.y, 1, height), -ball.vy
  end
  if ball.vx < 0 and ball.x < 4 and not hit(player, 1) and ball.x < 1 then
    computer.score = computer.score + 1
    serve(1)
  elseif ball.vx > 0 and ball.x > width - 3 and not hit(computer, -1) and ball.x > width then
    player.score = player.score + 1
    serve(-1)
  end
end

function tui.mousemoved(_, y) player.y = y - PADDLE / 2 end

function tui.keypressed(key)
  if key == "q" or key == "escape" then tui.event.quit() end
end

function tui.draw()
  tui.setColor("#333355")
  for y = 1, height, 2 do tui.rectangle("fill", width / 2, y, 1, 1) end

  tui.setColor("white")
  tui.setStyle("bold")
  tui.print(player.score, width / 2 - 6, 2)
  tui.print(computer.score, width / 2 + 6, 2)

  tui.setColor("#55ddff")
  tui.rectangle("fill", 2, player.y, 2, PADDLE)
  tui.setColor("#ff7766")
  tui.rectangle("fill", width - 2, computer.y, 2, PADDLE)
  tui.setColor("#ffee66")
  tui.circle("fill", ball.x, ball.y, RADIUS)
end

tui.run()
