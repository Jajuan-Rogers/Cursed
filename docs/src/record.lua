-- Runs the examples of the guide in a scripted terminal and writes what they show as JSON, so that
-- every picture in docs/index.html is what the code next to it really draws.
--   luajit docs/src/record.lua out.json [name...]      (from the repository root)
--   luajit docs/src/record.lua --check [name...]       only finds out whether they run
--
-- An example is a Lua file in docs/src/examples. Lines that start with --@ tell how to run it and
-- are not shown in the guide:
--   --@ size: 60x12        columns and rows of the terminal
--   --@ wrap: draw         the code is the body of tui.draw
--   --@ play: 0.5 down 0.5 "hello" enter 1     numbers wait (seconds), the rest is input
--   --@ explore: up down space click(2,3,20,1) every screen that these inputs can lead to
--   --@ at: 2              which second the still picture shows (default: the last frame)
--   --@ fps: 12            most frames per second to keep
--   --@ mode: pixels       record images as a terminal with the Kitty protocol shows them
--   --@ mode: octant       (or sextant, halfblock) which characters make up images
--   --@ mode: shell        show the whole terminal: for inline apps and scripts that print
--   --@ coarse: yes        fewer colors, for smooth animations that would take a lot of space
--   --@ cwd: docs/src/assets     the folder that the example runs in
--   --@ realtime: yes      for examples that start other programs
local ffi = require("ffi")
ffi.cdef('char *cursed_docs_getcwd(char *buf, size_t size) __asm__("getcwd");')
local ROOT = ffi.string(ffi.C.cursed_docs_getcwd(ffi.new("char[4096]"), 4096))
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path
local bit = require("bit")
local posix = require("cursed.ffi.posix")

-- A clock that only moves when the recorder says so. Set before anything keeps a copy of it.
local clock = 1000
local real_clock = posix.monotonic_sec
posix.monotonic_sec = function() return clock end

-- 2027-01-15 10:42, a Friday.
local EPOCH = 1800009720
local os_date, os_time = os.date, os.time
os.time = function(t) return t and os_time(t) or EPOCH + math.floor(clock - 1000) end
os.date = function(format, t) return os_date("!" .. (format or "%c"):gsub("^!", ""), t or os.time()) end

local tui = require("cursed")
local Renderer = require("cursed.core.renderer")
local ImageManager = require("cursed.kgp.manager")
local VtScreen = tui.VtScreen
local Buffer = require("cursed.core.buffer")

local checking = arg[1] == "--check"
local TMP = os.getenv("CURSED_DOCS_TMP") or "/tmp"

-- Examples must not change the files of the person who builds the guide.
function tui.fs.configDirectory(app) return TMP .. "/config/" .. app end
function tui.fs.dataDirectory(app) return TMP .. "/data/" .. app end
if checking then tui.fs.write = function() return true end end

local CELL_W, CELL_H = 10, 20
local EXAMPLES = "docs/src/examples/"
local PROMPT = "\27[38;2;79;214;190m~/app\27[0m \27[1m$\27[0m "

-- Input ------------------------------------------------------------------------------------------

local LETTER = { up = "A", down = "B", right = "C", left = "D", home = "H", ["end"] = "F",
  f1 = "P", f2 = "Q", f4 = "S" }
local TILDE = { insert = 2, delete = 3, pageup = 5, pagedown = 6, f3 = 13, f5 = 15, f6 = 17, f7 = 18,
  f8 = 19, f9 = 20, f10 = 21, f11 = 23, f12 = 24 }
local CODE = { escape = 27, enter = 13, tab = 9, backspace = 127, space = 32 }
local MOD = { shift = 1, alt = 2, ctrl = 4 }

