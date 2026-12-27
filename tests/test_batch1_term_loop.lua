local function find_root()
  local script = (arg and arg[0]) or "tests/test_batch1_term_loop.lua"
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

do
  local ext = jit.os == "OSX" and ".dylib" or ".so"
  local f = io.open(root .. "/libmedia_shim" .. ext, "rb")
  if f then
    f:close()
  else
    os.execute("make -C " .. shell_quote(root) .. " shim >/dev/null 2>&1")
  end
end

local ffi = require("ffi")
local bit = require("bit")
local posix = require("cursed.ffi.posix")
local osx = require("cursed.ffi.platform_osx")
local Terminal = require("cursed.ffi.terminal")
local Renderer = require("cursed.core.renderer")
local Capabilities = require("cursed.core.capabilities")
local tui = require("cursed")

local C = ffi.C
local IS_OSX = ffi.os == "OSX"
local SIGHUP, SIGINT, SIGQUIT, SIGKILL, SIGTERM = 1, 2, 3, 9, 15

for _, decl in ipairs({
  "int fork(void);",
  "int setsid(void);",
  "int dup2(int oldfd, int newfd);",
  "int execvp(const char *file, char *const argv[]);",
  "void _exit(int status);",
  "int waitpid(int pid, int *status, int options);",
  "int kill(int pid, int sig);",
  "int open(const char *path, int oflag, ...);",
  "int posix_openpt(int oflag);",
  "int grantpt(int fd);",
  "int unlockpt(int fd);",
  "char *ptsname(int fd);",
}) do
  local ok, err = pcall(ffi.cdef, decl)
  if not ok and not tostring(err):match("redefine") then error(err, 0) end
end

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function now() return assert(posix.monotonic_sec()) end
local function sleep_ms(ms) C.poll(nil, 0, ms) end

local function escaped(s)
  return (s:gsub("[%c\127-\255]", function(c)
    return string.format("\\x%02x", c:byte())
  end))
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return "" end
  local text = f:read("*a")
  f:close()
  return text
end

local function interpreter()
  local index, value = 0, "luajit"
  while arg and arg[index - 1] do
    index = index - 1
    value = arg[index]
  end
  return value
end

-- PTY harness -----------------------------------------------------------------
--
-- Children are session leaders on their PTY. When one exits, Darwin waits for
-- the terminal's output to drain (not even SIGKILL interrupts that) and then
-- revokes the slave. So nothing may wait for an exit while output is unread and
-- the master is open, and termios is read through the master, which reports the
-- same settings and survives the revoke.

local function open_pty(rows, cols)
  local master = C.posix_openpt(bit.bor(posix.O_RDWR, IS_OSX and 0x20000 or 0x100))
  check(master >= 0, "posix_openpt failed")
  check(C.grantpt(master) == 0 and C.unlockpt(master) == 0, "grantpt/unlockpt failed")
  assert(posix.fcntl(master, 2, 1)) -- F_SETFD, FD_CLOEXEC
  local name = ffi.string(C.ptsname(master))
  local slave = C.open(name, ffi.cast("int", bit.bor(posix.O_RDWR, IS_OSX and 0x20000 or 0x100)))
  check(slave >= 0, "open slave failed")
  local ws = ffi.new("struct winsize[1]")
  ws[0].ws_row, ws[0].ws_col = rows, cols
  assert(posix.ioctl(slave, posix.TIOCSWINSZ, ws))
  return master, slave
end

local function termios_bytes(fd)
  local t = ffi.new("struct termios[1]")
  assert(posix.tcgetattr(fd, t))
  return ffi.string(t, ffi.sizeof(t))
end

local Child = {}
Child.__index = Child
local children = {}

-- The child gets RESULT(line), which appends a line to a file the parent reads.
local CHILD_PRELUDE = [[
local root, result_path = %q, %q
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
function RESULT(...)
  local f = assert(io.open(result_path, "a"))
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  f:write(table.concat(parts, " "), "\n")
  f:close()
end
]]

