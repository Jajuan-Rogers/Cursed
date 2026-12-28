-- Layer 1 widget constructors, tui.image, tui.video and the progress sanitizer.
-- Run from the repository root.
local tui = require("cursed")
local posix = require("cursed.ffi.posix")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local run, draw_ok, count = support.run, support.draw_ok, support.count
local PAYLOADS, assert_no_injection = support.PAYLOADS, support.assert_no_injection

local NAN, INF = 0 / 0, 1 / 0
local KGP_CAPS = { kgp = true, truecolor = true, blitter = "kgp" }
local CONSTRUCTORS = { "list", "table", "tabs", "paragraph", "gauge", "sparkline", "barchart",
  "canvas", "progress", "console" }

local function shell(command)
  local status = os.execute(command)
  check(status == true or status == 0, "command failed: " .. command)
end

local pipe = assert(io.popen("mktemp -d"))
local tmp = pipe:read("*l")
pipe:close()
check(tmp and tmp ~= "", "mktemp failed")
local PNG, MP4, JUNK = tmp .. "/red.png", tmp .. "/clip.mp4", tmp .. "/junk.bin"

local function make_fixtures()
  shell("ffmpeg -y -loglevel error -f lavfi -i color=c=red:s=8x8 -frames:v 1 "
    .. "-vf lutrgb=r=255:g=0:b=0 '" .. PNG .. "'")
  shell("ffmpeg -y -loglevel error -f lavfi -i testsrc=duration=1:size=32x32:rate=10 "
    .. "-pix_fmt yuv420p '" .. MP4 .. "'")
  local f = assert(io.open(JUNK, "wb"))
  f:write("not a media file\0\1\2")
  f:close()
end

local function shm_manager()
  return tui.ImageManager.new({ mode = "shm", tmux_mode = false })
end

-- Whether a segment can be opened. Unlike /dev/shm this also works on macOS.
local function shm_exists(name)
  local fd = posix.shm_open(name, posix.O_RDONLY, 0)
  if fd then posix.close(fd) end
  return fd ~= nil
end

-- Collects the names of the segments that the manager creates.
local function record_segments(manager)
  local names, real = {}, manager._track_shm_name
  manager._track_shm_name = function(self, name, bytes)
    names[#names + 1] = name
    return real(self, name, bytes)
  end
  return names
end

-- Counts the calls of object[name].
local function spy(object, name)
  local calls, real = { n = 0 }, object[name]
  object[name] = function(...)
    calls.n = calls.n + 1
    return real(...)
  end
  return calls
end

local function cell(x, y)
  return support.last_buffer():get_cell(x, y)
end

local tests = {}

-- Progress --------------------------------------------------------------------

tests["progress render_text strips raw and UTF-8 C1 controls"] = function()
  local raw_csi, utf8_csi = string.char(0x9B), "\194\155"
  for _, control in ipairs({ raw_csi, utf8_csi, string.char(0x9D), "\194\157", "\27[", "\r\n" }) do
    local bar = tui.raw.ProgressBar.new({ total = 10, columns = { "description" },
      description = "copy" .. control .. "31mfile" })
    local text = bar:render_text(0)
    check(text:find("copy", 1, true) and text:find("31mfile", 1, true), "text kept: " .. text)
    check(not text:find("[%z\1-\31\127-\159]"), "control byte written")
    check(not text:find(control, 1, true), "control sequence written")
  end
  local bar = tui.raw.ProgressBar.new({ total = 10, columns = { "description" },
    description = "中é" .. raw_csi })
  check(bar:render_text(0):find("中é", 1, true), "valid UTF-8 is kept")
  bar.task.description = "second" .. utf8_csi
  local text = bar:render_text(0)
  check(text:find("second", 1, true) and not text:find(utf8_csi, 1, true),
    "a changed description is sanitized again")
end

-- Widgets ---------------------------------------------------------------------

local function sample_widgets(text)
  local console = tui.console({ title = text })
  console:print(text, 1)
  return {
    list = tui.list({ items = { text, { text = text, style = "red" } }, title = text }),
    table = tui.table({ header = { text }, rows = { { text } }, title = text }),
    tabs = tui.tabs({ titles = { text, "b" }, title = text }),
    paragraph = tui.paragraph({ text = { text, { { text = text, style = "red" } } },
      title = text }),
    gauge = tui.gauge({ ratio = 0.5, label = text, title = text }),
    sparkline = tui.sparkline({ data = { 1, 2, 3 }, title = text }),
    barchart = tui.barchart({ bars = { { label = text, value = 2 } }, bar_width = 20,
      title = text }),
    canvas = tui.canvas({ title = text, draw = function(c)
      c:line(0, 0, 1, 1, "red")
      c:label(0, 0.5, "label")
    end }),
    progress = tui.progress({ total = 10, completed = 5, label = text, title = text }),
    console = console,
  }
end

tests["every widget draws at every size"] = function()
  for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 2, 2 }, { 3, 1 }, { 60, 8 } }) do
    local widgets = sample_widgets("Hello")
    for _, name in ipairs(CONSTRUCTORS) do
      local lines = draw_ok(function(g)
        g.draw(widgets[name], g.area)
        g.draw(widgets[name], tui.Rect.new(-3, -3, 5, 5))
        g.draw(widgets[name], tui.Rect.new(1, 1, 0, 0))
      end, size[1], size[2])
      if size[1] == 60 then
        check(table.concat(lines):find("Hello", 1, true), name .. " draws its text")
      end
    end
  end
