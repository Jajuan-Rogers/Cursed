--@ cwd: docs/src/assets/demo
--@ size: 64x13
--@ realtime: yes
--@ play: 1.6 "ls" 0.3 enter 1.2 "echo $((6 * 7))" 0.3 enter 1.5
local tui = require("cursed")

local shell = tui.terminal({
  cmd = "/bin/sh",
  env = { PS1 = "$ ", ENV = "" },
  title = " Shell ",
  border = "rounded",
})

function tui.draw() tui.graphics.draw(shell) end

tui.run({ ctrl_c_quits = false })
