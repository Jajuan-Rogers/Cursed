local function find_root()
  local script = (arg and arg[0]) or "examples/bouncing_box.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/ffi/terminal.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local Terminal = require("cursed.ffi.terminal")
local Renderer = require("cursed.core.renderer")
local cell = require("cursed.core.cell")
local Color = cell.Color
local Style = cell.Style

local term, term_err = Terminal.new(0, 1)
if not term then
  io.stderr:write("failed to initialize terminal: " .. tostring(term_err) .. "\n")
  os.exit(1)
end

local rows, cols, size_err = term:get_size()
if not rows then
  io.stderr:write("failed to get terminal size: " .. tostring(cols) .. "\n")
  term:close()
  os.exit(1)
end

local renderer = Renderer.new(cols, rows, term)
local palette = {
  Color.rgb(255, 90, 90),
  Color.rgb(90, 255, 140),
  Color.rgb(110, 170, 255),
  Color.rgb(255, 220, 90),
}
local box_bg = Color.rgb(24, 24, 48)
local box_attrs = Style.attrs("bold")

local box_w = math.min(10, math.max(1, cols))
local box_h = math.min(4, math.max(1, rows))
local box_x = math.max(1, math.floor((cols - box_w) / 2))
local box_y = math.max(1, math.floor((rows - box_h) / 2))
local vx, vy = 1, 1
local running = true
local frame = 0

local function clamp_box()
  box_w = math.min(10, math.max(1, cols))
  box_h = math.min(4, math.max(1, rows))
  local max_x = math.max(1, cols - box_w + 1)
  local max_y = math.max(1, rows - box_h + 1)
  if box_x > max_x then box_x = max_x end
  if box_y > max_y then box_y = max_y end
  if box_x < 1 then box_x = 1 end
  if box_y < 1 then box_y = 1 end
end

local function draw_box(buf, x0, y0, w, h, fg, bg, attrs)
  if w <= 1 or h <= 1 then
    for yy = 0, h - 1 do
      for xx = 0, w - 1 do
        buf:set_cell(x0 + xx, y0 + yy, "█", fg, bg, attrs)
      end
    end
    return
  end

  for yy = 1, h - 2 do
    for xx = 1, w - 2 do
      buf:set_cell(x0 + xx, y0 + yy, " ", fg, bg, attrs)
    end
  end

  buf:set_cell(x0, y0, "╔", fg, bg, attrs)
  for i = 1, w - 2 do
    buf:set_cell(x0 + i, y0, "═", fg, bg, attrs)
  end
  buf:set_cell(x0 + w - 1, y0, "╗", fg, bg, attrs)

  for i = 1, h - 2 do
    buf:set_cell(x0, y0 + i, "║", fg, bg, attrs)
    buf:set_cell(x0 + w - 1, y0 + i, "║", fg, bg, attrs)
  end

  buf:set_cell(x0, y0 + h - 1, "╚", fg, bg, attrs)
  for i = 1, w - 2 do
    buf:set_cell(x0 + i, y0 + h - 1, "═", fg, bg, attrs)
  end
  buf:set_cell(x0 + w - 1, y0 + h - 1, "╝", fg, bg, attrs)
end

local ok, run_err = term:with_raw_mode(function()
  renderer:enter_alt_screen()
  renderer:hide_cursor()

  local draw_ok, draw_err = xpcall(function()
    while running do
      local event, a, b = term:poll_events(16)
      if event == "resize" and type(a) == "number" then
        rows, cols = a, b
        renderer:resize(cols, rows)
        clamp_box()
      elseif event == "signal" then
        running = false
      elseif event == "input" then
        if a:find("q", 1, true) then
          running = false
        end
      elseif event == nil and a ~= nil then
        running = false
      end

      if running then
        local max_x = math.max(1, cols - box_w + 1)
        local max_y = math.max(1, rows - box_h + 1)

        box_x = box_x + vx
        box_y = box_y + vy
        if box_x >= max_x then
          box_x = max_x
          vx = -1
        elseif box_x <= 1 then
          box_x = 1
          vx = 1
        end
        if box_y >= max_y then
          box_y = max_y
          vy = -1
        elseif box_y <= 1 then
          box_y = 1
          vy = 1
        end

        local fg = palette[(math.floor(frame / 12) % #palette) + 1]
        renderer.curr:clear()
        draw_box(renderer.curr, box_x, box_y, box_w, box_h, fg, box_bg, box_attrs)
        renderer:flush()
        frame = frame + 1
      end
    end
  end, debug.traceback)

  renderer:show_cursor()
  renderer:exit_alt_screen()
  if not draw_ok then
    error(draw_err, 0)
  end
end)

if not ok then
  io.stderr:write("terminal error: " .. tostring(run_err) .. "\n")
  term:close()
  os.exit(1)
end

term:close()
