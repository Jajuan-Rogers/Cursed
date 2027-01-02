--@ size: 70x12
--@ explore: up down
--@ realtime: yes
local tui = require("cursed")

local commits = tui.table({ title = " Commits ", border = "rounded",
  header = { "Hash", "Subject" }, widths = { 9, "*" }, selected = 1,
  header_style = "gold", highlight_style = { bg = "#31395c" } })
local problem

function tui.load()
  local git = tui.process.run({ "git", "log", "-9", "--no-merges",
    "--format=%h%x09%s" })
  if git.ok then
    commits:set_rows(tui.tbl.map(tui.str.lines(git.output),
      function(line) return tui.str.split(line, "\t", 2) end))
  else
    problem = git.errors
  end
end

function tui.keypressed(key)
  if key == "escape" then tui.event.quit() end
end

function tui.draw()
  if problem then return tui.print({ "red", problem }, 2, 2) end
  tui.graphics.draw(commits)
end

tui.run()
