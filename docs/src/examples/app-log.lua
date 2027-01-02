--@ size: 70x14
--@ play: 1 "err" 1.4 backspace 0.1 backspace 0.1 backspace 0.3 "db" 1.5
local tui = require("cursed")

local kinds = { { "info", "sky_blue" }, { "warn", "gold" },
  { "error", "tomato" } }
local messages = { "db: query took 12 ms", "http: GET /", "db: reconnected",
  "cache: miss", "mail: cannot send" }
local lines = {}

local filter = tui.textbox({ placeholder = "Filter",
  border = "rounded" })
local view = tui.scroll_area({ border = "rounded", title = " Log " })

local function visible()
  local text = filter:text():lower()
  return tui.tbl.filter(lines, function(line)
    return tui.str.contains(line.text:lower(), text)
  end)
end

local function add()
  local kind = tui.tbl.pick(kinds)
  lines[#lines + 1] = { color = kind[2],
    text = os.date("%H:%M:%S ") .. tui.str.padEnd(kind[1], 7)
      .. tui.tbl.pick(messages) }
end

function tui.load()
  for _ = 1, 30 do add() end
  tui.timer.every(0.5, add)
end

function tui.draw()
  local top, rest = tui.rows(3, "*")
  tui.graphics.draw(filter, top)

  local shown = visible()
  local _, offset = view:offset()
  local _, last = view:max_offset()
  view:set_content_size(nil, #shown)
  if offset == last then view:scroll_to(nil, #shown) end -- follow the end
  tui.graphics.scrollArea(view, rest, function()
    for i, line in ipairs(shown) do
      tui.setColor(line.color)
      tui.print(line.text, 1, i)
    end
  end)
end

tui.run()
