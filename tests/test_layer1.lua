-- Layer 1: tui.run({ draw = ... }), the draw context and session teardown.
local function find_root()
  local script = (arg and arg[0]) or "tests/test_layer1.lua"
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

local globals = {}
for name, value in pairs(_G) do globals[name] = value end

local ffi = require("ffi")
local tui = require("cursed")
local Session = require("cursed.session")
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
  app.caps = CAPS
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

local tests = {}

-- 1. Escape injection ---------------------------------------------------------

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

tests["text, print and box titles cannot inject escapes"] = function()
  for i, payload in ipairs(PAYLOADS) do
    for _, method in ipairs({ "text", "print", "box" }) do
      local lines, term = draw_ok(function(g)
        if method == "text" then g.text(g.area, payload, "ok")
        elseif method == "print" then g.print(1, 1, payload, "ok")
        else g.box(g.area, payload .. "ok") end
      end, 60, 3)
      check(lines[1]:find("ok", 1, true), method .. " drops the text after payload " .. i)
      assert_no_injection(term:output(), method .. " payload " .. i)
    end
  end
end

-- Drawing ---------------------------------------------------------------------

tests["text formats values and stops at the first nil"] = function()
  local lines = draw_ok(function(g)
    g.print(1, 1, "a", 1, -20, true, false, 1.005, nil, "hidden")
    g.decimals(0)
    g.print(1, 2, 2.5, " ", 3)
    g.print(1, 3, 1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 1, 2, 3, 4, 5, 6)
    g.print(1, 4, 0 / 0, " ", 1 / 0, " ", -1 / 0)
  end, 30, 4)
  check_eq(lines[1], "a1-20truefalse1.00" .. (" "):rep(12))
  check_eq(lines[2], "3 3" .. (" "):rep(27))
  check_eq(lines[3], "1234567890123456" .. (" "):rep(14))
  check_eq(lines[4], "nan inf -inf" .. (" "):rep(18))
end

tests["text clears its rect and print does not"] = function()
  local lines = draw_ok(function(g)
    for y = 1, 4 do g.print(1, y, "##########") end
    g.text(tui.Rect.new(2, 1, 5, 3), "ab\nlonger text")
    g.print(1, 4, "xy\nz")
  end, 10, 4)
  check_eq(lines[1], "#ab   ####")
  check_eq(lines[2], "#longe####")
  check_eq(lines[3], "#     ####")
  check_eq(lines[4], "xy########")
end

tests["wide glyphs are repaired at rect edges"] = function()
  local lines = draw_ok(function(g)
    g.print(1, 1, "中文中")
    g.text(tui.Rect.new(2, 1, 4, 1), "")
    g.print(1, 2, "中文中")
    g.text(tui.Rect.new(0, 2, 4, 1), "中a")
  end, 6, 2)
  check_eq(lines[1], "      ")
  check_eq(lines[2], " a  中")
end

tests["box, fill, inset and draw"] = function()
  local lines = draw_ok(function(g)
    local inner = g.box(g.area, "Title too long")
    check_eq(inner.x, 2) check_eq(inner.y, 2)
    check_eq(inner.width, 6) check_eq(inner.height, 3)
    g.text(inner, "123456789")
    local inset = g.inset(inner, 1)
    check_eq(inset.x, 3) check_eq(inset.width, 4) check_eq(inset.height, 1)
    check_eq(g.inset(inner, 50).width, 0)
    g.draw(tui.Paragraph.new({ text = "wdg" }), inset)
    local state = {}
    g.draw({ render = function(_, _, _, s) s.seen = true end }, inset, state)
    check(state.seen, "state reaches the widget")
    g.draw(function(_, rect) check_eq(rect.width, 8, "widgets get the visible part") end,
      tui.Rect.new(-5, 1, 100, 2))
  end, 8, 5)
  check_eq(lines[1], "┌Title ┐")
  check_eq(lines[2], "│123456│")
  check_eq(lines[3], "│ wdg  │")
  check_eq(lines[5], "└──────┘")
end

