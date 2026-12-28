-- Examples are Layer 1 only: no FFI, shell, path boilerplate or cursed.raw.
local root = ((arg and arg[0]) or ""):match("^(.*)[/\\]tests[/\\][^/\\]+$") or "."

local function word(token)
  return "%f[%w_]" .. token:gsub("%.", "%%.") .. "%f[^%w_]"
end

local FORBIDDEN = {
  "ffi", "Posix", "OutBuf", "os.execute", "io.popen", "find_root", "package.path",
  "cursed.raw", "ctx.dirty",
}

local function violations(source)
  local found = {}
  for i = 1, #FORBIDDEN do
    if source:find(word(FORBIDDEN[i])) then found[#found + 1] = FORBIDDEN[i] end
  end
  if not source:find("require%s*%(?%s*[\"']cursed[\"']") then
    found[#found + 1] = "missing require(\"cursed\")"
  end
  return found
end

-- The rules themselves: each token is caught, and words containing one are not.
for i = 1, #FORBIDDEN do
  local found = violations('local tui = require("cursed")\nx = ' .. FORBIDDEN[i] .. "\n")
  assert(#found == 1 and found[1] == FORBIDDEN[i], "lint misses " .. FORBIDDEN[i])
end
assert(#violations('require("cursed") -- ffmpeg efficient') == 0, "lint false positive")
assert(#violations('require("cursed.init")') == 1, "lint accepts another module")

local quoted = "'" .. (root .. "/examples"):gsub("'", "'\\''") .. "'"
local pipe = assert(io.popen("ls " .. quoted))
local count, failures = 0, {}
for name in pipe:lines() do
  if name:match("%.lua$") then
    count = count + 1
    local path = root .. "/examples/" .. name
    local file = assert(io.open(path, "rb"))
    local source = file:read("*a")
    file:close()
    local chunk, err = loadfile(path)
    if not chunk then failures[#failures + 1] = tostring(err) end
    local found = violations(source)
    if #found > 0 then
      failures[#failures + 1] = name .. ": " .. table.concat(found, ", ")
    end
  end
end
pipe:close()

assert(count > 0, "no examples found under " .. root)
assert(#failures == 0, "example lint failed:\n" .. table.concat(failures, "\n"))
print("[PASS] test_examples_lint.lua (" .. count .. " examples)")