-- What a terminal with the Kitty keyboard protocol sends. `event` is 1 for press, 3 for release.
local function key_bytes(name, event)
  local mods, key = 0, name
  while true do
    local mod, rest = key:match("^(%a+)%+(.+)$")
    if not (mod and MOD[mod]) then break end
    mods, key = mods + MOD[mod], rest
  end
  local suffix = ("%d:%d"):format(mods + 1, event)
  if LETTER[key] then return "\27[1;" .. suffix .. LETTER[key] end
  if TILDE[key] then return "\27[" .. TILDE[key] .. ";" .. suffix .. "~" end
  if CODE[key] and not (key == "space" and mods == 0 and event == 1) then
    return "\27[" .. CODE[key] .. ";" .. suffix .. "u"
  end
  if key == "space" then key = " " end
  if mods == 0 and event == 1 then return key end
  return "\27[" .. key:byte() .. ";" .. suffix .. "u"
end

local function mouse_bytes(button, x, y, up)
  return ("\27[<%d;%d;%d%s"):format(button, x, y, up and "m" or "M")
end

-- Returns a list of { time, bytes or function } and one of { time, label }.
local function parse_script(text, start)
  local events, labels, t = {}, {}, start or 0
  local function send(bytes) events[#events + 1] = { t, bytes } end
  local function label(name) labels[#labels + 1] = { t, name } end
  local pos = 1
  while true do
    pos = text:find("%S", pos)
    if not pos then break end
    local typed, after = text:match('^"([^"]*)"()', pos)
    local call, args, call_end = text:match("^(%a+)(%b())()", pos)
    if typed then
      label("type " .. typed)
      for _, char in ipairs(tui.str.chars(typed)) do
        send(char)
        t = t + 0.09
      end
      pos = after
    elseif call then
      local a = {}
      for part in args:sub(2, -2):gmatch("[^,]+") do
        a[#a + 1] = tonumber(part) or tui.str.trim(part)
      end
      if call == "click" then
        local x, y = a[1] + math.floor(((a[3] or 1) - 1) / 2), a[2] + math.floor(((a[4] or 1) - 1) / 2)
        label("click")
        send(mouse_bytes(0, x, y))
        t = t + 0.03
        send(mouse_bytes(0, x, y, true))
      elseif call == "rightclick" then
        label("right click")
        send(mouse_bytes(2, a[1], a[2]))
        send(mouse_bytes(2, a[1], a[2], true))
      elseif call == "move" then
        label("mouse")
        send(mouse_bytes(35, a[1], a[2]))
      elseif call == "glide" or call == "drag" then -- x1, y1, x2, y2, seconds
        label(call == "drag" and "drag" or "mouse")
        local code, steps = call == "drag" and 32 or 35, math.max(1, math.floor((a[5] or 1) * 20))
        if call == "drag" then send(mouse_bytes(0, a[1], a[2])) end
        for i = 1, steps do
          t = t + 0.05
          send(mouse_bytes(code, math.floor(a[1] + (a[3] - a[1]) * i / steps + 0.5),
            math.floor(a[2] + (a[4] - a[2]) * i / steps + 0.5)))
        end
        if call == "drag" then send(mouse_bytes(0, a[3], a[4], true)) end
      elseif call == "wheel" then -- x, y, notches (negative is down)
        label(a[3] < 0 and "wheel down" or "wheel up")
        for _ = 1, math.abs(a[3]) do
          send(mouse_bytes(a[3] < 0 and 65 or 64, a[1], a[2]))
          t = t + 0.06
        end
      elseif call == "hold" then
        label("hold " .. a[1])
        send(key_bytes(a[1], 1))
        t = t + a[2]
        send(key_bytes(a[1], 3))
      elseif call == "paste" then
        label("paste")
        send("\27[200~" .. args:sub(2, -2):gsub("\\n", "\n") .. "\27[201~")
      elseif call == "resize" then
        label("resize")
        send(function(term) term.cols, term.rows = a[1], a[2] end)
      else
        error("unknown input: " .. call)
      end
      pos = call_end
    else
      local word = text:match("^%S+", pos)
      pos = pos + #word
      if tonumber(word) then
        t = t + tonumber(word)
      else
        label(word)
        send(key_bytes(word, 1))
        t = t + 0.03
        send(key_bytes(word, 3))
      end
    end
  end
  return events, labels, t
end

-- tui.console prints to the recorded screen as well, in color.
local console_output, console_width
for name, value in pairs(tui.Console.new({ color_system = "truecolor", is_tty = true,
  write_fn = function(data, len)
    if console_output then
      console_output(type(data) == "string" and data or ffi.string(data, len))
    end
    return len
  end })) do
  tui.console[name] = value
end
function tui.console:get_size() return 24, console_width or 80 end

-- Recording --------------------------------------------------------------------------------------

local function new_recording()
  return { styles = {}, style_index = {}, rows = {}, row_index = {}, frames = {}, pixels = {} }
end

local function style_of(rec, fg, bg, attrs)
  local key = fg .. "," .. bg .. "," .. attrs
  local index = rec.style_index[key]
  if not index then
    index = #rec.styles
    rec.styles[index + 1] = { fg, bg, attrs }
    rec.style_index[key] = index
  end
  return index
end

-- Moving pictures with smooth edges have thousands of colors. They keep 32 steps per channel.
local coarse = false
local function plain(color)
  if coarse and bit.band(color, 0x02000000) ~= 0 then
    color = bit.bor(bit.band(color, 0x02f8f8f8), 0x040404)
  end
  return color >= 0 and color or color + 2 ^ 32
end

-- A row is { style, text, style, text, ... }; equal rows are kept once.
local function row_of(rec, buffer, y)
  local row, text, last = {}, {}, nil
  local skip = 0
  for x = 1, buffer.width do
    local cell = buffer:get_cell(x, y)
    if skip > 0 then
      skip = skip - 1
    else
      local style = style_of(rec, plain(tonumber(cell.fg)), plain(tonumber(cell.bg)), cell.attrs)
      if style ~= last then
        if last then row[#row + 1], row[#row + 2] = last, table.concat(text) end
        text, last = {}, style
      end
      local glyph = cell.ch_len > 0 and ffi.string(cell.ch, cell.ch_len) or " "
      text[#text + 1] = glyph
      if cell.width == 2 then skip = 1 end
    end
  end
  row[#row + 1], row[#row + 2] = last, table.concat(text)
  local key = table.concat(row, "\1")
  local index = rec.row_index[key]
  if not index then
    index = #rec.rows
    rec.rows[index + 1] = row
    rec.row_index[key] = index
  end
  return index
end

local function snapshot(rec, buffer)
  local rows = {}
  for y = 1, buffer.height do rows[y] = row_of(rec, buffer, y) end
  return rows
end

local current -- The run that is going on: { rec, term, ... }

local real_draw = Renderer.draw
Renderer.draw = function(self, size, draw_fn)
  local buffer = self.curr
  local placed = {}
  if current then current.placed = placed end
  local ok, err, errno = real_draw(self, size, draw_fn)
  if current then current.on_frame(buffer, placed) end
  return ok, err, errno
end

-- Images, for mode: pixels.
local images = {}
local upload, update, place = ImageManager.upload_rgba, ImageManager.update_rgba, ImageManager.place
local function bytes_of(data, w, h)
  return type(data) == "string" and data or ffi.string(data, w * h * 4)
end
ImageManager.upload_rgba = function(self, data, w, h, opts)
  local id, err = upload(self, data, w, h, opts)
  if id and current then images[id] = { w = w, h = h, data = bytes_of(data, w, h) } end
  return id, err
end
ImageManager.update_rgba = function(self, id, data, w, h, opts)
  if current then images[id] = { w = w, h = h, data = bytes_of(data, w, h) } end
  return update(self, id, data, w, h, opts)
end
ImageManager.place = function(self, id, x, y, cols, rows, opts)
  if current and current.placed then
    current.placed[#current.placed + 1] = { x = x, y = y, cols = cols, rows = rows, image = images[id] }
  end
  return place(self, id, x, y, cols, rows, opts)
end

local function fake_terminal(example, events, stop_at)
  local term = { cols = example.cols, rows = example.rows, next_event = 1 }
  function term:get_size() return self.rows, self.cols, self.cols * CELL_W, self.rows * CELL_H end
  function term:enter_raw_mode() return true end
  function term:exit_raw_mode() return true end
  function term:close() return true end
  function term:write_all(data, len)
    local text = type(data) == "string" and data:sub(1, len) or ffi.string(data, len)
    if current.on_write then current.on_write(text) end
    return len
  end
  function term:poll_events(timeout)
    if example.realtime then ffi.C.poll(nil, 0, 4) end
    local event = events[self.next_event]
    local wake = timeout and timeout >= 0 and clock + math.max(timeout, 0.2) / 1000 or math.huge
    if event and 1000 + event[1] <= wake then
      clock = math.max(clock, 1000 + event[1])
      self.next_event = self.next_event + 1
      if type(event[2]) == "function" then
        event[2](self)
        return "resize"
      end
      return "input", event[2]
    end
    clock = math.min(wake, 1000 + stop_at)
    if clock >= 1000 + stop_at then return "signal", 15 end
    return nil
  end
  return term
end

-- Time only passes on the recorder's clock, also while an example sleeps.
function tui.sleep(seconds) clock = clock + seconds end
tui.timer.sleep = tui.sleep

local CALLBACKS = { "load", "update", "draw", "keypressed", "keyreleased", "textinput", "pasted",
  "mousepressed", "mousereleased", "mousemoved", "wheelmoved", "resize", "focus" }
local library_quit = tui.quit
local STOPPED = {}

local real_run, real_raw_run = tui.run, tui.raw.run
local real_print = print

local function with_recorder(opts, app)
  local given = opts
  opts = {}
  for name, value in pairs(given or {}) do opts[name] = value end
  local mode = current.example.mode
  opts.terminal = current.term
  if app == nil then
    opts.exit = false
    opts.caps = { kgp = mode == "pixels", kitty_keyboard = true, truecolor = true,
      blitter = mode == "pixels" and "kgp" or (mode ~= "shell" and mode) or "octant",
      octants = true }
    opts.image_manager_opts = { tmux_mode = false }
  end
  return opts
end

function tui.run(opts, app)
  local options = with_recorder(opts, app)
  local code, err
  if app ~= nil then
    code, err = real_raw_run(options, app)
    if not code and err ~= "signal" then error(err, 0) end
  else
    code, err = real_run(options)
  end
  if err and err ~= "signal" then error(err, 0) end
  -- The process would end here, and so would the example.
  if not (opts and opts.exit == false) then error(STOPPED, 0) end
  return code, err
end
tui.raw.run = function(opts, app)
  if app == nil then opts, app = {}, opts end
  return tui.run(opts, app)
end

-- Runs an example once. `on_frame(buffer, placed)` gets every frame.
local function run_once(example, events, stop_at, hooks)
  clock = 1000
  math.randomseed(example.seed or 7)
  images = {}
  for _, name in ipairs(CALLBACKS) do tui[name] = nil end
  tui.quit = library_quit
  tui.setBackgroundColor()
  current = { example = example, on_frame = hooks.on_frame, on_write = hooks.on_write }
  current.term = fake_terminal(example, events, stop_at)
  local chunk, err = loadstring(example.code, "@" .. example.name .. ".lua")
  if not chunk then error(err, 0) end
  _G.print = hooks.print or function() end
  local ok
  ok, err = xpcall(chunk, function(e) return e == STOPPED and e or debug.traceback(tostring(e), 2) end)
  _G.print = real_print
  local term = current.term
  current = nil
  if not ok and err ~= STOPPED then error(err, 0) end
  return term
end

local function same(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

local function pixel_list(rec, placed)
  local list = {}
  for i, p in ipairs(placed) do
    rec.pixels[#rec.pixels + 1] = { w = p.image.w, h = p.image.h, data = p.image.data }
    list[i] = { p.x, p.y, p.cols, p.rows, #rec.pixels - 1 }
  end
  return list
end

local function record_play(example, rec)
  clock = 1000
  local events, labels, stop_at = parse_script(example.play or tostring(example.at or 0.2))
  local min_gap = 1 / (example.fps or 12) - 0.004
  local last_time, pending
  local frames = rec.frames

  local function add(t, rows, width, pixels)
    local last = frames[#frames]
    if last and same(last.rows, rows) and last.width == width and not (pixels and pixels[1]) then return end
    if last and t - last.t < min_gap then
      last.rows, last.width, last.pixels = rows, width, pixels
    else
      frames[#frames + 1] = { t = t, rows = rows, width = width, pixels = pixels }
    end
  end

  local hooks = {}
  if example.mode == "shell" then
    local screen = VtScreen.new({ cols = example.cols, rows = example.rows, scrollback = 0 })
    local buffer = Buffer.new(example.cols, example.rows)
    local function show()
      buffer:clear()
      screen:render(buffer, { x = 1, y = 1, width = example.cols, height = example.rows })
      add(clock - 1000, snapshot(rec, buffer), nil)
    end
    screen:feed(PROMPT .. (example.command or "luajit app.lua"))
    show()
    clock = 1000
    screen:feed("\r\n")
    hooks.on_write = function(text)
      screen:feed(text)
      show()
    end
    hooks.print = function(...)
      local parts = { ... }
      for i = 1, select("#", ...) do parts[i] = tostring(parts[i]) end
      screen:feed(table.concat(parts, "\t"):gsub("\n", "\r\n") .. "\r\n")
      show()
    end
    hooks.on_frame = function() end
    hooks.console = function(text)
      screen:feed((text:gsub("\r?\n", "\r\n")))
      show()
    end
    hooks.done = function()
      screen:feed(PROMPT)
      show()
    end
  else
    hooks.on_frame = function(buffer, placed)
      if clock < 1000 + (example.from or 0) then return end
      add(clock - 1000 - (example.from or 0), snapshot(rec, buffer), buffer.width,
        example.mode == "pixels" and placed[1] and placed or nil)
    end
  end
  console_output, console_width = hooks.console, example.cols
  run_once(example, events, stop_at, hooks)
  if hooks.done then hooks.done() end
  console_output = nil
  -- Images are large, so only the last frame has them.
  for i, frame in ipairs(frames) do
    frame.pixels = frame.pixels and (example.play == nil and i == #frames or example.keep_pixels)
      and pixel_list(rec, frame.pixels) or nil
  end
  if example.play == nil then rec.frames = { frames[#frames] } end
  rec.frames[1].t = 0
  rec.labels = labels
  rec.length = stop_at - (example.from or 0)
end

-- Follows every input from every screen, so that the reader can use the example.
local function record_explore(example, rec)
  local inputs = {}
  for token in example.explore:gmatch("%S+") do inputs[#inputs + 1] = token end
  local limit = checking and 2 or example.states or 90
  local states, index, paths, edges = {}, {}, {}, {}

  local function visit(path)
    local events, _, stop_at = parse_script("0.1 " .. table.concat(path, " 0.05 ") .. " 0.25")
    local last
    run_once(example, events, stop_at, { on_frame = function(buffer) last = snapshot(rec, buffer) end })
    local key = table.concat(last, ",")
    if index[key] then return index[key] - 1 end
    if #states >= limit then return nil end
    states[#states + 1] = { rows = last }
    index[key] = #states
    paths[#states], edges[#states] = path, {}
    return #states - 1
  end

  visit({})
  local i = 1
  while i <= #states do
    for n, input in ipairs(inputs) do
      local path = tui.tbl.copy(paths[i])
      path[#path + 1] = input
      edges[i][n] = visit(path) or i - 1
    end
    i = i + 1
  end
  rec.frames, rec.inputs, rec.edges = states, inputs, edges
  if #states >= limit and not checking then io.stderr:write(example.name, ": stopped at ", limit, " screens\n") end
end

-- Files ------------------------------------------------------------------------------------------

local function load_example(name)
  local source = assert(tui.fs.read(EXAMPLES .. name .. ".lua"))
  local example = { name = name, cols = 60, rows = 12 }
  local shown = {}
  for _, line in ipairs(tui.str.lines(source)) do
    local key, value = line:match("^%s*%-%-@%s*(%w+):%s*(.-)%s*$")
    if key == "size" then
      example.cols, example.rows = value:match("(%d+)x(%d+)")
      example.cols, example.rows = tonumber(example.cols), tonumber(example.rows)
    elseif key then
      example[key] = tonumber(value) or value
    else
      shown[#shown + 1] = line
    end
  end
  if example.play then example.play = tostring(example.play) end
  example.shown = tui.str.trimEnd(table.concat(shown, "\n"):gsub("^%s*\n", ""))
  example.code = example.shown
  if example.wrap == "draw" then
    example.code = "local tui = require(\"cursed\")\n\nfunction tui.draw()\n"
      .. tui.str.indent(example.shown, 2) .. "\nend\n\ntui.run()"
  end
  return example
end

local function hex(data)
  return (data:gsub(".", function(c) return ("%02x"):format(c:byte()) end))
end

local function record(name)
  local example = load_example(name)
  if checking and example.realtime then return end -- these start other programs
  local rec = new_recording()
  coarse = example.coarse == "yes"
  if example.cwd then assert(ffi.C.cursed_chdir(example.cwd) == 0) end
  if example.explore then record_explore(example, rec) else record_play(example, rec) end
  if checking then return end
  local pixels = {}
  for i, p in ipairs(rec.pixels) do
    local path = ("%s/%s.%d.rgba"):format(TMP, name, i)
    tui.fs.write(path, p.data)
    pixels[i] = { w = p.w, h = p.h, path = path }
  end
  local frames = {}
  for i, frame in ipairs(rec.frames) do
    frames[i] = { frame.t and tui.math.round(frame.t, 2) or 0, tui.json.array(frame.rows), frame.pixels }
  end
  return {
    name = name, code = example.shown, full = example.code, wrap = example.wrap, title = example.title,
    command = example.command, cols = example.cols, rows = example.rows, mode = example.mode,
    styles = tui.json.array(rec.styles), lines = tui.json.array(rec.rows), frames = tui.json.array(frames),
    labels = rec.labels and tui.json.array(rec.labels), length = rec.length,
    inputs = rec.inputs, edges = rec.edges, pixels = tui.json.array(pixels),
  }
end

local out = assert(arg[1], "usage: luajit docs/src/record.lua out.json [name...]")
local names = { unpack(arg, 2) }
if #names == 0 then
  local _, files = tui.fs.list(EXAMPLES)
  for _, file in ipairs(files) do
    if tui.fs.extension(file) == "lua" then names[#names + 1] = tui.fs.stem(file) end
  end
end

local result, failed = {}, 0
for _, name in ipairs(names) do
  local started = real_clock()
  local ok, value = xpcall(record, debug.traceback, name)
  current = nil
  _G.print = real_print
  ffi.C.cursed_chdir(ROOT)
  if ok then
    result[name] = value
    local took = real_clock() - started
    if took > 2 then io.stderr:write(("%s: %.1f s\n"):format(name, took)) end
  else
    failed = failed + 1
    io.stderr:write("FAILED ", name, ": ", tostring(value), "\n")
  end
end
if not checking then assert(tui.fs.write(out, tui.json.encode(result))) end
io.stderr:write(#names - failed, " of ", #names, " examples recorded\n")
os.exit(failed == 0 and 0 or 1)
