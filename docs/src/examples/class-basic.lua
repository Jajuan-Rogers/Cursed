--@ size: 50x8
--@ play: 2.5
--@ fps: 12
local tui = require("cursed")

local Enemy = tui.class("Enemy")
function Enemy:init(x, y) self.x, self.y = x, y end
function Enemy:update(dt) self.x = self.x + self.speed * dt end
function Enemy:draw() tui.print(self.glyph, self.x, self.y) end
Enemy.speed, Enemy.glyph = 8, "o"

local Boss = tui.class("Boss", Enemy) -- has everything Enemy has
Boss.speed, Boss.glyph = 14, "@"
function Boss:draw()
  tui.setColor("hot_pink")
  Boss.super.draw(self) -- what Enemy does
  tui.setColor()
end

local enemies = { Enemy(2, 2), Enemy(6, 4), Boss(2, 6) }

function tui.update(dt)
  for _, enemy in ipairs(enemies) do enemy:update(dt) end
end

function tui.draw()
  for _, enemy in ipairs(enemies) do enemy:draw() end
end

tui.run()
