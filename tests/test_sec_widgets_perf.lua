local function find_root()
  local script = (arg and arg[0]) or "tests/test_sec_widgets_perf.lua"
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

local ffi = require("ffi")
local Color = require("cursed.core.color_math")
local Palette = require("cursed.core.palette")
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Layout = require("cursed.layout.layout")
local Constraint = Layout.Constraint
local Rect = require("cursed.layout.rect")
local Blitter = require("cursed.media.blitter")
local RasterCanvas = require("cursed.media.raster_canvas")
local Common = require("cursed.widgets.common")
local Progress = require("cursed.widgets.progress")
local Spinner = require("cursed.widgets.spinner")
local Canvas = require("cursed.widgets.canvas")
local BarChart = require("cursed.widgets.barchart")
local Sparkline = require("cursed.widgets.sparkline")
local Chart = require("cursed.widgets.chart")
local List = require("cursed.widgets.list")
local TableWidget = require("cursed.widgets.table")
local Video = require("cursed.widgets.video")

local function check(cond, msg)
  if not cond then error(msg or "assertion failed", 2) end
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function cell_text(c)
  local len = tonumber(c.ch_len) or 0
  if len <= 0 then return "" end
  return ffi.string(c.ch, len)
end

local function test_color_math_bounds_and_steps()
  -- [F-03] 1024 stops (exact MAX_STOPS) and > 1024 stops clamped cleanly
  local stops = {}
  for i = 1, 1024 do
    stops[i] = { (i - 1) / 1023, Color.rgb(i % 256, 64, 128) }
  end
  local out = ffi.new("uint8_t[?]", 32 * 4)
  check(Color.gradient_into(out, 32, stops, { space = "rgb" }) == true,
    "F-03: 1024 stops accepted without OOB")
  check(out[3] == 255 and out[31 * 4 + 3] == 255, "F-03: alpha opaque")

  local too_many = {}
  for i = 1, 1100 do
    too_many[i] = Color.rgb(0, i % 256, 255)
  end
  check(Color.gradient_into(out, 16, too_many, { space = "rgb" }) == true,
    "F-03: >1024 stops clamped cleanly")

  -- [F-15] reject NaN, +/-Inf, and oversized steps
  check(Color.gradient_into(out, math.huge, { Color.rgb(255, 0, 0) }) == false,
    "F-15: gradient_into rejects +Inf")
  check(Color.gradient_into(out, -math.huge, { Color.rgb(255, 0, 0) }) == false,
    "F-15: gradient_into rejects -Inf")
  check(Color.gradient_into(out, 0 / 0, { Color.rgb(255, 0, 0) }) == false,
    "F-15: gradient_into rejects NaN")
  check(Color.gradient_into(out, 1048577, { Color.rgb(255, 0, 0) }) == false,
    "F-15: gradient_into rejects >MAX_GRADIENT_STEPS")

  local red = Color.rgb(255, 0, 0)
  check(Color.gradient({ red }, math.huge).steps == 0,
    "F-15: gradient rejects +Inf")
  check(Color.gradient({ red }, -math.huge).steps == 0,
    "F-15: gradient rejects -Inf")
  check(Color.gradient({ red }, 0 / 0).steps == 0,
    "F-15: gradient rejects NaN")
  check(Color.gradient({ red }, 1048577).steps == 0,
    "F-15: gradient rejects >MAX_GRADIENT_STEPS")
end

