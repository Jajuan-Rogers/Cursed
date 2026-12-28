-- Movable image: hjkl or arrows move it, q quits. Without Kitty graphics the image
-- is drawn with cell blitters.
--   luajit examples/kgp_demo.lua [--direct] [image-file]
-- --direct transmits with t=d instead of shared memory. Loading a file needs the
-- media shim, and the default image is generated.
local tui = require("cursed")

local IMG_W, IMG_H = 256, 256

local direct, path = false, nil
for i = 1, #arg do
  if arg[i] == "--direct" then
    direct = true
  else
    path = arg[i]
  end
end

local image, header_color, label_color
local rect = { x = 1, y = 1, width = 32, height = 16 }
local placed = false

local function gradient(x, y)
  local col, row = x - 1, y - 1
  local checker = (math.floor(col / 16) + math.floor(row / 16)) % 2
  return math.floor(col * 255 / (IMG_W - 1)), math.floor(row * 255 / (IMG_H - 1)),
    checker == 0 and 190 or 50
end

local function load()
  if path then
    image = tui.image(path, { z = -1 })
  else
    image = tui.image.blank(IMG_W, IMG_H, { z = -1 })
    image:fill_fn(gradient)
  end
  header_color = tui.Color.rgb(230, 230, 255)
  label_color = tui.Color.rgb(255, 255, 255)
end

local function draw(g)
  local cols, rows = g.width, g.height
  rect.width = math.min(32, math.max(1, cols - 1))
  rect.height = math.min(16, math.max(1, rows - 1))
  if not placed then
    rect.x = math.floor((cols - rect.width) / 2) + 1
    rect.y = math.max(2, math.floor((rows - rect.height) / 2) + 1)
    placed = true
  end
  rect.x = math.max(1, math.min(rect.x, cols - rect.width + 1))
  rect.y = math.max(1, math.min(rect.y, rows - rect.height + 1))

  g.draw(image, rect)

  g.attr("bold")
  g.color(header_color)
  g.print(1, 1, "KGP demo [", direct and "t=d" or "t=s", "]  hjkl/arrows: move  q: quit")
  if rect.width >= 12 and rect.height >= 3 then
    g.color(label_color)
    g.print(rect.x + 1, rect.y + 1, image.width, "x", image.height, " RGBA")
  end
end

tui.run({
  target_fps = 30,
  auto_redraw = false,
  mouse = false,
  image_manager_opts = { mode = direct and "direct" or "shm" },
  load = load,
  draw = draw,
  keypressed = function(key)
    if key == "q" then
      tui.quit()
    elseif key == "h" or key == "left" then
      rect.x = rect.x - 1
    elseif key == "l" or key == "right" then
      rect.x = rect.x + 1
    elseif key == "k" or key == "up" then
      rect.y = rect.y - 1
    elseif key == "j" or key == "down" then
      rect.y = rect.y + 1
    end
  end,
})
