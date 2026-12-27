-- Unbuffered, so a hung suite can be identified from a CI log.
io.stdout:setvbuf("no")

local function find_root()
  local script = (arg and arg[0]) or "tests/run.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/ffi/posix.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function list_lua_tests()
  local tests = {}
  local pipe = io.popen("ls " .. shell_quote(root .. "/tests") .. " 2>/dev/null")
  if pipe then
    for name in pipe:lines() do
      if name:match("^test_.*%.lua$") then
        tests[#tests + 1] = name
      end
    end
    pipe:close()
  end
  table.sort(tests)
  if #tests == 0 then tests[1] = "test_ffi_abi.lua" end
  return tests
end

local function execute_ok(command)
  local a, b, c = os.execute(command)
  if a == true then return true end
  if type(a) == "number" then
    if a == 0 then return true end
    return false, a
  end
  return false, b or a, c
end

local failures = 0

for _, name in ipairs(list_lua_tests()) do
  local path = root .. "/tests/" .. name
  io.write("[RUN] " .. name .. "\n")
  local ok, err = xpcall(function()
    return dofile(path)
  end, debug.traceback)
  if not ok then
    failures = failures + 1
    io.stderr:write("[FAIL] " .. name .. "\n" .. tostring(err) .. "\n")
  end
end

io.write("[RUN] test_pty_term.py\n")
local python_cmd = "python3 " .. shell_quote(root .. "/tests/test_pty_term.py")
local py_ok, py_err = execute_ok(python_cmd)
if not py_ok then
  failures = failures + 1
  io.stderr:write("[FAIL] test_pty_term.py (exit status " .. tostring(py_err) .. ")\n")
end

if failures > 0 then
  io.stderr:write(string.format("%d test target(s) failed\n", failures))
  os.exit(1)
end

print("All tests passed")
