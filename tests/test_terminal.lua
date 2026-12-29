local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Terminal = require("cursed.widgets.terminal")
local posix = require("cursed.ffi.posix")
local tui = require("cursed")

local function sleep_ms(ms) posix.C.poll(nil, 0, ms) end

-- Polls until done() returns true.
local function poll_until(terminal, done, what)
  local deadline = posix.monotonic_sec() + 10
  while not done() do
    check(posix.monotonic_sec() < deadline, "timed out waiting for " .. what)
    if terminal:poll() == 0 then sleep_ms(1) end
  end
end

local function sh(script, opts)
  opts = opts or {}
  opts.cmd, opts.args = "/bin/sh", { "-c", script }
  return Terminal.new(opts)
end

local function finish(terminal)
  poll_until(terminal, function() return not terminal:is_alive() end, "the exit")
  while terminal:poll() > 0 do end
  return terminal
end

local function line(terminal, y) return terminal:screen():line_text(y) end

local function text_of(terminal)
  local lines = {}
  local _, rows = terminal:size()
  for y = 1, rows do lines[y] = line(terminal, y) end
  return table.concat(lines, "\n")
end

local function process_exists(pid) return posix.C.cursed_kill(pid, 0) == 0 end
local function fd_open(fd) return posix.fcntl(fd, posix.F_GETFD) ~= nil end

local function draw(terminal, width, height, rect)
  local buffer = Buffer.new(width, height)
  buffer:fill(1, 1, width, height, 0, 0, 0, "#")
  terminal:render(Frame.new({ buffer = buffer }), rect or { x = 1, y = 1, width = width, height = height })
  return buffer
end

local function cell_text(buffer, x, y)
  local c = buffer:get_cell(x, y)
  return ffi.string(c.ch, c.ch_len)
end

local function row_text(buffer, y)
  local parts = {}
  for x = 1, buffer.width do parts[x] = cell_text(buffer, x, y) end
  return table.concat(parts)
end

local function assert_clean(buffer, label)
  for y = 1, buffer.height do
    local row = row_text(buffer, y)
    check(not row:find("[%z\1-\31\127]"), label .. ": control byte in a cell")
    check(not row:find("\194[\128-\159]"), label .. ": C1 control in a cell")
  end
end

local tests = {}

function tests.runs_a_command_and_reports_its_exit()
  local t = sh("printf 'hello\\nworld\\n'; exit 7")
  check(t:is_alive(), "alive at first")
  check_eq(t:exit_code(), nil, "no exit code yet")
  finish(t)
  check_eq(line(t, 1), "hello", "line 1")
  check_eq(line(t, 2), "world", "line 2")
  check_eq(t:exit_code(), 7, "exit code")
  check_eq(t:is_alive(), false, "ended")
  check_eq(t:write("x"), false, "write after the exit")
  check_eq(t:send_key("a"), false, "key after the exit")
  t:close()
  check_eq(t:exit_code(), 7, "the exit code is kept")
  check_eq(line(t, 1), "hello", "the screen is kept")
end

function tests.reports_signals()
  local t = finish(sh("kill -9 $$"))
  check_eq(t:exit_code(), 137, "exit code")
  t:close()
end

function tests.child_environment()
  local t = finish(sh('echo "$TERM-$FOO-$LINES-${GONE-unset}"; : </dev/tty && echo tty; stty size; pwd', {
    env = { FOO = "b a'r", GONE = false }, cwd = "/",
  }))
  check_eq(line(t, 1), "xterm-256color-b a'r--unset", "variables")
  check_eq(line(t, 2), "tty", "controlling terminal")
  check_eq(line(t, 3), "24 80", "size")
  check_eq(line(t, 4), "/", "cwd")
  t:close()
end

-- Ctrl+C only works with a controlling terminal, a foreground process group and the
-- default signal handlers.
function tests.ctrl_c_interrupts()
  local t = sh("echo ready; exec sleep 30")
  poll_until(t, function() return line(t, 1) == "ready" end, "the output")
  check(t:send_key("c", { ctrl = true }), "sent")
  finish(t)
  check_eq(t:exit_code(), 130, "SIGINT")
  t:close()
