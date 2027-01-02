--@ size: 50x8
--@ explore: tab shift+tab space
--@ states: 140
local tui = require("cursed")

local all = tui.checkbox("All toppings")
local toppings = { tui.checkbox("Olives"), tui.checkbox("Basil"),
  tui.checkbox("Chili") }

local function update_all()
  local on = #tui.tbl.filter(toppings, function(box)
    return box:is_checked()
  end)
  all:set_checked(on == #toppings)
  all:set_indeterminate(on > 0 and on < #toppings)
end

for _, box in ipairs(toppings) do box.changed = update_all end
function all.changed(self, checked)
  for _, box in ipairs(toppings) do box:set_checked(checked) end
end

function tui.draw()
  tui.graphics.draw(all, 3, 2, 30, 1)
  for i, box in ipairs(toppings) do
    tui.graphics.draw(box, 6, i + 3, 30, 1)
  end
end

tui.run()
