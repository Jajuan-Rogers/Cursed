-- Keeps cursed compiled in processes that run for long.
--
-- After about ten failed attempts to compile a function or loop, LuaJIT blacklists it until
-- the process ends, and nothing that calls it can be compiled anymore either. Failures never
-- expire, and say little about the code: a small helper also fails whenever it gets hot while
-- its caller is still interpreted, because a trace cannot start in a helper and go on in the
-- caller. In an app that keeps opening new screens, such a helper is given up on sooner or
-- later, and everything drawn with it gets ten times slower.
--
-- So every REVIVE_FRAMES frames, all functions of cursed get another chance. What is compiled
-- by then stays compiled. `jit.on` does nothing to functions that were not blacklisted.
--
-- `jit.on` would also undo a deliberate `jit.off`, which the limits of the REPL depend on.
-- So cursed must only switch off its own functions with Guard.off.
local Guard = {}

local REVIVE_FRAMES = 500

local getinfo, getupvalue = debug.getinfo, debug.getupvalue
local jit_on = jit.on

-- Where the modules of cursed are, or nil if they were not loaded from files.
local SOURCE_DIR = getinfo(1, "S").source:match("^(@.*)core[/\\]jit_guard%.lua$")

local off_ranges = {}
local functions, count = nil, 0
local frames = 0

-- jit.off for a function of cursed and, if `recursive`, for the functions defined in it.
function Guard.off(fn, recursive)
  local info = getinfo(fn, "S")
  off_ranges[#off_ranges + 1] = {
    source = info.source,
    first = info.linedefined,
    last = recursive and info.lastlinedefined or info.linedefined,
  }
  functions = nil
  if recursive then jit.off(fn, true) else jit.off(fn) end
end

-- Its own functions stay off as well.
local OWN_SOURCE = getinfo(1, "S").source

local function is_off(info)
  if info.source == OWN_SOURCE then return true end
  for i = 1, #off_ranges do
    local range = off_ranges[i]
    if info.source == range.source and info.linedefined >= range.first
      and info.linedefined <= range.last then
      return true
    end
  end
  return false
end

-- Only functions from the files of cursed: those of the app are none of our business.
local function collect()
  functions, count = {}, 0
  if not SOURCE_DIR then return end
  local seen = {}
  local function visit(value)
    local kind = type(value)
    if (kind ~= "function" and kind ~= "table") or seen[value] then return end
    seen[value] = true
    if kind == "table" then
      for _, item in next, value do visit(item) end
      visit(debug.getmetatable(value))
      return
    end
    local info = getinfo(value, "S")
    if info.source:sub(1, #SOURCE_DIR) ~= SOURCE_DIR then return end
    if not is_off(info) then
      count = count + 1
      functions[count] = value
    end
    for i = 1, 255 do
      local name, upvalue = getupvalue(value, i)
      if not name then break end
      visit(upvalue)
    end
  end
  for name, module in next, package.loaded do
    if type(name) == "string" and name:find("^cursed") then visit(module) end
  end
end

-- Lifts the blacklisting of all functions of cursed.
function Guard.revive()
  if not functions then collect() end
  for i = 1, count do jit_on(functions[i]) end
  return count
end

-- LuaJIT cannot compile calls of jit.on, and need not try.
jit.off(Guard.revive)
jit.off(collect)

-- Finds the functions ahead of time, so that it does not happen during a frame.
function Guard.prepare()
  if not functions then collect() end
end

-- Called once per frame.
function Guard.frame()
  frames = frames + 1
  if frames >= REVIVE_FRAMES then
    frames = 0
    Guard.revive()
  end
end

return Guard
