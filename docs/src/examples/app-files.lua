--@ cwd: docs/src/assets/demo
--@ size: 76x16
--@ explore: up down enter backspace
--@ states: 70
local tui = require("cursed")
local fs, str = tui.fs, tui.str

local root = fs.absolute(".")       -- it does not go further up
local folder = root
local list = tui.list({ highlight_style = { bg = "#31395c" } })
local preview = tui.paragraph({ style = "light_gray" })

local function show_preview()
  local _, item = list:selected()
  local path = item and fs.join(folder, item.text)
  if not path or fs.isDirectory(path) then
    preview:set_text("")
  else
    preview:set_text(fs.read(path) or "Cannot read this file.")
  end
end

local function open(path)
  local folders, files = fs.list(path)
  if not folders then return end -- no permission
  folder = path
  list:set_items(tui.tbl.concat(
    tui.tbl.map(folders, function(name)
      return { text = name, style = "sky_blue" }
    end),
    tui.tbl.map(files, function(name) return { text = name } end)
  )):select(1)
  show_preview()
end

list.changed = show_preview

function list.activated(self, row)
  local path = fs.join(folder, self.items[row].text)
  if fs.isDirectory(path) then open(path) end
end

function tui.keypressed(key)
  if key == "backspace" and folder ~= root then open(fs.dirname(folder)) end
  if key == "escape" then tui.event.quit() end
end

function tui.load() open(folder) end

function tui.draw()
  local body, footer = tui.rows("*", 1)
  local left, right = tui.columns(body, 26, "*")
  tui.setColor("#6a72a0")
  tui.setLineStyle("rounded")
  tui.graphics.draw(list, tui.panel(left, " " .. fs.basename(folder) .. " "))
  tui.graphics.draw(preview, tui.panel(right, " Preview "))
  tui.setColor("gray")
  tui.print("Enter: open   Backspace: up   Esc: quit", 2, footer.y)
end

tui.run()