local function spawn(code, rows, cols)
  local base = os.tmpname()
  local script, result, log = base .. ".lua", base .. ".result", base .. ".log"
  local f = assert(io.open(script, "wb"))
  f:write(CHILD_PRELUDE:format(root, result), code)
  f:close()

  local master, slave = open_pty(rows or 24, cols or 80)
  local before = termios_bytes(master)
  local exe = interpreter()
  local argv = ffi.new("const char *[3]", { exe, script, nil })
  local argv_ptr = ffi.cast("char *const *", argv)
  local log_fd = C.open("/dev/null", ffi.cast("int", posix.O_RDWR))
  local ctty = ffi.cast("unsigned long", IS_OSX and 0x20007461 or 0x540E)

  local pid = C.fork()
  if pid == 0 then
    C.setsid()
    C.ioctl(slave, ctty, ffi.cast("int", 0))
    C.dup2(slave, 0)
    C.dup2(slave, 1)
    C.dup2(log_fd, 2)
    C.execvp(exe, argv_ptr)
    C._exit(127)
  end
  check(pid > 0, "fork failed")
  posix.close(log_fd)
  local child = setmetatable({
    pid = pid, master = master, slave = slave, before = before, out = {},
    paths = { base, script, result, log }, result_path = result,
    status = nil, buf = ffi.new("uint8_t[65536]"), pfd = ffi.new("struct pollfd[1]"),
  }, Child)
  children[#children + 1] = child
  return child
end

function Child:pump(ms)
  local deadline = now() + ms / 1000
  repeat
    local left = math.max(0, math.ceil((deadline - now()) * 1000))
    self.pfd[0].fd, self.pfd[0].events, self.pfd[0].revents = self.master, posix.POLLIN, 0
    local ready = posix.poll(self.pfd, 1, left)
    if ready and ready > 0 then
      local n = posix.read(self.master, self.buf, 65536)
      if n and n > 0 then
        self.out[#self.out + 1] = ffi.string(self.buf, n)
      else
        sleep_ms(1)
      end
    end
  until now() >= deadline
end

function Child:output() return table.concat(self.out) end
function Child:result() return read_file(self.result_path) end

-- With drain == false the PTY stays unread.
function Child:wait_for(what, predicate, ms, drain)
  local deadline = now() + (ms or 5000) / 1000
  while not predicate() do
    check(now() < deadline, "timed out waiting for " .. what
      .. "; result=" .. escaped(self:result()) .. " tail=" .. escaped(self:output():sub(-200)))
    if drain == false then sleep_ms(5) else self:pump(5) end
  end
end

function Child:wait_result(needle, ms)
  self:wait_for("result " .. needle, function()
    return self:result():find(needle, 1, true) ~= nil
  end, ms)
end

function Child:send(bytes)
  assert(posix.write(self.master, ffi.cast("const uint8_t *", bytes), #bytes))
end

function Child:kill(sig) check(C.kill(self.pid, sig) == 0, "kill failed") end

function Child:reap()
  if self.status then return true end
  local status = ffi.new("int[1]")
  local pid = C.waitpid(self.pid, status, 1) -- WNOHANG
  if pid == self.pid then self.status = status[0] end
  return self.status ~= nil
end

-- Returns seconds until exit. With drain == false the PTY stays unread.
function Child:wait_exit(ms, drain)
  local start = now()
  while not self:reap() do
    check(now() - start < ms / 1000, "child still running after " .. ms .. " ms")
    if drain == false or self.master == nil then sleep_ms(5) else self:pump(5) end
  end
  local elapsed = now() - start
  if drain ~= false and self.master then self:pump(20) end
  return elapsed
end

function Child:exit_code() return bit.band(bit.rshift(self.status, 8), 0xFF) end
function Child:term_signal() return bit.band(self.status, 0x7F) end

function Child:close()
  if self.closed then return end
  self.closed = true
  local running = not self:reap()
  if running then C.kill(self.pid, SIGKILL) end
  -- Closing the master discards unread output, which lets the child exit.
  if self.master then posix.close(self.master) end
  posix.close(self.slave)
  local deadline = now() + 5
  while running and now() < deadline do
    running = not self:reap()
    if running then sleep_ms(5) end
  end
  for i = 1, #self.paths do os.remove(self.paths[i]) end
  check(not running, "child " .. self.pid .. " survived SIGKILL")
end

-- An app that logs keys, counts poll_events calls and reports how run() ended.
local APP = [[
local tui = require("cursed")
local term = assert(tui.Terminal.new(0, 1))
polls, draws = 0, 0
local poll_events = term.poll_events
term.poll_events = function(self, ms)
  polls = polls + 1
  return poll_events(self, ms)
end
local app = {
  setup = function(ctx) if SETUP then SETUP(ctx, tui) end end,
  on_event = function(e, ctx)
    RESULT("key", e.key, e.event_type)
    if e.key == "q" then ctx:quit() end
    if ON_KEY then ON_KEY(e, ctx) end
  end,
  draw = function(frame, ctx)
    draws = draws + 1
    if DRAW then DRAW(frame, ctx) end
    if draws == 1 then RESULT("drawn") end
  end,
  cleanup = function() RESULT("cleanup polls", polls, "draws", draws) end,
  on_tick = ON_TICK,
}
local opts = { terminal = term, detect_capabilities = false, blitter = "halfblock" }
for k, v in pairs(OPTS or {}) do opts[k] = v end
local ok, reason, sig = tui.run(opts, app)
RESULT("end", ok, reason, sig)
]]

-- In-process run with a scripted terminal; returns everything it wrote.
local function run_captured(opts)
  local out = {}
  local function write_fn(ptr, len)
    out[#out + 1] = ffi.string(ptr, len)
    return len
  end
  local term = {
    get_size = function() return 4, 20, 160, 64 end,
    write_all = function(_, ptr, len) return write_fn(ptr, len) end,
    poll_events = function() return "signal", SIGTERM end,
    close = function() return true end,
  }
  tui.run({
    terminal = term,
    write_fn = write_fn,
    detect_capabilities = false,
    caps = { kgp = false, kitty_keyboard = true, truecolor = true, blitter = "halfblock" },
    alt_screen = opts.alt_screen,
  }, {
    draw = function(frame)
      frame.buffer:set_string(1, 1, "x", tui.Color.rgb(255, 0, 0), 0, 1)
    end,
  })
  return table.concat(out)
end

local function count(text, needle)
  local n, pos = 0, 1
  while true do
    local s, e = text:find(needle, pos, true)
    if not s then return n end
    n, pos = n + 1, e + 1
  end
end

-- Tests -----------------------------------------------------------------------

local tests = {}

tests["F-05 SIG_DFL is saved and restored"] = function()
  local restored = {}
  local backend = assert(osx.KqueueBackend.new(0, {
    kqueue = function() return 91 end,
    kevent = function() return 0 end,
    close = function() return 0 end,
    ignore_signal = function() return ffi.cast("void *", 0) end,
    restore_signal = function(sig, handler)
      restored[#restored + 1] = { sig = sig, handler = handler }
    end,
  }))
  backend:close()
  check(#restored == 5, "expected 5 restored handlers, got " .. #restored)
  for i = 1, #restored do
    check(type(restored[i].handler) == "cdata" and restored[i].handler == nil,
      "handler should be a NULL pointer (SIG_DFL)")
  end

  if IS_OSX then
    local SIG_DFL = ffi.cast("void *", 0)
    local original = C.signal(SIGTERM, SIG_DFL)
    local term = assert(Terminal.new(0, 1))
    term:close()
    local after = C.signal(SIGTERM, original)
    check(after == SIG_DFL, "SIGTERM should be back at SIG_DFL after close")
  end
end

tests["F-04/F-28 alternate screen byte order"] = function()
  local out = run_captured({ alt_screen = true })
  local enter = out:find("\27[?1049h", 1, true)
  local push = out:find("\27[>3u", 1, true)
  local pop = out:find("\27[<u", 1, true)
  local reset = out:find("\27[0m", 1, true)
  local leave = out:find("\27[?1049l", 1, true)
  check(enter and push and pop and reset and leave, "missing sequence: " .. escaped(out))
  check(enter < push and push < pop and pop < leave and reset < leave,
    "wrong order: " .. escaped(out))
  check(count(out, "\27[>3u") == 1 and count(out, "\27[<u") == 1
    and count(out, "\27[?1049l") == 1, "sequences must appear once")
end

tests["F-04/F-28 main screen only"] = function()
  local out = run_captured({ alt_screen = false })
  local push = out:find("\27[>3u", 1, true)
  local pop = out:find("\27[<u", 1, true)
  check(push and pop and push < pop, "push/pop on the main screen: " .. escaped(out))
  check(out:find("\27[0m", 1, true) ~= nil, "SGR reset missing")
  check(count(out, "\27[?1049") == 0, "alternate screen must not be touched")
end

tests["F-04 direct Renderer moves the mode between screens"] = function()
  local out = {}
  local renderer = Renderer.new({
    width = 4, height = 1, caps = { kitty_keyboard = true, blitter = "halfblock" },
    write_fn = function(ptr, len) out[#out + 1] = ffi.string(ptr, len); return len end,
  })
  renderer:enter_alt_screen()
  check(table.concat(out) == "\27[>3u\27[<u\27[?1049h\27[>3u", "enter: " .. escaped(table.concat(out)))
  renderer:exit_alt_screen()
  out = {}
  renderer:teardown()
  check(count(table.concat(out), "\27[?1049l") == 0, "teardown after exit must not leave again")
end

tests["F-21 teardown recovers from a cut-off write"] = function()
  local out, fail = {}, false
  local renderer = Renderer.new(4, 1, function(ptr, len)
    if fail then return nil, "interrupted by signal" end
    out[#out + 1] = ffi.string(ptr, len)
    return len
  end)
  fail = true
  check(renderer:flush() == nil, "flush should report the failed write")
  fail = false
  renderer:teardown()
  local text = table.concat(out)
  check(text:sub(1, 10) == "\27\\\27[?2026l", "teardown prefix: " .. escaped(text))
end

tests["F-21 a stalled cleanup write does not hide the signal"] = function()
  local function run(cleanup)
    local stalled = false
    local term = {
      get_size = function() return 4, 20, 160, 64 end,
      write_all = function(_, _, len)
        if stalled then return nil, "output stalled" end
        return len
      end,
      poll_events = function() stalled = true; return "signal", SIGTERM end,
      close = function() return true end,
    }
    return tui.run({ terminal = term, detect_capabilities = false, blitter = "halfblock" },
      { draw = function() end, cleanup = cleanup })
  end
  local ok, reason, sig = run()
  check(ok == false and reason == "signal" and sig == SIGTERM,
    "run result: " .. tostring(ok) .. " " .. tostring(reason) .. " " .. tostring(sig))
  ok, reason = run(function() error("app cleanup failed", 0) end)
  check(ok == nil and reason == "app cleanup failed",
    "an application cleanup error is still reported: " .. tostring(reason))
end

tests["F-09 raw bytes are input events"] = function()
  local master, slave = open_pty(24, 80)
  local term = assert(Terminal.new(slave, slave))
  assert(term:enter_raw_mode())
  for _, word in ipairs({ "signal", "resize", "input" }) do
    assert(posix.write(master, ffi.cast("const uint8_t *", word), #word))
    local kind, bytes = term:poll_events(1000)
    check(kind == "input" and bytes == word,
      word .. " -> " .. tostring(kind) .. ", " .. tostring(bytes))
  end
  term:close()
  posix.close(master)
  posix.close(slave)

  local replies = { "\27_Gi=31;OK\27\\", "\27[?62;c" }
  local caps = Capabilities.detect({
    write_all = function(_, _, len) return len end,
    poll_events = function()
      local reply = table.remove(replies, 1)
      if reply then return "input", reply end
    end,
  }, { tmux = false, term = "xterm", colorterm = "" })
  check(caps.kgp == true, "capability probe should read input events")
end

tests["F-09 pasting control words does not quit"] = function()
  local child = spawn(APP)
  child:wait_result("drawn")
  child:send("signal")
  child:wait_result("key l press")
  child:send("resize")
  child:wait_result("key z press")
  child:send("q")
  child:wait_exit(3000)
  local result = child:result()
  check(count(result, "\nkey ") == 13, "expected 13 keys: " .. escaped(result))
  check(result:find("end true nil nil", 1, true) ~= nil, "clean quit: " .. escaped(result))
end

tests["F-22 animation runs, settles and goes idle"] = function()
  local child = spawn([[
local clock
OPTS = {}
SETUP = function(ctx, tui)
  clock = tui.Posix.monotonic_sec
  tween = tui.Tween.new(0, 1, 0.2)
  group = tui.AnimGroup.new({ tween })
  ctx.animations = group
  started = clock()
end
DRAW = function()
  if group:is_settled() and not reported then
    reported = true
    RESULT("settled", math.floor((clock() - started) * 1000), draws, tween:value())
  end
  if retargeted then
    RESULT("first", tween:value() > 0.9)
    retargeted = nil
  end
end
ON_KEY = function(e)
  if e.key == "r" then tween:retarget(0); retargeted = true; reported = false end
end
]] .. APP)
  child:wait_result("settled")
  local ms, draws, value = child:result():match("settled (%d+) (%d+) (%S+)")
  ms, draws = tonumber(ms), tonumber(draws)
  check(value == "1", "tween should end at its target, got " .. value)
  check(ms >= 150 and ms < 1500, "0.2 s tween took " .. ms .. " ms")
  check(draws >= 4, "tween should be drawn repeatedly, got " .. draws)
  child:pump(1000)
  child:send("r")
  child:wait_result("first")
  check(child:result():find("first true", 1, true) ~= nil,
    "idle time must not be applied to a restarted animation")
  child:wait_for("second settle", function()
    return count(child:result(), "settled ") == 2
  end)
  child:pump(300)
  child:send("q")
  child:wait_exit(3000)
  local polls, total = child:result():match("cleanup polls (%d+) draws (%d+)")
  check(tonumber(polls) <= tonumber(total) + 6,
    "loop should be idle once settled: polls=" .. polls .. " draws=" .. total)
end

tests["F-29 split escape sequence survives fast ticks"] = function()
  local child = spawn([[
OPTS = { target_fps = 240, esc_timeout_ms = 200 }
ON_TICK = function() return false end
]] .. APP)
  child:wait_result("drawn")
  child:send("\27")
  child:pump(12)
  child:send("[A")
  child:wait_result("key ")
  check(child:result():find("key up press", 1, true) ~= nil,
    "split arrow: " .. escaped(child:result()))
  local sent = now()
  child:send("\27")
  child:wait_result("key esc press")
  check(now() - sent >= 0.19, "a lone ESC must wait for the full timeout")
  child:send("q")
  child:wait_exit(3000)
  check(count(child:result(), "key ") == 3, "only up, esc and q: " .. escaped(child:result()))
end

tests["F-43 idle app draws once and sleeps"] = function()
  local child = spawn(APP)
  child:wait_result("drawn")
  child:pump(2000)
  child:send("q")
  child:wait_exit(3000)
  local polls = tonumber(child:result():match("cleanup polls (%d+)"))
  check(polls <= 3, "expected under 2 wakeups/s, got " .. polls .. " polls in 2 s")
end

tests["F-43 redraw requested inside draw still happens"] = function()
  local child = spawn([[
DRAW = function(_, ctx)
  if draws < 5 then ctx:mark_dirty() elseif draws == 5 then RESULT("five") end
end
]] .. APP)
  child:wait_result("five", 2000)
  child:send("q")
  child:wait_exit(3000)
end

for name, sig in pairs({ SIGHUP = SIGHUP, SIGQUIT = SIGQUIT, SIGTERM = SIGTERM, SIGINT = SIGINT }) do
  tests["F-32 " .. name .. " runs cleanup"] = function()
    local child = spawn(APP)
    child:wait_result("drawn")
    child:kill(sig)
    child:wait_exit(2000)
    check(child:result():find("end false signal " .. sig, 1, true) ~= nil,
      "run result: " .. escaped(child:result()))
    check(child:output():find("\27[?1049l", 1, true) ~= nil, "alternate screen left")
    check(termios_bytes(child.master) == child.before, "termios restored")
  end
end

tests["F-32 closed terminal window runs cleanup"] = function()
  local child = spawn(APP)
  child:wait_result("drawn")
  posix.close(child.master)
  child.master = nil
  child:wait_exit(2000)
  check(child:result():find("cleanup", 1, true) ~= nil, "cleanup callback ran")
end

for name, sig in pairs({ SIGHUP = SIGHUP, SIGTERM = SIGTERM, SIGINT = SIGINT }) do
  tests["F-21 " .. name .. " interrupts a stalled terminal"] = function()
    local child = spawn([[
OPTS = { target_fps = 120 }
ON_TICK = function() return true end
DRAW = function(frame)
  for y = 1, 60 do
    frame.buffer:set_string(1, y, string.rep(string.char(65 + draws % 26), 200),
      0x02000000 + draws, 0, 0)
  end
end
]] .. APP, 60, 200)
    -- Reading stops here, so output stalls within a few frames.
    local deadline = now() + 5
    while child:result() == "" do
      check(now() < deadline, "stalled child never started")
      sleep_ms(5)
    end
    sleep_ms(500)
    child:kill(sig)
    if IS_OSX then
      -- run() must return with the terminal still stalled; the exit itself
      -- can't complete until the output is read.
      child:wait_for("run() to return", function()
        return child:result():find("end ", 1, true) ~= nil
      end, 1500, false)
      child:wait_exit(1500)
    else
      child:wait_exit(1500, false)
    end
    check(child:result():find("end false signal " .. sig, 1, true) ~= nil,
      "run result: " .. escaped(child:result()))
    check(termios_bytes(child.master) == child.before, "termios restored")
    local flags = assert(posix.fcntl(child.slave, posix.F_GETFL))
    check(bit.band(flags, posix.O_NONBLOCK) == 0, "O_NONBLOCK must not leak")
  end
end

tests["F-21 kqueue path interrupts a stalled write"] = function()
  local master, slave = open_pty(24, 80)
  local calls = 0
  local term = assert(Terminal.new(slave, slave, {
    kqueue_backend = {
      poll = function()
        calls = calls + 1
        if calls == 2 then return 2, true, true, SIGTERM end
        return 1, true, false, nil
      end,
      close = function() return true end,
    },
  }))
  local size = 1024 * 1024
  local start = now()
  local ok, err = term:write_all(ffi.new("uint8_t[?]", size, 65), size)
  check(ok == nil and err == "interrupted by signal", "write result: " .. tostring(err))
  ok, err = term:write_all(ffi.new("uint8_t[?]", size, 65), size)
  check(ok == nil and err == "output stalled", "cleanup write result: " .. tostring(err))
  check(now() - start < 1.5, "stalled writes must be bounded")
  local kind, sig = term:poll_events(0)
  check(kind == "signal" and sig == SIGTERM, "latched signal is delivered")
  term:close()
  posix.close(master)
  posix.close(slave)
end

for name, body in pairs({
  ["run()"] = [[region:run(function(r) r:update({ "working" }); work() end)]],
  ["manual use"] = [[region:start(); region:update({ "working" }); work()]],
}) do
  tests["F-21 Ctrl+C interrupts work in an inline region, " .. name] = function()
    local child = spawn([[
local region = require("cursed.core.console").new({}):inline_region({})
local function work()
  RESULT("working")
  local stop = os.clock() + 5
  while os.clock() < stop do end
  RESULT("finished")
end
]] .. body)
    child:wait_result("working")
    child:kill(SIGINT)
    child:wait_exit(1500)
    check(child:result():find("finished", 1, true) == nil, "work should be interrupted")
    local out = child:output()
    local shown = out:match(".*()\27%[%?25h")
    local hidden = out:match(".*()\27%[%?25l")
    check(shown and hidden and shown > hidden, "cursor left visible: " .. escaped(out))
    check(out:find("working\27[K", 1, true) ~= nil, "region was drawn: " .. escaped(out))
  end
end

local names = {}
for name in pairs(tests) do names[#names + 1] = name end
table.sort(names)
local failures = {}
for i = 1, #names do
  local ok, err = xpcall(tests[names[i]], debug.traceback)
  if not ok then io.stderr:write("[FAIL] ", names[i], "\n") end
  for j = #children, 1, -1 do
    children[j]:close()
    children[j] = nil
  end
  if not ok then failures[#failures + 1] = names[i] .. ": " .. tostring(err) end
end
if #failures > 0 then error(table.concat(failures, "\n"), 0) end

print("[PASS] test_batch1_term_loop.lua (" .. #names .. " checks)")
return true
