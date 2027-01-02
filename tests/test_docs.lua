-- The guide, docs/index.html: its examples run, and it has every public function.
package.path = "./?.lua;./?/init.lua;" .. package.path
local tui = require("cursed")

local luajit = arg and arg[-1] or "luajit"
local result = tui.process.run({ luajit, "docs/src/record.lua", "--check" })
assert(result.ok, "examples of the guide fail:\n" .. result.output .. result.errors)

local page = assert(tui.fs.read("docs/index.html"))
local missing = {}
local function expect(name)
  local id = name:lower():gsub("[^%w]+", "-")
  if not page:find('/' .. id .. '"', 1, true) then missing[#missing + 1] = name end
end

for _, module in ipairs({ "graphics", "keyboard", "mouse", "timer", "window", "event", "gui", "str",
  "tbl", "math", "date", "fs", "json", "process" }) do
  for name, value in pairs(tui[module]) do
    if type(value) == "function" and not name:find("^_") then expect("tui." .. module .. "." .. name) end
  end
end
for _, name in ipairs({ "run", "quit", "redraw", "time", "sleep", "class", "list", "table", "tabs",
  "paragraph", "gauge", "sparkline", "barchart", "canvas", "progress", "textbox", "checkbox", "calendar",
  "big_text", "scrollbar", "scroll_area", "tree", "menu", "modal", "layer", "pie", "terminal", "repl",
  "chart", "video", "load", "update", "draw", "keypressed", "keyreleased", "textinput", "pasted",
  "mousepressed", "mousereleased", "mousemoved", "wheelmoved", "resize", "focus" }) do
  expect("tui." .. name)
end
table.sort(missing)
assert(#missing == 0, "not in the guide, run `make docs`: " .. table.concat(missing, ", "))

print("test_docs OK")