end

function tests.arguments_are_not_shell_code()
  local t = finish(Terminal.new({ cmd = "printf", args = { "%s|", "$(id)", "a;b", "`x`", "* ?" } }))
  check_eq(line(t, 1), "$(id)|a;b|`x`|* ?|", "arguments")
  t:close()
end

function tests.interactive_round_trip()
  local t = Terminal.new({ cmd = "cat" })
  check(t:write("one\n"), "write")
  poll_until(t, function() return line(t, 2) == "one" end, "cat")
  for char in ("two"):gmatch(".") do check(t:send_key(char), "key") end
  check(t:handle_key("enter"), "enter")
  poll_until(t, function() return line(t, 4) == "two" end, "the typed line")
  check(t:send_key("d", { ctrl = true }), "Ctrl+D")
  finish(t)
  check_eq(t:exit_code(), 0, "cat ends at the end of its input")
  t:close()
end

function tests.key_encoding()
  local sent = {}
  local t = Terminal.new({ cmd = "sh", auto_start = false })
  t.write = function(_, bytes) sent[#sent + 1] = bytes return true end
  local function key(expected, name, mods)
    sent[1] = nil
    t:send_key(name, mods)
    check_eq(sent[1] and ("%q"):format(sent[1]), expected and ("%q"):format(expected), "key " .. name)
  end
  local ctrl, alt, shift = { ctrl = true }, { alt = true }, { shift = true }
  key("a", "a")
  key("A", "A", shift)
  key("\195\169", "\195\169")
  key(" ", " ")
  key("\1", "a", ctrl)
  key("\0", " ", ctrl)
  key("\27", "[", ctrl)
  key("\27a", "a", alt)
  key("\27\1", "a", { ctrl = true, alt = true })
  key("\r", "enter")
  key("\127", "backspace")
  key("\27", "esc")
  key("\27[Z", "tab", shift)
  key("\27[A", "up")
  key("\27[1;5C", "right", ctrl)
  key("\27[3~", "delete")
  key("\27[5;2~", "pageup", shift)
  key("\27OP", "f1")
  key("\27[24~", "f12")
  key("5", "kp_5")
  key(nil, "caps_lock")
  key(nil, "a", { super = true })
  key(nil, "\27[31m")
  key(nil, "\194\155")
  key(nil, "\255")
  key(nil, "")
  t:feed("\27[?1h")
  key("\27OA", "up")
  key("\27[1;2A", "up", shift)
  t:close()
end

local HOSTILE = "a\\033]52;c;ZXZpbA==\\007b\\033_Ga=T,f=32;AAAA\\033\\\\c\\033]0;title\\007"
  .. "d\\033P1$r0m\\033\\\\e\\033^pm\\033\\\\f\\033Xsos\\033\\\\g\\377\\300\\233\\302\\2331mh"

function tests.no_escape_reaches_the_buffer()
  local t = finish(sh("printf '" .. HOSTILE .. "\\n\\033]52;c;unterminated'"))
  local buffer = draw(t, 40, 5)
  assert_clean(buffer, "hostile output")
  local row = row_text(buffer, 1)
  check(row:find("^abcdefg"), "text around the sequences: " .. row)
  for _, secret in ipairs({ "ZXZ", "AAAA", "title", "unterminated", "sos", "pm" }) do
    check(not text_of(t):find(secret, 1, true), "payload shown: " .. secret)
  end
  t:close()
end

function tests.no_escape_reaches_the_host()
  local t = finish(sh("printf '" .. HOSTILE .. "'"))
  local _, host = support.draw_ok(function(g) g.draw(t, g.area) end, 30, 4)
  local out = host:output()
  support.assert_no_injection(out, "terminal")
  check(not out:find("]52", 1, true) and not out:find("Ga=T", 1, true), "smuggled")
  t:close()
end

function tests.poll_is_bounded()
  local t = Terminal.new({ cmd = "yes", max_read_bytes = 1000 })
  local total, biggest, slowest = 0, 0, 0
  local deadline = posix.monotonic_sec() + 10
  while total < 200000 do
    local start = posix.monotonic_sec()
    local n = t:poll()
    slowest = math.max(slowest, posix.monotonic_sec() - start)
    total, biggest = total + n, math.max(biggest, n)
    check(start < deadline, "too little output")
  end
  check(biggest <= 1000, "read " .. biggest .. " bytes at once")
  check(slowest < 1, "a poll took " .. slowest .. " s")
  check(t:is_alive(), "still running")
  t:close()
  check_eq(t:is_alive(), false, "closed")
end

function tests.poll_does_not_block()
  local t = Terminal.new({ cmd = "sleep", args = { "30" } })
  local start = posix.monotonic_sec()
  for _ = 1, 100 do check_eq(t:poll(), 0, "no output") end
  check(posix.monotonic_sec() - start < 1, "blocked")
  t:close()
end

-- The child never reads, so the kernel and then the queue fill up.
function tests.write_is_bounded()
  local t = Terminal.new({ cmd = "sh", args = { "-c", "stty raw -echo; echo ready; exec sleep 30" } })
  poll_until(t, function() return line(t, 1) == "ready" end, "the child")
  local chunk, accepted = ("x"):rep(65536), 0
  for _ = 1, 64 do
    if not t:write(chunk) then break end
    accepted = accepted + 1
  end
  check(accepted > 0 and accepted < 64, "accepted " .. accepted)
  t:close()
end

function tests.close_leaves_nothing_behind()
  for i = 1, 8 do
    local t = i % 2 == 0 and Terminal.new({ cmd = "sleep", args = { "30" } }) or sh("exit 3")
    local pid, fd = t._pty.pid, t._pty.fd
    check(process_exists(pid) and fd_open(fd), "running")
    t:close()
    t:close()
    check_eq(t:is_alive(), false, "alive")
    check(not process_exists(pid), "process or zombie " .. pid .. " left")
    check(not fd_open(fd), "descriptor left")
    check_eq(t:poll(), 0, "poll after close")
    check(not t:start(), "start after close")
  end
end

function tests.close_kills_a_stubborn_child()
  local t = sh("trap '' HUP TERM INT; echo ready; while :; do sleep 1; done")
  poll_until(t, function() return line(t, 1) == "ready" end, "the trap")
  local pid = t._pty.pid
  t:close()
  check_eq(t:exit_code(), 137, "SIGKILL")
  check(not process_exists(pid), "still there")
end

function tests.collected_terminals_are_closed()
  -- In a function of its own, so that no stack slot keeps the terminal alive.
  local function abandon()
    local t = Terminal.new({ cmd = "sleep", args = { "30" } })
    return t._pty.pid, t._pty.fd
  end
  local pid, fd = abandon()
  check(process_exists(pid), "running")
  local start = posix.monotonic_sec()
  collectgarbage("collect")
  collectgarbage("collect")
  check(posix.monotonic_sec() - start < 1, "the finalizer waited")
  check(not fd_open(fd), "descriptor left")
  -- The finalizer doesn't wait for the end. Any later poll reaps the child.
  local other = Terminal.new({ cmd = "sh", auto_start = false })
  while process_exists(pid) do
    check(posix.monotonic_sec() - start < 10, "process or zombie left")
    other:poll()
    sleep_ms(1)
  end
end

function tests.inherited_pipes_are_closed()
  pcall(ffi.cdef, "int pipe(int *fds);")
  local fds = ffi.new("int[2]")
  check_eq(ffi.C.pipe(fds), 0, "pipe")
  local buf = ffi.new("uint8_t[64]")
  local command = "echo smuggled > /dev/fd/" .. fds[1]
  -- A plain child of this process does inherit it.
  os.execute(command .. " 2>/dev/null")
  posix.fcntl(fds[0], posix.F_SETFL, posix.O_NONBLOCK)
  check_eq(posix.read(fds[0], buf, 64), 9, "the test itself works")
  local t = finish(sh("( " .. command .. " ) 2>/dev/null; echo done"))
  posix.close(fds[1])
  check_eq(posix.read(fds[0], buf, 64), 0, "bytes from the child")
  posix.close(fds[0])
  check_eq(line(t, 1), "done", "output")
  t:close()
end

function tests.empty_variables_are_passed_on()
  local t = finish(sh('echo "[${FOO-unset}]"', { env = { FOO = "" } }))
  check_eq(line(t, 1), "[]", "FOO")
  t:close()
end

function tests.descriptors_are_not_inherited()
  local first = Terminal.new({ cmd = "sleep", args = { "30" } })
  local fd = first._pty.fd
  check_eq(require("bit").band(posix.fcntl(fd, posix.F_GETFD), posix.FD_CLOEXEC), posix.FD_CLOEXEC, "CLOEXEC")
  check(require("bit").band(posix.fcntl(fd, posix.F_GETFL), posix.O_NONBLOCK) ~= 0, "O_NONBLOCK")
  -- Unlike this one, which the host didn't mark.
  local plain = posix.C.cursed_open("/dev/null", posix.O_RDONLY)
  check(plain > 2 and plain < 10, "a single digit for the shell")
  local second = finish(sh("for fd in 3 4 5 6 7 8 9; do if ( eval \": <&$fd\" ) 2>/dev/null; then "
    .. "echo leaked $fd; fi; done; echo done"))
  posix.close(plain)
  check_eq(line(second, 1), "done", "inherited descriptors")
  first:close()
  second:close()
end

function tests.the_exit_is_noticed_without_polling()
  local t = sh("exit 4")
  local deadline = posix.monotonic_sec() + 10
  while t:is_alive() do
    check(posix.monotonic_sec() < deadline, "still alive")
    sleep_ms(1)
  end
  check_eq(t:exit_code(), 4, "exit code")
  check(t:start(), "restart")
  t:close()
end

function tests.a_debug_hook_survives_the_fork()
  local function hook() end
  debug.sethook(hook, "", 1000)
  local ok, t = pcall(sh, "echo hooked")
  local current = debug.gethook()
  debug.sethook()
  check(ok, t)
  check(current == hook, "the hook was removed")
  check_eq(line(finish(t), 1), "hooked", "output")
  t:close()
end

function tests.restart()
  local t = finish(sh("echo run; exit 2"))
  check(t:start(), "start again")
  check_eq(t:exit_code(), nil, "exit code cleared")
  finish(t)
  check_eq(line(t, 1), "run", "output")
  check_eq(line(t, 2), "", "the screen was cleared")
  check_eq(t:exit_code(), 2, "exit code")
  t:close()
end

function tests.drawing_resizes_the_program()
  local t = sh("while read -r _; do stty size; done")
  draw(t, 31, 9)
  local cols, rows = t:size()
  check_eq(cols, 30, "columns, without the scrollbar")
  check_eq(rows, 9, "rows")
  t:write("\n")
  poll_until(t, function() return text_of(t):find("9 30", 1, true) end, "the size")
  t:resize(50, 12)
  t:write("\n")
  poll_until(t, function() return text_of(t):find("12 50", 1, true) end, "the new size")
  t:close()
end

function tests.answers_cursor_queries()
  local t = sh("stty raw -echo; printf 'ab\\033[6n'; dd bs=1 count=6 2>/dev/null | od -An -c")
  finish(t)
  check(text_of(t):find("033%s+%[%s+1%s+;%s+3%s+R"), "reply: " .. text_of(t))
  t:close()
end

function tests.clips_to_its_rect()
  local t = finish(sh("i=0; while [ $i -lt 40 ]; do echo line-$i-xxxxxxxxxxxxxxxxxxxx; i=$((i+1)); done"))
  for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 4, 3 }, { 2, 1 }, { 1, 4 }, { 10, 5 } }) do
    for _, origin in ipairs({ { 3, 2 }, { -1, 0 }, { 11, 6 } }) do
      local rect = { x = origin[1], y = origin[2], width = size[1], height = size[2] }
      local buffer = draw(t, 12, 7, rect)
      for y = 1, 7 do
        for x = 1, 12 do
          local inside = x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
          check_eq(cell_text(buffer, x, y) == "#", not inside, ("cell %d,%d of %dx%d"):format(x, y, size[1], size[2]))
        end
      end
    end
  end
  t:close()
