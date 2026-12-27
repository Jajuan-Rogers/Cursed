local function find_root()
  local script = (arg and arg[0]) or "examples/kgp_demo.lua"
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

local ffi = require("ffi")
local Terminal = require("cursed.ffi.terminal")
local Renderer = require("cursed.core.renderer")
local cell = require("cursed.core.cell")
local ImageManager = require("cursed.kgp.manager")

local Color = cell.Color
local Style = cell.Style

local direct_mode = false
for i = 1, #(arg or {}) do
  if arg[i] == "--direct" then
    direct_mode = true
  end
end

local IMG_W, IMG_H = 256, 256
local pixels = ffi.new("uint8_t[?]", IMG_W * IMG_H * 4)
for y = 0, IMG_H - 1 do
  for x = 0, IMG_W - 1 do
    local idx = (y * IMG_W + x) * 4
    local checker = (math.floor(x / 16) + math.floor(y / 16)) % 2
    pixels[idx] = math.floor(x * 255 / (IMG_W - 1))
    pixels[idx + 1] = math.floor(y * 255 / (IMG_H - 1))
    pixels[idx + 2] = checker == 0 and 190 or 50
    pixels[idx + 3] = 255
  end
end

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
local manager = ImageManager.new({
  mode = direct_mode and "direct" or "shm",
})
renderer:set_image_manager(manager)

local image_id, upload_err = manager:upload_rgba(pixels, IMG_W, IMG_H)
if not image_id then
  if type(manager.unlink_shm) == "function" then
    pcall(manager.unlink_shm, manager)
  end
  io.stderr:write("image upload failed: " .. tostring(upload_err) .. "\n")
  term:close()
  os.exit(1)
end

local img_cols = 32
local img_rows = 16
local img_x = 1
local img_y = 2

local function clamp_image()
  img_cols = math.min(32, math.max(1, cols - 1))
  img_rows = math.min(16, math.max(1, rows - 1))
  local max_x = math.max(1, cols - img_cols + 1)
  local max_y = math.max(1, rows - img_rows + 1)
  if img_x < 1 then img_x = 1 end
  if img_y < 1 then img_y = 1 end
  if img_x > max_x then img_x = max_x end
  if img_y > max_y then img_y = max_y end
end

clamp_image()
img_x = math.max(1, math.floor((cols - img_cols) / 2) + 1)
img_y = math.max(2, math.floor((rows - img_rows) / 2) + 1)
clamp_image()

local header = string.format(
  "KGP demo [%s]  hjkl/arrows: move  q: quit",
  direct_mode and "t=d" or "t=s"
)
local label = "256x256 RGBA"
local running = true

local function move_image(dx, dy)
  img_x = img_x + dx
  img_y = img_y + dy
  clamp_image()
end

local function handle_input(text)
  local i = 1
  while i <= #text do
    local byte = text:byte(i)
    if byte == 27 and text:byte(i + 1) == 91 and text:byte(i + 2) then
      local code = text:byte(i + 2)
      if code == 65 then
        move_image(0, -1)
      elseif code == 66 then
        move_image(0, 1)
      elseif code == 67 then
        move_image(1, 0)
      elseif code == 68 then
        move_image(-1, 0)
      end
      i = i + 3
    else
      local ch = string.char(byte)
      if ch == "q" then
        running = false
        return
      elseif ch == "h" then
        move_image(-1, 0)
      elseif ch == "l" then
        move_image(1, 0)
      elseif ch == "k" then
        move_image(0, -1)
      elseif ch == "j" then
        move_image(0, 1)
      end
      i = i + 1
    end
  end
end

local function cleanup_images()
  local sequence = manager:cleanup()
  if sequence and #sequence > 0 then
    local framed = Renderer.SYNC_BEGIN .. sequence .. Renderer.SYNC_END
    term:write_all(framed, #framed)
  end
  if type(manager.unlink_shm) == "function" then
    pcall(manager.unlink_shm, manager)
  end
end

local ok, run_err = term:with_raw_mode(function()
  local loop_ok, loop_err = xpcall(function()
    renderer:enter_alt_screen()
    renderer:hide_cursor()

    while running do
      local event, a, b = term:poll_events(16)
      if event == "resize" and type(a) == "number" then
        rows, cols = a, b
        renderer:resize(cols, rows)
        clamp_image()
      elseif event == "signal" then
        running = false
      elseif event == "input" then
        handle_input(a)
      elseif event == nil and a ~= nil then
        running = false
      end

      if running then
        renderer.curr:clear()
        renderer.curr:set_string(
          1, 1, header,
          Color.rgb(230, 230, 255), Color.default(), Style.attrs("bold"),
          cols
        )

        if img_cols >= 12 and img_rows >= 3 then
          renderer.curr:set_string(
            img_x + 1, img_y + 1, label,
            Color.rgb(255, 255, 255), Color.default(), Style.attrs("bold"),
            img_cols - 2
          )
        end

        manager:place(image_id, img_x, img_y, img_cols, img_rows, { z = -1 })
        renderer:flush()
      end
    end
  end, debug.traceback)

  cleanup_images()
  renderer:show_cursor()
  renderer:exit_alt_screen()
  if not loop_ok then
    error(loop_err, 0)
  end
end)

if type(manager.unlink_shm) == "function" then
  pcall(manager.unlink_shm, manager)
end
term:close()
if not ok then
  io.stderr:write("terminal error: " .. tostring(run_err) .. "\n")
  os.exit(1)
end
