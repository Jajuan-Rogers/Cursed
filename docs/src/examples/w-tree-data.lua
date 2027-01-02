--@ size: 46x10
--@ explore: up down enter left right
local tui = require("cursed")

local opened = "Enter opens a file"
local tree = tui.tree({ nodes = {
  { label = "notes", expanded = true, children = {
    { label = "Today", data = { path = "notes/2027-01-15.md" } },
    { label = "Ideas", data = { path = "notes/ideas.md" } },
  } },
} })

function tree.activated(self)
  local _, node = self:selected()
  opened = "open " .. node.data.path
end

function tui.load() tree:select(1) end

function tui.draw()
  tui.graphics.draw(tree, 2, 2, 40, 5)
  tui.setColor("hot_pink")
  tui.print(opened, 2, 8)
end

tui.run()
