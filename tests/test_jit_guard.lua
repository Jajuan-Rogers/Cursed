-- cursed/core/jit_guard.lua: lifts blacklisting, but not a deliberate jit.off.
local jitu = require("jit.util")
local vmdef = require("jit.vmdef")
local tui = require("cursed")
local Common = require("cursed.widgets.common")
local Guard = require("cursed.core.jit_guard")
local Scratch = require("cursed.core.scratch")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

if not jit.status() then
  print("[PASS] tests/test_jit_guard.lua (skipped: the JIT compiler is off)")
  return true
end

local function header(fn)
  local op = bit.band(jitu.funcbc(fn, 0), 0xFF)
  return (vmdef.bcnames:sub(op * 6 + 1, op * 6 + 6):gsub(" ", ""))
end

local function is_blacklisted(fn) return header(fn) == "IFUNCF" end

local function upvalue(fn, wanted)
  for i = 1, 255 do
    local name, value = debug.getupvalue(fn, i)
    if not name then return nil end
    if name == wanted then return value end
  end
end

local function call_often(fn, ...)
  for _ = 1, 300000 do fn(...) end
end
jit.off(call_often)

-- When LuaJIT gives up on a function by itself depends on its version and on what ran before.
-- A function that gets hot while it is switched off ends up in the same state each time. The
-- guard does not know about this jit.off, because it is not a Guard.off.
local function blacklist(fn, ...)
  jit.flush()
  jit.off(fn)
  call_often(fn, ...)
  check(is_blacklisted(fn), "not blacklisted, but " .. header(fn))
end

local function nothing() end
local function app_function() end
jit.off(app_function)
tui.guard_test = app_function

local protected = upvalue(Scratch.protected_call, "call")
check(type(protected) == "function", "scratch.lua has no `call`")
blacklist(Common.to_int, 1.5)
call_often(protected, nothing)
call_often(app_function)
check(is_blacklisted(protected), "jit.off shows as blacklisted")
check(is_blacklisted(app_function), "jit.off shows as blacklisted in the app")

check(Guard.revive() > 500, "finds the functions of cursed")
check(not is_blacklisted(Common.to_int), "blacklisting is lifted")
check(is_blacklisted(protected), "Guard.off is respected")
check(is_blacklisted(app_function), "functions of the app are left alone")
tui.guard_test = nil

-- The same by drawing frames.
blacklist(Common.to_int, 1.5)
local renderer = tui.Renderer.new(10, 2, function(_, len) return len end)
for _ = 1, 500 do renderer:draw({ cols = 10, rows = 2 }, nothing) end
check(not is_blacklisted(Common.to_int), "the renderer lifts blacklisting")

-- The limits of the REPL need its code to be interpreted.
local repl = tui.repl({})
for _, code in ipairs({ "while true do end", "return (('x'):rep(1000)):rep(1e7)",
  "local s = 'x' while true do s = s .. s end" }) do
  local started = os.clock()
  repl:submit(code)
  Guard.revive()
  repl:submit(code)
  check(os.clock() - started < 20, "REPL limit: " .. code)
end

print("[PASS] tests/test_jit_guard.lua")
return true