local function test_layout_bounds_and_solver()
  -- [F-04] 512 constraints (exact MAX_CONSTRAINTS) and >512 clamped
  local cs = {}
  for i = 1, 512 do cs[i] = Constraint.length(1) end
  local out = {}
  local rects, count = Layout.split(Rect.new(1, 1, 600, 1), "horizontal", cs, nil, out)
  check(count == 512 and rects[512].width == 1, "F-04: 512 constraints in bounds")

  for i = 513, 600 do cs[i] = Constraint.length(1) end
  rects, count = Layout.split(Rect.new(1, 1, 600, 1), "horizontal", cs, nil, out)
  check(count == 512, "F-04: >512 constraints clamped")

  -- [F-39] min absorbs excess when no fill; max does not starve fixed/tight layouts
  Layout.split(Rect.new(1, 1, 30, 1), "horizontal",
    { Constraint.min(5), Constraint.max(10) }, nil, out)
  check(out[1].width == 20 and out[2].width == 10,
    "F-39: min absorbs excess while max caps")

  Layout.split(Rect.new(1, 1, 15, 1), "horizontal",
    { Constraint.max(10), Constraint.length(10) }, nil, out)
  check(out[1].width == 5 and out[2].width == 10,
    "F-39: max does not starve fixed length")

  Layout.split(Rect.new(1, 1, 12, 1), "horizontal",
    { Constraint.max(10), Constraint.max(10) }, nil, out)
  check(out[1].width == 6 and out[2].width == 6,
    "F-39: multiple max slots share evenly up to cap")

  Layout.split(Rect.new(1, 1, 30, 1), "horizontal",
    { Constraint.min(5), Constraint.max(10), Constraint.fill(1) }, nil, out)
  check(out[1].width == 5 and out[2].width == 10 and out[3].width == 15,
    "F-39: min/max/fill compatibility preserved")

  Layout.split(Rect.new(1, 1, 10, 1), "horizontal",
    { Constraint.fill(1e308), Constraint.fill(1e308) }, nil, out)
  check(out[1].width + out[2].width == 10 and out[1].width >= 0 and out[2].width >= 0,
    "F-39: overflowing fill weights normalized")

  Layout.split(Rect.new(1, 1, 20, 1), "horizontal",
    {
      Constraint.percentage(0 / 0),
      Constraint.ratio(math.huge, 1),
      Constraint.length(math.huge),
      Constraint.fill(0 / 0),
    }, nil, out)
  local total = out[1].width + out[2].width + out[3].width + out[4].width
  check(total == 20, "F-39: non-finite constraints stay safe")
end

local function test_progress_and_spinner()
  -- [F-13] sanitize task.description
  local dirty_desc = "job\x1b[31m\x07\n\r\x7f\xC2\x9Bok\xC2\xA0end"
  local bar = Progress.ProgressBar.new({
    description = dirty_desc,
    total = 100,
    completed = 10,
    columns = { "description" },
  })
  local rendered = bar:render_text(0)
  check(not rendered:find("\x1b", 1, true), "F-13: ESC stripped")
  check(not rendered:find("\x07", 1, true), "F-13: BEL stripped")
  check(not rendered:find("\n", 1, true), "F-13: LF stripped")
  check(not rendered:find("\r", 1, true), "F-13: CR stripped")
  check(not rendered:find("\x7f", 1, true), "F-13: DEL stripped")
  check(not rendered:find("\xC2\x9B", 1, true), "F-13: UTF-8 C1 CSI stripped")
  check(rendered:find("\xC2\xA0", 1, true) ~= nil, "F-13: NBSP preserved")
  check(rendered:find("job[31mok", 1, true) ~= nil, "F-13: normal text preserved")

  -- [F-09] truncated/overlong/surrogate/>0x10FFFF UTF-8, control skipping, wide partner cleanup
  local buf = Buffer.new(12, 2)
  local frame = Frame.new({ buffer = buf, area = Rect.new(1, 1, 12, 2) })
  buf:set_cell(1, 1, "中", 0, 0, 0, 2)
  buf:set_cell(3, 1, "中", 0, 0, 0, 2)
  local bad_bar = Progress.ProgressBar.new({
    description = "A",
    total = 10,
    completed = 1,
    columns = { "description" },
  })
  -- Overwrite raw outbuf via render_to bypass: test malformed UTF-8 directly
  local saved_render_to = bad_bar.render_to
  bad_bar.render_to = function(self, out)
    out:reset()
    out:append_literal("A\x01\x7f\xC2\x80B\xE0\x80\xAF\xED\xA0\x80\xF4\x90\x80\x80\xE2\x96")
    return out
  end
  bad_bar:render(frame, Rect.new(1, 1, 12, 1))
  bad_bar.render_to = saved_render_to
  check(cell_text(buf:get_cell(1, 1)) == "A" and buf:get_cell(1, 1).width == 1,
    "F-09: overwrote wide left cell with A")
  check(cell_text(buf:get_cell(2, 1)) == "B" and buf:get_cell(2, 1).width == 1,
    "F-09: C0/DEL/C1 dropped without advancing x")
  -- Also test overwriting only the continuation cell (x=2) clears left half (x=1)
  buf:set_cell(1, 2, "中", 0, 0, 0, 2)
  bad_bar:render(frame, Rect.new(2, 2, 4, 1))
  check(cell_text(buf:get_cell(1, 2)) == " " and buf:get_cell(1, 2).width == 1,
    "F-09: orphaned wide left partner cleared")
  check(cell_text(buf:get_cell(2, 2)) == "A",
    "F-09: continuation cell overwritten cleanly")

  -- [F-50] finite guards in Spinner, ProgressTask, ProgressBar, MultiProgress
  local sp = Spinner.new({ interval = 0 / 0, fps = 0 })
  check(sp.interval == 0.1, "F-50: spinner interval guards NaN/fps=0")
  check(type(sp:get_frame(0 / 0)) == "string", "F-50: spinner get_frame NaN safe")
  check(type(sp:get_frame(math.huge)) == "string", "F-50: spinner get_frame Inf safe")

  local task = Progress.ProgressTask.new({
    total = 10, completed = math.huge, ema_rate = 0 / 0, start_sec = 0 / 0,
  })
  check(task.completed == 0 and task.ema_rate == 0 and task.start_sec == nil,
    "F-50: ProgressTask.new finite guards")
  task:update(0 / 0, math.huge)
  task:update(math.huge, -math.huge)
  check(task.completed == 0, "F-50: ProgressTask:update rejects non-finite delta")
  task:set_completed(math.huge, 0 / 0)
  check(task.completed == 0, "F-50: ProgressTask:set_completed rejects non-finite value")

  local ind = Progress.IndeterminateBar.new({ bar_width = 8 })
  check(#ind:render_text(0 / 0) > 0 and #ind:render_text(math.huge) > 0,
    "F-50: indeterminate shimmer finite guard")

  local mp = Progress.MultiProgress.new({ max_hz = 0 / 0 })
  check(mp.max_hz == 20, "F-50: MultiProgress max_hz NaN guard")
