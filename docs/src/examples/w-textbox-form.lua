--@ size: 56x13
--@ play: 0.5 "ada" 0.3 enter 0.5 "lovelace" 0.5 enter 1.2
local tui = require("cursed")

local user = tui.textbox({ title = " User ", border = "rounded" })
local password = tui.textbox({ title = " Password ", border = "rounded",
  password = true, max_length = 20 })
local status = ""

function user.activated() tui.gui.setFocus(password) end

function password.activated()
  if user:text() == "" then
    status = "Please enter a user name"
    tui.gui.setFocus(user)
  else
    status = "Welcome, " .. user:text()
  end
end

function tui.draw()
  tui.graphics.draw(user, 8, 2, 40, 3)
  tui.graphics.draw(password, 8, 6, 40, 3)
  tui.setColor("hot_pink")
  tui.printf(status, 8, 11, 40, "center")
end

tui.run()
