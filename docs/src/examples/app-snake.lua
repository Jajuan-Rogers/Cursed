--@ size: 60x16
--@ play: 1.2 down 0.7 right 0.8 up 0.9 left 0.9 down 0.9 right 1.5
--@ seed: 4
local tui = require("cursed")

local W, H = 30, 15                  -- a tile is two columns wide
local snake, direction, food, over

local function place_food()
  food = { x = math.random(W), y = math.random(H) }
end

local function restart()
  snake = { { x = 6, y = 4 }, { x = 5, y = 4 }, { x = 4, y = 4 } }
  direction, over = { x = 1, y = 0 }, false
  place_food()
end

local function step()
  if over then return end
  local head = { x = tui.math.wrap(snake[1].x + direction.x, 1, W),
    y = tui.math.wrap(snake[1].y + direction.y, 1, H) }
  over = tui.tbl.any(snake, function(part)
    return part.x == head.x and part.y == head.y
  end)
  table.insert(snake, 1, head)
  if head.x == food.x and head.y == food.y then
    place_food()
  else
    table.remove(snake)
  end
end

local turns = { up = { x = 0, y = -1 }, down = { x = 0, y = 1 },
  left = { x = -1, y = 0 }, right = { x = 1, y = 0 } }

function tui.keypressed(key)
  local turn = turns[key]
  if turn and turn.x ~= -direction.x then direction = turn end
  if key == "return" and over then restart() end
  if key == "escape" then tui.event.quit() end
end

function tui.load()
  restart()
  tui.timer.every(0.1, step)
end

local function tile(x, y, color)
  tui.setColor(color)
  tui.rectangle("fill", x * 2 - 1, y, 2, 1)
end

function tui.draw()
  tui.setBackgroundColor("#10121c")
  tile(food.x, food.y, "tomato")
  for i, part in ipairs(snake) do
    tile(part.x, part.y, i == 1 and "#b6ff7a" or "#5fb347")
  end
  tui.setColor("gray")
  tui.print("length " .. #snake
    .. (over and "   Ouch! Enter starts again" or ""), 1, H + 1)
end

tui.run()
