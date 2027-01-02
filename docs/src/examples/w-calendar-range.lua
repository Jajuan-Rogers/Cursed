--@ size: 56x11
--@ play: 0.6 right 0.3 right 0.3 down 0.5 enter 0.6 pagedown 0.8 wheel(10,5,1) 0.8
local tui = require("cursed")

local today = tui.date.today()
local due = tui.calendar({
  selected = today,
  min = today, -- nothing in the past
  max = tui.date.add(today, 3, "months"),
  border = "rounded",
})
local status = ""

function due.activated(self, date)
  self:mark(date)
  status = "Marked " .. tui.date.format(date, "%e %B")
end

function tui.draw()
  tui.graphics.draw(due, 1, 1, 22, 10)
  local day = due:selected()
  tui.setColor("white")
  tui.print(tui.date.format(day, "%A, %e %B %Y"), 26, 3)
  tui.setColor("gray")
  tui.print("days from today: " .. tui.date.diff(today, day), 26, 4)
  tui.setColor("gold")
  tui.print(status, 26, 6)
end

tui.run()
