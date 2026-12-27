local function find_root()
  local script = (arg and arg[0]) or "tests/test_sec_terminal_kgp.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/core/renderer.lua", "r")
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
local base64 = require("cursed.kgp.base64")
local Protocol = require("cursed.kgp.protocol")
local ImageManager = require("cursed.kgp.manager")
local Renderer = require("cursed.core.renderer")
local Capabilities = require("cursed.core.capabilities")
local Console = require("cursed.core.console")
local Markup = require("cursed.core.markup")
local OutBuf = require("cursed.core.outbuf")
local Parser = require("cursed.input.parser")
local posix = require("cursed.ffi.posix")
local cell = require("cursed.core.cell")
local Color = cell.Color
local Style = cell.Style

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function contains(haystack, needle)
  return type(haystack) == "string" and haystack:find(needle, 1, true) ~= nil
end

local function make_renderer(w, h, write_fn)
  local chunks = {}
  local fn = write_fn or function(ptr, len)
    chunks[#chunks + 1] = ffi.string(ptr, len)
    return len
  end
  local r = Renderer.new(w, h, fn)
  local function take()
    local s = table.concat(chunks)
    for i = #chunks, 1, -1 do chunks[i] = nil end
    return s
  end
  return r, take
end

-- [F-02] append_uint buffer overflow and infinite loop on huge/non-finite coords
local function test_f02_append_uint_bounds()
  local r, take = make_renderer(4, 2)
  r:flush()
  take()
  -- Force cursor move with non-finite and large integers via direct cell flush
  r.cur_x = math.huge
  r.cur_y = 0 / 0
  r.curr:set_cell(1, 1, "A", Color.rgb(1, 2, 3), 0, 0)
  local n = r:flush()
  local out = take()
  check(type(n) == "number" and n > 0, "F-02: flush succeeds after non-finite cursor")
  check(contains(out, "\x1b[1;1H"), "F-02: cursor resyncs cleanly")
  check(contains(out, "A"), "F-02: cell rendered")

  -- Exercise huge integer formatting safely by placing a tiny out_cap right before flush
  local r2, take2 = make_renderer(2, 1)
  r2.out_cap = 16
  r2.out_buf = ffi.new("uint8_t[?]", 16)
  r2.curr:set_cell(1, 1, "Z", Color.rgb(255, 128, 64), Color.rgb(10, 20, 30), Style.BOLD)
  local n2 = r2:flush()
  check(type(n2) == "number" and n2 > 16, "F-02: small out_buf grows safely")
  check(contains(take2(), "Z"), "F-02: output intact after grow")

  -- Exercise append_uint upvalue directly via Renderer.flush on large width/height cursor if possible
  -- Also test OutBuf.append_uint non-finite guard via Console
  local out = OutBuf.new(16)
  out:append_uint(math.huge)
  out:append_byte(44)
  out:append_uint(-math.huge)
  out:append_byte(44)
  out:append_uint(0 / 0)
  out:append_byte(44)
  out:append_uint(1e15)
  check(out:get_string() == "0,0,0,1000000000000000", "F-02: non-finite and 1e15 safe")
end

-- [F-10] ImageManager emit_chunks raw sink safety and OutBuf preference
local function test_f10_sink_safety()
  local mgr = ImageManager.new({ mode = "direct", tmux_mode = false })
  local id = assert(mgr:upload_rgba(string.rep("A", 16), 2, 2))
  mgr:place(id, 1, 1, 2, 2)

  -- Raw sink missing capacity must fail closed instead of unchecked ffi.copy
  local capless = { buf = ffi.new("uint8_t[64]"), len = 0 }
  local res, err = mgr:diff_and_emit(capless)
  check(res == nil and contains(tostring(err), "missing capacity"),
    "F-10: capless raw sink rejected: " .. tostring(err))
  check(capless.len == 0, "F-10: capless sink not mutated")

  -- Raw sink with insufficient fixed capacity must refuse write past cap
  assert(mgr:upload_rgba(string.rep("B", 16), 2, 2))
  local small_sink = { buf = ffi.new("uint8_t[8]"), cap = 8, len = 0, pos = 0 }
  local res2, err2 = mgr:diff_and_emit(small_sink)
  check(res2 == nil and contains(tostring(err2), "capacity exceeded"),
    "F-10: undersized raw sink rejected: " .. tostring(err2))
  check(small_sink.len == 0 and small_sink.pos == 0,
    "F-10: undersized sink offsets unchanged")

  -- Raw sink with sufficient capacity and both len and pos updates BOTH
  assert(mgr:upload_rgba(string.rep("C", 16), 2, 2))
  local good_sink = { buf = ffi.new("uint8_t[4096]"), cap = 4096, len = 0, pos = 0 }
  local written = assert(mgr:diff_and_emit(good_sink))
  check(written > 0 and good_sink.len == written and good_sink.pos == written,
    "F-10: raw sink updates both len and pos")

  -- OutBuf sink uses append_literal (Lua string) instead of failing in append_bytes
  assert(mgr:upload_rgba(string.rep("D", 16), 2, 2))
  local ob = OutBuf.new(64)
  local ob_written = assert(mgr:diff_and_emit(ob))
  check(ob_written > 0 and ob.pos == ob_written and ob.len == ob_written,
    "F-10: OutBuf sink works via append_literal")
  check(contains(ob:get_string(), "\x1b_G"), "F-10: OutBuf received APC")
end

-- [F-12] Renderer defensive control/C1 stripping even if Buffer:set_cell bypassed
local function test_f12_renderer_sanitizes_raw_cells()
  local r, take = make_renderer(6, 1)
  r:flush()
  take()

  -- Bypass Buffer:set_cell and poison cell bytes directly
  local c0 = r.curr.cells[0]
  c0.ch[0] = 0x1B
  c0.ch[1] = 91 -- '['
  c0.ch[2] = 51 -- '3'
  c0.ch[3] = 49 -- '1'
  c0.ch[4] = 109 -- 'm'
  c0.ch_len = 5
  c0.width = 1

  -- UTF-8 C1 CSI (0xC2 0x9B)
  local c1 = r.curr.cells[1]
  c1.ch[0] = 0xC2
  c1.ch[1] = 0x9B
  c1.ch_len = 2
  c1.width = 1

  -- Raw C1 0x9B
  local c2 = r.curr.cells[2]
  c2.ch[0] = 0x9B
  c2.ch_len = 1
  c2.width = 1

  -- DEL 0x7F
  local c3 = r.curr.cells[3]
  c3.ch[0] = 0x7F
  c3.ch_len = 1
  c3.width = 1

  -- Valid UTF-8 glyph must still survive
  r.curr:set_cell(5, 1, "中", 0, 0, 0, 2)

  r:flush()
  local out = take()
  -- Strip SYNC_BEGIN/END and expected cursor move \x1b[1;1H
  local body = out:sub(#Renderer.SYNC_BEGIN + 1, #out - #Renderer.SYNC_END)
  body = body:gsub("^\x1b%[1;1H", "")
  check(not contains(body, "\x1b"), "F-12: raw ESC stripped from cell bytes")
  check(not contains(body, "\xC2\x9B"), "F-12: UTF-8 C1 stripped from cell bytes")
  check(not contains(body, "\x9B"), "F-12: raw C1 stripped from cell bytes")
  check(not contains(body, "\x7F"), "F-12: DEL stripped from cell bytes")
  check(contains(body, "中"), "F-12: valid UTF-8 preserved")
end

-- [F-13] Console sanitization across _write_styled_literal, _write_spans, rule, write, InlineRegion
local function test_f13_console_sanitization()
  local chunks = {}
  local c = Console.new({
    color_system = "truecolor",
    is_tty = true,
    term = "xterm-256color",
    width = 30,
    height = 6,
    write_fn = function(ptr, len)
      chunks[#chunks + 1] = ffi.string(ptr, len)
      return len
    end,
  })
  local function take()
    local s = table.concat(chunks)
    for i = #chunks, 1, -1 do chunks[i] = nil end
    return s
  end

  local evil = "A\x1b]52;c;evil\x07B\xC2\x9BC\x7FD\x01E\nF\tG"

  c:print(evil, Color.red)
  local s1 = take()
  check(not contains(s1, "\x1b]52"), "F-13: styled literal strips OSC ESC")
  check(not contains(s1, "\x07") and not contains(s1, "\xC2\x9B")
    and not contains(s1, "\x7F") and not contains(s1, "\x01"),
    "F-13: styled literal strips control/C1")
  check(contains(s1, "38;2;255;0;0") and contains(s1, "F\tG") and contains(s1, "E\nF"),
    "F-13: styled literal preserves intentional SGR, newline, tab")

  c:print("[bold red]" .. evil .. "[/]")
  local s2 = take()
  check(not contains(s2, "\x1b]52") and not contains(s2, "\x07")
    and not contains(s2, "\xC2\x9B") and not contains(s2, "\x7F"),
    "F-13: markup spans strip injected control/C1")
  check(contains(s2, "38;2;255;0;0") and contains(s2, ";1;"),
    "F-13: markup SGR preserved")

  c:write(evil)
  local s3 = take()
  check(not contains(s3, "\x1b") and not contains(s3, "\x07")
    and not contains(s3, "\xC2\x9B") and not contains(s3, "\x7F"),
    "F-13: write strips ESC/C0/DEL/C1")
  check(contains(s3, "E\nF\tG"), "F-13: write preserves newline and tab")

  c:rule("Hi\x1b[31m\xC2\x9B\x07\x7F")
  local s4 = take()
  check(not contains(s4, "\x1b[31m") and not contains(s4, "\xC2\x9B")
    and not contains(s4, "\x07") and not contains(s4, "\x7F"),
    "F-13: rule strips title control/C1")
  check(contains(s4, "Hi"), "F-13: rule preserves title text")

  local reg = c:inline_region({ max_lines = 2, signals = false })
  reg:update({ "L1\x1b[31m\xC2\x9B\x07\nBAD" })
  local s5 = take()
  check(not contains(s5, "\x1b[31m") and not contains(s5, "\xC2\x9B")
    and not contains(s5, "\x07"),
    "F-13: InlineRegion strips control/C1")
  check(contains(s5, "L1") and not contains(s5, "\nBAD"),
    "F-13: InlineRegion strips embedded newline")
  reg:stop()
end

-- [F-18] KGP protocol wrap_tmux/place parity, callback emit without debug.getinfo, O(P) placement diff
local function test_f18_kgp_perf_and_api()
  local wrapped = Protocol.wrap_tmux("\x1b_Gi=1;\x1b\\")
  check(wrapped == "\x1bPtmux;\x1b\x1b_Gi=1;\x1b\x1b\\\x1b\\",
    "F-18: wrap_tmux exact byte parity")

  local placed = Protocol.place(1, 2, 3, 4, 5, 6, { z = -2, tmux_mode = false })
  check(placed == "\x1b[4;3H\x1b_Ga=p,i=1,p=2,c=5,r=6,z=-2,C=1,q=2;\x1b\\",
    "F-18: place positional+table args without pairs()")

  -- Verify 1-arg callback and explicit ptr_len mode do not require debug.getinfo
  local orig_getinfo = debug.getinfo
  debug.getinfo = function() error("debug.getinfo must not be called in emit_chunks") end
  local ok, err = pcall(function()
    local mgr = ImageManager.new({ mode = "direct", tmux_mode = false })
    local got = {}
    assert(mgr:upload_rgba(string.rep("Q", 16), 2, 2))
    mgr:diff_and_emit(function(chunk)
      check(type(chunk) == "string", "F-18: default callback receives string")
      got[#got + 1] = chunk
    end)
    check(#got == 1 and contains(got[1], "\x1b_G"), "F-18: 1-arg callback received APC")

    local mgr2 = ImageManager.new({ mode = "direct", tmux_mode = false, sink_mode = "ptr_len" })
    local got2 = {}
    assert(mgr2:upload_rgba(string.rep("R", 16), 2, 2))
    mgr2:diff_and_emit(function(ptr, len)
      check(type(ptr) == "cdata" and type(len) == "number" and len > 0,
        "F-18: ptr_len callback receives cdata + len")
      got2[#got2 + 1] = ffi.string(ptr, len)
    end)
    check(#got2 == 1 and contains(got2[1], "\x1b_G"), "F-18: ptr_len callback received APC")
  end)
  debug.getinfo = orig_getinfo
  check(ok, tostring(err))

  -- Verify placement map handles many placements cleanly and diffs identically
  local mgr3 = ImageManager.new({ mode = "direct", tmux_mode = false })
  local id = assert(mgr3:upload_rgba(string.rep("P", 16), 2, 2))
  for i = 1, 200 do
    mgr3:place(id, i, 1, 1, 1, { placement_id = i })
  end
  local first = mgr3:diff_and_emit()
  check(contains(first, "a=p,i=1,p=200"), "F-18: 200 placements emitted")
  for i = 1, 200 do
    mgr3:place(id, i, 1, 1, 1, { placement_id = i })
  end
  check(mgr3:diff_and_emit() == "", "F-18: 200 unchanged placements emit 0 bytes")
  -- Move just one placement
  for i = 1, 200 do
    mgr3:place(id, i, (i == 137) and 2 or 1, 1, 1, { placement_id = i })
  end
  local moved = mgr3:diff_and_emit()
  check(contains(moved, "a=d,d=i,i=1,p=137,q=2") and contains(moved, "\x1b[2;137H"),
    "F-18: single moved placement diffed accurately")
  check(not contains(moved, "p=136,"), "F-18: untouched neighbors not re-emitted")

  -- Renderer:flush() uses reusable sink without intermediate string return
  local r, take = make_renderer(4, 1)
  local mgr4 = ImageManager.new({ mode = "direct", tmux_mode = false })
  r:set_image_manager(mgr4)
  local id4 = assert(mgr4:upload_rgba(string.rep("S", 16), 2, 2))
  mgr4:place(id4, 1, 1, 2, 1)
  r:flush()
  local out = take()
  check(out:sub(1, #Renderer.SYNC_BEGIN) == Renderer.SYNC_BEGIN
    and out:sub(-#Renderer.SYNC_END) == Renderer.SYNC_END
    and contains(out, "\x1b_G"),
    "F-18: Renderer:flush emits KGP through reusable sink inside sync frame")
end

-- [F-26] disable_mouse unconditional clear and teardown resilience + unlink_shm
local function test_f26_disable_mouse_and_teardown()
  local fail_write = false
  local emitted = {}
  local r = Renderer.new(4, 2, function(ptr, len)
    local s = ffi.string(ptr, len)
    emitted[#emitted + 1] = s
    if fail_write then return nil, "write failed" end
    return len
  end)
  r:enable_mouse()
  check(r.mouse_enabled == true, "F-26: mouse enabled")
  fail_write = true
  local pos, err = r:disable_mouse()
  check(pos == nil and err == "write failed", "F-26: disable_mouse returns write error")
  check(r.mouse_enabled == false, "F-26: mouse_enabled cleared even on write failure")

  fail_write = false
  emitted = {}
  local unlinked = false
  r:set_image_manager({
    cleanup = function() error("cleanup boom") end,
    unlink_shm = function() unlinked = true; return true end,
  })
  local ok_td, err_td = r:teardown()
  local joined = table.concat(emitted)
  check(ok_td == nil and contains(tostring(err_td), "cleanup boom"),
    "F-26: teardown surfaces cleanup error")
  check(unlinked == true, "F-26: teardown calls unlink_shm")
  check(contains(joined, Renderer.CURSOR_SHOW) and contains(joined, Renderer.ALT_SCREEN_EXIT),
    "F-26: teardown still emits CURSOR_SHOW and ALT_SCREEN_EXIT")
end

-- [F-27] Cursor/style state committed only after write_fn succeeds
local function test_f27_write_failure_resync()
  local should_fail = false
  local chunks = {}
  local r = Renderer.new(4, 1, function(ptr, len)
    if should_fail then return nil, "EIO" end
    chunks[#chunks + 1] = ffi.string(ptr, len)
    return len
  end)
  r:flush()
  chunks = {}

  should_fail = true
  r.curr:set_cell(2, 1, "X", Color.rgb(255, 0, 0), 0, Style.BOLD)
  local pos, err = r:flush()
  check(pos == nil and err == "EIO", "F-27: flush returns write error")
  check(r.cur_x == -1 and r.cur_y == -1 and r.cur_fg == -1
    and r.cur_bg == -1 and r.cur_attrs == -1 and r.force_full == true,
    "F-27: state invalidated on write_fn failure")

  should_fail = false
  local pos2 = assert(r:flush())
  local out2 = table.concat(chunks)
  check(pos2 > 0 and contains(out2, "\x1b[1;1H") and contains(out2, "X")
    and contains(out2, "38;2;255;0;0"),
    "F-27: subsequent flush resyncs full frame and emits X with color")
end

-- [F-30] SHM ring preserves unemitted pending uploads + entropy mix within 24 bytes
local function test_f30_shm_pending_and_entropy()
  local names = {}
  local seen_entropy = {}
  for i = 1, 20 do
    local n = Protocol.format_shm_name(12345, 1)
    check(n:match("^/lt_12345_%d+$") ~= nil, "F-30: decimal shm name pattern: " .. n)
    check(#n <= 24, "F-30: shm name <= 24 bytes: " .. n)
    seen_entropy[n] = true
    names[#names + 1] = n
  end
  local distinct = 0
  for _ in pairs(seen_entropy) do distinct = distinct + 1 end
  check(distinct > 1, "F-30: format_shm_name mixes entropy for identical pid/seq")

  -- Verify manager does NOT unlink shm slots while still referenced by pending_uploads
  local unlinked = {}
  local orig_unlink = posix.shm_unlink
  local seq_counter = 0
  local fake_protocol = {
    transmit_shm = function()
      seq_counter = seq_counter + 1
      local name = "/lt_fake_" .. seq_counter
      return "\x1b_Gt=s;" .. name .. "\x1b\\", name
    end,
    delete_all = function() return "\x1b_Ga=d,d=A,q=2;\x1b\\" end,
  }
  posix.shm_unlink = function(name)
    unlinked[#unlinked + 1] = name
    return true
  end

  local ok, err = pcall(function()
    local mgr = ImageManager.new({ mode = "shm", tmux_mode = false, protocol = fake_protocol })
    for _ = 1, 20 do
      assert(mgr:upload_rgba(string.rep("M", 16), 2, 2))
    end
    check(#unlinked == 0, "F-30: pending shm slots NOT unlinked before diff_and_emit")
    local emitted = mgr:diff_and_emit()
    check(contains(emitted, "/lt_fake_1\x1b\\") and contains(emitted, "/lt_fake_20\x1b\\"),
      "F-30: all 20 pending uploads emitted")
    check(#unlinked == 4, "F-30: ring trimmed oldest 4 after emit (got " .. #unlinked .. ")")
    mgr:unlink_shm()
    check(#unlinked == 20, "F-30: unlink_shm unlinked remaining 16 slots")
  end)
  posix.shm_unlink = orig_unlink
  check(ok, tostring(err))
end

-- [F-31] CSI u surrogate/control text_cp rejection and ESC+Ctrl ctrl=true
local function test_f31_parser_csi_u_and_alt_ctrl()
  local p = Parser.new()
  local ev = {}
  -- Surrogate associated text (0xD800 = 55296)
  p:feed("\x1b[97;1;55296u", nil, ev)
  check(#ev == 1 and ev[1].key == "a" and ev[1].char == "a",
    "F-31: surrogate text_cp ignored")

  ev = {}
  -- Control char associated text (0x1B = 27)
  p:feed("\x1b[97;1;27u", nil, ev)
  check(#ev == 1 and ev[1].key == "a" and ev[1].char == "a",
    "F-31: C0 control text_cp ignored")

  ev = {}
  -- C1 control associated text (0x9B = 155)
  p:feed("\x1b[97;1;155u", nil, ev)
  check(#ev == 1 and ev[1].key == "a" and ev[1].char == "a",
    "F-31: C1 control text_cp ignored")

  ev = {}
  -- ESC + Ctrl-A (0x1B 0x01)
  p:feed("\x1b\x01", nil, ev)
  check(#ev == 1 and ev[1].key == "a" and ev[1].ctrl == true and ev[1].alt == true,
    "F-31: ESC+0x01 sets ctrl=true and alt=true")
end

-- [F-32] OSC/DCS/APC/PM/SOS discard states, CSI_IGNORE, bounded length/ESC recovery
local function test_f32_parser_string_and_csi_ignore()
  local p = Parser.new()
  local ev = {}
  -- OSC terminated by BEL
  p:feed("\x1b]0;secret-title\x07x", nil, ev)
  check(#ev == 1 and ev[1].key == "x", "F-32: OSC BEL discarded, trailing key preserved")

  ev = {}
  -- OSC terminated by ST
  p:feed("\x1b]52;c;AAAA\x1b\\y", nil, ev)
  check(#ev == 1 and ev[1].key == "y", "F-32: OSC ST discarded")

  ev = {}
  -- APC, DCS, PM, SOS
  p:feed("\x1b_Gi=1;OK\x1b\\\x1bPtmux;abc\x1b\\\x1b^pm\x1b\\\x1bXsos\x1b\\z", nil, ev)
  check(#ev == 1 and ev[1].key == "z", "F-32: APC/DCS/PM/SOS discarded cleanly")

  ev = {}
  -- Unterminated OSC recovers on ESC[A and bounded MAX_STRING_LEN
  p:feed("\x1b]0;broken\x1b[A", nil, ev)
  check(#ev == 1 and ev[1].key == "up", "F-32: ESC recovery from unterminated OSC")

  ev = {}
  p:feed("\x1b]0;" .. string.rep("q", Parser.MAX_STRING_LEN + 10) .. "k", nil, ev)
  check(#ev >= 1 and ev[#ev].key == "k", "F-32: bounded OSC exits stuck state")

  ev = {}
  -- Oversized CSI enters CSI_IGNORE and consumes trailing parameter bytes until final byte
  p:feed("\x1b[" .. string.rep("1", 70) .. "234;5A" .. "m", nil, ev)
  check(#ev == 1 and ev[1].key == "m",
    "F-32: oversized CSI consumes tail until final byte without leaking")
end

-- [F-33] InlineRegion sync_output=false honored even when console.sync_output=true
local function test_f33_inline_region_sync_output()
  local c = Console.new({
    color_system = "truecolor",
    is_tty = true,
    sync_output = true,
    width = 20,
    height = 4,
    write_fn = function() return true end,
  })
  local reg = c:inline_region({ sync_output = false, signals = false })
  check(reg.sync_output == false, "F-33: explicit sync_output=false overrides console.sync_output")
  local reg_default = c:inline_region({ signals = false })
  check(reg_default.sync_output == true, "F-33: omitted sync_output inherits console.sync_output")
end

-- [F-47] base64 validation/decode strictness, protocol action allowlist, capabilities empty-poll backoff
local function test_f47_validation_and_backoff()
  check(base64.encoded_length(math.huge) == 0, "F-47: encoded_length(Inf) == 0")
  check(base64.encoded_length(0 / 0) == 0, "F-47: encoded_length(NaN) == 0")

  local buf, n, err = base64.encode_buffer("abc", math.huge)
  check(buf == nil and n == nil and err ~= nil, "F-47: encode_buffer rejects Inf len")
  buf, n, err = base64.encode_buffer("abc", 10)
  check(buf == nil and n == nil and err ~= nil, "F-47: encode_buffer rejects len > #str")
  buf, n, err = base64.encode_buffer("abc", -1)
  check(buf == nil and n == nil and err ~= nil, "F-47: encode_buffer rejects negative len")

  local d, derr = base64.decode("Zg==!")
  check(d == nil and derr ~= nil, "F-47: decode rejects trailing garbage after =")
  d, derr = base64.decode("Zg=A")
  check(d == nil and derr ~= nil, "F-47: decode rejects invalid padding sequence")
  d, derr = base64.decode("!AAA")
  check(d == nil and derr ~= nil, "F-47: decode rejects invalid char")
  d, derr = base64.decode("Zm9vY")
  check(d == nil and derr ~= nil, "F-47: decode rejects truncated input")
  check(base64.decode("Zm9vYg==") == "foob", "F-47: decode valid padded string")

  local seq, serr = Protocol.transmit_direct(string.rep("A", 16), 2, 2, {
    action = "t;inject=1",
    tmux_mode = false,
  })
  check(seq == nil and contains(tostring(serr), "action"),
    "F-47: transmit_direct rejects non-allowlisted action")
  local seq2, serr2 = Protocol.transmit_shm(string.rep("A", 16), 2, 2, {
    action = "x",
    tmux_mode = false,
  })
  check(seq2 == nil and contains(tostring(serr2), "action"),
    "F-47: transmit_shm rejects non-allowlisted action")

  -- Capabilities.detect must sleep instead of tight-spinning on empty string polls
  local polls = 0
  Capabilities.detect(nil, {
    write_fn = function(_, len) return len end,
    poll_fn = function()
      polls = polls + 1
      return "", nil
    end,
    timeout_ms = 20,
    tmux = false,
    term = "xterm-256color",
    colorterm = "",
  })
  check(polls < 30, "F-47: Capabilities.detect sleeps on empty poll (polls=" .. tostring(polls) .. ")")

  -- Empty chunk with EOF error exits promptly
  local eof_polls = 0
  Capabilities.detect(nil, {
    write_fn = function(_, len) return len end,
    poll_fn = function()
      eof_polls = eof_polls + 1
      return "", "eof"
    end,
    timeout_ms = 120,
    tmux = false,
    term = "xterm-256color",
    colorterm = "",
  })
  check(eof_polls == 1, "F-47: Capabilities.detect breaks on empty chunk + EOF")

  -- Markup.plain works with nil out_spans too
  check(Markup.plain("[bold red]Hello[/] [[world]]") == "Hello [world]",
    "F-53: Markup.plain handles nil out_spans and multi-span concat")
end

test_f02_append_uint_bounds()
test_f10_sink_safety()
test_f12_renderer_sanitizes_raw_cells()
test_f13_console_sanitization()
test_f18_kgp_perf_and_api()
test_f26_disable_mouse_and_teardown()
test_f27_write_failure_resync()
test_f30_shm_pending_and_entropy()
test_f31_parser_csi_u_and_alt_ctrl()
test_f32_parser_string_and_csi_ignore()
test_f33_inline_region_sync_output()
test_f47_validation_and_backoff()

print("[PASS] test_sec_terminal_kgp.lua")
return true
