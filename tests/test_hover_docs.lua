-- Every public function must have hover docs: a description and types, in cursed/types or
-- next to the code. This reads the annotations the way LuaLS does, without needing it.
package.path = "./?.lua;./?/init.lua;" .. package.path
local tui = require("cursed")

-- class name -> { parents, members = { name -> { doc, text, params, source } } }
local classes = {}

local function class_of(name)
  classes[name] = classes[name] or { parents = {}, members = {} }
  return classes[name]
end

local function add_member(class, name, member)
  local old = class.members[name]
  if old == nil or (not old.doc and member.doc) then class.members[name] = member end
end

local function read_file(path)
  local variables, doc, annotations, current, pending = {}, false, {}, nil, nil
  local number = 0
  for line in io.lines(path) do
    number = number + 1
    local where = path .. ":" .. number
    local comment = line:match("^%s*%-%-%-(.*)$")
    if comment then
      local class, rest = comment:match("^@class%s+([%w_.]+)%s*:?%s*(.*)$")
      if not class then
        class, rest = comment:match("^@class%s+%(exact%)%s+([%w_.]+)%s*:?%s*(.*)$")
      end
      local field, field_type = comment:match("^@field%s+([%w_]+)%??%s+(.*)$")
      if class then
        current, pending = class_of(class), class
        for parent in rest:gmatch("[%w_.]+") do table.insert(current.parents, parent) end
        doc, annotations = false, {}
      elseif field and current then
        local is_function = field_type:find("^fun%(") ~= nil
        add_member(current, field, { source = where, field = true, is_function = is_function,
          type = field_type:match("^[%w_.]+"),
          doc = doc or (not is_function and field_type:find("%s%S") ~= nil) })
        doc = false
      elseif comment:find("^@") then
        annotations[#annotations + 1] = comment
      elseif comment:find("%S") then
        doc = true
      end
    else
      local variable = line:match("^local ([%w_]+) = {") or line:match("^local ([%w_]+)%s*=")
      if variable and pending then variables[variable] = pending end
      local owner, name, args = line:match("^function ([%w_]+)[.:]([%w_]+)%((.-)%)")
      if not owner then
        owner, name, args = line:match("^%s+function ([%w_]+)[.:]([%w_]+)%((.-)%)")
      end
      if owner and variables[owner] then
        local params, is_method = {}, line:find(owner .. ":" .. name, 1, true) ~= nil
        for param in args:gmatch("[^,%s]+") do params[#params + 1] = param end
        local untyped
        for i = 1, #params do
          local found = params[i]:sub(1, 1) == "_"
          for j = 1, #annotations do
            if annotations[j]:find("^@param%s+" .. params[i]:gsub("%.", "%%.") .. "%??%s") then
              found = true
            end
          end
          if not found then untyped = params[i] end
        end
        add_member(class_of(variables[owner]), name, { source = where, doc = doc,
          untyped = untyped, count = #params + (is_method and 1 or 0), is_function = true })
      end
      current, pending, doc, annotations = nil, nil, false, {}
    end
  end
end

local function find_member(class, name, seen)
  seen = seen or {}
  if class == nil or seen[class] then return nil end
  seen[class] = true
  local found = class.members[name]
  for i = 1, #class.parents do
    if found and found.doc then return found end
    found = find_member(classes[class.parents[i]], name, seen) or found
  end
  return found
end

local pipe = assert(io.popen("ls cursed/types/*.lua cursed/*.lua cursed/core/*.lua cursed/lib/*.lua"))
for path in pipe:lines() do read_file(path) end
pipe:close()

local missing, checked = {}, 0

local function check_function(label, class, name)
  checked = checked + 1
  local member = find_member(class, name)
  if member == nil then
    missing[#missing + 1] = label .. " has no annotation"
  elseif not member.doc then
    missing[#missing + 1] = label .. " has no description (" .. member.source .. ")"
  elseif member.untyped then
    missing[#missing + 1] = label .. ": " .. member.untyped .. " has no type (" .. member.source .. ")"
  end
end

-- All public functions of an object, with those of its metatables.
local function each_function(object, visit)
  local seen = {}
  while type(object) == "table" do
    for name, value in pairs(object) do
      if type(name) == "string" and type(value) == "function" and name:sub(1, 1) ~= "_"
        and not seen[name] then
        seen[name] = true
        visit(name, value)
      end
    end
    local mt = getmetatable(object)
    object = mt and mt.__index
  end
end

local CURSED = class_of("Cursed")
local MODULES = {
  graphics = "Cursed.Graphics", keyboard = "Cursed.Keyboard", mouse = "Cursed.Mouse",
  timer = "Cursed.Timer", window = "Cursed.Window", event = "Cursed.EventModule",
  gui = "Cursed.GuiModule", str = "Cursed.StrModule", tbl = "Cursed.TblModule",
  math = "Cursed.MathModule", date = "Cursed.DateModule", fs = "Cursed.FsModule",
  json = "Cursed.JsonModule", process = "Cursed.ProcessModule",
}
for module_name, class_name in pairs(MODULES) do
  assert(classes[class_name], "no class " .. class_name)
  each_function(tui[module_name], function(name)
    check_function("tui." .. module_name .. "." .. name, classes[class_name], name)
  end)
end

-- tui.print is tui.graphics.print, which LuaLS follows.
local graphics_of = {}
for name, value in pairs(tui.graphics) do graphics_of[value] = name end
each_function(tui, function(name, value)
  if graphics_of[value] then
    check_function("tui." .. name, classes["Cursed.Graphics"], graphics_of[value])
  else
    check_function("tui." .. name, CURSED, name)
  end
end)

for _, name in ipairs({ "load", "update", "draw", "keypressed", "keyreleased", "textinput", "pasted",
  "mousepressed", "mousereleased", "mousemoved", "wheelmoved", "resize", "focus" }) do
  check_function("callback tui." .. name, CURSED, name)
end

-- tui.Buffer and so on.
for export, value in pairs(tui.raw) do
  if type(value) == "table" then
    local field = find_member(CURSED, export)
    local class = field and field.type and classes[field.type]
    if not class then
      missing[#missing + 1] = "tui." .. export .. " has no class"
    else
      each_function(value, function(name) check_function("tui." .. export .. "." .. name, class, name) end)
    end
  end
end

-- Only exist on macOS, but are missed anywhere.
for _, name in ipairs({ "kqueue", "kevent", "new_kqueue_backend", "create_kqueue_backend",
  "set_backend_ops" }) do
  check_function("tui.Posix." .. name, classes["Cursed.Raw.Posix"], name)
end

local WIDGETS = {
  { "List", tui.list({}) }, { "Table", tui.table({}) }, { "Tabs", tui.tabs({}) },
  { "Paragraph", tui.paragraph("") }, { "Gauge", tui.gauge(0) }, { "Chart", tui.chart({}) },
  { "Sparkline", tui.sparkline({}) }, { "BarChart", tui.barchart({}) },
  { "Canvas", tui.canvas(function() end) }, { "Progress", tui.progress({}) },
  { "LogPane", tui.console({}) }, { "Checkbox", tui.checkbox("") },
  { "BigText", tui.big_text("") }, { "Scrollbar", tui.scrollbar({}) },
  { "ScrollArea", tui.scroll_area({}) }, { "Tree", tui.tree({}) }, { "Menu", tui.menu({}) },
  { "Modal", tui.modal({}) }, { "Layer", tui.layer({}) },
  { "Calendar", tui.calendar({}) }, { "Textbox", tui.textbox({}) }, { "Pie", tui.pie({}) }, { "Repl", tui.repl({}) },
  { "Terminal", tui.terminal({ auto_start = false }) },
}
for i = 1, #WIDGETS do
  local name, widget = WIDGETS[i][1], WIDGETS[i][2]
  each_function(widget, function(method)
    -- Only the classes are called for a new object.
    if method ~= "new" then check_function(name .. ":" .. method, classes["Cursed." .. name], method) end
  end)
end

-- g of draw(g).
local context = require("cursed.core.draw_context").new()
each_function(context.g, function(name) check_function("g." .. name, classes["Cursed.DrawContext"], name) end)

table.sort(missing)
if #missing > 0 then
  error(#missing .. " public functions without hover docs:\n  " .. table.concat(missing, "\n  "), 0)
end
assert(checked > 800, "only " .. checked .. " functions were checked")
print("[PASS] test_hover_docs.lua (" .. checked .. " functions)")