tests["split supports every arity and size kind"] = function()
  draw_ok(function(g)
    local a, b, c = g.split_v(3, "*", "2*")
    check_eq(a.height, 3) check_eq(b.height, 7) check_eq(c.height, 14)
    check_eq(c.y, 11) check_eq(c.width, 100)
    local left, right = g.split_h(b, "30%", "*")
    check_eq(left.width, 30) check_eq(right.x, 31) check_eq(right.y, 4)
    check_eq(g.split_h(g.width / 8).width, 12, "fractional cells are floored")
    for n = 1, 8 do
      local sizes = {}
      for i = 1, n do sizes[i] = "*" end
      check_eq(select("#", g.split_h(unpack(sizes))), n, "implicit area")
      local parts = { g.split_h(g.area, unpack(sizes)) }
      check_eq(#parts, n)
      local x = 1
      for i = 1, n do
        check_eq(parts[i].x, x)
        x = x + parts[i].width
      end
      check_eq(x, 101, "parts cover the area")
    end
    -- More distinct sizes than the cache holds.
    for i = 1, 600 do g.split_h((i / 10) .. "%") end
    for _, bad in ipairs({ "", "x", "-1", "10", "101%", "0*", "1e3%", "*2", ("9"):rep(400) .. "*",
      0 / 0, 1 / 0, -1, true }) do
      check_error("split size", g.split_v, bad)
    end
    check_error("at least one", g.split_v)
    check_error("at most 8", g.split_v, 1, 1, 1, 1, 1, 1, 1, 1, 1)
    check_error("at most 8", g.split_v, g.area, 1, 1, 1, 1, 1, 1, 1, 1, 1)
  end, 100, 24)
end

tests["styling resets every frame"] = function()
  local frames = 0
  local app = { draw = function(g)
    frames = frames + 1
    g.print(1, 1, 0.5)
    local cell = last_buffer:get_cell(1, 1)
    check(cell.fg == 0 and cell.bg == 0 and cell.attrs == 0, "style reset")
    check_eq(last_buffer:get_cell(4, 1).ch[0], ("0"):byte(), "decimals reset")
    g.color("cyan", tui.Color.rgb(1, 2, 3))
    g.attr("bold")
    g.attr("underline")
    g.decimals(1)
    g.print(1, 2, "x")
    cell = last_buffer:get_cell(1, 2)
    check_eq(cell.fg, tui.Color.cyan)
    check_eq(cell.bg, tui.Color.rgb(1, 2, 3))
    check_eq(cell.attrs, 9, "attributes accumulate")
    g.attr()
    g.print(1, 2, "x")
    check_eq(last_buffer:get_cell(1, 2).attrs, 0)
    g.attr("bold")
    check_error("unknown color", g.color, "no such color")
    check_error("unknown color", g.color, 0 / 0)
    check_error("unknown color", g.color, "red", {})
    check_error("unknown attr", g.attr, "sparkly")
    check_error("g.decimals", g.decimals, 7)
    check_error("g.decimals", g.decimals, 0 / 0)
  end }
  prepare(app, { false, false })
  local session = Session.new(app)
  session:start()
  for i = 0, 2 do session:step(i) end
  session:close()
  check_eq(frames, 3)
end

tests["g is only valid inside draw"] = function()
  local saved
  draw_ok(function(g) saved = g end)
  for _, call in ipairs({
    function() saved.text(saved.area, "x") end, function() saved.print(1, 1, "x") end,
    function() saved.box(saved.area) end, function() saved.fill(saved.area) end,
    function() saved.split_v("*") end, function() saved.color("red") end,
    function() saved.inset(saved.area, 1) end, function() saved.draw(print, saved.area) end,
  }) do
    check_error("inside draw", call)
  end
end

tests["unsupported values are rejected"] = function()
  draw_ok(function(g)
    check_error("table value", g.text, g.area, "a", {})
    check_error("function value", g.print, 1, 1, print)
    check_error("table value", g.box, g.area, {})
    check_error("expects a widget", g.draw, {}, g.area)
    check_error("expects a widget", g.draw, nil, g.area)
  end)
end

-- 2. Errors -------------------------------------------------------------------

tests["returned errors are sanitized"] = function()
  local code, err = run({ draw = function() error("bad \27[31m\27]0;x\7\194\155 message") end })
  check_eq(code, 1)
  check(err:find("bad [31m]0;x message", 1, true), "message kept: " .. err)
  check(err:find("stack traceback", 1, true), "traceback kept")
  check(err:find("\n", 1, true) and not err:find("[%z\1-\8\11-\31\127-\159]"), "controls removed")
  for _, value in ipairs({ {}, false, setmetatable({}, { __tostring = function() error("x") end }) }) do
    code, err = run({ draw = function() error(value) end })
    check(code == 1 and type(err) == "string", "error objects")
  end
end

-- 3. Teardown -----------------------------------------------------------------

tests["an error in any callback restores everything once"] = function()
  local before = shm_segments()
  for _, name in ipairs({ "load", "update", "draw", "keypressed", "quit", "resize" }) do
    local closed, reason = {}, nil
    local app = {
      load = function() end,
      quit = function(r) reason = r end,
      image_manager = tui.ImageManager.new({ mode = "shm", tmux_mode = false }),
    }
    local real = app[name] or function() end
    app[name] = function(...)
      real(...)
      error("boom in " .. name)
    end
    local term = prepare(app, {
      function(t) t.cols = 30 return "resize", 6, 30, 0, 0 end,
      function() ffi.C.poll(nil, 0, 20) return "input", "a" end,
      false, false,
    })
    local session = Session.new(app)
    local first, second = {}, {}
    session:register_resource(first, function(o) closed[#closed + 1] = o end)
    session:register_resource(second, function(o)
      closed[#closed + 1] = o
      check(not term:output():find("\27[?1049l", 1, true), "resources close before the terminal")
    end)
    session:register_resource(first, function() closed[#closed + 1] = "again" end)
    local rgba = ("\0"):rep(16)
    assert(app.image_manager:upload_rgba(rgba, 2, 2))
    local code, err = session:run()
    check_eq(code, 1, name)
    check(err:find("boom in " .. name, 1, true), name .. ": " .. err)
    check(#closed == 2 and closed[1] == second and closed[2] == first, name .. ": close order")
    check_restored(term, name)
    check_eq(count(term:output(), "\27[?1049h"), name == "load" and 0 or 1, name .. ": alt screen")
    if name == "load" then check_eq(reason, nil, "quit is skipped when load failed")
    elseif name == "quit" then check_eq(reason, "signal")
    else check_eq(reason, "error", name) end
  end
  check_eq(shm_segments(), before, "leaked shm segments")
end

tests["a failing close function does not stop the others"] = function()
  local app = { draw = function() tui.quit() end }
  local term = prepare(app)
  local session = Session.new(app)
  local closed = 0
  session:register_resource({ close = function() closed = closed + 1 end })
  session:register_resource({}, function() error("close failed") end)
  check_error("close function", session.register_resource, session, {})
  local code, err = session:run()
  check(code == 1 and err:find("close failed", 1, true) and closed == 1)
  check_restored(term, "close error")
  local late = { close = function() closed = closed + 1 end }
  check_error("already closed", session.register_resource, session, late)
  check_eq(closed, 2, "late resources are closed at once")
end

-- 4. Exit codes ---------------------------------------------------------------

tests["exit codes"] = function()
  local reason
  local function quit(r) reason = r end
  check_eq(run({ draw = function() tui.quit() end, quit = quit }), 0)
  check_eq(reason, "quit")
  check_eq(run({ draw = function() tui.quit(7) end }), 7)
  check_eq(run({ load = function() tui.quit(3) end, draw = function() error("drawn") end }), 3)
  check_eq(run({ draw = function() tui.quit() end, quit = function() tui.quit(9) end }), 9)
  check_eq(run({ draw = function() error("x") end, quit = function() tui.quit(0) end }), 1)
  local code, err = run({ quit = quit })
  check(code == 143 and err == nil and reason == "signal")
  code = run({}, { function() return "signal", 2 end })
  check_eq(code, 130)
  code, err = run({ quit = quit }, { function() return nil, "eof" end })
  check(code == 1 and err:find("eof", 1, true) and reason == "closed")
  local broken
  code, err = run({ write_fn = function(_, len)
    if broken then return nil, "write: Broken pipe", 32 end
    return len
  end, draw = function(g) broken = true g.print(1, 1, "x") end })
  check(code == 1 and err:find("output closed", 1, true), tostring(err))
  for _, bad in ipairs({ -1, 256, 1.5, 0 / 0, 1 / 0, "1" }) do
    check_error("0 to 255", tui.quit, bad)
  end
end

tests["a signal during the capability probe ends the session"] = function()
  local app = { draw = function() error("drawn") end }
  local term = prepare(app)
  app.caps = nil
  app.capability_poll_fn = function()
    term._pending_term_signal = 15
    return nil, "signal"
  end
  check_eq(tui.run(app), 143)
  check(not term.raw and term.closed == 1, "the terminal is restored")
end

-- 5. Session integrity --------------------------------------------------------

tests["nested runs fail and later runs work"] = function()
  local function nested(app)
    return function() check_error("already running", tui.run, app) tui.quit() end
  end
  check_eq(run({ draw = nested({ draw = print }) }), 0)
  check_eq(run({ draw = nested({ setup = print }) }), 0)
  check_eq(run({ draw = function() tui.run({ draw = print }) end }), 1, "uncaught")
  check_eq(run({ draw = function() tui.quit() end }), 0, "after a failure")

  local raw_term = fake_terminal()
  local ok, reason = tui.run({ terminal = raw_term, caps = CAPS }, {
    draw = function(frame, ctx)
      check(frame.buffer and ctx.renderer, "raw callbacks")
      check_error("already running", tui.run, { draw = print })
    end,
  })
  check(ok == false and reason == "signal", "two tables run cursed.raw")
  check(not pcall(tui.run, { terminal = fake_terminal(), caps = CAPS },
    { setup = function() error("raw") end }))
  check_eq(run({ draw = function() tui.quit() end }), 0, "after a raw failure")
end

tests["dispatch"] = function()
  local real_run, seen = tui.raw.run, nil
  tui.raw.run = function(...) seen = { n = select("#", ...), ... } return "raw", nil, 3 end
  local ok, err = xpcall(function()
    for _, key in ipairs({ "setup", "on_event", "on_tick", "render", "cleanup", "tick" }) do
      local app = { draw = print, [key] = print }
      check_eq(tui.run(app), "raw", key)
      check(seen.n == 1 and seen[1] == app)
    end
    check_eq(select("#", tui.run({}, {})), 3, "all results are returned")
    for _, key in ipairs({ "load", "update", "keypressed", "resize", "quit" }) do
      check_error("cannot mix", tui.run, { on_event = print, [key] = print })
    end
    check_error("cannot mix", tui.run, { on_event = print, auto_redraw = false })
  end, debug.traceback)
  tui.raw.run = real_run
  if not ok then error(err, 0) end

  check_error("expects a table", tui.run)
  check_error("draw is required", tui.run, { update = print })
  check_error("unknown key: colour", tui.run, { draw = print, colour = 1 })
  check_error("unknown key: 1", tui.run, { draw = print, "x" })
  check_error("update must be a function", tui.run, { draw = print, update = 1 })
  check_error("mouse must be a boolean", tui.run, { draw = print, mouse = 1 })
  check_error("blitter must be", tui.run, { draw = print, blitter = "nope" })
  for _, fps in ipairs({ 0 / 0, 1 / 0, -1 / 0 }) do
    check_error("target_fps must be finite", tui.run, { draw = print, target_fps = fps })
  end
  check_eq(Session.new({ draw = print, target_fps = 0 }).interval, 1)
  check_eq(Session.new({ draw = print, target_fps = 1e9 }).interval, 1 / 240)
end

tests["ctrl_c_quits"] = function()
  for _, bytes in ipairs({ "\3", "\27[99;5u" }) do
    local keys = 0
    check_eq(run({ keypressed = function() keys = keys + 1 end }, { bytes .. "a" }), 130)
    check_eq(keys, 0, "nothing is delivered after the interrupt")
    local got
    check_eq(run({ ctrl_c_quits = false, keypressed = function(key, mods)
      got = key .. tostring(mods.ctrl)
      tui.quit(5)
    end }, { bytes }), 5)
    check_eq(got, "ctrue")
  end
end

tests["runtime helpers"] = function()
  check_error("while a tui.run app is running", tui.quit)
  check_error("while a tui.run app is running", tui.redraw)
  check_eq(tui.version, tui.raw.version)
  local start = tui.time()
  tui.sleep(0.02)
  check(tui.time() - start >= 0.02, "sleep is not early")
  tui.sleep(0)
  for _, bad in ipairs({ -1, 0 / 0, 1 / 0, "1" }) do check_error("tui.sleep", tui.sleep, bad) end
end

-- 6. Geometry and frames ------------------------------------------------------

tests["tiny frames and extreme rects are clipped"] = function()
  local huge = { 1e308, -1e308, 2 ^ 53, -2 ^ 31, 0, 1, 0.5 }
  for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 0, 5 }, { 5, 0 }, { 2, 2 }, { 7, 3 } }) do
    draw_ok(function(g)
      check_eq(g.width, size[1]) check_eq(g.height, size[2])
      check_eq(g.area.width, size[1]) check_eq(g.area.height, size[2])
      local function all(rect)
        g.text(rect, "中a\nb")
        g.fill(rect)
        g.box(rect, "中 title")
        g.inset(rect, 1)
        g.inset(rect, 1e308)
        g.split_v(rect, 1, "*", "50%")
        g.split_h(rect, 1e308, "*")
        g.draw(tui.Paragraph.new({ text = "p", block = tui.Block.new({ title = "t" }) }), rect)
      end
      all(g.area)
      for _, a in ipairs(huge) do
        for _, b in ipairs(huge) do
          all({ x = a, y = b, width = b, height = a })
          g.print(a, b, "中文\nx")
        end
      end
    end, size[1], size[2])
  end
end

tests["non-finite rects fail"] = function()
  draw_ok(function(g)
    for _, field in ipairs({ "x", "y", "width", "height" }) do
      for _, bad in ipairs({ 0 / 0, 1 / 0, -1 / 0, "1" }) do
        local rect = { x = 1, y = 1, width = 1, height = 1 }
        rect[field] = bad
        check_error("finite", g.text, rect, "x")
        check_error("finite", g.fill, rect)
        check_error("finite", g.box, rect)
        check_error("finite", g.inset, rect, 1)
        check_error("finite", g.split_v, rect, "*")
        check_error("finite", g.draw, print, rect)
      end
    end
    check_error("finite", g.print, 0 / 0, 1, "x")
    check_error("finite", g.print, 1, 1 / 0, "x")
    check_error("finite", g.inset, g.area, 0 / 0)
    check_error("expected a rect", g.text, "x")
  end)
end

tests["the rect pool grows to 4096 and resets each frame"] = function()
  draw_ok(function(g)
    local first = g.inset(g.area, 0)
    for _ = 2, 4096 do g.inset(g.area, 0) end
    check_eq(first.width, g.width, "growth keeps earlier rects")
    check_error("more than 4096 rects", g.inset, g.area, 0)
  end)
  local app = { draw = function(g) for _ = 1, 3000 do g.inset(g.area, 0) end end }
  prepare(app, { false, false, false })
  local session = Session.new(app)
  session:start()
  for i = 0, 3 do session:step(i) end
  session:close()
end

tests["a resize storm calls resize once per frame"] = function()
  local app, log = {}, {}
  app.resize = function(w, h) log[#log + 1] = "resize " .. w .. "x" .. h end
  app.draw = function(g) log[#log + 1] = "draw " .. g.width .. "x" .. g.height end
  local script = {}
  for i = 1, 200 do
    script[i] = function(term)
      term.cols, term.rows = (i * 7) % 90, (i * 3) % 40
      return "resize", term.rows, term.cols, 0, 0
    end
  end
  prepare(app, script, 20, 6)
  local session = Session.new(app)
  session:start()
  session:step(0)
  for i = 1, 200 do session:step(i * 0.001) end
  session:close()
  check_eq(log[1], "draw 20x6", "no resize before the first frame")
  local resizes, draws = 0, 0
  for i = 1, #log do
    if log[i]:find("resize") then
      resizes = resizes + 1
      check_eq(log[i + 1], (log[i]:gsub("resize", "draw")), "the draw uses the new size")
    else
      draws = draws + 1
    end
  end
  check(resizes >= 10 and resizes < draws and draws <= 13, resizes .. " resizes, " .. draws .. " draws")
end

tests["update timing"] = function()
  local app, log = {}, {}
  app.update = function(dt) log[#log + 1] = dt end
  app.draw = function() log[#log + 1] = "draw" end
  prepare(app, { false, false, false, false })
  local session = Session.new(app)
  session:start()
  session:step(100)
  session:step(100.001)
  session:step(100.125)
  session:step(200)
  session:step(150)
  session:close()
  check_eq(log[1], 0)
  check_eq(log[2], "draw")
  check_eq(log[3], 0.125, "steps that are not due are skipped")
  check_eq(log[5], 0.25, "dt is clamped")
  check_eq(#log, 6)
end

tests["auto_redraw = false draws on input, resize and redraw"] = function()
  local draws, updates = 0, 0
  local app = { auto_redraw = false, draw = function() draws = draws + 1 end }
  local term = prepare(app, { false, "a", false,
    function() return "resize", 6, 20, 0, 0 end, false })
  local session = Session.new(app)
  session:start()
  session:step(0)
  check_eq(draws, 1)
  session:step(1)
  check(draws == 1 and term.timeout == -1, "an idle app blocks")
  session:step(2)
  check_eq(draws, 2, "input draws")
  session:step(3)
  session:step(4)
  check_eq(draws, 3, "resize draws")
  session:close()

  app = { auto_redraw = false, draw = function() draws = draws + 1 end,
    update = function()
      updates = updates + 1
      if updates == 3 then tui.redraw() end
    end }
  draws = 0
  local code = run(app, { false, function() ffi.C.poll(nil, 0, 20) end,
    function() ffi.C.poll(nil, 0, 20) end, function() ffi.C.poll(nil, 0, 20) end })
  check_eq(code, 143)
  check(updates >= 4 and draws == 2, updates .. " updates, " .. draws .. " draws")
end

-- 7. Input --------------------------------------------------------------------

local function record_input(script)
  local log, tables = {}, {}
  local function add(name)
    return function(...)
      local parts, mods = { name }, select(select("#", ...), ...)
      for i = 1, select("#", ...) - 1 do parts[#parts + 1] = tostring((select(i, ...))) end
      for _, flag in ipairs({ "ctrl", "alt", "shift", "super", "is_repeat" }) do
        check(type(mods[flag]) == "boolean", "mods." .. flag)
        if mods[flag] then parts[#parts + 1] = flag end
      end
      tables[mods] = true
      log[#log + 1] = table.concat(parts, " ")
    end
  end
  local app = {}
  for _, name in ipairs({ "keypressed", "keyreleased", "mousepressed", "mousereleased",
    "mousemoved", "wheelmoved" }) do
    app[name] = add(name)
  end
  local _, err, term = run(app, script)
  check(err == nil, err)
  local n = 0
  for _ in pairs(tables) do n = n + 1 end
  check(n <= 1, "mods is reused")
  return table.concat(log, "\n"), term
end

tests["key events"] = function()
  check_eq((record_input({ "\27[97;1:1u\27[97;1:3u" })), "keypressed a\nkeyreleased a")
  check_eq((record_input({ "\27[97;1:2u" })), "keypressed a is_repeat")
  check_eq((record_input({ "\27[1;5:1A\27[1;5:3A" })), "keypressed up ctrl\nkeyreleased up ctrl")
  check_eq((record_input({ "A\27[97;2:2u\27[97;2:3u" })),
    "keypressed A\nkeypressed A shift is_repeat\nkeyreleased A shift")
  check_eq((record_input({ "\27[97;11u" })), "keypressed a alt super")
  check_eq((record_input({ "\228\184", "\173" })), "keypressed 中")
  check_eq((record_input({ "\27", function() ffi.C.poll(nil, 0, 30) end })), "keypressed esc")
end

tests["mouse events"] = function()
  local log, term = record_input({
    "\27[<0;3;4M\27[<32;5;3M\27[<0;5;3m\27[<35;6;3M", "\27[<64;6;3M\27[<65;6;3M\27[<66;6;3M\27[<83;6;3M" })
  check_eq(log, table.concat({
    "mousepressed 3 4 left", "mousemoved 5 3 2 -1", "mousereleased 5 3 left",
    "mousemoved 6 3 1 0", "wheelmoved 0 1", "wheelmoved 0 -1", "wheelmoved -1 0",
    "wheelmoved 1 0 ctrl" }, "\n"))
  check_eq(count(term:output(), "\27[?1003h"), 1, "movement is reported without a button")
  check_eq(count(term:output(), "\27[?1003l"), 1)
  local _, _, plain = run({ mouse = false, alt_screen = false, kitty_keyboard = false })
  local out = plain:output()
  check(not out:find("?1000h", 1, true) and not out:find("?1049h", 1, true)
    and not out:find("\27[>", 1, true), "options turn the modes off")
end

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
for name, value in pairs(_G) do
  if not rawequal(globals[name], value) then
    failures[#failures + 1] = "global changed: " .. tostring(name)
  end
end
if #failures > 0 then error(table.concat(failures, "\n"), 0) end

print("[PASS] test_layer1.lua (" .. #names .. " checks)")
return true
