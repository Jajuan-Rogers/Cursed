-- Helpers for the Layer 1 tests: a scripted terminal and frame capture.
local ffi = require("ffi")
local tui = require("cursed")
local Renderer = require("cursed.core.renderer")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function check_eq(actual, expected, message)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", message or "mismatch",
      tostring(expected), tostring(actual)), 2)
  end
end

local function check_error(needle, fn, ...)
  local ok, err = pcall(fn, ...)
  if ok then error("expected an error containing: " .. needle, 2) end
  if not tostring(err):find(needle, 1, true) then
    error("expected an error containing '" .. needle .. "', got: " .. tostring(err), 2)
  end
end

-- A terminal that replays `script`: strings are input, functions run first and may
-- return an event, and the session is interrupted by SIGTERM when it runs out.
local function fake_terminal(script, cols, rows)
  local term = { cols = cols or 20, rows = rows or 6, raw = false, closed = 0, polls = 0, out = {} }
  function term:get_size() return self.rows, self.cols, 0, 0 end
  function term:enter_raw_mode() self.raw = true return true end
  function term:exit_raw_mode() self.raw = false return true end
  function term:close() self.closed = self.closed + 1 return true end
  function term:write_all(ptr, len)
    self.out[#self.out + 1] = type(ptr) == "string" and ptr:sub(1, len) or ffi.string(ptr, len)
    return len
  end
  function term:poll_events(timeout)
    self.polls = self.polls + 1
    self.timeout = timeout
    local item = script and script[self.polls]
    if type(item) == "function" then return item(self) end
    if type(item) == "string" then return "input", item end
    if item == false then return nil end
    return "signal", 15
  end
  function term:output() return table.concat(self.out) end
  return term
end

local CAPS = { kgp = false, kitty_keyboard = true, truecolor = true, blitter = "halfblock" }

local function prepare(app, script, cols, rows)
  local term = fake_terminal(script, cols, rows)
  app.terminal = term
  app.caps = app.caps or CAPS
  app.image_manager_opts = { tmux_mode = false }
  app.exit = false
  app.draw = app.draw or function() end
  return term
end

local function run(app, script, cols, rows)
  local term = prepare(app, script, cols, rows)
  local code, err = tui.run(app)
  return code, err, term
end

local last_buffer = nil

-- Draws one frame. Returns the exit code, the error, the terminal and the rows.
local function draw_once(draw, cols, rows)
  local lines = {}
  local code, err, term = run({
    draw = function(g)
      draw(g)
      tui.quit()
    end,
    quit = function()
      local buffer = last_buffer
      if not buffer then return end
      for y = 1, buffer.height do
        local parts = {}
        for x = 1, buffer.width do
          local c = buffer:get_cell(x, y)
          parts[#parts + 1] = ffi.string(c.ch, c.ch_len)
        end
        lines[y] = table.concat(parts)
      end
    end,
  }, nil, cols, rows)
  return code, err, term, lines
end

-- Records the frame buffer for draw_once.
local real_draw = Renderer.draw
local function with_buffer_capture(fn)
  Renderer.draw = function(self, size, draw_fn)
    last_buffer = self.curr
    return real_draw(self, size, draw_fn)
  end
  local ok, err = xpcall(fn, debug.traceback)
  Renderer.draw = real_draw
  last_buffer = nil
  if not ok then error(err, 0) end
end

local function draw_ok(draw, cols, rows)
  local code, err, term, lines = draw_once(draw, cols, rows)
  if code ~= 0 then error(tostring(err), 2) end
  return lines, term
end

-- KB that `spin` allocates after a first call to warm up. Traces that LuaJIT compiles late
-- count as memory too, so a call during which that happened is measured again. Code that
-- allocates does so each time.
local function allocated_kb(spin)
  local stops = 0
  local function on_trace(what)
    if what == "stop" then stops = stops + 1 end
  end
  spin()
  jit.attach(on_trace, "trace")
  local delta
  for _ = 1, 4 do
    collectgarbage("collect")
    collectgarbage("stop")
    stops = 0
    local before = collectgarbage("count")
    local ok, err = pcall(spin)
    delta = collectgarbage("count") - before
    collectgarbage("restart")
    if not ok then
      jit.attach(on_trace)
      error(err, 0)
    end
    if stops == 0 then break end
  end
  jit.attach(on_trace)
  return delta
end

local function count(text, needle)
  local n, pos = 0, 1
  while true do
    local s, e = text:find(needle, pos, true)
    if not s then return n end
    n, pos = n + 1, e + 1
  end
end

local function check_restored(term, label)
  local out = term:output()
  check(not term.raw, label .. ": raw mode left on")
  check_eq(term.closed, 1, label .. ": terminal closes")
  check_eq(count(out, "\27[?1049h"), count(out, "\27[?1049l"), label .. ": alt screen")
  check_eq(count(out, "\27[?1006h"), count(out, "\27[?1006l"), label .. ": mouse")
  check_eq(count(out, "\27[?2004h"), count(out, "\27[?2004l"), label .. ": paste mode")
  check_eq(count(out, "\27[>3u"), count(out, "\27[<u"), label .. ": Kitty keyboard")
  local hidden, shown = out:match(".*()\27%[%?25l"), out:match(".*()\27%[%?25h")
  check(shown and (not hidden or shown > hidden), label .. ": cursor hidden")
end

local function shm_segments()
  local pipe = io.popen("ls /dev/shm 2>/dev/null | grep -c '^lt_'")
  local n = tonumber(pipe:read("*a"))
  pipe:close()
  return n
end

local PAYLOADS = {
  "\27[31mred", "\27]52;c;ZXZpbA==\7x", "\27_Ga=T,f=32;AAAA\27\\kgp", "\27P1$r\27\\dcs",
  "\15531mraw csi", "\157" .. "0;t\156", "\194\15531mutf8 csi", "\194\1570;t\194\156",
  "\192\155\224\128\155\240\128\128\155", "\237\160\128\237\191\191", "\0\7\8\13\127",
}

-- Removes the sequences the renderer writes itself; no control may remain.
local function assert_no_injection(out, label)
  local rest = out:gsub("\27_Ga=d,d=A,q=2;\27\\", ""):gsub("\27%[[%?>=<]?[%d;]*[A-Za-z]", "")
  check(not rest:find("[%z\1-\31\127]"), label .. ": control byte written")
  check(not rest:find("\194[\128-\159]"), label .. ": UTF-8 C1 written")
  check(not rest:gsub("[\194-\244][\128-\191]+", ""):find("[\128-\255]"),
    label .. ": malformed UTF-8 written")
  check(not out:find("\27[31m", 1, true), label .. ": SGR injected")
end

-- Runs tests in name order with frame capture and fails if any of them did.
local function run_tests(file, tests)
  local names = {}
  for name in pairs(tests) do names[#names + 1] = name end
  table.sort(names)
  local failures = {}
  with_buffer_capture(function()
    for i = 1, #names do
      local ok, err = xpcall(tests[names[i]], debug.traceback)
      if not ok then failures[#failures + 1] = names[i] .. ": " .. tostring(err) end
    end
  end)
  if #failures > 0 then error(table.concat(failures, "\n"), 0) end
  print("[PASS] " .. file .. " (" .. #names .. " checks)")
end

return {
  check = check,
  check_eq = check_eq,
  check_error = check_error,
  fake_terminal = fake_terminal,
  prepare = prepare,
  run = run,
  draw_ok = draw_ok,
  count = count,
  allocated_kb = allocated_kb,
  check_restored = check_restored,
  shm_segments = shm_segments,
  assert_no_injection = assert_no_injection,
  run_tests = run_tests,
  last_buffer = function() return last_buffer end,
  CAPS = CAPS,
  PAYLOADS = PAYLOADS,
}
