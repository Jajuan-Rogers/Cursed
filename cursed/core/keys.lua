-- Key and mouse button names. Widgets and tui.run({ ... }) use the names of the input
-- parser ("esc", "enter", " ", "left"); tui.keypressed and friends use those of LÖVE.
local Keys = {}

local TO_LOVE = {
  esc = "escape", enter = "return", [" "] = "space", backtab = "tab",
  caps_lock = "capslock", scroll_lock = "scrolllock", num_lock = "numlock",
  print_screen = "printscreen", kp_decimal = "kp.", kp_divide = "kp/",
  kp_multiply = "kp*", kp_subtract = "kp-", kp_add = "kp+", kp_enter = "kpenter",
  kp_equal = "kp=", kp_left = "left", kp_right = "right", kp_up = "up", kp_down = "down",
  kp_pageup = "pageup", kp_pagedown = "pagedown", kp_home = "home", kp_end = "end",
  kp_insert = "insert", kp_delete = "delete",
}
for i = 0, 9 do TO_LOVE["kp_" .. i] = "kp" .. i end
for byte = 65, 90 do TO_LOVE[string.char(byte)] = string.char(byte + 32) end

local FROM_LOVE = { escape = "esc", ["return"] = "enter", kpenter = "enter", space = " " }

local BUTTON_NUMBERS = { left = 1, right = 2, middle = 3 }
local BUTTON_NAMES = { "left", "right", "middle" }

-- Letters are lower case, whether or not Shift is held.
function Keys.to_love(key) return TO_LOVE[key] or key end

function Keys.from_love(key) return FROM_LOVE[key] or key end

function Keys.button_number(button)
  return BUTTON_NUMBERS[button] or tonumber(button:match("^button(%d+)$")) or 0
end

function Keys.button_name(button)
  if type(button) ~= "number" then return button end
  return BUTTON_NAMES[button] or "button" .. button
end

return Keys
