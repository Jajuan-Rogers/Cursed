-- Text boxes, pasting, and a see-through layer that slides in from the side.
--   luajit examples/notes.lua
local tui = require("cursed")

local title = tui.textbox({ title = "Title", border = "rounded", placeholder = "Untitled" })
local body = tui.textbox({
  title = "Note",
  border = "rounded",
  multiline = true,
  placeholder = "Write or paste something. Ctrl+A selects all, Ctrl+Z takes back.",
})
local help = tui.layer({ width = 34, height = 9, opacity = 0.92, z = 1 })
local help_open, slide = false, 0
local pasted = 0

function title.activated() tui.gui.setFocus(body) end

function tui.pasted(text) pasted = pasted + #text end

function tui.update(dt)
  local target = help_open and 1 or 0
  slide = slide + (target - slide) * math.min(1, dt * 12)
end

local function draw_help(area)
  tui.clear("#1e293be0")
  tui.setColor("sky_blue")
  tui.rectangle("line", area)
  tui.setColor("white")
  tui.printf("F1      close this\nTab     next text box\nShift   select with the arrows\n"
    .. "Ctrl+C  copy the selection\nCtrl+Z  undo\nEsc     quit", 3, 2, 30, "left")
end

function tui.draw()
  tui.setBackgroundColor("#0f172a")
  local top, middle, bottom = tui.rows(3, "*", 1)
  tui.graphics.draw(title, top)
  tui.graphics.draw(body, middle)
  tui.setColor("gray")
  tui.print(#body:text() .. " bytes. F1 for help, Esc to quit.", bottom.x + 1, bottom.y)

  if slide > 0.01 then
    -- A shadow over everything, then the layer above it.
    tui.setColor(0, 0, 0, 0.5 * slide)
    tui.rectangle("fill", 1, 1, tui.getWidth(), tui.getHeight())
    help:set_position(tui.getWidth() - math.floor(36 * slide), 3)
    tui.graphics.layer(help, draw_help)
  end
end

function tui.keypressed(key)
  if key == "f1" then help_open = not help_open end
  if key == "escape" then tui.event.quit() end
end

tui.run({ ctrl_c_quits = false })
