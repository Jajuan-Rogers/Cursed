local function find_root()
  local script = (arg and arg[0]) or "tests/test_phase6.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/media/blitter.lua", "r")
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
local band = bit.band
local lshift = bit.lshift
local posix = require("cursed.ffi.posix")
local Parser = require("cursed.input.parser")
local Capabilities = require("cursed.core.capabilities")
local Renderer = require("cursed.core.renderer")
local Buffer = require("cursed.core.buffer")
local cell = require("cursed.core.cell")
local Color = cell.Color
local Rect = require("cursed.layout.rect")
local Frame = require("cursed.core.frame")
local Blitter = require("cursed.media.blitter")
local Media = require("cursed.media.player")
local ImageManager = require("cursed.kgp.manager")
local Image = require("cursed.widgets.image")
local Video = require("cursed.widgets.video")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function cell_bytes(buffer, x, y)
  local c = buffer:get_cell(x, y)
  if not c then return "" end
  local len = tonumber(c.ch_len) or 0
  if len <= 0 then return " " end
  local bytes = {}
  for i = 0, len - 1 do
    bytes[#bytes + 1] = string.char(c.ch[i])
  end
  return table.concat(bytes)
end

local function make_rgba(w, h, pixels)
  local buf = ffi.new("uint8_t[?]", w * h * 4)
  for i = 0, w * h - 1 do
    local p = pixels[i + 1]
    local off = i * 4
    buf[off] = p[1]
    buf[off + 1] = p[2]
    buf[off + 2] = p[3]
    buf[off + 3] = p[4]
  end
  return buf
end

local function pattern_rgba(mask, bright, dark)
  local pixels = {}
  for p = 0, 5 do
    local col
    if band(mask, lshift(1, p)) ~= 0 then
      col = bright
    else
      col = dark
    end
    pixels[#pixels + 1] = { col[1], col[2], col[3], 255 }
  end
  return make_rgba(2, 3, pixels)
end

local function expected_sextant_bytes(mask)
  if mask == 0 then return " " end
  if mask == 63 then return "\xE2\x96\x88" end
  if mask == 21 then return "\xE2\x96\x8C" end
  if mask == 42 then return "\xE2\x96\x90" end
  local cp = 0x1FB00 + mask - 1
  if mask > 21 then cp = cp - 1 end
  if mask > 42 then cp = cp - 1 end
  return string.char(
    0xF0 + math.floor(cp / 262144),
    0x80 + math.floor((cp / 4096) % 64),
    0x80 + math.floor((cp / 64) % 64),
    0x80 + (cp % 64)
  )
end

local function test_capabilities()
  local function run_probe(response_parts, opts, chunked)
    local writes = {}
    local write_fn = function(data, len)
      writes[#writes + 1] = data
      return len or #data
    end
    local index = 0
    local poll_fn = function()
      index = index + 1
      if chunked and response_parts.chunks then
        return response_parts.chunks[index]
      end
      if index <= #response_parts then
        return response_parts[index]
      end
      return nil, "eof"
    end
    opts = opts or {}
    opts.write_fn = write_fn
    if opts.poll_fn == nil then opts.poll_fn = poll_fn end
    if opts.tmux == nil then opts.tmux = false end
    if opts.term == nil then opts.term = "xterm-256color" end
    if opts.colorterm == nil then opts.colorterm = "" end
    local start = posix.monotonic_sec()
    local caps = Capabilities.detect(nil, opts)
    local elapsed = posix.monotonic_sec() - start
    return caps, writes, elapsed, index
  end

  local full_parts = {
    "\x1b_Gi=31;OK\x1b\\",
    "\x1b[?3u",
    "\x1b[?2026;1$y",
    "\x1b[?62;1c",
  }
  local caps, writes, elapsed, polls = run_probe(full_parts, {
    force_blitter = "auto",
    term = "xterm-kitty",
    colorterm = "truecolor",
    timeout_ms = 120,
  }, true)
  check(caps.kgp == true, "caps kgp true")
  check(caps.kitty_keyboard == true, "caps kitty keyboard true")
  check(caps.sync_output == true, "caps sync output true")
  check(caps.truecolor == true, "caps truecolor true")
  check(caps.tmux == false, "caps tmux false")
  check(caps.blitter == "kgp", "caps blitter kgp")
  check(#writes == 1, "capability probe is batched into one write")
  check(writes[1]:find(Capabilities.KGP_QUERY, 1, true) ~= nil, "probe KGP query")
  check(writes[1]:find(Capabilities.KITTY_KEYBOARD_QUERY, 1, true) ~= nil,
    "probe kitty keyboard query")
  check(writes[1]:find(Capabilities.SYNC_OUTPUT_QUERY, 1, true) ~= nil,
    "probe sync output query")
  check(writes[1]:find(Capabilities.DA1_QUERY, 1, true) ~= nil, "probe DA1 sentinel")
  check(elapsed < 0.08, "DA1 stops probe promptly: " .. tostring(elapsed))
  check(polls == 4, "probe stops immediately on DA1")

  caps, writes, elapsed = run_probe({ "\x1b[?1;2c" }, {
    force_blitter = "auto",
    term = "xterm-256color",
    colorterm = "",
    timeout_ms = 120,
  })
  check(caps.kgp == false and caps.kitty_keyboard == false
    and caps.sync_output == false, "legacy xterm capabilities")
  check(caps.truecolor == false, "legacy xterm not truecolor")
  check(caps.blitter == "halfblock", "legacy xterm falls back to halfblock")
  check(elapsed < 0.08, "legacy DA1 fast exit")

  local wrapped = Capabilities.wrap_tmux(Capabilities.KGP_QUERY)
  check(wrapped:find("\x1bPtmux;", 1, true) ~= nil, "tmux wrapper prefix")
  check(wrapped:find("\x1b\x1b_Gi=31", 1, true) ~= nil, "tmux doubles ESC")
  caps, writes = run_probe({
    "\x1bPtmux;\x1b\x1b_Gi=31;OK\x1b\x1b\\\x1b\\",
    "\x1b[?62;c",
  }, {
    force_blitter = "auto",
    tmux = true,
    term = "xterm-256color",
    colorterm = "",
    timeout_ms = 120,
  })
  check(writes[1]:find("\x1bPtmux;", 1, true) ~= nil,
    "probe KGP query is tmux wrapped")
  check(caps.tmux == true, "caps tmux true")
  check(caps.kgp == true, "tmux-wrapped KGP response detected")
  check(caps.blitter == "kgp", "tmux KGP uses kgp blitter")

  caps, writes, elapsed = run_probe({}, {
    force_blitter = "auto",
    term = "xterm-256color",
    colorterm = "",
    timeout_ms = 20,
    tmux = false,
    poll_fn = function() return nil, nil end,
  })
  check(caps.kgp == false and caps.kitty_keyboard == false
    and caps.sync_output == false, "unresponsive terminal degrades")
  check(caps.blitter == "halfblock", "unresponsive fallback halfblock")
  check(elapsed >= 0.01 and elapsed < 0.25,
    "unresponsive terminal honors timeout: " .. tostring(elapsed))

  local eof_caps, _, eof_elapsed = run_probe({}, {
    force_blitter = "auto",
    term = "xterm-256color",
    colorterm = "",
    timeout_ms = 120,
    tmux = false,
    poll_fn = function() return nil, "eof" end,
  })
  check(eof_caps.blitter == "halfblock", "EOF fallback blitter")
  check(eof_elapsed < 0.05, "EOF returns promptly")

  caps, writes = run_probe(full_parts, {
    force_blitter = "sextant",
    term = "xterm-kitty",
    colorterm = "truecolor",
    timeout_ms = 120,
    tmux = false,
  })
  check(caps.blitter == "sextant", "force_blitter sextant overrides KGP")
  check(caps.kgp == true, "forced override still reports detected KGP")

  caps = Capabilities.detect(nil, {
    force_blitter = "kgp",
    term = "xterm-256color",
    colorterm = "",
    tmux = false,
  })
  check(caps.blitter == "kgp", "force_blitter kgp without terminal")
  check(caps.kgp == false, "forced kgp does not fake detected capability")

  caps = Capabilities.detect(nil, {
    force_blitter = "auto",
    term = "xterm-256color",
    colorterm = "truecolor",
    tmux = false,
  })
  check(caps.truecolor == true, "COLORTERM truecolor hint")
  check(caps.blitter == "sextant", "truecolor hint chooses sextant")
end

local function test_blitter_halfblock()
  local red = { 255, 0, 0 }
  local green = { 0, 255, 0 }
  local blue = { 0, 0, 255 }
  local yellow = { 255, 255, 0 }
  local magenta = { 255, 0, 255 }
  local cyan = { 0, 255, 255 }
  local gray = { 128, 128, 128 }
  local dark = { 10, 20, 30 }
  local pixels = {
    { red[1], red[2], red[3], 255 },
    { green[1], green[2], green[3], 255 },
    { blue[1], blue[2], blue[3], 255 },
    { yellow[1], yellow[2], yellow[3], 255 },
    { magenta[1], magenta[2], magenta[3], 255 },
    { cyan[1], cyan[2], cyan[3], 255 },
    { gray[1], gray[2], gray[3], 255 },
    { dark[1], dark[2], dark[3], 255 },
  }
  local rgba = make_rgba(2, 4, pixels)
  local buf = Buffer.new(4, 3)
  local ok, cols, rows = Blitter.halfblock(
    buf, Rect.new(1, 1, 2, 2), rgba, 2, 4, { fit = "stretch" }
  )
  check(ok == true and cols == 2 and rows == 2, "halfblock returns dims")
  check(cell_bytes(buf, 1, 1) == "▀", "halfblock glyph")
  check(buf:get_cell(1, 1).fg == Color.rgb(255, 0, 0), "halfblock top fg")
  check(buf:get_cell(1, 1).bg == Color.rgb(0, 0, 255), "halfblock bottom bg")
  check(buf:get_cell(2, 1).fg == Color.rgb(0, 255, 0), "halfblock cell 2 fg")
  check(buf:get_cell(2, 1).bg == Color.rgb(255, 255, 0), "halfblock cell 2 bg")
  check(buf:get_cell(1, 2).fg == Color.rgb(255, 0, 255), "halfblock cell 3 fg")
  check(buf:get_cell(1, 2).bg == Color.rgb(128, 128, 128), "halfblock cell 3 bg")
  check(buf:get_cell(2, 2).fg == Color.rgb(0, 255, 255), "halfblock cell 4 fg")
  check(buf:get_cell(2, 2).bg == Color.rgb(10, 20, 30), "halfblock cell 4 bg")
  check(buf:get_cell(1, 1).width == 1 and buf:get_cell(1, 1).ch_len == 3,
    "halfblock cell metadata")

  local preserve_bg = Color.rgb(12, 34, 56)
  local transparent_top = make_rgba(1, 2, {
    { 0, 0, 0, 0 },
    { 0, 0, 255, 255 },
  })
  local tbuf = Buffer.new(1, 1)
  tbuf:set_cell(1, 1, "Z", 1, preserve_bg, 0, 1)
  check(Blitter.halfblock(tbuf, Rect.new(1, 1, 1, 1), transparent_top, 1, 2,
    { fit = "stretch" }) == true, "halfblock transparent top")
  check(cell_bytes(tbuf, 1, 1) == "▄", "transparent top emits ▄")
  check(tbuf:get_cell(1, 1).fg == Color.rgb(0, 0, 255), "transparent top fg")
  check(tbuf:get_cell(1, 1).bg == preserve_bg, "transparent top preserves bg")

  local transparent_bottom = make_rgba(1, 2, {
    { 255, 0, 0, 255 },
    { 0, 0, 0, 0 },
  })
  tbuf:set_cell(1, 1, "Z", 1, preserve_bg, 0, 1)
  Blitter.halfblock(tbuf, Rect.new(1, 1, 1, 1), transparent_bottom, 1, 2,
    { fit = "stretch" })
  check(cell_bytes(tbuf, 1, 1) == "▀", "transparent bottom emits ▀")
  check(tbuf:get_cell(1, 1).fg == Color.rgb(255, 0, 0), "transparent bottom fg")
  check(tbuf:get_cell(1, 1).bg == preserve_bg, "transparent bottom preserves bg")

  local both_transparent = make_rgba(1, 2, {
    { 0, 0, 0, 0 },
    { 0, 0, 0, 0 },
  })
  tbuf:set_cell(1, 1, "Z", 7, preserve_bg, 0, 1)
  Blitter.halfblock(tbuf, Rect.new(1, 1, 1, 1), both_transparent, 1, 2,
    { fit = "stretch" })
  check(cell_bytes(tbuf, 1, 1) == "Z", "both transparent skips cell")
  check(tbuf:get_cell(1, 1).fg == 7 and tbuf:get_cell(1, 1).bg == preserve_bg,
    "both transparent preserves cell")

  local source_2x2 = make_rgba(2, 2, {
    { 255, 0, 0, 255 }, { 0, 255, 0, 255 },
    { 0, 0, 255, 255 }, { 255, 255, 0, 255 },
  })
  local cbuf = Buffer.new(4, 2)
  local ok2, ccols, crows = Blitter.halfblock(
    cbuf, Rect.new(1, 1, 4, 2), source_2x2, 2, 2,
    { fit = "contain", cell_px = { w = 1, h = 1 } }
  )
  check(ok2 and ccols == 2 and crows == 2, "halfblock contain dims")
  check(cell_bytes(cbuf, 1, 1) == "▀", "contain draws contained area")
  check(cell_bytes(cbuf, 3, 1) == " ", "contain leaves letterbox blank")

  check(Blitter.halfblock(Buffer.new(0, 0), Rect.new(1, 1, 0, 0), rgba, 2, 4) == false,
    "halfblock zero rect safe")
  local tiny = Buffer.new(1, 1)
  local one = make_rgba(1, 1, { { 1, 2, 3, 255 } })
  check(Blitter.halfblock(tiny, Rect.new(1, 1, 1, 1), one, 1, 1,
    { fit = "stretch" }) == true, "halfblock 1x1 source")
  check(cell_bytes(tiny, 1, 1) == "▀" and tiny:get_cell(1, 1).fg
    == Color.rgb(1, 2, 3), "halfblock 1x1 color")
  check(Blitter.halfblock(Buffer.new(4, 4), Rect.new(-9, -9, 2, 2), rgba, 2, 4,
    { fit = "stretch" }) == true, "halfblock offscreen rect safe")
  check(Blitter.halfblock(Buffer.new(4, 4), Rect.new(1, 1, 2, 2), rgba, 0, 4) == false,
    "halfblock zero source safe")
end

local function test_blitter_sextant()
  local white = { 255, 255, 255 }
  local black = { 0, 0, 0 }
  local buf = Buffer.new(2, 2)
  local rect = Rect.new(1, 1, 1, 1)

  local solid = pattern_rgba(63, white, black)
  local ok, cols, rows = Blitter.sextant(buf, rect, solid, 2, 3, { fit = "stretch" })
  check(ok and cols == 1 and rows == 1, "sextant solid dims")
  check(cell_bytes(buf, 1, 1) == "█", "sextant solid glyph")
  check(buf:get_cell(1, 1).fg == Color.rgb(255, 255, 255)
    and buf:get_cell(1, 1).bg == Color.rgb(255, 255, 255),
    "sextant solid colors")
  check(buf:get_cell(1, 1).ch_len == 3, "sextant solid length")

  for mask = 1, 62 do
    if mask ~= 21 and mask ~= 42 then
      local rgba = pattern_rgba(mask, white, black)
      buf:clear()
      Blitter.sextant(buf, rect, rgba, 2, 3, { fit = "stretch" })
      local expected = expected_sextant_bytes(mask)
      check(cell_bytes(buf, 1, 1) == expected,
        "sextant mask " .. mask .. " glyph mismatch")
      check(buf:get_cell(1, 1).fg == Color.rgb(255, 255, 255)
        and buf:get_cell(1, 1).bg == Color.rgb(0, 0, 0),
        "sextant mask " .. mask .. " colors")
    end
  end

  buf:clear()
  Blitter.sextant(buf, rect, pattern_rgba(21, white, black), 2, 3,
    { fit = "stretch" })
  check(cell_bytes(buf, 1, 1) == "▌", "sextant left-half glyph")
  buf:clear()
  Blitter.sextant(buf, rect, pattern_rgba(42, white, black), 2, 3,
    { fit = "stretch" })
  check(cell_bytes(buf, 1, 1) == "▐", "sextant right-half glyph")

  buf:clear()
  Blitter.sextant(buf, rect, pattern_rgba(3, white, black), 2, 3,
    { fit = "stretch" })
  check(cell_bytes(buf, 1, 1) == expected_sextant_bytes(3),
    "sextant top-half pattern")
  buf:clear()
  Blitter.sextant(buf, rect, pattern_rgba(25, white, black), 2, 3,
    { fit = "stretch" })
  check(cell_bytes(buf, 1, 1) == expected_sextant_bytes(25),
    "sextant checkerboard glyph")
  check(cell_bytes(buf, 1, 1) ~= "▌" and cell_bytes(buf, 1, 1) ~= "▐",
    "checkerboard is a legacy computing symbol")

  local transparent = make_rgba(2, 3, {
    { 0, 0, 0, 0 }, { 0, 0, 0, 0 },
    { 0, 0, 0, 0 }, { 0, 0, 0, 0 },
    { 0, 0, 0, 0 }, { 0, 0, 0, 0 },
  })
  buf:set_cell(1, 1, "S", 9, 11, 0, 1)
  Blitter.sextant(buf, rect, transparent, 2, 3, { fit = "stretch" })
  check(cell_bytes(buf, 1, 1) == "S" and buf:get_cell(1, 1).fg == 9,
    "sextant fully transparent skips cell")

  local mixed = make_rgba(2, 3, {
    { 255, 0, 0, 255 }, { 0, 0, 0, 0 },
    { 255, 0, 0, 255 }, { 0, 0, 0, 0 },
    { 255, 0, 0, 255 }, { 0, 0, 0, 0 },
  })
  buf:clear()
  Blitter.sextant(buf, rect, mixed, 2, 3, { fit = "stretch" })
  check(cell_bytes(buf, 1, 1) == "▌", "sextant alpha mask glyph")
  check(buf:get_cell(1, 1).fg == Color.rgb(255, 0, 0), "sextant alpha fg")

  local source_2x2 = make_rgba(2, 2, {
    { 255, 0, 0, 255 }, { 0, 255, 0, 255 },
    { 0, 0, 255, 255 }, { 255, 255, 0, 255 },
  })
  local cbuf = Buffer.new(4, 2)
  local okc, ccols, crows = Blitter.sextant(
    cbuf, Rect.new(1, 1, 4, 2), source_2x2, 2, 2,
    { fit = "contain", cell_px = { w = 1, h = 1 } }
  )
  check(okc and ccols == 2 and crows == 2, "sextant contain dims")
  check(cell_bytes(cbuf, 3, 1) == " ", "sextant contain letterbox blank")

  check(Blitter.sextant(Buffer.new(0, 0), Rect.new(1, 1, 0, 0), solid, 2, 3) == false,
    "sextant zero rect safe")
  check(Blitter.sextant(Buffer.new(4, 4), Rect.new(-9, -9, 2, 2), solid, 2, 3,
    { fit = "stretch" }) == true, "sextant offscreen safe")
  check(Blitter.sextant(Buffer.new(4, 4), Rect.new(1, 1, 2, 2), solid, 0, 3) == false,
    "sextant zero source safe")
end

local function make_frame(width, height, cell_px)
  local buffer = Buffer.new(width, height)
  local frame = Frame.new({
    buffer = buffer,
    area = Rect.new(1, 1, width, height),
    cell_px = cell_px or { w = 8, h = 16 },
  })
  return frame, buffer
end

local function shm_snapshot()
  local set = {}
  local pipe = io.popen("ls -1 /dev/shm 2>/dev/null")
  if pipe then
    for line in pipe:lines() do
      if line:match("^lt_%d+_%d+$") then set[line] = true end
    end
    pipe:close()
  end
  return set
end

local function shm_new_names(before)
  local list = {}
  local now = shm_snapshot()
  for name in pairs(now) do
    if not before[name] then
      list[#list + 1] = name
    end
  end
  return list
end

local function test_renderer_caps_and_keyboard()
  local output = {}
  local function sink(ptr, len)
    output[#output + 1] = ffi.string(ptr, len)
  end
  local renderer = Renderer.new(10, 4, sink)
  check(renderer.blitter == "kgp", "renderer default blitter kgp")
  local caps = {
    kgp = true,
    kitty_keyboard = true,
    sync_output = true,
    truecolor = true,
    tmux = false,
    blitter = "sextant",
  }
  renderer:set_caps(caps)
  check(renderer.blitter == "sextant", "set_caps selects caps blitter")
  check(renderer.frame.blitter == "sextant", "frame blitter synced")
  check(renderer.kitty_keyboard_enabled == true, "set_caps enables kitty keyboard")
  check(table.concat(output):find("\x1b[>3u", 1, true) ~= nil,
    "kitty keyboard enable sequence default")

  local ok, err = renderer:set_blitter("kgp")
  check(ok and renderer.blitter == "kgp", "set_blitter kgp")
  ok = renderer:set_blitter("halfblock")
  check(ok and renderer.blitter == "halfblock", "set_blitter halfblock")
  ok, err = renderer:set_blitter("auto")
  check(ok and renderer.blitter == "sextant", "set_blitter auto resolves caps")
  local bad, bad_err = renderer:set_blitter("bogus")
  check(bad == nil and type(bad_err) == "string", "set_blitter rejects invalid")

  output = {}
  renderer:enable_kitty_keyboard(5)
  check(table.concat(output):find("\x1b[>5u", 1, true) ~= nil,
    "kitty keyboard explicit flags")
  output = {}
  renderer:disable_kitty_keyboard()
  check(table.concat(output):find("\x1b[<u", 1, true) ~= nil,
    "kitty keyboard disable sequence")

  output = {}
  renderer:enable_kitty_keyboard()
  output = {}
  renderer:exit_alt_screen()
  local exit_out = table.concat(output)
  local pop_pos = exit_out:find("\x1b[<u", 1, true)
  local alt_pos = exit_out:find(Renderer.ALT_SCREEN_EXIT, 1, true)
  check(pop_pos ~= nil and alt_pos ~= nil and pop_pos < alt_pos,
    "exit_alt_screen pops kitty keyboard before alt exit")

  output = {}
  renderer:enable_kitty_keyboard()
  output = {}
  renderer:teardown()
  local teardown_out = table.concat(output)
  check(teardown_out:find("\x1b[<u", 1, true) ~= nil,
    "teardown pops kitty keyboard")
  check(teardown_out:find(Renderer.ALT_SCREEN_EXIT, 1, true) ~= nil,
    "teardown exits alt screen")

  local output2 = {}
  local renderer2 = Renderer.new({
    width = 6,
    height = 3,
    write_fn = function(ptr, len)
      output2[#output2 + 1] = ffi.string(ptr, len)
    end,
    caps = caps,
  })
  check(renderer2.blitter == "sextant", "renderer constructor caps blitter")
  check(renderer2.kitty_keyboard_enabled == true,
    "renderer constructor auto-enables kitty keyboard")
  renderer2:teardown()
  check(table.concat(output2):find("\x1b[<u", 1, true) ~= nil,
    "constructor-enabled kitty keyboard popped")
end

local function test_keyboard_protocol_parser()
  local function feed_split(seq, step)
    local parser = Parser.new()
    local events = {}
    local i = 1
    while i <= #seq do
      local last = i + step - 1
      if last > #seq then last = #seq end
      parser:feed(seq:sub(i, last), nil, events)
      i = last + 1
    end
    return events, parser
  end

  local events = feed_split("\x1b[27u", 1)
  check(#events == 1 and events[1].key == "esc", "CSI 27 u is esc")
  check(events[1].char == nil and events[1].event_type == "press",
    "CSI 27 u normalized fields")
  check(not select(2, feed_split("\x1b[27u", 1)):has_pending_esc(),
    "CSI 27 u has no ESC timeout delay")

  events = feed_split("\x1b[97;5u", 1)
  check(#events == 1 and events[1].key == "a" and events[1].char == "a"
    and events[1].ctrl == true and events[1].shift == false
    and events[1].alt == false and events[1].super == false
    and events[1].event_type == "press", "CSI Ctrl+a")

  events = feed_split("\x1b[13;2u", 1)
  check(#events == 1 and events[1].key == "enter" and events[1].shift == true
    and events[1].char == nil and events[1].event_type == "press",
    "CSI Shift+Enter")

  events = feed_split("\x1b[97;1:2u", 1)
  check(#events == 1 and events[1].key == "a"
    and events[1].event_type == "repeat", "CSI 97 repeat")

  events = feed_split("\x1b[97;1:3u", 1)
  check(#events == 1 and events[1].key == "a"
    and events[1].event_type == "release", "CSI 97 release")

  events = feed_split("\x1b[1;2:3A", 1)
  check(#events == 1 and events[1].key == "up" and events[1].shift == true
    and events[1].event_type == "release",
    "CSI standard key event type release")

  events = feed_split("\x1b[97;9u", 1)
  check(#events == 1 and events[1].super == true and events[1].ctrl == false,
    "CSI super modifier")

  events = feed_split("\x1b[97;16u", 1)
  check(#events == 1 and events[1].shift and events[1].alt
    and events[1].ctrl and events[1].super, "CSI all modifiers")

  events = feed_split("\x1b[57352;2u", 1)
  check(#events == 1 and events[1].key == "up" and events[1].shift == true,
    "Kitty functional up codepoint")

  events = feed_split("\x1b[57364;1:2u", 1)
  check(#events == 1 and events[1].key == "f1" and events[1].event_type == "repeat",
    "Kitty functional f1 repeat")

  events = feed_split("\x1b[1;2:3P", 1)
  check(#events == 1 and events[1].key == "f1" and events[1].shift == true
    and events[1].event_type == "release", "standard CSI F1 release")

  events = feed_split("\x1b[97:65;2u", 1)
  check(#events == 1 and events[1].key == "a" and events[1].char == "A"
    and events[1].shift == true, "CSI shifted key subparameter")

  events = feed_split("\x1b[97;1;97u", 1)
  check(#events == 1 and events[1].key == "a" and events[1].char == "a",
    "CSI associated text field")

  events = feed_split("\x1b[?u", 1)
  check(#events == 0, "CSI ?u capability response is not a key event")

  local parser = Parser.new()
  local malformed = {
    "\x1b[u",
    "\x1b[;u",
    "\x1b[97;;;u",
    "\x1b[;:;u",
    "\x1b[999999999999999999999999999999;2u",
    "\x1b[97;99999999999999999999u",
    "\x1b[97;:::u",
    "\x1b[97;1:99999999999u",
    "\x1b[97;1:2:3:4u",
    "\x1b[97;;:;:::u",
    "\x1b[97",
    "\x1b[",
    "\x1b[57352;2:3u",
    "\x1b[1;2:3A",
    "\x1b[97:999999999999;::u",
  }
  for i = 1, 10000 do
    local seq = malformed[(i % #malformed) + 1]
    parser:feed(seq)
    if i % 251 == 0 then
      parser:feed("\x1b", nil, {})
    end
  end
  parser:feed("\x1b[" .. string.rep("9", 200) .. "u", nil, {})
  local recovery = {}
  parser:feed("\x1b[97u", nil, recovery)
  check(#recovery >= 1 and recovery[#recovery].key == "a",
    "CSI u fuzz recovers valid key")
  local plain = {}
  parser:feed("a", nil, plain)
  check(#plain >= 1 and plain[#plain].key == "a", "parser clean after fuzz")
end

local function test_media_fallback_switching(png_path, mp4_path)
  local output = {}
  local function sink(ptr, len)
    output[#output + 1] = ffi.string(ptr, len)
  end
  local function clear_output()
    for i = #output, 1, -1 do output[i] = nil end
  end
  local function output_text()
    return table.concat(output)
  end

  local before_fallback = shm_snapshot()
  local manager = ImageManager.new({ mode = "shm", tmux_mode = false })
  local renderer = Renderer.new(12, 6, sink)
  renderer:set_image_manager(manager)
  renderer:set_blitter("sextant")
  local fallback_image, image_err = Image.from_file(png_path, manager)
  check(fallback_image ~= nil, "fallback Image.from_file: " .. tostring(image_err))
  check(fallback_image.image_id == nil, "fallback image defers KGP upload")
  check(#manager.pending_uploads == 0, "fallback image emits no KGP upload")
  check(fallback_image.rgba_ptr ~= nil and fallback_image.rgba_buf ~= nil,
    "fallback image retains RGBA buffer")
  clear_output()
  renderer:draw({ cols = 12, rows = 6, xpixel = 120, ypixel = 120 },
    function(frame)
      frame:render_widget(fallback_image, Rect.new(1, 1, 12, 6))
    end)
  local drawn = output_text()
  check(drawn:find("\xE2\x96\x88", 1, true) ~= nil
    or drawn:find("\xE2\x96\x80", 1, true) ~= nil
    or drawn:find("\xE2\x96\x84", 1, true) ~= nil,
    "sextant image draws block glyphs")
  check(drawn:find("a=p,", 1, true) == nil, "fallback image emits no placement")
  check(#shm_new_names(before_fallback) == 0, "fallback skips shm_open creation")

  local manager2 = ImageManager.new({ mode = "shm", tmux_mode = false })
  local renderer2 = Renderer.new(12, 6, sink)
  renderer2:set_image_manager(manager2)
  renderer2:set_blitter("kgp")
  local kgp_image = assert(Image.from_file(png_path, manager2))
  check(kgp_image.image_id ~= nil, "KGP image uploads eagerly")
  clear_output()
  renderer2:draw({ cols = 12, rows = 6, xpixel = 120, ypixel = 120 },
    function(frame)
      frame:render_widget(kgp_image, Rect.new(1, 1, 12, 6))
    end)
  drawn = output_text()
  check(drawn:find("a=p,", 1, true) ~= nil, "KGP image placement")
  check(#manager2.prev_placements >= 1, "KGP placement tracked")

  renderer2:set_blitter("sextant")
  clear_output()
  renderer2:draw({ cols = 12, rows = 6, xpixel = 120, ypixel = 120 },
    function(frame)
      frame:render_widget(kgp_image, Rect.new(1, 1, 12, 6))
    end)
  drawn = output_text()
  check(drawn:find("a=d,d=i", 1, true) ~= nil,
    "leaving KGP deletes active placement")
  check(#manager2.prev_placements == 0, "placement removed after switch")
  check(drawn:find("\xE2\x96\x88", 1, true) ~= nil
    or drawn:find("\xE2\x96\x80", 1, true) ~= nil
    or drawn:find("\xE2\x96\x84", 1, true) ~= nil,
    "switched sextant draws glyphs")

  renderer2:set_blitter("halfblock")
  clear_output()
  renderer2:draw({ cols = 12, rows = 6, xpixel = 120, ypixel = 120 },
    function(frame)
      frame:render_widget(kgp_image, Rect.new(1, 1, 12, 6))
    end)
  drawn = output_text()
  check(drawn:find("\xE2\x96\x80", 1, true) ~= nil
    or drawn:find("\xE2\x96\x84", 1, true) ~= nil,
    "halfblock runtime switch draws half-block glyphs")

  renderer2:set_blitter("kgp")
  clear_output()
  renderer2:draw({ cols = 12, rows = 6, xpixel = 120, ypixel = 120 },
    function(frame)
      frame:render_widget(kgp_image, Rect.new(1, 1, 12, 6))
    end)
  drawn = output_text()
  check(drawn:find("a=p,", 1, true) ~= nil, "switching back to KGP re-places")

  local vmanager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local player, player_err = Media.VideoPlayer.open(mp4_path, vmanager, {
    blitter = "sextant",
    loop = true,
  })
  check(player ~= nil, "fallback video open: " .. tostring(player_err))
  check(player.blitter == "sextant", "video player fallback blitter")
  check(player.image_id == nil, "fallback video skips KGP image upload")
  check(#vmanager.pending_uploads == 0, "fallback video no pending upload")
  local rptr, rw, rh = player:rgba()
  check(rptr ~= nil and rw > 0 and rh > 0 and player.rgba_ptr ~= nil,
    "video player exposes RGBA buffer")

  local frame, buffer = make_frame(8, 4, { w = 8, h = 16 })
  frame.image_manager = vmanager
  frame.blitter = "sextant"
  local video_widget = Video.new({ fit = "stretch", player = player })
  frame:render_widget(video_widget, Rect.new(1, 1, 8, 4))
  check(player.width == 16 and player.height == 12,
    "video sextant subpixel target dimensions")
  check(#vmanager.pending_uploads == 0 and #vmanager.curr_placements == 0,
    "video fallback render skips KGP")
  local glyph = cell_bytes(buffer, 1, 1)
  check(glyph ~= " " and #glyph >= 3, "video fallback blits glyph")
  buffer:clear()
  frame:render_widget(video_widget, Rect.new(1, 1, 8, 4))
  check(player.width == 16 and player.height == 12, "video fallback resize debounced")
  buffer:clear()
  frame.blitter = "halfblock"
  frame:render_widget(video_widget, Rect.new(1, 1, 8, 4))
  check(player.width == 8 and player.height == 8,
    "video halfblock subpixel target dimensions")
  check(cell_bytes(buffer, 1, 1) == "▀" or cell_bytes(buffer, 1, 1) == "▄",
    "video halfblock render")

  frame.blitter = "kgp"
  frame:render_widget(video_widget, Rect.new(1, 1, 8, 4))
  check(player.image_id ~= nil, "video uploads on switch back to KGP")
  check(#vmanager.curr_placements >= 1, "video KGP placement after switch")
  player:close()
  renderer:teardown()
  renderer2:teardown()
end

local function test_phase6_benchmark()
  local w, h = 640, 360
  local rgba = ffi.new("uint8_t[?]", w * h * 4)
  for i = 0, w * h - 1 do
    local off = i * 4
    rgba[off] = i % 256
    rgba[off + 1] = (i * 3) % 256
    rgba[off + 2] = (i * 7) % 256
    rgba[off + 3] = 255
  end
  local buffer = Buffer.new(120, 40)
  local rect = Rect.new(1, 1, 120, 40)
  local opts = { fit = "stretch" }
  local frames = 500

  for _ = 1, 5 do
    Blitter.halfblock(buffer, rect, rgba, w, h, opts)
  end
  collectgarbage("collect")
  local before = collectgarbage("count")
  local start = posix.monotonic_sec()
  for _ = 1, frames do
    Blitter.halfblock(buffer, rect, rgba, w, h, opts)
  end
  local elapsed = posix.monotonic_sec() - start
  collectgarbage("collect")
  local growth = collectgarbage("count") - before
  local fps = frames / elapsed
  local avg_us = elapsed * 1000000 / frames
  print(string.format(
    "[BENCH] halfblock: frames=%d time=%.4fs avg=%.1fus/frame fps=%.1f gc=%.1fKB",
    frames, elapsed, avg_us, fps, growth
  ))
  check(elapsed > 0 and fps > 5, "halfblock benchmark reasonable speed")
  check(growth < 64, "halfblock GC growth too high: " .. tostring(growth))

  for _ = 1, 5 do
    Blitter.sextant(buffer, rect, rgba, w, h, opts)
  end
  collectgarbage("collect")
  before = collectgarbage("count")
  start = posix.monotonic_sec()
  for _ = 1, frames do
    Blitter.sextant(buffer, rect, rgba, w, h, opts)
  end
  elapsed = posix.monotonic_sec() - start
  collectgarbage("collect")
  growth = collectgarbage("count") - before
  fps = frames / elapsed
  avg_us = elapsed * 1000000 / frames
  print(string.format(
    "[BENCH] sextant: frames=%d time=%.4fs avg=%.1fus/frame fps=%.1f gc=%.1fKB",
    frames, elapsed, avg_us, fps, growth
  ))
  check(elapsed > 0 and fps > 3, "sextant benchmark reasonable speed")
  check(growth < 64, "sextant GC growth too high: " .. tostring(growth))
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function generate_assets()
  local base = os.getenv("TMPDIR") or "/tmp"
  local pipe = io.popen("mktemp -d " .. shell_quote(base .. "/cursed_phase6.XXXXXX"))
  if not pipe then error("failed to create temp dir") end
  local tmp_dir = pipe:read("*l")
  pipe:close()
  if not tmp_dir or tmp_dir == "" then error("mktemp -d returned empty path") end
  local png = tmp_dir .. "/test.png"
  local mp4 = tmp_dir .. "/test.mp4"
  local function run(cmd)
    local status = os.execute(cmd)
    if status ~= true and status ~= 0 then
      os.execute("rm -rf " .. shell_quote(tmp_dir))
      error("command failed: " .. cmd)
    end
  end
  run("ffmpeg -y -loglevel error -f lavfi -i 'color=c=red:s=8x8' "
    .. "-frames:v 1 " .. shell_quote(png))
  run("ffmpeg -y -loglevel error -f lavfi -i "
    .. "'testsrc=duration=1:size=16x16:rate=15' "
    .. "-pix_fmt yuv420p " .. shell_quote(mp4))
  return png, mp4, tmp_dir
end

local png_path, mp4_path, tmp_dir = generate_assets()
local baseline_shm = shm_snapshot()

local ok, err = xpcall(function()
  test_capabilities()
  test_blitter_halfblock()
  test_blitter_sextant()
  test_renderer_caps_and_keyboard()
  test_keyboard_protocol_parser()
  test_media_fallback_switching(png_path, mp4_path)
  test_phase6_benchmark()
end, debug.traceback)

local new_shm = shm_new_names(baseline_shm)
for i = 1, #new_shm do
  pcall(posix.shm_unlink, "/" .. new_shm[i])
end
os.remove(png_path)
os.remove(mp4_path)
os.execute("rm -rf " .. shell_quote(tmp_dir))

if not ok then
  error(err, 0)
end

print("[PASS] test_phase6.lua")
return true
