-- Batch 3 regressions: [F-01] [F-02] [F-03] [F-15] [F-24] [F-46] [F-48]

local function find_root()
  local script = (arg and arg[0]) or "tests/test_batch3_kgp_shm.lua"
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
local tui = require("cursed")
local base64 = require("cursed.kgp.base64")
local Protocol = require("cursed.kgp.protocol")
local Capabilities = tui.Capabilities
local ImageManager = tui.ImageManager
local Renderer = tui.Renderer
local posix = tui.Posix

local ENOSPC = 28

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function escaped(text)
  return (text:sub(1, 400):gsub("\27", "\\e"))
end

local function has(text, needle)
  return text:find(needle, 1, true) ~= nil
end

local function count(text, needle)
  local n, pos = 0, 1
  while true do
    local found = text:find(needle, pos, true)
    if not found then return n end
    n = n + 1
    pos = found + #needle
  end
end

local function apc_list(stream)
  local list = {}
  for control, payload in stream:gmatch("\27_G([^;]*);([^\27]*)\27\\") do
    list[#list + 1] = { control = control, payload = payload }
  end
  return list
end

local function pixels(w, h, seed)
  local buf = ffi.new("uint8_t[?]", w * h * 4)
  for i = 0, w * h * 4 - 1 do buf[i] = (i * 7 + (seed or 0)) % 256 end
  return buf
end

local function segment_exists(name)
  check(type(name) == "string", "no segment name")
  local fd = posix.shm_open(name, posix.O_RDONLY, 0)
  if fd then posix.close(fd) end
  return fd ~= nil
end

-- Runs fn with some posix functions replaced. fn receives the names of all
-- segments created meanwhile.
local function with_posix(overrides, fn)
  local created, saved = {}, { shm_open = posix.shm_open }
  for name, replacement in pairs(overrides) do
    saved[name] = posix[name] or false
    posix[name] = replacement
  end
  local real_open = saved.shm_open
  posix.shm_open = function(name, flags, mode)
    local fd, err, errno = real_open(name, flags, mode)
    if fd then created[#created + 1] = name end
    return fd, err, errno
  end
  local ok, err = xpcall(function() fn(created) end, debug.traceback)
  for name, original in pairs(saved) do posix[name] = original or nil end
  local leaked
  for i = 1, #created do
    if segment_exists(created[i]) then
      leaked = created[i]
      posix.shm_unlink(leaked)
    end
  end
  if not ok then error(err, 0) end
  check(not leaked, "leaked segment " .. tostring(leaked))
end

-- A renderer whose writes can be made to fail.
local function make_renderer(manager, opts)
  local out = { fail = nil }
  local renderer = Renderer.new({
    width = 8, height = 2, image_manager = manager,
    caps = opts and opts.caps,
    write_fn = function(ptr, len)
      if out.fail then return nil, out.fail end
      out[#out + 1] = ffi.string(ptr, len)
      return len
    end,
  })
  function out.take()
    local text = table.concat(out)
    for i = #out, 1, -1 do out[i] = nil end
    return text
  end
  return renderer, out
end

local tests = {}

tests["F-01 direct updates replace frame 1"] = function()
  for _, tmux in ipairs({ false, true }) do
    local manager = ImageManager.new({ mode = "direct", tmux_mode = tmux })
    local w, h = 64, 40
    local data = pixels(w, h)
    local id = manager:upload_rgba(data, w, h)
    local upload = manager:diff_and_emit()
    check(not has(upload, "a=f") and not has(upload, "X=1"), "uploads are not frame edits")

    manager:update_rgba(id, data, w, h)
    local stream = manager:diff_and_emit()
    if tmux then
      check(count(stream, "\27Ptmux;") == 4, "every chunk has its own passthrough wrapper")
      stream = stream:gsub("\27Ptmux;(.-\27\27\\)\27\\", function(inner)
        return (inner:gsub("\27\27", "\27"))
      end)
    end
    local list = apc_list(stream)
    check(#list == 4, "expected 4 chunks, got " .. #list)
    check(list[1].control == "a=f,f=32,s=64,v=40,i=1,r=1,X=1,t=d,q=2,m=1", list[1].control)
    local payload = {}
    for i = 1, #list do
      if i > 1 then
        check(list[i].control == (i < #list and "a=f,m=1" or "a=f,m=0"),
          "continuation " .. i .. ": " .. list[i].control)
      end
      check(#list[i].payload <= 4096, "chunk too long")
      payload[i] = list[i].payload
    end
    check(base64.decode(table.concat(payload)) == ffi.string(data, w * h * 4), "pixel data")
  end
end

tests["F-01 shm updates replace frame 1"] = function()
  with_posix({}, function()
    local manager = ImageManager.new({ mode = "shm", tmux_mode = false })
    local id = manager:upload_rgba(pixels(2, 2), 2, 2)
    manager:diff_and_emit()
    manager:update_rgba(id, pixels(2, 2), 2, 2)
    local list = apc_list(manager:diff_and_emit())
    check(#list == 1 and list[1].control == "a=f,t=s,S=16,f=32,s=2,v=2,i=1,r=1,X=1,q=2",
      list[1].control)
    manager:unlink_shm()
  end)
end

tests["F-02 a full /dev/shm falls back to direct"] = function()
  local calls = 0
  local function fail() calls = calls + 1 return nil, "No space left on device", ENOSPC end
  with_posix({ posix_fallocate = fail }, function(created)
    local name, err, errno = Protocol.create_shm("abc", 3)
    check(name == nil and has(err, "No space") and errno == ENOSPC, "create_shm: " .. tostring(err))

    local manager = ImageManager.new({ mode = "shm", tmux_mode = false })
    local id = assert(manager:upload_rgba(pixels(4, 4), 4, 4))
    manager:update_rgba(id, pixels(4, 4), 4, 4)
    local stream = manager:diff_and_emit()
    check(count(stream, "t=d") == 2 and not has(stream, "t=s"), escaped(stream))
    check(manager.images[id].mode == "direct", "image records the mode used")
    check(calls == 3 and #created == 3, "each attempt created a segment")

    local strict = ImageManager.new({ mode = "shm", fallback_direct = false, tmux_mode = false })
    local upload, upload_err = strict:upload_rgba(pixels(4, 4), 4, 4)
    check(upload == nil and has(upload_err, "No space"), "fallback_direct=false reports the error")
    check(strict:diff_and_emit() == "", "a failed upload queues nothing")
  end)
end

tests["F-02 posix_fallocate reports its return value"] = function()
  if not posix.posix_fallocate then return end
  local ok, err, errno = posix.posix_fallocate(-1, 0, 16)
  check(ok == nil and errno == posix.EBADF and type(err) == "string", tostring(err))
end

tests["F-02 the shm ring is capped by bytes"] = function()
  with_posix({}, function(created)
    local size = 16 * 16 * 4
    local manager = ImageManager.new({
      mode = "shm", tmux_mode = false, shm_max_bytes = size * 2,
    })
    local data = pixels(16, 16)
    for _ = 1, 3 do manager:upload_rgba(data, 16, 16) end
    local stream = manager:diff_and_emit()
    check(count(stream, "t=s") == 2 and count(stream, "t=d") == 1,
      "unflushed segments are kept, the third upload goes direct")
    check(segment_exists(created[1]) and segment_exists(created[2]), "flushed segments exist")

    manager:upload_rgba(data, 16, 16)
    check(has(manager:diff_and_emit(), "t=s"), "a flushed segment makes room")
    check(not segment_exists(created[1]) and segment_exists(created[2]), "the oldest is evicted")
    check(manager._shm_total_bytes == size * 2, "byte accounting")

    manager:upload_rgba(pixels(32, 32), 32, 32)
    check(has(manager:diff_and_emit(), "t=d"), "an image above the cap goes direct")
    check(segment_exists(created[2]), "and evicts nothing")
    manager:unlink_shm()
    check(manager._shm_total_bytes == 0, "unlink_shm resets the accounting")
  end)
end

-- A terminal that answers the queries in `replies`, given as probe text -> reply.
local function detect(replies, on_probe)
  local reply
  local caps = Capabilities.detect(nil, {
    tmux = false, term = "xterm", colorterm = "", timeout_ms = 20,
    write_fn = function(data, len)
      if on_probe then on_probe(data) end
      reply = replies
      return len
    end,
    poll_fn = function()
      local text = reply
      reply = nil
      return text
    end,
  })
  return caps
end

tests["F-03 shm is only used when the terminal can read it"] = function()
  with_posix({}, function(created)
    local probed
    local caps = detect("\27_Gi=31;OK\27\\\27_Gi=32;ENOENT:x\27\\\27[?62;c", function(data)
      local name = data:match("a=q,t=s,S=3,f=24;([^\27]+)")
      probed = base64.decode(name)
      check(segment_exists(probed), "the probe refers to a real segment")
    end)
    check(caps.kgp == true and caps.kgp_shm == false, "t=d only terminal")
    check(#created >= 1 and not segment_exists(probed), "the unread segment is unlinked")

    local manager = ImageManager.new({ caps = caps, tmux_mode = false })
    local id = manager:upload_rgba(pixels(2, 2), 2, 2)
    manager:update_rgba(id, pixels(2, 2), 2, 2)
    local stream = manager:diff_and_emit()
    check(count(stream, "t=d") == 2 and not has(stream, "t=s"), escaped(stream))

    manager:upload_rgba(pixels(2, 2), 2, 2, { mode = "shm" })
    check(has(manager:diff_and_emit(), "t=s"), "an explicit mode wins")
    manager:unlink_shm()

    caps = detect("\27_Gi=31;OK\27\\\27_Gi=32;OK\27\\\27[?62;c", function(data)
      posix.shm_unlink(base64.decode(data:match("a=q,t=s,S=3,f=24;([^\27]+)")))
    end)
    check(caps.kgp_shm == true, "t=s terminal")
    manager = ImageManager.new({ caps = caps, tmux_mode = false })
    manager:upload_rgba(pixels(2, 2), 2, 2)
    check(has(manager:diff_and_emit(), "t=s"), "shm is the default there")
    manager:unlink_shm()

    check(detect(nil).kgp_shm == false, "no reply")
    local ok = pcall(Capabilities.detect, nil, {
      write_fn = function() error("boom") end, poll_fn = function() end,
    })
    check(not ok, "a failing writer is reported; its segment is checked on return")
  end)
end

tests["F-03 the manager learns caps from the renderer"] = function()
  with_posix({}, function()
    local manager = ImageManager.new({ tmux_mode = false })
    local renderer, out = make_renderer(manager, { caps = { kgp_shm = true, blitter = "kgp" } })
    local id = manager:upload_rgba(pixels(2, 2), 2, 2)
    renderer:flush()
    check(has(out.take(), "t=d"), "direct until the capabilities are known")
    manager:update_rgba(id, pixels(2, 2), 2, 2)
    renderer:flush()
    check(has(out.take(), "t=s"), "shm afterwards")
    manager:unlink_shm()
  end)
end

tests["F-15 images can share a placement id"] = function()
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local a = manager:upload_rgba(pixels(2, 2), 2, 2)
  local b = manager:upload_rgba(pixels(2, 2), 2, 2)
  local function place(bx)
    manager:place(a, 1, 1, 2, 2, { placement_id = 1 })
    manager:place(b, bx, 1, 2, 2, { placement_id = 1 })
    return manager:diff_and_emit()
  end
  check(count(place(5), "a=p") == 2, "both are placed")
  check(place(5) == "", "frame 2 emits nothing")
  local moved = place(6)
  check(count(moved, "a=d") == 1 and count(moved, "a=p") == 1
    and has(moved, "a=d,d=i,i=2,p=1") and has(moved, "a=p,i=2,p=1"), escaped(moved))
  manager:free_image(a)
  manager:place(b, 6, 1, 2, 2, { placement_id = 1 })
  check(manager:diff_and_emit() == "\27_Ga=d,d=I,i=1,q=2;\27\\", "freeing one keeps the other")
end

tests["F-24 720p direct updates don't allocate"] = function()
  local w, h = 1280, 720
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local written = 0
  local renderer = Renderer.new({
    -- A tiny grid, so that this measures the image and not the cell diff.
    width = 8, height = 2, image_manager = manager,
    write_fn = function(_, len) written = written + len return len end,
  })
  local data = pixels(w, h)
  local id = manager:upload_rgba(data, w, h)
  local place_opts = { placement_id = 1 }
  local function frame()
    manager:update_rgba(id, data, w, h)
    manager:place(id, 1, 1, 8, 2, place_opts)
    renderer:flush()
  end
  for _ = 1, 20 do frame() end

  -- Traces that are still being compiled allocate too, but not in every window.
  local windows, frames, per_frame = 5, 6, math.huge
  written = 0
  for _ = 1, windows do
    collectgarbage()
    collectgarbage("stop")
    local before = collectgarbage("count")
    for _ = 1, frames do frame() end
    per_frame = math.min(per_frame, (collectgarbage("count") - before) / frames)
    collectgarbage("restart")
  end
  check(written / (windows * frames) > base64.encoded_length(w * h * 4),
    "whole frames were written")
  if os.getenv("CURSED_BENCH_VERBOSE") then
    print(("[BENCH] kgp direct 720p: %.2f KB of Lua heap per frame"):format(per_frame))
  end
  check(per_frame < 4, ("%.2f KB of Lua heap per frame"):format(per_frame))
end

tests["F-24 streamed and string output are identical"] = function()
  for _, size in ipairs({ { 1, 1 }, { 32, 24 }, { 32, 25 }, { 100, 50 } }) do
    for _, tmux in ipairs({ false, true }) do
      local w, h = size[1], size[2]
      local opts = { id = 7, tmux_mode = tmux }
      local out = tui.OutBuf.new(16)
      local bytes = Protocol.write_direct(out, pixels(w, h), w, h, opts)
      local text = Protocol.transmit_direct(pixels(w, h), w, h, opts)
      check(bytes == #text and out:get_string() == text, w .. "x" .. h)
    end
  end
end

tests["F-24 growing the output never returns through pcall"] = function()
  local vmdef = require("jit.vmdef")
  local lower_frame = 0
  local function on_trace(what, _, _, _, code)
    if what == "abort" and vmdef.traceerr[code] == "NYI: return to lower frame" then
      lower_frame = lower_frame + 1
    end
  end
  local data, opts = pixels(4, 4), { id = 7, tmux_mode = false }
  jit.flush()
  jit.attach(on_trace, "trace")
  for i = 1, 2000 do
    local out = tui.OutBuf.new(16)
    if i % 2 == 0 then out:append_byte(65) end
    Protocol.write_direct(out, data, 4, 4, opts)
  end
  jit.attach(on_trace)
  check(lower_frame == 0, "return to lower frame aborts: " .. lower_frame)
end

tests["F-24 OutBuf:try_ensure reports errors instead of raising"] = function()
  local out = tui.OutBuf.new(16)
  out:append_literal("abc")
  for _, size in ipairs({ 0 / 0, math.huge, -math.huge, 2 ^ 31, 536870912 }) do
    local ok, err = out:try_ensure(size)
    check(ok == nil and type(err) == "string", "size " .. size)
    check(not pcall(out.ensure, out, size), "ensure raises for size " .. size)
  end
  check(out:try_ensure(nil) and out:try_ensure(0) and out:try_ensure(-1), "nothing to reserve")
  check(out:try_ensure(13) and out.cap == 16, "an exact fit doesn't grow")
  check(out:try_ensure(14) and out.cap == 32, "one more byte does")
  check(out:get_string() == "abc", "the contents are kept")
end

tests["F-46 a failed write keeps uploads and placements"] = function()
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local renderer, out = make_renderer(manager)
  local data = pixels(2, 2)
  local id = manager:upload_rgba(data, 2, 2)
  manager:place(id, 3, 1, 2, 1)
  out.fail = "try again"
  local ok, err = renderer:flush()
  check(ok == nil and err == "try again", "flush reports the error")
  check(renderer:flush() == nil, "and does so again")
  out.fail = nil
  check(renderer:flush(), "retry")
  local text = out.take()
  check(text:sub(1, 2) == "\27\\", "the retry first ends a cut-off sequence")
  local delete_at = text:find("a=d", 1, true)
  local upload_at = text:find("a=t,f=32,s=2,v=2,i=1,t=d", 1, true)
  local place_at = text:find("\27[1;3H\27_Ga=p,i=1,p=1", 1, true)
  check(delete_at and upload_at and place_at, escaped(text))
  check(delete_at < upload_at and upload_at < place_at,
    "a delete aborts a cut-off transfer before the upload is repeated")
  check(count(text, "a=t") == 1 and count(text, "a=p") == 1, "everything is sent once")

  manager:place(id, 3, 1, 2, 1)
  renderer:flush()
  check(out.take() == "", "nothing is left after the retry")
end

tests["F-46 redrawing after a failed write"] = function()
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local renderer, out = make_renderer(manager)
  local id = manager:upload_rgba(pixels(2, 2), 2, 2)
  local function draw_at(x)
    return renderer:draw(function() if x then manager:place(id, x, 1, 2, 1) end end)
  end
  out.fail = "try again"
  draw_at(3)
  draw_at(4)
  out.fail = nil
  draw_at(5)
  local text = out.take()
  check(count(text, "a=t") == 1 and count(text, "a=p") == 1 and has(text, "\27[1;5H\27_Ga=p,i=1,p=1"),
    "only the newest placement, with its automatic id: " .. escaped(text))
  draw_at(5)
  check(out.take() == "", "settled")

  out.fail = "try again"
  draw_at(6)
  out.fail = nil
  draw_at(nil)
  text = out.take()
  check(not has(text, "a=p") and has(text, "a=d,d=i,i=1,p=1"),
    "a placement dropped by the redraw is deleted: " .. escaped(text))
end

tests["F-46 updates don't pile up while writes fail"] = function()
  with_posix({}, function(created)
    for _, mode in ipairs({ "direct", "shm" }) do
      local manager = ImageManager.new({ mode = mode, tmux_mode = false })
      local renderer, out = make_renderer(manager)
      local a = manager:upload_rgba(pixels(8, 8), 8, 8)
      local b = manager:upload_rgba(pixels(8, 8), 8, 8)
      renderer:flush()
      out.take()
      out.fail = "try again"
      for i = 1, 10 do
        manager:update_rgba(a, pixels(8, 8, i), 8, 8)
        manager:update_rgba(b, pixels(8, 8, 100 + i), 8, 8)
        renderer:flush()
      end
      check(#manager.pending_uploads == 2, "one pending update per image")
      out.fail = nil
      renderer:flush()
      local list = apc_list(out.take())
      local seen = {}
      for i = 1, #list do
        local id = list[i].control:match("^a=f,.*i=(%d)")
        if id then
          local got = base64.decode(list[i].payload)
          if mode == "shm" then
            check(segment_exists(got), "the segment is kept until it is announced")
            seen[id] = true
          else
            local seed = id == "1" and 10 or 110
            check(got == ffi.string(pixels(8, 8, seed), 256), "newest pixels")
            seen[id] = true
          end
        end
      end
      check(seen["1"] and seen["2"], "both updates are sent")
      if mode == "shm" then
        local live = 0
        for i = 1, #created do if segment_exists(created[i]) then live = live + 1 end end
        check(live == 4, "superseded segments are unlinked, live: " .. live)
      end
      manager:unlink_shm()
    end
  end)
end

local function run_app(errors, app)
  local writes, polls = 0, 0
  app.polls = function() return polls end
  local broken = nil
  local term = {
    get_size = function() return 4, 20, 160, 64 end,
    write_all = function(_, _, len) return len end,
    poll_events = function()
      polls = polls + 1
      if polls > 50 then error("the loop should have ended") end
      return nil
    end,
    close = function() return true end,
  }
  local ok, err = tui.run({
    terminal = term, detect_capabilities = false, target_fps = 1000,
    write_fn = function(_, len)
      writes = writes + 1
      if app.drawing and broken == nil then broken = errors end
      if broken then return nil, broken[1], broken[2] end
      return len
    end,
  }, app)
  return ok, err, polls
end

tests["F-46 tui.run ends when the output is closed"] = function()
  for _, errors in ipairs({
    { "write: Broken pipe" }, { "write: Bad file descriptor" }, { "output closed" }, { "x", 32 },
  }) do
    local app = {}
    app.draw = function(frame, ctx)
      app.drawing = true
      ctx.dirty = true
      frame.buffer:set_string(1, 1, "x", 0, 0, 0)
    end
    local ok, err, polls = run_app(errors, app)
    check(ok == nil and err == errors[1], tostring(ok) .. ", " .. tostring(err))
    check(polls == 0, "no further iteration after the failed draw")
  end
end

tests["F-46 tui.run survives a transient write error"] = function()
  local app, draws = {}, 0
  app.draw = function(frame, ctx)
    app.drawing = true
    draws = draws + 1
    ctx.dirty = true
    frame.buffer:set_string(1, 1, "x", 0, 0, 0)
    if draws == 3 then ctx:quit() end
  end
  run_app({ "write: Resource temporarily unavailable" }, app)
  check(draws == 3, "the loop kept drawing, draws: " .. draws)
end

tests["F-48 mmap doesn't create closures"] = function()
  local vmdef = require("jit.vmdef")
  local fnew = 0
  local function on_trace(what, _, _, _, code, extra)
    if what ~= "abort" or vmdef.traceerr[code] ~= "NYI: bytecode %s" then return end
    if vmdef.bcnames:sub(extra * 6 + 1, extra * 6 + 6):match("^FNEW") then fnew = fnew + 1 end
  end
  with_posix({}, function()
    local manager = ImageManager.new({ mode = "shm", tmux_mode = false })
    local data = pixels(4, 4)
    local id = manager:upload_rgba(data, 4, 4)
    local sink = tui.OutBuf.new(256)
    jit.flush()
    jit.attach(on_trace, "trace")
    for _ = 1, 500 do
      manager:update_rgba(id, data, 4, 4)
      manager:diff_and_emit(sink:reset())
    end
    jit.attach(on_trace)
    manager:unlink_shm()
  end)
  check(fnew == 0, "FNEW aborts: " .. fnew)
end

tests["F-48 the shared finalizer unmaps only its own mapping"] = function()
  local anonymous = posix.MAP_ANONYMOUS or posix.MAP_ANON
  local flags = require("bit").bor(posix.MAP_PRIVATE, anonymous)
  local function map(addr)
    return assert(posix.mmap(addr, 4096, posix.PROT_READ + posix.PROT_WRITE, flags, -1, 0))
  end
  local stale = map(nil)
  local addr = ffi.cast("uint8_t *", stale)
  assert(posix.munmap(addr, 4096))
  local live = map(addr)
  local reused = ffi.cast("uint8_t *", live) == addr
  stale = nil
  collectgarbage()
  collectgarbage()
  ffi.cast("uint8_t *", live)[0] = 1
  if reused then
    live = nil
    collectgarbage()
    collectgarbage()
    -- The address is free again, so a hinted mapping gets it.
    live = map(addr)
    check(ffi.cast("uint8_t *", live) == addr, "a dropped mapping is unmapped by the GC")
  end
  check(posix.munmap(live, 4096) == true, "munmap")
end

local names = {}
for name in pairs(tests) do names[#names + 1] = name end
table.sort(names)
local failures = {}
for _, name in ipairs(names) do
  local ok, err = xpcall(tests[name], debug.traceback)
  if not ok then failures[#failures + 1] = name .. "\n" .. tostring(err) end
end
if #failures > 0 then error(table.concat(failures, "\n\n"), 0) end

print("[PASS] test_batch3_kgp_shm.lua")
return true
