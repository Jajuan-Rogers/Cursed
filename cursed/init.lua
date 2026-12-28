local raw = require("cursed.raw")

local TUI = { raw = raw }

-- Every cursed.raw export stays available here until 1.0.
for name, value in pairs(raw) do TUI[name] = value end

return TUI
