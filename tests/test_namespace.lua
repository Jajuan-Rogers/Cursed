local function find_root()
  local script = (arg and arg[0]) or "tests/test_namespace.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/init.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

require("ffi")
require("bit")

local names = {}
local pipe = assert(io.popen("cd '" .. root:gsub("'", "'\\''")
  .. "' && find cursed -name '*.lua'"))
for path in pipe:lines() do
  names[#names + 1] = path:gsub("%.lua$", ""):gsub("/", ".")
end
pipe:close()
check(#names > 30, "module discovery failed")

-- A fallback on a path the run below misses would still be shadowable.
for _, name in ipairs(names) do
  local f = assert(io.open(root .. "/" .. name:gsub("%.", "/") .. ".lua", "r"))
  local source = f:read("*a")
  f:close()
  -- Examples in comments require("cursed"). Code may not.
  source = ("\n" .. source):gsub("\n%s*%-%-[^%[][^\n]*", "\n")
  for _, pattern in ipairs({
    "require%s*%(?%s*[\"']([^\"']+)[\"']",
    "require%s*,%s*[\"']([^\"']+)[\"']",
    "package%.loaded%s*%[%s*[\"']([^\"']+)[\"']",
  }) do
    for target in source:gmatch(pattern) do
      check(target == "ffi" or target == "bit" or target:find("^cursed%."),
        name .. " refers to the generic module " .. target)
    end
  end
  check(not source:find("loadfile", 1, true) and not source:find("dofile", 1, true),
    name .. " bypasses require")
end

-- Load everything from scratch in a host that already owns the generic names.
local saved = {}
for name, mod in pairs(package.loaded) do saved[name] = mod end

local function restore()
  for name in pairs(package.loaded) do
    if saved[name] == nil then package.loaded[name] = nil end
  end
  for name, mod in pairs(saved) do package.loaded[name] = mod end
end

local ok, err = xpcall(function()
  local poison = {}
  local function trap()
    error("cursed used a host application module", 2)
  end
  setmetatable(poison, { __index = trap, __newindex = trap, __call = trap })

  for _, name in ipairs(names) do
    package.loaded[name] = nil
    local relative = name:gsub("^cursed%.", "")
    if relative ~= "ffi" then
      package.loaded[relative] = poison
      package.loaded["src." .. relative] = poison
      package.loaded[relative:match("[^.]+$")] = poison
    end
  end
  package.loaded["cursed"] = nil
  check(rawequal(package.loaded["buffer"], poison), "buffer must be poisoned")
  check(rawequal(package.loaded["core.buffer"], poison), "core.buffer must be poisoned")

  local before = {}
  for name in pairs(package.loaded) do before[name] = true end

  local tui = require("cursed")
  for _, name in ipairs(names) do
    if name ~= "cursed.init" and not name:find("platform_", 1, true) then require(name) end
  end

  check(tui.Buffer == require("cursed.core.buffer"), "Buffer must come from cursed.core")
  local raw = require("cursed.raw")
  check(tui.raw == raw, "tui.raw must be cursed.raw")
  for name, value in pairs(raw) do
    -- tui.run dispatches between Layer 1 and cursed.raw.run.
    check(name == "run" or tui[name] == value, "missing alias for cursed.raw." .. name)
  end
  check(tui.run == require("cursed.session").dispatch, "tui.run must be the dispatcher")
  local buffer = tui.Buffer.new(4, 1)
  buffer:set_string(1, 1, "ok")

  local renderer = tui.Renderer.new({ width = 4, height = 1, write_fn = function(_, n) return n end })
  check(getmetatable(renderer.curr) == getmetatable(buffer),
    "the renderer must use cursed.core.buffer")

  -- Lazily resolved modules.
  local image, image_err = tui.Image.from_file("/nonexistent/cursed.png", nil, {})
  check(image == nil and type(image_err) == "string", "Image.from_file must fail cleanly")

  for name in pairs(package.loaded) do
    check(before[name] or name == "cursed" or name:find("^cursed%."),
      "cursed leaked a module outside its namespace: " .. name)
  end
end, debug.traceback)

restore()
if not ok then error(err, 0) end

print("[PASS] test_namespace.lua")
return true
