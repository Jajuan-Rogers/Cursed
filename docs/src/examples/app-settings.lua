--@ size: 60x14
--@ play: 0.5 "Ada" 0.4 tab 0.3 right 0.3 right 0.4 tab 0.3 space 0.4 ctrl+s 2
local tui = require("cursed")

local path = tui.fs.join(tui.fs.configDirectory("myapp"), "settings.json")
local defaults = { name = "", theme = 1, sound = true }
local settings = tui.tbl.merge(defaults,
  tui.json.decode(tui.fs.read(path) or "{}"))
local status = ""

local name = tui.textbox({ title = " Name ", border = "rounded",
  text = settings.name })
local theme = tui.tabs({ titles = { "Dark", "Light", "Plum" },
  selected = settings.theme, padding = 1, divider = "" })
local sound = tui.checkbox({ label = "Play sounds",
  checked = settings.sound })

local function save()
  settings = { name = name:text(), theme = theme.selected,
    sound = sound:is_checked() }
  local ok, err = tui.fs.write(path, tui.json.encode(settings, true))
  status = ok and "Saved to settings.json" or err
  tui.timer.after(3, function() status = "" end)
end

function tui.keypressed(key, mods)
  if key == "s" and mods.ctrl then save() end
  if key == "escape" then tui.event.quit() end
end

function tui.draw()
  tui.graphics.draw(name, 3, 2, 40, 3)
  tui.setColor("gray")
  tui.print("Theme", 4, 6)
  tui.graphics.draw(theme, 12, 6, 30, 1)
  tui.graphics.draw(sound, 4, 8, 30, 1)
  tui.setColor("gray")
  tui.print("Tab: next   Ctrl+S: save   Esc: quit", 3, 13)
  tui.setColor("light_green")
  tui.print(status, 3, 11)
end

tui.run()