end

function tests.scrolling()
  local t = finish(sh("i=1; while [ $i -le 50 ]; do echo $i; i=$((i+1)); done"))
  draw(t, 10, 5)
  check_eq(line(t, 4), "50", "newest line")
  check(t:handle_wheel(0, 1), "wheel up")
  check_eq(line(t, 4), "47", "after the wheel")
  check(t:scroll_to_bottom(), "bottom")
  check_eq(t:scroll_to_bottom(), false, "already there")
  check(t:handle_key("pageup", { shift = true }), "page up")
  check_eq(line(t, 4), "46", "after page up")
  draw(t, 10, 5)
  check(t:handle_mouse(10, 1, "left"), "scrollbar")
  check_eq(t:handle_mouse(3, 3, "left"), false, "click on the text")
  check_eq(t:handle_wheel(0, 0 / 0), false, "NaN")
  t:close()
end

function tests.options()
  check_error("unknown option: bogus", Terminal.new, { bogus = 1 })
  check_error("command not found: no-such-command", Terminal.new, { cmd = "no-such-command" })
  check_error("command not found", Terminal.new, { cmd = "/" })
  check_error("command not found", Terminal.new, { cmd = "" })
  check_error("NUL", Terminal.new, { cmd = "sh\0x" })
  check_error("args[2]", Terminal.new, { cmd = "sh", args = { "a", {} } })
  check_error("invalid variable name", Terminal.new, { cmd = "sh", env = { ["A=B"] = "1" } })
  check_error("cwd is not an accessible directory", Terminal.new, { cmd = "sh", cwd = "/no/such/dir" })
  check_error("max_read_bytes", Terminal.new, { cmd = "sh", max_read_bytes = 0 })
  check_error("scrollback must be an integer", Terminal.new, { cmd = "sh", scrollback = 1.5 })
  for _, name in ipairs({ "terminal", "repl" }) do
    local new = tui[name]
    check_error("test_terminal.lua:", function() local _ = new({ bogus = 1 }) end)
    check_error("tui." .. name .. ": unknown option: bogus", new, { bogus = 1 })
  end