end

tests["widget text cannot inject escapes"] = function()
  for i, payload in ipairs(PAYLOADS) do
    local widgets = sample_widgets(payload .. "ok")
    for _, name in ipairs(CONSTRUCTORS) do
      local lines, term = draw_ok(function(g) g.draw(widgets[name], g.area) end, 60, 8)
      check(table.concat(lines):find("ok", 1, true), name .. " drops text after payload " .. i)
      assert_no_injection(term:output(), name .. " payload " .. i)
    end
  end
end

tests["widget setters sanitize and the short forms work"] = function()
  local evil = "\27[31m\194\155x"
  local list, tabs = tui.list({ "a", "b" }), tui.tabs({ "One", "Two" })
  local rows, text = tui.table({ rows = { { "a" } } }), tui.paragraph("text")
  local bars, log = tui.barchart({ 1, 2 }), tui.console()
  local lines, term = draw_ok(function(g)
    list:set_items({ evil .. "list" })
    tabs:set_titles({ evil .. "tabs" })
    rows:set_rows({ { evil .. "table" } })
    text:set_text(evil .. "text")
    bars:set_bars({ { label = evil .. "bars", value = 1 } })
    log:print(evil .. "log", 2, nil, true)
    local a, b, c, d, e, f = g.split_v(1, 1, 1, 1, 3, 1)
    g.draw(list, a) g.draw(tabs, b) g.draw(rows, c) g.draw(text, d)
    g.draw(bars, e) g.draw(log, f)
  end, 30, 8)
  local all = table.concat(lines, "\n")
  for _, needle in ipairs({ "xlist", "xtabs", "xtable", "xtext", "xlog 2 nil true" }) do
    check(all:find(needle, 1, true), needle .. " missing in:\n" .. all)
  end
  assert_no_injection(term:output(), "setters")
  tui.gauge(0.5) tui.gauge() tui.sparkline({ 1, 2 }) tui.canvas(function() end) tui.progress()
end

tests["console keeps the newest lines"] = function()
  local log = tui.console({ max_lines = 3 })
  for i = 1, 5 do log:print("line", i) end
  local lines = draw_ok(function(g)
    local top, bottom = g.split_v(2, 2)
    g.draw(log, top)
    g.draw(log, bottom, { scroll = 99 })
  end, 8, 4)
  check_eq(table.concat(lines, "|"), "line 4  |line 5  |line 3  |line 4  ")
  log:clear():print("a\nb")
  check_eq(draw_ok(function(g) g.draw(log, g.area) end, 2, 2)[2], "b ")
end

tests["bad widget options are rejected"] = function()
  for _, name in ipairs(CONSTRUCTORS) do
    check_error("unknown", tui[name], { bogus = 1, draw = name == "canvas" and print or nil })
  end
  check_error("border", tui.list, { border = "wavy" })
  check_error("color", tui.gauge, { style = "no such color" })
  check_error("attribute", tui.list, { style = { attrs = "sparkly" } })
  check_error("ratio", tui.gauge, { ratio = NAN })
  check_error("max", tui.sparkline, { data = {}, max = INF })
  check_error("integer", tui.tabs, { titles = {}, selected = 1.5 })
  check_error("invalid width", tui.table, { widths = { "x" } })
  check_error("draw must be a function", tui.canvas, {})
  check_error("max_lines", tui.console, { max_lines = 1e9 })
  check_error("must have a number", tui.barchart, { bars = { { label = "a" } } })
