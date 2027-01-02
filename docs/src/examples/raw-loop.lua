--@ size: 50x8
--@ play: 0.5 a 0.5 b 0.5 f5 1
local raw = require("cursed.raw")

local last = "nothing"

raw.run({}, {
  on_event = function(event, ctx)
    if event.type == "key" then
      last = event.key
      if event.key == "q" then ctx:quit() end
    end
  end,
  draw = function(frame)
    local block = raw.Block.new({ title = "Raw", borders = "all" })
    frame:render_widget(block, frame.area)
    frame.buffer:set_string(3, 3, "last key: " .. last,
      raw.Color.rgb(79, 224, 240))
  end,
})
