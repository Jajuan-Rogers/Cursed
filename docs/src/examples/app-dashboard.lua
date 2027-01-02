--@ size: 84x22
--@ play: 5
--@ fps: 10
--@ mode: octant
--@ coarse: yes
local tui = require("cursed")

local cpu, memory, requests = {}, {}, {}
local time, disk = 0, 0.62

local load_chart = tui.chart({
  legend = false,
  x = { min = 1, max = 80 },
  y = { min = 0, max = 100 },
  series = {
    { name = "cpu", kind = "area", color = "#ff5ca8", baseline = 0 },
    { name = "memory", color = "#4fe0f0" },
  },
})
local traffic = tui.sparkline({ data = requests, style = "gold" })
local services = tui.table({
  widths = { 2, "*", 7 },
  rows = {
    { { text = "●", style = "light_green" }, "web", "12 ms" },
    { { text = "●", style = "light_green" }, "api", "31 ms" },
    { { text = "●", style = "gold" }, "search", "240 ms" },
    { { text = "●", style = "tomato" }, "mail", "down" },
  },
})
local space = tui.gauge({ gauge_style = "#6d4bd8",
  style = { bg = "#26223c", fg = "white" } })
local log = tui.console({})

local function sample()
  time = time + 1
  local wave = 45 + 25 * math.sin(time / 9) + math.random(-6, 6)
  tui.tbl.append(cpu, { wave })
  tui.tbl.append(memory, { 62 + 8 * math.sin(time / 21) })
  tui.tbl.append(requests, { math.random(20, 90) })
  for _, values in ipairs({ cpu, memory, requests }) do
    if #values > 80 then table.remove(values, 1) end
  end
  load_chart:set("cpu", cpu):set("memory", memory)
  traffic:set_data(tui.tbl.slice(requests, -28))
end

function tui.load()
  for _ = 1, 80 do sample() end
  log:print("10:41:58 mail: connection refused")
  log:print("10:42:00 search: slow answer")
  tui.timer.every(0.1, sample)
  tui.timer.every(1.5, function()
    log:print(os.date("%H:%M:%S"), "web: deployed build",
      math.random(100, 999))
  end)
end

local function panel(rect, title)
  tui.setColor("#565d86")
  tui.setLineStyle("rounded")
  return tui.panel(rect, title)
end

function tui.draw()
  tui.setBackgroundColor("#0e101a")
  local top, bottom = tui.rows("*", 7)
  local main, side = tui.columns(top, "*", 30)
  local states, network, storage = tui.rows(side, 6, "*", 3)
  tui.graphics.draw(load_chart, panel(main, " CPU and memory "))
  tui.graphics.draw(services, panel(states, " Services "))
  tui.graphics.draw(traffic, panel(network, " Requests "))
  space:set_ratio(disk)
  space.label = "62% of 512 GB"
  tui.graphics.draw(space, panel(storage, " Disk "))
  tui.graphics.draw(log, panel(bottom, " Log "))
end

tui.run()
