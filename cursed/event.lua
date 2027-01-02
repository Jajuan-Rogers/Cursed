local Session = require("cursed.session")

---Control over the main loop.
---@class Cursed.EventModule
local Event = {}

---Ends the app after the current callback. `tui.quit` is asked first, if you defined it.
---
---```lua
---function tui.keypressed(key)
---  if key == "escape" then tui.event.quit() end
---end
---```
---@param exit_code? integer From `0` to `255`. Default `0`.
function Event.quit(exit_code) return Session.quit(exit_code) end

---Asks for another frame. Only needed with `tui.run({ auto_redraw = false })`, where the
---screen is otherwise only drawn after input.
function Event.redraw() return Session.redraw() end

return Event
