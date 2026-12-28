-- A box that bounces around the terminal and cycles colors. q quits.
--   luajit examples/bouncing_box.lua
local tui = require("cursed")

local STEP = 1 / 30
local COLOR_STEPS = 6

local palette, box_bg
local x, y, vx, vy = 1, 1, 1, 1
local box_w, box_h = 10, 4
local max_x, max_y = 1, 1
local elapsed, steps = 0, 0
local placed = false

local function fit(cols, rows)
  box_w = math.min(10, math.max(1, cols))
  box_h = math.min(4, math.max(1, rows))
  max_x = math.max(1, cols - box_w + 1)
  max_y = math.max(1, rows - box_h + 1)
  x = math.max(1, math.min(x, max_x))
  y = math.max(1, math.min(y, max_y))
end

local function advance()
  x, y = x + vx, y + vy
  if x >= max_x then
    x, vx = max_x, -1
  elseif x <= 1 then
    x, vx = 1, 1
  end
  if y >= max_y then
    y, vy = max_y, -1
  elseif y <= 1 then
    y, vy = 1, 1
  end
  steps = steps + 1
end

local function load()
  local rgb = tui.Color.rgb
  palette = {
    rgb(255, 90, 90),
    rgb(90, 255, 140),
    rgb(110, 170, 255),
    rgb(255, 220, 90),
  }
  box_bg = rgb(24, 24, 48)
end

local function update(dt)
  elapsed = elapsed + dt
  while elapsed >= STEP do
    elapsed = elapsed - STEP
    advance()
  end
end

local function draw(g)
  fit(g.width, g.height)
  if not placed then
    x = math.max(1, math.floor((g.width - box_w) / 2))
    y = math.max(1, math.floor((g.height - box_h) / 2))
    placed = true
  end

  g.color(palette[math.floor(steps / COLOR_STEPS) % #palette + 1], box_bg)
  g.attr("bold")

  local right, bottom = x + box_w - 1, y + box_h - 1
  if box_w <= 1 or box_h <= 1 then
    for row = y, bottom do
      for col = x, right do g.print(col, row, "█") end
    end
    return
  end

  for row = y + 1, bottom - 1 do
    for col = x + 1, right - 1 do g.print(col, row, " ") end
    g.print(x, row, "║")
    g.print(right, row, "║")
  end
  for col = x + 1, right - 1 do
    g.print(col, y, "═")
    g.print(col, bottom, "═")
  end
  g.print(x, y, "╔")
  g.print(right, y, "╗")
  g.print(x, bottom, "╚")
  g.print(right, bottom, "╝")
end

tui.run({
  target_fps = 30,
  mouse = false,
  load = load,
  update = update,
  draw = draw,
  keypressed = function(key)
    if key == "q" then tui.quit() end
  end,
})
