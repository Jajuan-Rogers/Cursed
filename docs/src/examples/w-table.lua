--@ size: 60x9
--@ explore: up down click(2,4,58,1) click(2,5,58,1) click(2,6,58,1) click(2,7,58,1) click(2,8,58,1)
local tui = require("cursed")

local processes = tui.table({
  title = " Processes ",
  border = "rounded",
  header = { "PID", "Name", "CPU", "Memory" },
  widths = { 7, "*", 8, 10 },
  rows = {
    { "1", "systemd", "0.0%", "12 MB" },
    { "812", "pipewire", "1.4%", "38 MB" },
    { "1204", "luajit", { text = "97.2%", style = "tomato" }, "9 MB" },
    { "1377", "firefox", "14.8%", "1.2 GB" },
    { "2048", "nvim", "0.3%", "64 MB" },
  },
  selected = 1,
  header_style = { fg = "cyan", attrs = "bold" },
  highlight_style = { bg = "#2d3352" },
})

function tui.draw() tui.graphics.draw(processes) end

tui.run()
