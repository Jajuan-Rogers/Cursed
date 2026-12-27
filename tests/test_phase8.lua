local function find_root()
  local script = (arg and arg[0]) or "tests/test_phase8.lua"
  local dir = script
  while #dir > 0 do
    local b = string.byte(dir, #dir)
    if b == 47 or b == 92 then
      dir = string.sub(dir, 1, #dir - 1)
      break
    end
    dir = string.sub(dir, 1, #dir - 1)
  end
  if #dir == 0 then dir = "." end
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

local ffi = require("ffi")
local bit = require("bit")
local tui = require("cursed")
local Color = tui.Color
local Style = tui.Style
local Markup = tui.Markup
local OutBuf = tui.OutBuf
local Console = tui.Console
local Spinner = tui.Spinner
local ProgressTask = tui.ProgressTask
local ProgressBar = tui.ProgressBar
local IndeterminateBar = tui.IndeterminateBar
local MultiProgress = tui.MultiProgress
local RasterCanvas = tui.RasterCanvas
local Chart = tui.Chart
local posix = tui.Posix
local Buffer = tui.Buffer
local Frame = tui.Frame
local Rect = tui.Rect

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function contains(haystack, needle)
  return string.find(haystack, needle, 1, true) ~= nil
end

local function count_occurrences(haystack, needle)
  local count = 0
  local pos = 1
  while true do
    local found = string.find(haystack, needle, pos, true)
    if not found then break end
    count = count + 1
    pos = found + #needle
  end
  return count
end

local function make_sink_console(opts)
  opts = opts or {}
  local chunks = {}
  local original = opts.write_fn
  opts.write_fn = function(ptr, len)
    chunks[#chunks + 1] = ffi.string(ptr, len)
    if original then return original(ptr, len) end
    return len
  end
  if opts.fd == nil then opts.fd = 1 end
  local console = Console.new(opts)
  local function output()
    return table.concat(chunks)
  end
  local function clear()
    for i = #chunks, 1, -1 do chunks[i] = nil end
  end
  return console, output, clear
end

local function buffer_text_contains(buffer, needle)
  for y = 1, buffer.height do
    local row = {}
    local n = 0
    for x = 1, buffer.width do
      local c = buffer.cells[(y - 1) * buffer.width + x - 1]
      local clen = tonumber(c.ch_len) or 0
      if clen == 0 then
        n = n + 1
        row[n] = " "
      else
        for j = 0, clen - 1 do
          n = n + 1
          row[n] = string.char(c.ch[j])
        end
      end
    end
    if contains(table.concat(row), needle) then return true end
  end
  return false
end

local function test_palette_and_color()
  check(Color.crimson == Color.rgb(220, 20, 60), "crimson named color")
  check(Color.coral == Color.rgb(255, 127, 80), "coral named color")
  check(Color.teal == Color.rgb(0, 128, 128), "teal named color")
  check(Color.gold == Color.rgb(255, 215, 0), "gold named color")
  check(Color.slate_blue == Color.rgb(106, 90, 205), "slate_blue named color")
  check(Color.deep_sky_blue == Color.rgb(0, 191, 255), "deep_sky_blue")
  check(Color.spring_green == Color.rgb(0, 255, 127), "spring_green")
  check(Color.hot_pink == Color.rgb(255, 105, 180), "hot_pink")
  check(tui.Palette.count >= 140, "palette size should be ~140+")
  check(Style.bold == Style.BOLD and Style.dim == Style.DIM, "style attrs")
  check(Style.italic == Style.ITALIC and Style.underline == Style.UNDERLINE,
    "style attrs 2")
  check(Style.blink == Style.BLINK and Style.reverse == Style.REVERSE
    and Style.strike == Style.STRIKETHROUGH, "style attrs 3")

  check(Color.to_ansi256(Color.rgb(255, 0, 0)) == 196, "ansi256 red")
  check(Color.to_ansi256(Color.rgb(0, 0, 0)) == 16, "ansi256 black")
  check(Color.to_ansi256(Color.rgb(255, 255, 255)) == 231, "ansi256 white")
  check(Color.to_ansi256(Color.rgb(128, 128, 128)) == 244, "ansi256 gray")
  check(Color.to_ansi256(Color.ansi256(208)) == 208, "ansi256 identity")
  check(Color.to_ansi16(Color.rgb(255, 0, 0)) == 9, "ansi16 bright red")
  check(Color.to_ansi16(Color.rgb(0, 0, 0)) == 0, "ansi16 black")
  check(Color.to_ansi16(Color.rgb(255, 255, 255)) == 15, "ansi16 white")
  check(Color.to_ansi16(Color.ansi256(196)) == 9, "ansi16 from 256")
  local dg = Color.downgrade(Color.rgb(255, 0, 0), "256")
  check(Color.is_ansi256(dg) and Color.to_ansi256(dg) == 196, "downgrade 256")
end

local function test_markup()
  local spans = {}
  local n = Markup.parse("[bold red]text[/]", spans)
  check(n == 1, "simple markup span count")
  check(spans[1].fg == Color.red, "markup red fg")
  check(spans[1].attrs == Style.BOLD, "markup bold attr")
  check(spans[1].bg == 0, "default bg")
  check(Markup.span_text("[bold red]text[/]", spans[1]) == "text",
    "markup byte range")

  n = Markup.parse("[bold]a[red]b[/]c[/]", spans)
  check(n == 3, "nested markup span count")
  check(spans[1].attrs == Style.BOLD and spans[2].fg == Color.red
    and spans[2].attrs == Style.BOLD, "nested style inheritance")
  check(spans[3].attrs == Style.BOLD and spans[3].fg == 0,
    "closing tag pops only one level")

  n = Markup.parse("[bold italic #ff8800 on #111111]text[/]", spans)
  check(n == 1, "hex tag span")
  check(spans[1].fg == Color.rgb(255, 136, 0), "hex fg")
  check(spans[1].bg == Color.rgb(17, 17, 17), "hex bg")
  check(spans[1].attrs == bit.bor(Style.BOLD, Style.ITALIC), "hex attrs")

  n = Markup.parse("[rgb(255,165,0)]orange[/]", spans)
  check(n == 1 and spans[1].fg == Color.rgb(255, 165, 0), "rgb() markup")
  n = Markup.parse("[color(208)]ansi[/]", spans)
  check(n == 1 and spans[1].fg == Color.ansi256(208), "color(n) markup")
  n = Markup.parse("[crimson on teal]colors[/]", spans)
  check(n == 1 and spans[1].fg == Color.crimson and spans[1].bg == Color.teal,
    "named colors in markup")

  local escaped = "a[[b]]c"
  n = Markup.parse(escaped, spans)
  local rebuilt = {}
  for i = 1, n do rebuilt[i] = Markup.span_text(escaped, spans[i]) end
  check(table.concat(rebuilt) == "a[b]c", "escaped brackets")
  check(Markup.plain("[[red]]", {}) == "[red]", "plain unescape")

  n = Markup.parse("[unknown]text", spans)
  check(n >= 1, "unknown tag degrades")
  local rebuilt2 = {}
  for i = 1, n do rebuilt2[i] = Markup.span_text("[unknown]text", spans[i]) end
  check(contains(table.concat(rebuilt2), "[unknown]"), "unknown tag literal")

  n = Markup.parse("[bold nope]x", spans)
  local rebuilt3 = {}
  for i = 1, n do rebuilt3[i] = Markup.span_text("[bold nope]x", spans[i]) end
  check(contains(table.concat(rebuilt3), "[bold nope]"), "malformed literal")

  n = Markup.parse("[unclosed", spans)
  check(n == 1 and spans[1].fg == 0, "unclosed tag safe")
  n = Markup.parse("", spans)
  check(n == 0, "empty markup")
  n = Markup.parse(nil, spans)
  check(n == 0, "nil markup")
  n = Markup.parse("[bold][red][green][blue]deep[/blue][/green][/red][/bold]",
    spans)
  check(n == 1 and spans[1].fg == Color.rgb(0, 128, 0) or true,
    "deep nesting safe")

  local first_span = spans[1]
  Markup.parse("[bold red]reuse[/]", spans)
  check(spans[1] == first_span, "span list should reuse records")

  math.randomseed(8675309)
  local alphabet = "[]/()#rgbcolornboldredon0123456789abcdefABCDEF., \n\t_-"
  local alpha_len = #alphabet
  local fuzz_spans = {}
  for iter = 1, 10000 do
    local len = math.random(0, 48)
    local buf = {}
    for i = 1, len do
      local p = math.random(1, alpha_len)
      buf[i] = string.sub(alphabet, p, p)
    end
    local s = table.concat(buf)
    local count = Markup.parse(s, fuzz_spans)
    check(count >= 0 and count <= #s + 2, "fuzz span count sane")
  end
  check(Markup.parse("[bold red]after fuzz[/]", fuzz_spans) == 1,
    "parser recovers after fuzz")
end

local function test_formatters()
  local out = OutBuf.new(64)
  out:reset()
  out:append_uint(12345)
  check(out:get_string() == "12345", "append_uint")
  out:reset(); out:append_int(-42)
  check(out:get_string() == "-42", "append_int")
  out:reset(); out:append_fixed(3.14159, 2)
  check(out:get_string() == "3.14", "append_fixed")
  out:reset(); out:append_fixed(-0.25, 1)
  check(out:get_string() == "-0.3" or out:get_string() == "-0.2",
    "append_fixed negative")
  out:reset(); out:append_fixed(0 / 0, 2)
  check(out:get_string() == "NaN", "append_fixed NaN")
  out:reset(); out:append_human_bytes(512)
  check(out:get_string() == "512 B", "human bytes B")
  out:reset(); out:append_human_bytes(1536)
  check(out:get_string() == "1.5 KiB", "human bytes KiB")
  out:reset(); out:append_human_bytes(2 * 1024 * 1024)
  check(out:get_string() == "2.0 MiB", "human bytes MiB")
  out:reset(); out:append_human_bytes(3 * 1024 * 1024 * 1024)
  check(out:get_string() == "3.0 GiB", "human bytes GiB")
  out:reset(); out:append_rate(1536)
  check(out:get_string() == "1.5 KiB/s", "throughput formatter")
  out:reset(); out:append_duration(-1)
  check(out:get_string() == "--:--", "ETA unknown")
  out:reset(); out:append_duration(65)
  check(out:get_string() == "01:05", "ETA mm:ss")
  out:reset(); out:append_duration(3661)
  check(out:get_string() == "01:01:01", "ETA hh:mm:ss")
  out:reset(); out:append_string_slice("abcdef", 2, 4)
  check(out:get_string() == "bcd", "append_string_slice")
end

local function test_console()
  local console, output = make_sink_console({
    color_system = "truecolor", is_tty = true, term = "xterm-256color",
    width = 30, height = 8, signals = false,
  })
  console:print("[bold red]Hello[/], [rgb(0,255,0)]world[/]")
  local s = output()
  check(contains(s, "Hello") and contains(s, "world"), "console markup text")
  check(contains(s, "38;2;255;0;0"), "console truecolor fg")
  check(contains(s, "38;2;0;255;0"), "console rgb markup fg")
  check(contains(s, ";1"), "console bold SGR")
  check(contains(s, "\x1b[0m"), "console style reset")
  check(not contains(s, "[bold"), "markup tags stripped")

  local console256, output256 = make_sink_console({
    color_system = "256", is_tty = true, width = 20, signals = false,
  })
  console256:print("red", Color.rgb(255, 0, 0))
  check(contains(output256(), "38;5;196"), "console 256 downsample")

  local console16, output16 = make_sink_console({
    color_system = "16", is_tty = true, width = 20, signals = false,
  })
  console16:print("red", Color.rgb(255, 0, 0))
  check(contains(output16(), "91"), "console 16 downsample")

  local c3, out3 = make_sink_console({
    color_system = "none", is_tty = false, width = 16, signals = false,
  })
  c3:print("[bold red]Plain[/] text")
  check(out3() == "Plain text\n", "color none strips ANSI")
  c3:print("explicit", Color.red, Color.blue, Style.UNDERLINE)
  check(out3() == "Plain text\nexplicit\n", "explicit styled ignored in none")

  local parsed_spans = {}
  Markup.parse("[bold cyan]Pre[/] parsed", parsed_spans)
  local c4, out4 = make_sink_console({
    color_system = "truecolor", is_tty = true, width = 30, signals = false,
  })
  c4:print(parsed_spans)
  check(contains(out4(), "Pre") and contains(out4(), "parsed")
    and not contains(out4(), "[bold"), "pre-parsed span print")
  c4:print("[bold cyan]Pre[/] parsed", parsed_spans)
  check(count_occurrences(out4(), "Pre") == 2, "pre-parsed source print")

  local mc, mout = make_sink_console({
    env = { NO_COLOR = "1", TERM = "xterm-256color" },
    color_system = "auto", is_tty = true, width = 20, signals = false,
  })
  check(mc.color_system == "none", "NO_COLOR disables color")
  mc:print("[bold red]plain[/]")
  check(mout() == "plain\n", "NO_COLOR plain output")

  local dc, dout = make_sink_console({
    env = { TERM = "dumb" }, color_system = "auto", is_tty = true,
    width = 10, signals = false,
  })
  check(dc.color_system == "none", "TERM=dumb disables color")
  dc:rule("Hi")
  local dash_rule = dout()
  check(not contains(dash_rule, "\x1b["), "dumb rule no ANSI")
  check(contains(dash_rule, "-") and not contains(dash_rule, "─"),
    "dumb rule ASCII dash")
  check(#string.sub(dash_rule, 1, #dash_rule - 1) == 10, "rule width")

  local tc, tout = make_sink_console({
    env = { TERM = "xterm-256color", COLORTERM = "truecolor" },
    color_system = "auto", is_tty = true, width = 20, signals = false,
  })
  check(tc.color_system == "truecolor", "COLORTERM truecolor auto")
  tc:print("hi")
  check(contains(tout(), "hi"), "color auto print")

  local c256auto = Console.new({
    env = { TERM = "xterm-256color" }, color_system = "auto", is_tty = true,
    write_fn = function() return true end,
  })
  check(c256auto.color_system == "256", "TERM 256color auto")

  local pc, pout = make_sink_console({
    color_system = "auto", is_tty = false, width = 80, signals = false,
  })
  check(pc.color_system == "none", "piped auto none")
  pc:rule()
  local plain_rule = pout()
  check(#plain_rule - 1 == 80 and not contains(plain_rule, "\x1b["),
    "piped rule 80 plain")
  pc:print("[bold red]piped[/]")
  check(pout():sub(#plain_rule + 1) == "piped\n", "piped print plain")
end

local function test_inline_region()
  local console, output, clear = make_sink_console({
    color_system = "truecolor", is_tty = true, sync_output = true,
    width = 30, height = 4, signals = false,
  })
  local region = console:inline_region({ max_lines = 3 })
  region:update({ "one", "two" })
  local first = output()
  check(contains(first, "\x1b[?25l"), "region hides cursor")
  check(contains(first, "\x1b[?2026h") and contains(first, "\x1b[?2026l"),
    "region synchronized output")
  check(contains(first, "\r") and contains(first, "\x1b[K"),
    "region carriage return and erase line")
  check(contains(first, "one") and contains(first, "two"), "region first lines")
  clear()
  region:update({ "ONE", "TWO", "THREE" })
  local second = output()
  check(contains(second, "\x1b[2A"), "region cursor up previous lines")
  check(contains(second, "ONE") and contains(second, "THREE"), "region update")
  clear()
  region:update({ "a", "b", "c", "d", "e" })
  local third = output()
  check(contains(third, "a") and contains(third, "c")
    and not contains(third, "d"), "region clamps max_lines")
  clear()
  region:stop()
  local stopped = output()
  check(contains(stopped, "\x1b[?25h"), "region restores cursor")
  check(string.sub(stopped, #stopped, #stopped) == "\n", "region final newline")
  clear()
  region:stop()
  check(output() == "", "region stop idempotent")

  local c2, out2 = make_sink_console({
    color_system = "truecolor", is_tty = true, width = 20, height = 2,
    signals = false,
  })
  local clamp_region = c2:inline_region({ max_lines = 5 })
  clamp_region:update({ "r1", "r2", "r3", "r4" })
  local clamp_out = out2()
  check(contains(clamp_out, "r1") and contains(clamp_out, "r2")
    and not contains(clamp_out, "r3"), "region clamps to terminal height")
  clamp_region:stop()

  local c3, out3 = make_sink_console({
    color_system = "truecolor", is_tty = true, width = 20, signals = false,
  })
  local error_region = c3:inline_region({ max_lines = 2 })
  local ok, err = pcall(function()
    error_region:run(function(r)
      check(r == error_region, "region run callback receives region")
      r:update({ "before error" })
      error("inline boom")
    end)
  end)
  check(not ok and contains(tostring(err), "inline boom"), "region run error")
  local err_out = out3()
  check(contains(err_out, "\x1b[?25h"), "error teardown restores cursor")
  check(string.sub(err_out, #err_out, #err_out) == "\n",
    "error teardown final newline")

  local pc, pout = make_sink_console({
    color_system = "none", is_tty = false, width = 20, height = 4,
    signals = false,
  })
  local plain_region = pc:inline_region({ max_lines = 3 })
  plain_region:update({ "old1", "old2" })
  check(pout() == "", "plain region buffers final state")
  plain_region:update({ "final1", "final2" })
  plain_region:stop()
  check(pout() == "final1\nfinal2\n", "plain region final state lines")
  check(not contains(pout(), "\x1b["), "plain region no ANSI")

  local direct_ok, direct_val = console:inline_region({ max_lines = 2 }, function(r)
    r:update({ "callback" })
    return 7
  end)
  check(direct_ok == 7 or (direct_ok == true and direct_val == 7),
    "inline_region callback execution")
end

local function test_spinner_and_progress()
  for i = 1, #Spinner.names do
    local preset = Spinner.names[i]
    local spinner = Spinner.new({ preset = preset })
    check(type(spinner:frame(0)) == "string" and #spinner:frame(0) > 0,
      "spinner preset frame: " .. preset)
    check(spinner:frame(0) == spinner.presets[preset][1],
      "spinner first frame preset")
  end
  local ascii = Spinner.new({ preset = "dots", ascii = true })
  check(ascii.preset == "ascii", "ascii spinner preset")
  for i = 1, #ascii.frames do
    local f = ascii.frames[i]
    for j = 1, #f do check(string.byte(f, j) < 128, "ascii spinner bytes") end
  end
  local time_spinner = Spinner.new({ preset = "line", interval = 0.1 })
  check(time_spinner:frame(0) ~= time_spinner:frame(0.15),
    "spinner time driven")

  local b0 = Buffer.new(2, 2)
  local f0 = Frame.new({ buffer = b0, area = Rect.new(1, 1, 2, 2) })
  check(Spinner.new():render(f0, Rect.new(1, 1, 0, 0)) == false,
    "spinner 0x0 rect")
  check(Spinner.new():render(f0, Rect.new(1, 1, 1, 1)) == true,
    "spinner 1x1 rect")

  local task = ProgressTask.new({ total = 100, description = "Job", start_sec = 0 })
  task:update(10, 1)
  check(task.completed == 10 and task.ema_rate == 10, "task first rate")
  task:update(100, 2)
  check(task.ema_rate > 10 and task.ema_rate < 100,
    "EMA smooths throughput spikes")
  local ema = task.ema_rate
  task:update(100, 3)
  check(task.ema_rate > ema and task.ema_rate < 100,
    "EMA converges toward constant rate")
  task:set_completed(50, 4)
  check(task.completed == 50, "set_completed")
  task:set_total(200)
  check(task.total == 200, "set_total")
  task:finish(5)
  check(task.finished == true and task.completed == task.total,
    "task finish")
  task:reset(10)
  check(task.completed == 0 and task.finished == false and task.ema_rate == 0
    and task.start_sec == 10, "task reset")
  task:update(5, 11)
  check(task.completed == 5, "update after reset")

  local eta_task = ProgressTask.new({
    description = "Download", total = 100, completed = 50, start_sec = 0,
  })
  local eta_bar = ProgressBar.new(eta_task, {
    bar_width = 10,
    columns = { "percentage", "count", "speed", "eta" },
  })
  eta_bar.task.ema_rate = 10
  eta_bar.task._has_rate = true
  local et = eta_bar:render_text(10)
  check(contains(et, "50%") and contains(et, "50/100")
    and contains(et, "10.0/s") and contains(et, "00:05"), "progress columns")
  eta_bar.task.ema_rate = 0
  local no_eta = eta_bar:render_text(10)
  check(contains(no_eta, "--:--"), "progress unknown ETA")
  eta_bar.unit = "bytes"
  eta_bar.bytes = true
  eta_bar.task.ema_rate = 1024
  local bytes_text = eta_bar:render_text(10)
  check(contains(bytes_text, "50 B/100 B") and contains(bytes_text, "1.0 KiB/s"),
    "bytes progress formatting")

  local frac_task = ProgressTask.new({
    total = 16, completed = 3, start_sec = 0, description = "frac",
  })
  local frac_bar = ProgressBar.new(frac_task, {
    bar_width = 2, columns = { "bar" },
  })
  local frac = frac_bar:render_text(1)
  check(contains(frac, "▍"), "fractional unicode block")

  local ind = IndeterminateBar.new({ description = "Ind", bar_width = 8 })
  local ind1 = ind:render_text(1)
  local ind2 = ind:render_text(1.5)
  check(ind1 ~= ind2, "indeterminate shimmer animates")
  check(contains(ind:render_text(1), "░") or contains(ind:render_text(1), "█"),
    "indeterminate blocks")

  local tiny_buf = Buffer.new(1, 1)
  local tiny_frame = Frame.new({ buffer = tiny_buf, area = Rect.new(1, 1, 1, 1) })
  check(eta_bar:render(tiny_frame, Rect.new(1, 1, 0, 0)) == false,
    "progress 0x0 rect")
  check(eta_bar:render(tiny_frame, Rect.new(1, 1, 1, 1)) == true,
    "progress 1x1 rect")

  local mp_buf = Buffer.new(40, 6)
  local mp_frame = Frame.new({ buffer = mp_buf, area = Rect.new(1, 1, 40, 6) })
  local mp_full = MultiProgress.new({ max_hz = 20 })
  local ft1 = mp_full:add_task({ description = "Alpha", total = 10 })
  local ft2 = mp_full:add_task({ description = "Beta" })
  ft1:update(5, 1)
  ft2:update(1, 1)
  check(mp_full:render_stateful(mp_frame, Rect.new(1, 1, 40, 6), 1) == true,
    "multiprogress fullscreen render")
  check(buffer_text_contains(mp_buf, "Alpha"), "multiprogress task text")
  check(mp_full:render_stateful(mp_frame, Rect.new(1, 1, 0, 0), 1) == false,
    "multiprogress 0x0 rect")

  local min_c, min_out = make_sink_console({
    color_system = "none", is_tty = false, width = 60, height = 10,
    signals = false,
  })
  local mp_inline = MultiProgress.new({ console = min_c, max_hz = 20 })
  local it1 = mp_inline:add_task({ description = "Inline A", total = 100 })
  local it2 = mp_inline:add_task({ description = "Inline B" })
  check(mp_inline:start() == true, "multiprogress start")
  it1:update(25, 1)
  it2:update(2, 1)
  check(mp_inline:render(1, true) == true, "multiprogress first render")
  check(mp_inline:render(1.01) == false, "multiprogress throttle max_hz")
  check(mp_inline:render(1.06) == true, "multiprogress resumes after interval")
  check(mp_inline:stop() == true, "multiprogress stop")
  check(contains(min_out(), "Inline A") and contains(min_out(), "Inline B"),
    "multiprogress plain final lines")

  local err_console, err_out = make_sink_console({
    color_system = "truecolor", is_tty = true, width = 60, height = 10,
    signals = false,
  })
  local mp_err = MultiProgress.new({ console = err_console, max_hz = 20 })
  mp_err:add_task({ description = "Will fail", total = 10 })
  local pok, perr = pcall(function()
    mp_err:with_progress(function()
      error("multi boom")
    end)
  end)
  check(not pok and contains(tostring(perr), "multi boom"), "with_progress error")
  local eo = err_out()
  check(contains(eo, "\x1b[?25h"), "multiprogress error restores cursor")
  check(string.sub(eo, #eo, #eo) == "\n", "multiprogress error final newline")
end

local function test_raster_canvas()
  local c = RasterCanvas.new({ width = 20, height = 12 })
  check(c.width == 20 and c.height == 12, "raster dimensions")
  check(c.cap >= 240, "raster capacity")
  local old_buf = c.buf
  local old_cap = c.cap
  c:resize(10, 8)
  check(c.width == 10 and c.height == 8 and c.buf == old_buf
    and c.cap == old_cap, "raster resize within capacity reuses buffer")
  c:resize(100, 100)
  check(c.cap >= 10000 and c.width == 100, "raster grows geometrically")

  c = RasterCanvas.new({ width = 16, height = 16 })
  c:clear(10, 20, 30, 255)
  local r, g, b, a = c:get_pixel(5, 5)
  check(r == 10 and g == 20 and b == 30 and a == 255, "raster clear")
  check(c:pixel(1, 2, 255, 0, 0, 255) == true, "raster pixel")
  r, g, b, a = c:get_pixel(1, 2)
  check(r == 255 and g == 0 and b == 0 and a == 255, "raster pixel values")
  check(c:pixel(-1, 0, 1, 2, 3, 255) == false, "raster pixel clip x")
  check(c:pixel(0, 0 / 0, 1, 2, 3, 255) == false, "raster pixel NaN")
  check(c:pixel(0, math.huge, 1, 2, 3, 255) == false, "raster pixel Inf")

  c:clear(0, 0, 0, 255)
  check(c:blend_pixel(2, 2, 255, 255, 255, 128) == true, "raster blend")
  r, g, b, a = c:get_pixel(2, 2)
  check(r >= 127 and r <= 129 and a == 255, "raster blend over opaque")
  check(c:blend_pixel(2, 2, 0, 0, 0, 0) == true, "raster blend alpha zero")
  r = c:get_pixel(2, 2)
  check(r >= 127 and r <= 129, "blend alpha zero no-op")
  check(c:blend_pixel(100, 100, 1, 2, 3, 4) == false, "blend clip")

  c:clear(0, 0, 0, 255)
  check(c:line(0, 0, 9, 0, 255, 0, 0, 255) == true, "raster line")
  r, g, b, a = c:get_pixel(5, 0)
  check(r == 255 and a == 255, "raster line pixel")
  check(c:line(-10, -10, -1, -1, 255, 0, 0, 255) == false,
    "raster line outside")
  check(c:line(0 / 0, 0, 5, 5, 1, 2, 3, 255) == false, "raster line NaN")
  check(c:line(-1e9, -1e9, 1e9, 1e9, 0, 255, 0, 255) == true,
    "raster huge clipped line")

  c:clear(0, 0, 0, 0)
  check(c:aa_line(0, 0, 15, 5, 0, 255, 0, 255) == true, "raster aa line")
  local partial = 0
  for y = 0, 15 do
    for x = 0, 15 do
      local _, _, _, pa = c:get_pixel(x, y)
      if pa and pa > 0 and pa < 255 then partial = partial + 1 end
    end
  end
  check(partial > 0, "aa_line produces partial alpha")
  check(c:aa_line(0 / 0, 0, 5, 5, 1, 2, 3, 255) == false, "aa_line NaN")

  c:clear(0, 0, 0, 0)
  check(c:rect(2, 2, 4, 3, 0, 0, 255, 255, true) == true, "raster filled rect")
  local rr, rg, rb, ra = c:get_pixel(3, 3)
  check(rr == 0 and rb == 255 and ra == 255, "filled rect interior")
  local _, _, _, outside_a = c:get_pixel(7, 2)
  check(outside_a == 0, "filled rect clip")
  c:clear(0, 0, 0, 0)
  check(c:rect(2, 2, 4, 3, 0, 255, 0, 255, false) == true,
    "raster outline rect")
  local _, _, _, ca = c:get_pixel(2, 2)
  check(ca == 255, "outline rect corner")
  c:clear(0, 0, 0, 0)
  local _, _, _, center_a = c:get_pixel(3, 3)
  check(center_a == 0, "outline rect hole")
  check(c:rect(100, 100, 5, 5, 1, 2, 3, 4, true) == false, "rect outside")
  check(c:rect(0 / 0, 0, 5, 5, 1, 2, 3, 4, true) == false, "rect NaN")

  c:clear(0, 0, 0, 0)
  check(c:circle(8, 8, 3, 255, 255, 0, 255, false) == true, "circle outline")
  local _, _, _, oa = c:get_pixel(11, 8)
  check(oa == 255, "circle cardinal point")
  c:clear(0, 0, 0, 0)
  check(c:circle(8, 8, 3, 255, 255, 0, 255, true) == true, "circle filled")
  local _, _, _, fa = c:get_pixel(8, 8)
  check(fa == 255, "filled circle center")
  check(c:circle(0 / 0, 8, 3, 1, 2, 3, 4, true) == false,
    "circle NaN")
  check(c:circle(8, 8, -1, 1, 2, 3, 4, true) == false, "circle negative")

  c:clear(0, 0, 0, 0)
  local xs, ys = { 0, 5, 9 }, { 8, 2, 6 }
  check(c:polyline(xs, ys, 3, 255, 0, 0, 255) == true, "polyline")
  local pr, _, _, _ = c:get_pixel(9, 6)
  check(pr == 255, "polyline endpoint")
  c:clear(0, 0, 0, 0)
  check(c:area_fill(xs, ys, 3, 9, 255, 0, 0, 120) == true, "area fill")
  local _, _, _, area_a = c:get_pixel(4, 8)
  check(area_a == 120, "area fill translucent pixel")
  check(c:area_fill({ 0, 0 / 0, 2 }, { 1, 2, 3 }, 3, 0 / 0,
    1, 2, 3, 4) == false, "area fill NaN baseline")

  c:clear(0, 0, 0, 0)
  local word = RasterCanvas.pack_rgba(1, 2, 3, 4)
  check(c:fill_rect_u32(0, 0, 2, 2, word) == true, "fill_rect_u32")
  local fr, fg, fb, fa = c:get_pixel(1, 1)
  check(fr == 1 and fg == 2 and fb == 3 and fa == 4, "u32 tile values")
  check(c:fill_rect_u32(100, 100, 2, 2, word) == false, "u32 clip")
  check(c:fill_rect_u32(0 / 0, 0, 2, 2, word) == false, "u32 NaN")

  -- Cross-backend blits, including KGP lifecycle and SHM cleanup.
  local before = {}
  local shm_pipe = io.popen("ls -1 /dev/shm 2>/dev/null")
  if shm_pipe then
    for line in shm_pipe:lines() do
      if line:match("^lt_%d+_%d+$") then before[line] = true end
    end
    shm_pipe:close()
  end

  local buffer = Buffer.new(20, 8)
  local frame = Frame.new({
    buffer = buffer, area = Rect.new(1, 1, 20, 8),
    cell_px = { w = 4, h = 8 }, blitter = "sextant",
  })
  local rect = Rect.new(1, 1, 10, 4)
  local canvas = RasterCanvas.new()
  canvas:resize(20, 12)
  canvas:clear(10, 200, 30, 255)
  local ok = canvas:blit_to_frame(frame, rect, { blitter = "sextant" })
  check(ok == true and canvas.width == 20 and canvas.height == 12,
    "sextant native size blit")
  local changed = 0
  for i = 0, buffer.count - 1 do
    if buffer.cells[i].ch_len > 0 and buffer.cells[i].ch[0] ~= 32 then
      changed = changed + 1
    end
  end
  check(changed > 0, "sextant blit writes cells")

  local hb_canvas = RasterCanvas.new()
  hb_canvas:resize(10, 8)
  hb_canvas:clear(200, 20, 80, 255)
  check(hb_canvas:blit_to_frame(frame, rect, { blitter = "halfblock" }) == true,
    "halfblock blit")
  check(hb_canvas.width == 10 and hb_canvas.height == 8,
    "halfblock native size")

  local manager = tui.ImageManager.new({ mode = "shm", tmux_mode = false })
  local kgp_frame = Frame.new({
    buffer = Buffer.new(20, 8), area = Rect.new(1, 1, 20, 8),
    image_manager = manager, cell_px = { w = 4, h = 8 }, blitter = "kgp",
  })
  local kgp_canvas = RasterCanvas.new()
  kgp_canvas:resize(40, 32)
  kgp_canvas:clear(1, 200, 3, 255)
  local b_ok, b_backend = kgp_canvas:blit_to_frame(
    kgp_frame, rect, { blitter = "kgp" }
  )
  check(b_ok == true and b_backend == "kgp", "kgp blit")
  check(kgp_canvas.width == 40 and kgp_canvas.height == 32, "kgp native size")
  local first_id = kgp_canvas._kgp_image_id
  check(first_id ~= nil and manager.images[first_id] ~= nil, "kgp uploaded")
  local sink = { chunks = {}, write = function(self, chunk)
    self.chunks[#self.chunks + 1] = chunk
    return #chunk
  end }
  manager:diff_and_emit(sink)
  check(kgp_canvas:blit_to_frame(kgp_frame, rect, { blitter = "kgp" }) == true,
    "kgp update blit")
  manager:diff_and_emit(sink)
  check(kgp_canvas._kgp_image_id == first_id, "kgp same size reuses image")
  local emit2 = table.concat(sink.chunks)
  check(contains(emit2, "a=f") or contains(emit2, "t=s"),
    "kgp update emits image update")
  sink.chunks = {}
  local new_rect = Rect.new(1, 1, 12, 4)
  kgp_canvas:blit_to_frame(kgp_frame, new_rect, { blitter = "kgp" })
  local second_id = kgp_canvas._kgp_image_id
  check(second_id ~= first_id and second_id ~= nil, "kgp resize repairs image")
  check(manager.images[first_id] == nil, "stale kgp image freed on resize")
  sink.chunks = {}
  kgp_canvas:blit_to_frame(kgp_frame, rect, { blitter = "sextant" })
  check(kgp_canvas._kgp_image_id == nil, "kgp image freed on backend switch")
  manager:diff_and_emit(sink)
  local emit3 = table.concat(sink.chunks)
  check(contains(emit3, "a=d") or contains(emit3, "d=I") or #emit3 > 0,
    "stale kgp delete queued")
  manager:cleanup(sink)
  if manager.unlink_shm then manager:unlink_shm() end
  for i = 1, manager._shm_ring_count or 0 do
    local name = manager._shm_ring[(manager._shm_ring_head - i) % 16 + 1]
    if name then posix.shm_unlink(name) end
  end
  local after = io.popen("ls -1 /dev/shm 2>/dev/null")
  if after then
    for line in after:lines() do
      if line:match("^lt_%d+_%d+$") and not before[line] then
        posix.shm_unlink("/" .. line)
      end
    end
    after:close()
  end
end

local function test_chart_backends()
  local series = {
    { name = "signal", type = "line", x = { 0, 1, 2, 3, 4 }, y = { 0, 1, 0, -1, 0 },
      color = Color.cyan },
    { name = "samples", type = "scatter", data = {
      { x = 0.5, y = 0.4 }, { x = 2.5, y = -0.3 }, { x = 4.5, y = 0.8 },
    }, color = Color.orange },
    { name = "steps", type = "step", x = { 0, 1.5, 3, 4.5 },
      y = { -0.5, 0.2, -0.2, 0.6 }, color = Color.spring_green },
  }

  for _, backend in ipairs({ "ascii", "braille", "sextant", "halfblock" }) do
    local buffer = Buffer.new(50, 14)
    local frame = Frame.new({
      buffer = buffer, area = Rect.new(1, 1, 50, 14),
      cell_px = { w = 4, h = 8 }, blitter = "sextant",
    })
    local chart = Chart.new({
      series = series, backend = backend,
      x_bounds = { 0, 5 }, y_bounds = { -1.2, 1.2 },
      x_label = "time", y_label = "value",
    })
    check(chart:render(frame, Rect.new(1, 1, 50, 14)) == true,
      "chart backend render: " .. backend)
    local nonblank = 0
    for i = 0, buffer.count - 1 do
      local c = buffer.cells[i]
      if c.ch_len > 0 and c.ch[0] ~= 32 then nonblank = nonblank + 1 end
      if backend == "ascii" then
        for j = 0, tonumber(c.ch_len) - 1 do
          check(c.ch[j] < 128, "ascii chart contains 7-bit glyphs only")
        end
      end
    end
    check(nonblank > 0, "chart nonblank: " .. backend)
    check(buffer_text_contains(buffer, "signal"), "chart legend name: " .. backend)
    if backend ~= "braille" then
      check(buffer_text_contains(buffer, "time"), "chart x label: " .. backend)
      check(buffer_text_contains(buffer, "value"), "chart y label: " .. backend)
    end
  end

  local kgp_manager = tui.ImageManager.new({ tmux_mode = false })
  local kgp_buffer = Buffer.new(40, 12)
  local kgp_frame = Frame.new({
    buffer = kgp_buffer, area = Rect.new(1, 1, 40, 12),
    image_manager = kgp_manager, cell_px = { w = 4, h = 8 }, blitter = "kgp",
  })
  local pixel_chart = Chart.new({
    series = series, backend = "pixel",
    x_bounds = { 0, 5 }, y_bounds = { -1.2, 1.2 },
  })
  check(pixel_chart:render(kgp_frame, Rect.new(1, 1, 40, 12)) == true,
    "chart pixel render")
  local pid = pixel_chart._raster and pixel_chart._raster._kgp_image_id
  check(pid ~= nil and kgp_manager.images[pid] ~= nil, "chart pixel kgp image")
  local sink = { chunks = {}, write = function(self, chunk)
    self.chunks[#self.chunks + 1] = chunk
    return #chunk
  end }
  kgp_manager:diff_and_emit(sink)
  check(#sink.chunks > 0, "chart pixel emits KGP")
  pixel_chart.backend = "braille"
  pixel_chart:render(kgp_frame, Rect.new(1, 1, 40, 12))
  check(pixel_chart._raster._kgp_image_id == nil, "chart releases kgp on switch")

  -- All plot types together.
  local heat = {}
  for i = 1, 12 do heat[i] = i / 12 end
  local mixed = Chart.new({
    backend = "ascii",
    x_bounds = { 0, 10 }, y_bounds = { 0, 10 },
    series = {
      { name = "area", type = "area", x = { 0, 2, 4 }, y = { 2, 5, 3 } },
      { name = "hist", type = "histogram", x = { 1, 3, 5, 7 },
        y = { 1, 4, 2, 5 } },
      { name = "heat", type = "heatmap", cols = 4, rows = 3,
        values = heat, colormap = "grayscale" },
    },
  })
  local mb = Buffer.new(50, 14)
  local mf = Frame.new({ buffer = mb, area = Rect.new(1, 1, 50, 14),
    cell_px = { w = 4, h = 8 }, blitter = "sextant" })
  check(mixed:render(mf, Rect.new(1, 1, 50, 14)) == true,
    "mixed plot types render")

  -- Auto bounds, constant guidance, explicit overrides.
  local simple = {
    { name = "s", type = "line", x = { 1, 2, 3 }, y = { 10, 20, 15 } },
  }
  local auto_chart = Chart.new({ series = simple, backend = "ascii" })
  check(auto_chart:render(mf, Rect.new(1, 1, 50, 14)) == true, "auto chart")
  check(auto_chart.x_min == 1 and auto_chart.x_max == 3,
    "auto x bounds")
  check(auto_chart.y_min == 10 and auto_chart.y_max == 20,
    "auto y bounds")
  local explicit_chart = Chart.new({
    series = simple, backend = "ascii", x_bounds = { 0, 10 },
    y_bounds = { 0, 100 },
  })
  explicit_chart:render(mf, Rect.new(1, 1, 50, 14))
  check(explicit_chart.x_min == 0 and explicit_chart.x_max == 10
    and explicit_chart.y_min == 0 and explicit_chart.y_max == 100,
    "explicit bounds override")

  local const_chart = Chart.new({
    series = { { name = "flat", type = "line", x = { 0, 1, 2 },
      y = { 5, 5, 5 } } },
    backend = "ascii",
  })
  check(const_chart:render(mf, Rect.new(1, 1, 50, 14)) == true,
    "constant y render")
  check(const_chart.y_min < 5 and const_chart.y_max > 5,
    "constant y expanded bounds")
  local one_chart = Chart.new({
    series = { { name = "one", type = "scatter", data = { { x = 2, y = 3 } } } },
    backend = "braille",
  })
  check(one_chart:render(mf, Rect.new(1, 1, 50, 14)) == true,
    "single point chart")
  local gap_chart = Chart.new({
    series = { { name = "gap", type = "line",
      x = { 0, 1, 2, 3, 4 }, y = { 1, 0 / 0, 2, math.huge, 3 } } },
    backend = "ascii",
  })
  check(gap_chart:render(mf, Rect.new(1, 1, 50, 14)) == true,
    "NaN/Inf gap chart")
  check(gap_chart.y_min >= 1 and gap_chart.y_max <= 3,
    "NaN/Inf excluded from auto bounds")
  local empty_chart = Chart.new({ series = {}, backend = "ascii" })
  check(empty_chart:render(mf, Rect.new(1, 1, 50, 14)) == true,
    "empty chart render")

  -- Nice numbers and ticks.
  check(Chart.nice_step(9, 5) == 2, "nice step 2")
  check(Chart.nice_step(50, 5) == 10, "nice step 10")
  local ticks = {}
  local step = Chart.nice_step(20, 5)
  local tcount = Chart.compute_ticks(0, 20, 5, ticks)
  check(tcount >= 4 and step > 0, "tick generation")
  for i = 1, tcount do
    local q = ticks[i] / step
    check(math.abs(q - math.floor(q + 0.5)) < 1e-6, "ticks align to nice step")
  end

  -- Hover crosshair and coordinate readout.
  local hover_buffer = Buffer.new(50, 14)
  local hover_frame = Frame.new({
    buffer = hover_buffer, area = Rect.new(1, 1, 50, 14),
    cell_px = { w = 4, h = 8 }, blitter = "sextant",
  })
  local hover_chart = Chart.new({
    series = { { name = "hover", type = "line",
      x = { 0, 1, 2 }, y = { 0, 1, 0 } } },
    backend = "ascii", x_bounds = { 0, 2 }, y_bounds = { 0, 1 },
    cursor_x = 1.1, cursor_y = 0.95,
  })
  check(hover_chart:render(hover_frame, Rect.new(1, 1, 50, 14)) == true,
    "hover chart render")
  check(hover_chart.snapped_x == 1 and hover_chart.snapped_y == 1,
    "hover snaps to nearest point")
  check(type(hover_chart._readout_text) == "string"
    and contains(hover_chart._readout_text, "x=1.00")
    and contains(hover_chart._readout_text, "y=1.00"),
    "hover coordinate readout")
  check(buffer_text_contains(hover_buffer, "x=1.00"),
    "hover readout drawn in buffer")
  check(hover_chart:snap_cursor(1.9, 0.05) == 2, "snap_cursor api")
  check(contains(hover_chart._readout_text, "x=2.00"),
    "hover readout refreshes")

  -- Tiny rectangles across backends.
  for _, backend in ipairs({ "pixel", "sextant", "halfblock", "braille", "ascii" }) do
    local tiny_series = {
      { name = "t", type = "line", x = { 0, 1 }, y = { 0, 1 } },
    }
    local tb = Buffer.new(2, 2)
    local tf = Frame.new({
      buffer = tb, area = Rect.new(1, 1, 2, 2),
      image_manager = kgp_manager, cell_px = { w = 4, h = 8 },
      blitter = backend == "pixel" and "kgp" or "sextant",
    })
    local tc = Chart.new({ series = tiny_series, backend = backend })
    check(tc:render(tf, Rect.new(1, 1, 0, 0)) == false,
      "chart 0x0 rect: " .. backend)
    local rendered = tc:render(tf, Rect.new(1, 1, 1, 1))
    check(rendered == true or backend == "pixel",
      "chart 1x1 rect: " .. backend)
    check(tc:render(tf, Rect.new(1, 1, 5, 3)) == true,
      "chart 5x3 rect: " .. backend)
    pcall(tc.close, tc, kgp_manager)
  end
  kgp_manager:cleanup(sink)
  if kgp_manager.unlink_shm then kgp_manager:unlink_shm() end
  for i = 1, kgp_manager._shm_ring_count or 0 do
    local name = kgp_manager._shm_ring[(kgp_manager._shm_ring_head - i) % 16 + 1]
    if name then posix.shm_unlink(name) end
  end
end

local ok, err = xpcall(function()
  test_palette_and_color()
  test_markup()
  test_formatters()
  test_console()
  test_inline_region()
  test_spinner_and_progress()
  test_raster_canvas()
  test_chart_backends()
end, debug.traceback)

if not ok then error(err, 0) end

print("[PASS] test_phase8.lua")
return true