end

local function test_raster_canvas_fixes()
  -- [F-50] RasterCanvas.new non-finite dims
  local bad_rc = RasterCanvas.new(0 / 0, math.huge)
  check(bad_rc.width == 0 and bad_rc.height == 0,
    "F-50: RasterCanvas.new guards non-finite dims")

  -- [F-14] aa_line_state rejects NaN/Inf and clips huge coordinates
  local rc = RasterCanvas.new(20, 10)
  rc:clear(0, 0, 0, 0)
  rc._wu_r, rc._wu_g, rc._wu_b, rc._wu_alpha = 255, 0, 0, 255
  check(rc:aa_line_state(0 / 0, 0, 5, 5) == false, "F-14: aa_line_state NaN")
  check(rc:aa_line_state(-math.huge, 0, 5, 5) == false, "F-14: aa_line_state -Inf")
  check(rc:aa_line_state(-1e6, 5, 1e6, 5) == true, "F-14: aa_line_state clips huge line")
  local r, g, b, a = rc:get_pixel(0, 5)
  check(r == 255 and a == 255, "F-14: clipped aa_line_state draws inside canvas")
  check(rc:aa_line_state(50, 50, 60, 60) == false, "F-14: outside segment rejected")

  -- [F-16] area_fill vertical, reversed, overlapping, NaN gaps, aa==0, bad count
  rc:clear(0, 0, 0, 0)
  local xs = { 2, 2, 10, 0 / 0, 6, 14 }
  local ys = { 2, 8, 2, 5, 6, 6 }
  check(rc:area_fill(xs, ys, 6, 9, 0, 255, 0, 255) == true,
    "F-16: area_fill with vertical and NaN gap")
  local _, gg, _, ga = rc:get_pixel(5, 5)
  check(gg == 255 and ga == 255, "F-16: covered pixel filled")
  local _, _, _, gap_a = rc:get_pixel(10, 8)
  check(gap_a == 255, "F-16: column at right edge filled")
  check(rc:area_fill({ 10, 2 }, { 3, 7 }, 2, 9, 0, 0, 255, 255) == true,
    "F-16: reversed segment")
  check(rc:area_fill({ 2, 6, 2, 6 }, { 2, 2, 6, 6 }, 4, 8, 255, 255, 0, 255) == true,
    "F-16: overlapping segments")
  check(rc:area_fill({ 1, 5 }, { 2, 2 }, 0 / 0, 8, 255, 0, 0, 255) == false,
    "F-16: area_fill NaN count")
  check(rc:area_fill({ 1, 5 }, { 2, 2 }, 2, 8, 255, 0, 0, 0) == true,
    "F-16: area_fill alpha 0 returns true")
  -- Single point returns false
  check(rc:area_fill({ 5 }, { 5 }, 1, 8, 255, 0, 0, 255) == false,
    "F-16: single point returns false")

  -- [F-18] _dirty skips redundant update_rgba
  local uploads, updates, frees = 0, 0, 0
  local mgr = {
    upload_rgba = function() uploads = uploads + 1; return 1 end,
    update_rgba = function() updates = updates + 1; return 1 end,
    place = function() return true end,
    free_image = function() frees = frees + 1 end,
  }
  local buf = Buffer.new(10, 5)
  local frame = Frame.new({
    buffer = buf, area = Rect.new(1, 1, 10, 5),
    cell_px = { w = 4, h = 4 }, blitter = "kgp", image_manager = mgr,
  })
  local drc = RasterCanvas.new(40, 20)
  local rect = Rect.new(1, 1, 10, 5)
  check(drc:blit_to_frame(frame, rect, { blitter = "kgp" }) == true, "F-18: first blit")
  check(uploads == 1 and updates == 0 and drc._dirty == false, "F-18: uploaded once")
  check(drc:blit_to_frame(frame, rect, { blitter = "kgp" }) == true, "F-18: second blit")
  check(uploads == 1 and updates == 0, "F-18: unchanged frame skips update_rgba")
  drc:pixel(1, 1, 255, 0, 0, 255)
  check(drc._dirty == true, "F-18: mutation sets _dirty")
  check(drc:blit_to_frame(frame, rect, { blitter = "kgp" }) == true, "F-18: third blit")
  check(updates == 1 and drc._dirty == false, "F-18: dirty frame updates once")
  drc:blit_to_frame(frame, rect, { blitter = "sextant" })
  check(frees == 1, "F-18: blitter switch frees kgp")
  drc:blit_to_frame(frame, rect, { blitter = "kgp" })
  check(uploads == 2, "F-18: switching back to kgp re-uploads")
