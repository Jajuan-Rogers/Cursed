--@ size: 48x12
--@ mode: halfblock
--@ play: 5
--@ fps: 10
local tui = require("cursed")

local W, H = 48, 24
local picture
local cells = tui.tbl.fill(W * H, function() return math.random() < 0.3 end)

local function alive(x, y)
  return cells[(y % H) * W + x % W + 1] and 1 or 0
end

local function step()
  local new = {}
  for y = 0, H - 1 do
    for x = 0, W - 1 do
      local n = alive(x - 1, y - 1) + alive(x, y - 1) + alive(x + 1, y - 1)
        + alive(x - 1, y) + alive(x + 1, y)
        + alive(x - 1, y + 1) + alive(x, y + 1) + alive(x + 1, y + 1)
      new[y * W + x + 1] = n == 3 or (n == 2 and alive(x, y) == 1)
    end
  end
  cells = new
  picture:fill_fn(function(x, y)
    if alive(x - 1, y - 1) == 1 then return 255, 92, 168 end
    return 18, 20, 32
  end)
end

function tui.load()
  picture = tui.image.blank(W, H)
  step()
  tui.timer.every(0.1, step)
end

function tui.draw() tui.graphics.draw(picture, 1, 1, W, H / 2) end

tui.run()
