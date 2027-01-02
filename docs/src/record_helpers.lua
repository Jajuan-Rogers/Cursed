-- Runs the examples of docs/src/helpers.lua and writes their results as JSON.
--   luajit docs/src/record_helpers.lua out.json empty_folder      (from the repository root)
local ffi = require("ffi")
pcall(ffi.cdef, "int chdir(const char *path); int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")

local out, folder = assert(arg[1]), assert(arg[2])
local root = io.popen("pwd"):read("*l")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local examples = dofile("docs/src/helpers.lua")
local real_date = os.date
os.date = function(format, time) return real_date("!" .. format, time or 1800009720) end -- 2027-01-15
math.randomseed(4)

ffi.C.setenv("HOME", "/home/ada", 1)
ffi.C.unsetenv("XDG_CONFIG_HOME")
ffi.C.unsetenv("XDG_DATA_HOME")

local tui = require("cursed")
if out:sub(1, 1) ~= "/" then out = root .. "/" .. out end
assert(ffi.C.chdir(folder) == 0, "cannot enter " .. folder)

local environment = setmetatable({ tui = tui }, { __index = _G })
local result = {}
for module_name, functions in pairs(examples) do
  for _, name in ipairs(tui.tbl.keys(tui[module_name])) do
    if name:sub(1, 1) ~= "_" and type(tui[module_name][name]) == "function" and not functions[name] then
      error("docs/src/helpers.lua has no examples for tui." .. module_name .. "." .. name)
    end
  end
  -- In the order of the file where it matters: fs examples build on each other.
  local order = tui.tbl.keys(functions)
  if module_name == "fs" then
    order = tui.tbl.concat({ "list", "walk" }, tui.tbl.filter(order, function(name)
      return not tui.tbl.contains({ "list", "walk", "rename", "remove" }, name)
    end), { "rename", "remove" })
  end
  for _, name in ipairs(order) do
    local shown = {}
    for i, code in ipairs(functions[name]) do
      local chunk = loadstring("return " .. code) or assert(loadstring(code))
      setfenv(chunk, environment)
      local values = { chunk() }
      local count = select("#", unpack(values)) == 0 and 1 or #values
      for k = 1, 9 do if values[k] ~= nil then count = math.max(count, k) end end
      for k = 1, count do
        local value = values[k]
        -- Text with quotes or line breaks is easier to read as it is.
        local printed = count == 1 and type(value) == "string" and value:find('["\n]')
        values[k] = printed and { text = value } or tui.tbl.inspect(value, 10, 90)
      end
      shown[i] = { code = code, result = values }
    end
    result[module_name .. "." .. name] = shown
  end
end
assert(tui.fs.write(out, tui.json.encode(result)))