end

-- Media -----------------------------------------------------------------------

tests["media needs a running session"] = function()
  local before = support.shm_segments()
  check_error("while a tui.run app is running", tui.image, PNG)
  check_error("while a tui.run app is running", tui.image.blank, 2, 2)
  check_error("while a tui.run app is running", tui.video, MP4)
  draw_ok(function() end)
  check_error("while a tui.run app is running", tui.image, PNG)
  check_eq(support.shm_segments(), before, "leaked shm segments")
end

tests["bad media arguments are rejected"] = function()
  draw_ok(function()
    for _, open in ipairs({ tui.image, tui.video }) do
      check_error("expects a file path", open)
      check_error("expects a file path", open, "")
      check_error("expects a file path", open, "a\0b")
      check_error("unknown", open, PNG, { bogus = 1 })
      check_error("fit", open, PNG, { fit = "cover" })
      check(not pcall(open, JUNK), "junk file")
      local ok, err = pcall(open, tmp .. "/missing\27[31m")
      check(not ok and not err:find("\27", 1, true), "the path in the error is sanitized")
    end
    for _, bad in ipairs({ 0, -1, 1.5, NAN, INF, 1e9, "2" }) do
      check_error("must be an integer", tui.image.blank, bad, 2)
      check_error("must be an integer", tui.image.blank, 2, bad)
    end
  end)
end

tests["an error in any callback closes media once"] = function()
  local before = support.shm_segments()
  for _, where in ipairs({ "load", "update", "draw" }) do
    local image, video, blank, freed, decoder_closed, during
    local manager = shm_manager()
    local segments = record_segments(manager)
    local app = { image_manager = manager, caps = KGP_CAPS }
    local frames = 0
    app.load = function()
      image, blank, video = tui.image(PNG), tui.image.blank(2, 2), tui.video(MP4)
      freed = spy(manager, "free_image")
      decoder_closed = spy(video.player.decoder, "close")
      during = support.shm_segments()
      check(segments[1] and shm_exists(segments[1]), where .. ": the test uses shared memory")
      if where == "load" then error("boom in load") end
    end
    app.update = function()
      if where == "update" and frames > 0 then error("boom in update") end
    end
    app.draw = function(g)
      frames = frames + 1
      local a, b, c = g.split_h("*", "*", "*")
      g.draw(image, a) g.draw(blank, b) g.draw(video, c)
      if where == "draw" then error("boom in draw") end
    end
    local wait = function() tui.sleep(0.03) end
    local code, err, term = run(app, { wait, wait, wait }, 30, 6)
    check_eq(code, 1, where)
    check(err:find("boom in " .. where, 1, true), where .. ": " .. err)
    support.check_restored(term, where)
    if jit.os == "Linux" then
      check(during > before, where .. ": the segment is in /dev/shm")
    end
    for _, name in ipairs(segments) do
      check(not shm_exists(name), where .. ": leaked segment " .. name)
    end
    check_eq(decoder_closed.n, 1, where .. ": decoder closes")
    -- Images are uploaded by the first draw, and the video when it is opened.
    check_eq(freed.n, where == "load" and 1 or 3, where .. ": images freed")
    check(image.pixels == nil and blank.pixels == nil and video.player.closed, where .. ": closed")
    check(image:close() and blank:close() and video:close(), where .. ": close is idempotent")
    check(freed.n <= 3 and decoder_closed.n == 1, where .. ": closed again")
    check_eq(support.shm_segments(), before, where .. ": leaked shm segments")
  end
end

tests["media closed early is not closed again"] = function()
  local before = support.shm_segments()
  local manager = shm_manager()
  local freed = spy(manager, "free_image")
  local code, err = run({ image_manager = manager, caps = KGP_CAPS, draw = function(g)
    local image, video = tui.image.blank(2, 2), tui.video(MP4)
    g.draw(image, g.area) g.draw(video, g.area)
    image:close() video:close()
    check_eq(freed.n, 2)
    check_error("image is closed", image.set_pixel, image, 1, 1, 0, 0, 0)
    g.draw(image, g.area) g.draw(video, g.area)
    tui.quit()
  end })
  check_eq(code, 0, err)
  check_eq(freed.n, 2, "images freed")
  check_eq(support.shm_segments(), before, "leaked shm segments")
end

