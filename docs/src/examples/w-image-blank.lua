--@ size: 44x12
--@ mode: pixels
local tui = require("cursed")

local picture

function tui.load()
  picture = tui.image.blank(176, 96)
  picture:fill_fn(function(x, y) -- called for each pixel
    local dx, dy = x - 88, y - 48
    local ring = math.sin(math.sqrt(dx * dx + dy * dy) / 4)
    return 255 * x / 176, 128 + 100 * ring, 255 * y / 96
  end)
end

function tui.draw() tui.graphics.draw(picture, 1, 1, 44, 12) end

tui.run()