end

local function test_player_and_decoder_fixes()
  -- [F-24] CURSED_MEDIA_SHIM fail-closed check via child LuaJIT process
  if arg and arg[-1] then
    local cmd = shell_quote(arg[-1])
      .. " -e " .. shell_quote(
        "package.path = " .. string.format("%q", package.path) .. "; "
        .. "local ok, err = pcall(require, 'cursed.media.decoder'); "
        .. "assert(ok, tostring(err)); ok, err = err.open('x.mp4'); "
        .. "assert(not ok, 'expected fail-closed'); "
        .. "assert(tostring(err):find('CURSED_MEDIA_SHIM', 1, true), tostring(err))"
      )
    local env_cmd = "CURSED_MEDIA_SHIM=/nonexistent/cursed_missing_shim.so " .. cmd
    local ok = os.execute(env_cmd)
    check(ok == true or ok == 0, "F-24: CURSED_MEDIA_SHIM fails closed")
  end

  -- Load VideoPlayer using stubbed decoder if libmedia_shim isn't present
  local saved_dec = package.loaded["cursed.media.decoder"]
  local temp_stub = false
  if not saved_dec then
    local ok_real, real_dec = pcall(require, "cursed.media.decoder")
    if not ok_real then
      package.loaded["cursed.media.decoder"] = {}
      temp_stub = true
    else
      saved_dec = real_dec
    end
  end
  local ok_player, Media = pcall(require, "cursed.media.player")
  if temp_stub then
    package.loaded["cursed.media.decoder"] = nil
    package.loaded["cursed.media.player"] = nil
  end
  check(ok_player and Media and Media.VideoPlayer, "load VideoPlayer for mock tests")
  local VideoPlayer = Media.VideoPlayer

  local skip_calls, next_calls, seek_calls = 0, 0, {}
  local ptr_buf = ffi.new("uint8_t[16]")
  local cur_w, cur_h, pts_seq = 2, 2, 0
  local fail_upload, fail_update, fail_place = false, false, false
  local freed_ids = {}
  local mock_decoder = {
    ptr = ffi.cast("uint8_t *", ptr_buf),
    width = function() return cur_w end,
    height = function() return cur_h end,
    src_width = function() return 4 end,
    src_height = function() return 4 end,
    next_frame = function()
      next_calls = next_calls + 1
      pts_seq = pts_seq + 0.1
      return ptr_buf, pts_seq
    end,
    skip_frame = function()
      skip_calls = skip_calls + 1
      pts_seq = pts_seq + 0.1
      return true, pts_seq
    end,
    resize = function(_, w, h) cur_w, cur_h = w, h; return true end,
    seek = function(_, s) seek_calls[#seek_calls + 1] = s; return true end,
    rewind = function() pts_seq = 0; return true end,
    close = function() return true end,
  }
  local mock_mgr = {
    upload_rgba = function()
      if fail_upload then return nil, "upload boom" end
      return 42
    end,
    update_rgba = function()
      if fail_update then return nil, "update boom" end
      return 42
    end,
    place = function()
      if fail_place then return nil, "place boom" end
      return true
    end,
    free_image = function(_, id) freed_ids[#freed_ids + 1] = id end,
    invalidate = function() end,
  }
  local p = setmetatable({
    decoder = mock_decoder,
    image_manager = mock_mgr,
    opts = {},
    image_id = 1,
    blitter = "kgp",
    rgba_ptr = mock_decoder.ptr,
    rgba_width = 2,
    rgba_height = 2,
    width = 2,
    height = 2,
    src_width = 4,
    src_height = 4,
    fps = 10,
    duration = 10,
    frame_interval = 0.1,
    loop = true,
    playing = true,
    max_frame_skip = 3,
    current_pts = 0.0,
    pending = false,
    pending_pts = 0.0,
    origin_wall = 0.0,
    origin_media = 0.0,
    opened_at = 0.0,
    last_now = 0.0,
    at_eof = false,
    closed = false,
    frames_updated = 0,
    dropped_frames = 0,
  }, VideoPlayer)

  -- [F-20] seek rejects NaN / +/-Inf
  local sok, serr = p:seek(0 / 0, 1.0)
  check(sok == nil and serr == "invalid seek timestamp", "F-20: seek rejects NaN")
  sok, serr = p:seek(math.huge, 1.0)
  check(sok == nil and serr == "invalid seek timestamp", "F-20: seek rejects +Inf")
  sok, serr = p:seek(-math.huge, 1.0)
  check(sok == nil and serr == "invalid seek timestamp", "F-20: seek rejects -Inf")

  -- [F-23] next_timeout_ms NaN / +Inf
  p.origin_media = 0 / 0
  check(p:next_timeout_ms(0) == 0, "F-23: next_timeout_ms NaN -> 0")
  p.origin_media = -math.huge
  check(p:next_timeout_ms(0) == 1000, "F-23: next_timeout_ms +Inf delta -> 1000")
  p.origin_media = 0.0
  p.origin_wall = 0.0

  -- [F-44] + [F-23] tick uses skip_frame when dropping and resyncs on severe lag
  check(p:tick(2.0) == true, "F-44/F-23: tick advances after severe lag")
  check(skip_calls == 3, "F-44: skip_frame called 3 times for max_frame_skip=3")
  check(next_calls == 1, "F-44: next_frame called once for displayed frame")
  check(p.origin_wall == 2.0 and p.origin_media == p.current_pts,
    "F-23: clock resynced after max_frame_skip lag")

  -- [F-23] update_rgba error stops playing & clears pending
  fail_update = true
  check(p:tick(2.2) == false, "F-23: update_rgba failure returns false")
  check(p.playing == false and p.pending == false,
    "F-23: update_rgba failure stops busy-spin")
  fail_update = false

  -- [F-22] resize keeps old width/height on upload_rgba failure and syncs rgba_ptr/dims
  p.last_now = nil
  p.origin_wall = nil
  fail_upload = true
  local rok, rerr = p:resize(4, 4)
  check(rok == nil and rerr == "upload boom", "F-22: resize propagates upload error")
  check(p.width == 2 and p.height == 2, "F-22: old width/height kept on upload failure")
  check(p.rgba_width == 4 and p.rgba_height == 4,
    "F-22: rgba_width/rgba_height synced on upload failure")
  local rptr, rw, rh = p:rgba()
  check(rptr ~= nil and rw == 4 and rh == 4, "F-22: rgba() matches resized buffer")
  fail_upload = false

  -- [F-22] resize checks place() return value
  p.placed = { x = 1, y = 1, cols = 2, rows = 2, opts = {} }
  fail_place = true
  local pok, perr = p:resize(2, 2)
  check(pok == nil and perr == "place boom", "F-22: resize checks place() return")
  fail_place = false

  -- [F-22] resize does NOT rewind to 0 if seek(resume_pts) succeeded but hit EOF
  seek_calls = {}
  mock_decoder.next_frame = function() return nil, "eof" end
  check(p:resize(2, 2) == true, "F-22: resize handles EOF after successful seek")
  check(#seek_calls == 1, "F-22: did not rewind to 0 after successful seek returned EOF")

  -- [F-23] set_blitter leaving kgp frees old image_id and clears it
  local prev_id = p.image_id
  check(prev_id ~= nil, "F-23: has kgp image_id before mode switch")
  check(p:set_blitter("halfblock") == true, "F-23: set_blitter halfblock")
  check(p.image_id == nil and freed_ids[#freed_ids] == prev_id,
    "F-23: leaving kgp frees old image_id")
end

local function test_widgets_and_palette()
  -- [F-36] Chart ticks/y_label clamped to ix, not column 1
  local buf = Buffer.new(40, 12)
  local frame = Frame.new({ buffer = buf, area = Rect.new(1, 1, 40, 12) })
  local chart = Chart.new({
    backend = "ascii",
    x_bounds = { 0, 100 },
    y_bounds = { 100000, 999999 },
    y_label = "LONGYLABEL",
    x_label = "X",
  }):scatter({ 10, 50, 90 }, { 200000, 500000, 900000 }, { marker = "x" })
  check(chart:render(frame, Rect.new(10, 3, 28, 8)) == true, "F-36: offset chart render")
  for y = 1, 12 do
    for x = 1, 9 do
      check(cell_text(buf:get_cell(x, y)) == " ",
        "F-36: chart must not draw outside rect at col " .. x .. " row " .. y)
    end
  end

  -- [F-50] ASCII scatter emits custom mbyte ('x') instead of hardcoded 'o'
  local saw_x = false
  for y = 3, 10 do
    for x = 10, 37 do
      if cell_text(buf:get_cell(x, y)) == "x" then saw_x = true end
    end
  end
  check(saw_x, "F-50: ASCII scatter emits custom marker 'x'")

  -- [F-38] Blitter.halfblock, Blitter.sextant, Canvas:render clear wide-char partners
  local wbuf = Buffer.new(6, 2)
  local rgba = ffi.new("uint8_t[?]", 4 * 6 * 4)
  for i = 0, 4 * 6 * 4 - 1 do rgba[i] = 255 end
  wbuf:set_cell(1, 1, "中", 0, 0, 0, 2)
  Blitter.halfblock(wbuf, Rect.new(2, 1, 1, 1), rgba, 4, 6, { fit = "stretch" })
  check(cell_text(wbuf:get_cell(1, 1)) == " " and wbuf:get_cell(1, 1).width == 1,
    "F-38: halfblock clears orphaned left wide cell")

  wbuf:set_cell(1, 1, "中", 0, 0, 0, 2)
  Blitter.sextant(wbuf, Rect.new(2, 1, 1, 1), rgba, 4, 6, { fit = "stretch" })
  check(cell_text(wbuf:get_cell(1, 1)) == " " and wbuf:get_cell(1, 1).width == 1,
    "F-38: sextant clears orphaned left wide cell")

  wbuf:set_cell(1, 1, "中", 0, 0, 0, 2)
  local cframe = Frame.new({ buffer = wbuf, area = Rect.new(1, 1, 6, 2) })
  local cv = Canvas.new(function(ctx)
    check(ctx:polyline({ 0, 1 }, { 0, 1 }, 0 / 0, 0x02FFFFFF) == false,
      "F-38: polyline rejects NaN count")
    check(ctx:polyline({ 0, 1 }, { 0, 1 }, math.huge, 0x02FFFFFF) == false,
      "F-38: polyline rejects +Inf count")
    ctx:polyline({ 0, 1 }, { 0, 1 }, 1e9, 0x02FFFFFF)
  end)
  cv:render(cframe, Rect.new(2, 1, 2, 1))
  check(cell_text(wbuf:get_cell(1, 1)) == " " and wbuf:get_cell(1, 1).width == 1,
    "F-38: Canvas:render clears orphaned left wide cell")

  -- [F-38] Common.to_int, BarChart, Sparkline finite guards
  check(Common.to_int(0 / 0, 7) == 7 and Common.to_int(math.huge, 7) == 7
    and Common.to_int(-math.huge, 7) == 7, "F-38: Common.to_int finite guard")

  local bc_buf = Buffer.new(10, 4)
  local bc_frame = Frame.new({ buffer = bc_buf, area = Rect.new(1, 1, 10, 4) })
  local bc = BarChart.new({ bars = { math.huge, 0 / 0, -5, 4 } })
  check(bc:render(bc_frame, Rect.new(1, 1, 10, 4)) == true, "F-38: BarChart finite safe")

  local sp_buf = Buffer.new(10, 2)
  local sp_frame = Frame.new({ buffer = sp_buf, area = Rect.new(1, 1, 10, 2) })
  local sk = Sparkline.new({ data = { math.huge, 0 / 0, 2, 4 } })
  check(sk:render(sp_frame, Rect.new(1, 1, 10, 2)) == true, "F-38: Sparkline finite safe")
  check(cell_text(sp_buf:get_cell(4, 2)) == "█",
    "F-38: Sparkline auto-max ignores +Inf/NaN")

  -- [F-45] Palette lookup accuracy (all named entries, case/hyphen normalization, miss)
  for i = 1, #Palette.named do
    local e = Palette.named[i]
    check(Palette.lookup(e.name) == e.color, "F-45: lookup " .. e.name)
    local upper_hyphen = e.name:upper():gsub("_", "-")
    check(Palette.lookup(upper_hyphen) == e.color, "F-45: normalized lookup " .. upper_hyphen)
  end
  check(Palette.lookup("not_a_real_color_name") == nil, "F-45: unknown color returns nil")

  -- [F-48] ListState & TableState empty item_count
  local ls = List.ListState.new({ item_count = 0 })
  check(ls:select_next() == nil and ls.selected == nil, "F-48: ListState select_next empty")
  check(ls:select_prev() == nil and ls.selected == nil, "F-48: ListState select_prev empty")
  local ts = TableWidget.TableState.new({ item_count = 0 })
  check(ts:select_next() == nil and ts.selected == nil, "F-48: TableState select_next empty")
  check(ts:select_prev() == nil and ts.selected == nil, "F-48: TableState select_prev empty")

  -- [F-49] Video widget does not cache _last_px_w/_last_px_h when resize fails
  local resize_attempts = 0
  local fail_once_player = {
    width = 10,
    height = 10,
    src_width = 100,
    src_height = 100,
    blitter = "kgp",
    resize = function(self, w, h)
      resize_attempts = resize_attempts + 1
      if resize_attempts == 1 then return nil, "temp resize error" end
      self.width, self.height = w, h
      return true
    end,
    place = function() return true, 4, 2 end,
  }
  local vid = Video.new(fail_once_player, { fit = "stretch" })
  local vframe = Frame.new({
    buffer = Buffer.new(10, 5), area = Rect.new(1, 1, 10, 5),
    cell_px = { w = 8, h = 16 }, blitter = "kgp",
  })
  local ok1 = vid:render(vframe, Rect.new(1, 1, 4, 2))
  check(ok1 == nil and vid._last_px_w == nil and vid._last_px_h == nil,
    "F-49: failed resize not cached")
  local ok2 = vid:render(vframe, Rect.new(1, 1, 4, 2))
  check(ok2 == true and resize_attempts == 2
    and vid._last_px_w == 32 and vid._last_px_h == 32,
    "F-49: next render retries resize and caches on success")
end

local ok, err = xpcall(function()
  test_color_math_bounds_and_steps()
  test_layout_bounds_and_solver()
  test_progress_and_spinner()
  test_raster_canvas_fixes()
  test_player_and_decoder_fixes()
  test_widgets_and_palette()
end, debug.traceback)
if not ok then error(err, 0) end
print("[PASS] test_sec_widgets_perf.lua")
return true