tests["a decoded image has the pixels of the file"] = function()
  draw_ok(function(g)
    local image = tui.image({ path = PNG, fit = "stretch" })
    check_eq(image.width, 8) check_eq(image.height, 8)
    local r, green, b, a = image:get_pixel(4, 4)
    check(r > 250 and green < 5 and b < 5 and a == 255, "red pixel")
    g.draw(image, g.area)
    check(cell(1, 1).bg ~= 0 or cell(1, 1).fg ~= 0, "drawn as cells")
    local scaled = tui.image(PNG, { width = 4, height = 2 })
    check_eq(scaled.width, 4) check_eq(scaled.height, 2)
  end, 8, 4)
end

tests["an image drawn from Lua updates its cells"] = function()
  local rgb = tui.Color.rgb
  draw_ok(function(g)
    local image = tui.image.blank(2, 2, { fit = "stretch" })
    check_eq(select("#", image:get_pixel(1, 1)), 4)
    check_eq(select(4, image:get_pixel(1, 1)), 0, "starts transparent")
    image:fill(10, 20, 30)
    image:set_pixel(1, 1, 255, 0, 0):set_pixel(2, 2, 0, 0, 255)
    local function check_cell(x, top, bottom, label)
      local c = cell(x, 1)
      check((c.fg == top and c.bg == bottom) or (c.fg == bottom and c.bg == top), label)
    end
    local rect = tui.Rect.new(1, 1, 2, 1)
    g.draw(image, rect)
    check_cell(1, rgb(255, 0, 0), rgb(10, 20, 30), "left cell")
    check_cell(2, rgb(10, 20, 30), rgb(0, 0, 255), "right cell")
    image:fill_fn(function(x, y) return x * 10, y * 10, 5 end)
    g.draw(image, rect)
    check_cell(1, rgb(10, 10, 5), rgb(10, 20, 5), "updated left cell")
    check_cell(2, rgb(20, 10, 5), rgb(20, 20, 5), "updated right cell")

    -- Out of range pixels are ignored and channels are clamped.
    for _, at in ipairs({ { 0, 1 }, { 3, 1 }, { 1, 0 }, { 1, 3 }, { NAN, 1 }, { 1, INF } }) do
      image:set_pixel(at[1], at[2], 255, 255, 255)
      check_eq(image:get_pixel(at[1], at[2]), nil)
    end
    check_eq(image:get_pixel(1, 1), 10, "unchanged")
    image:set_pixel(1.9, 1, -5, 999, NAN)
    local r, green, b, a = image:get_pixel(1, 1)
    check(r == 0 and green == 255 and b == 0 and a == 255, "clamped")
  end, 4, 2)
end

tests["an image is uploaded once and then updated in place"] = function()
  local before = support.shm_segments()
  local manager = shm_manager()
  local uploads, updates = spy(manager, "upload_rgba"), spy(manager, "update_rgba")
  local image, frames = nil, 0
  local wait = function() tui.sleep(0.03) end
  local code, err, term = run({ image_manager = manager, caps = KGP_CAPS,
    load = function() image = tui.image.blank(4, 4) image:fill(1, 2, 3) end,
    draw = function(g)
      frames = frames + 1
      if frames == 3 then image:set_pixel(1, 1, 9, 9, 9) end
      g.draw(image, g.area)
      if frames == 4 then tui.quit() end
    end }, { wait, wait, wait, wait, wait, wait, wait, wait })
  check_eq(code, 0, err)
  check_eq(uploads.n, 1, "uploads")
  check_eq(updates.n, 1, "only a changed image is sent again")
  check_eq(count(term:output(), "a=f"), 1, "in-place frame update")
  check_eq(support.shm_segments(), before, "leaked shm segments")
end

tests["video playback controls"] = function()
  draw_ok(function(g)
    local video = tui.video(MP4, { playing = false, loop = false })
    check_eq(video.width, 32) check_eq(video.height, 32)
    check(not video:is_playing() and video:play():is_playing(), "play")
    check(not video:pause():is_playing() and video:toggle():is_playing(), "pause and toggle")
    check(video:seek(0.5), "seek")
    check_error("finite number", video.seek, video, NAN)
    g.draw(video, g.area)
    check_eq(video:last_error(), nil)
  end)
end

local ok, err = xpcall(function()
  make_fixtures()
  support.run_tests("test_widgets_media_api.lua", tests)
end, debug.traceback)
os.execute("rm -rf '" .. tmp .. "'")
if not ok then error(err, 0) end
return true
