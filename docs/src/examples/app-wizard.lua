--@ size: 60x12
--@ play: 0.5 down 0.4 enter 0.7 "pong" 0.4 enter 0.7 space 0.5 enter 1.2
local tui = require("cursed")

local answers, step = {}, 1
local kind = tui.list({ items = { "Game", "Tool", "Dashboard" }, selected = 1,
  highlight_symbol = "❯ ", highlight_style = "hot_pink" })
local name = tui.textbox({ placeholder = "my-app" })
local git = tui.checkbox({ label = "Create a git repository" })

local steps = {
  { title = "What do you want to make?", widget = kind },
  { title = "What is it called?", widget = name },
  { title = "Anything else? Enter finishes.", widget = git },
}

local function next_step() step = step + 1 end

function kind.activated(self, row)
  answers.kind = self.items[row]
  next_step()
end
function name.activated(self)
  answers.name = self:text()
  next_step()
end
function git.changed(_, checked) answers.git = checked end

-- A checkbox uses Enter as well, so this looks at it first.
local toggle = git.handle_key
function git:handle_key(key, mods)
  if key == "enter" then next_step() return true end
  return toggle(self, key, mods)
end

function tui.draw()
  for i = 1, #steps do
    tui.setColor(i < step and "light_green" or i == step and "hot_pink"
      or "#3a4060")
    tui.rectangle("fill", i * 8 - 5, 2, 7, 1)
  end
  tui.setColor("white")
  local current = steps[step]
  if current then
    tui.setStyle("bold")
    tui.print(current.title, 3, 4)
    tui.graphics.draw(current.widget, 3, 6, 40, 4)
  else
    tui.print(tui.tbl.inspect(answers), 3, 4)
  end
end

tui.run()