end

-- However a session ends, the child must be gone afterwards.
function tests.sessions_close_terminals()
  local endings = {
    quit = function() tui.quit() end,
    error = function() error("boom") end,
    signal = function() end,
  }
  for name, ending in pairs(endings) do
    for _, early in ipairs({ true, false }) do
      local t = early and tui.terminal({ cmd = "sleep", args = { "30" } }) or nil
      local pid, frames = nil, 0
      support.run({
        load = function()
          t = t or tui.terminal({ cmd = "sleep", args = { "30" } })
          pid = t._pty.pid
        end,
        update = function() t:poll() end,
        draw = function(g)
          g.draw(t, g.area)
          frames = frames + 1
          if frames == 2 then ending() end
        end,
      }, { false, false, false })
      check(pid and not process_exists(pid), name .. ": the child is still there")
      check_eq(t:is_alive(), false, name .. ": alive")
      check(t._session == nil and t._pty == nil, name .. ": not closed")
    end
  end
end

function tests.closed_early_in_a_session()
  local t
  local code, err = support.run({
    load = function() t = tui.terminal({ cmd = "sleep", args = { "30" } }) end,
    draw = function(g)
      g.draw(t, g.area)
      t:close()
      g.draw(t, g.area)
      tui.quit()
    end,
  }, { false })
  check_eq(code, 0, tostring(err))
end

function tests.inside_a_modal_and_splits()
  local t = finish(sh("echo inside"))
  local repl = tui.repl({ border = true })
  repl:submit("1 + 1")
  local dialog = tui.modal({ open = true, width = 30, height = 10 })
  local lines = support.draw_ok(function(g)
    g.modal(dialog, function(g2, area)
      local top, bottom = g2.split_v(area, "*", "*")
      g2.draw(t, top)
      g2.draw(repl, bottom)
    end)
  end, 40, 14)
  local screen = table.concat(lines, "\n")
  check(screen:find("inside", 1, true), "terminal text")
  t:close()
end

support.run_tests("tests/test_terminal.lua", tests)
