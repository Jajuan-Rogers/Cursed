local function find_root()
  local script = (arg and arg[0]) or "tests/test_sec_ffi_media.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/ffi/posix.lua", "r")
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
local bor = bit.bor
local posix = require("cursed.ffi.posix")
local osx = require("cursed.ffi.platform_osx")
local Terminal = require("cursed.ffi.terminal")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function with_patched(tbl, patch, fn)
  local saved = {}
  for k, v in pairs(patch) do
    saved[k] = tbl[k]
    tbl[k] = v
  end
  local ok, err = xpcall(fn, debug.traceback)
  for k in pairs(patch) do
    tbl[k] = saved[k]
  end
  if not ok then error(err, 0) end
end

local function check_f08_mmap_safety()
  -- LA57 / high-bit pointers collide when truncated to IEEE-754 double,
  -- but tostring(ffi.cast("void *", ptr)) preserves all 64 bits.
  local two32 = ffi.cast("uint64_t", 65536) * ffi.cast("uint64_t", 65536)
  local hi = ffi.cast("uint64_t", 16777216) * two32
  local pa = ffi.cast("void *", hi + 0x1000)
  local pb = ffi.cast("void *", hi + 0x1008)
  check(tostring(ffi.cast("void *", pa)) ~= tostring(ffi.cast("void *", pb)),
    "void * string keys must stay distinct for 57-bit LA57 pointers")

  -- Nil address must fail cleanly instead of succeeding as a no-op.
  local nil_ok, nil_err, nil_errno = posix.munmap(nil, 4096)
  check(nil_ok == nil and nil_err ~= nil and nil_errno ~= nil,
    "posix.munmap(nil, ...) should return an error")

  local anon_flag = posix.MAP_ANONYMOUS or posix.MAP_ANON
  if not anon_flag then return end
  local page = 4096
  local prot = bor(posix.PROT_READ, posix.PROT_WRITE)
  local flags = bor(posix.MAP_PRIVATE, anon_flag)

  -- Map p1, unmap via a cast copy, map p2 (hinting p1's address for reuse),
  -- GC p1, and verify p2 remains live and writable.
  local p1, err1 = posix.mmap(nil, page, prot, flags, -1, 0)
  check(p1 ~= nil, "first anonymous mmap failed: " .. tostring(err1))
  local u1 = ffi.cast("uint8_t *", p1)
  u1[0] = 0xA5
  check(u1[0] == 0xA5, "p1 write mismatch")
  local p1_addr = ffi.cast("void *", u1)

  local unmap_ok, unmap_err = posix.munmap(u1, page)
  check(unmap_ok == true, "munmap via cast pointer failed: " .. tostring(unmap_err))

  local p2, err2 = posix.mmap(p1_addr, page, prot, flags, -1, 0)
  check(p2 ~= nil, "second anonymous mmap failed: " .. tostring(err2))
  local u2 = ffi.cast("uint8_t *", p2)
  u2[0] = 0x5A

  p1 = nil
  u1 = nil
  p1_addr = nil
  collectgarbage("collect")
  collectgarbage("collect")

  check(u2[0] == 0x5A, "p2 corrupted or unmapped by stale p1 finalizer")
  check(posix.munmap(p2, page) == true, "p2 munmap failed")

  -- GC-only cleanup without explicit munmap should succeed cleanly.
  local p3, err3 = posix.mmap(nil, page, prot, flags, -1, 0)
  check(p3 ~= nil, "third anonymous mmap failed: " .. tostring(err3))
  ffi.cast("uint8_t *", p3)[0] = 0x33
  p3 = nil
  collectgarbage("collect")
  collectgarbage("collect")
end

local function check_f11_kqueue_signals()
  local sig_dfl = ffi.cast("void *", 0)
  local sig_err = ffi.cast("void *", -1)
  local ignored = {}
  local restored = {}
  local closed = 0
  local next_event = nil

  local ops = {
    kqueue = function() return 91 end,
    ignore_signal = function(sig)
      ignored[#ignored + 1] = sig
      if sig == osx.SIGWINCH then return sig_dfl end
      return "handler_" .. tostring(sig)
    end,
    restore_signal = function(sig, handler)
      restored[#restored + 1] = { sig = sig, handler = handler }
    end,
    close = function()
      closed = closed + 1
      return 0
    end,
    kevent = function(kq, changes, nchanges, events, nevents, timeout)
      if changes ~= nil then
        check(nchanges == 6, "expected 6 kevent changes")
        check(nevents == 0, "register kevent expects nevents == 0")
        check(tonumber(changes[0].filter) == osx.EVFILT_READ, "change[0] filter")
        check(tonumber(changes[1].ident) == osx.SIGWINCH, "change[1] SIGWINCH")
        check(tonumber(changes[2].ident) == osx.SIGINT, "change[2] SIGINT")
        check(tonumber(changes[3].ident) == osx.SIGTERM, "change[3] SIGTERM")
        check(tonumber(changes[4].ident) == osx.SIGHUP, "change[4] SIGHUP")
        check(tonumber(changes[5].ident) == osx.SIGQUIT, "change[5] SIGQUIT")
        return 0
      end
      check(nevents == 6, "poll kevent expects nevents == 6")
      if not next_event then return 0 end
      events[0].ident = next_event.ident
      events[0].filter = next_event.filter
      events[0].flags = next_event.flags or 0
      events[0].fflags = 0
      events[0].data = next_event.data or 0
      next_event = nil
      return 1
    end,
  }

  local backend, err = osx.KqueueBackend.new(0, ops)
  check(backend ~= nil, "KqueueBackend.new failed: " .. tostring(err))
  check(#ignored == 5, "expected 5 ignored signals")
  check(ignored[1] == osx.SIGWINCH and ignored[2] == osx.SIGINT
    and ignored[3] == osx.SIGTERM and ignored[4] == osx.SIGHUP
    and ignored[5] == osx.SIGQUIT, "wrong ignored signal order")

  next_event = { ident = osx.SIGINT, filter = osx.EVFILT_SIGNAL }
  local n, readable, winch, term_sig = backend:poll(5)
  check(n == 1 and readable == false and winch == false and term_sig == osx.SIGINT,
    "expected SIGINT term_signal")

  next_event = { ident = osx.SIGTERM, filter = osx.EVFILT_SIGNAL }
  n, readable, winch, term_sig = backend:poll(5)
  check(n == 1 and readable == false and winch == false and term_sig == osx.SIGTERM,
    "expected SIGTERM term_signal")

  next_event = { ident = osx.SIGWINCH, filter = osx.EVFILT_SIGNAL }
  n, readable, winch, term_sig = backend:poll(5)
  check(n == 1 and readable == false and winch == true and term_sig == nil,
    "expected SIGWINCH without term_signal")

  next_event = nil
  n, readable, winch, term_sig = backend:poll(0)
  check(n == 0 and readable == false and winch == false and term_sig == nil,
    "expected timeout tuple")

  check(backend:close() == true, "kqueue close failed")
  check(backend:close() == true, "kqueue second close failed")
  check(closed == 1, "expected kqueue fd closed once")
  check(#restored == 5, "expected 5 restored signal handlers")
  check(restored[1].sig == osx.SIGQUIT and restored[1].handler == "handler_" .. osx.SIGQUIT,
    "SIGQUIT handler restore mismatch")
  check(restored[2].sig == osx.SIGHUP and restored[2].handler == "handler_" .. osx.SIGHUP,
    "SIGHUP handler restore mismatch")
  check(restored[3].sig == osx.SIGTERM and restored[3].handler == "handler_" .. osx.SIGTERM,
    "SIGTERM handler restore mismatch")
  check(restored[4].sig == osx.SIGINT and restored[4].handler == "handler_" .. osx.SIGINT,
    "SIGINT handler restore mismatch")
  check(restored[5].sig == osx.SIGWINCH and restored[5].handler == sig_dfl,
    "SIG_DFL handler must be preserved and restored")

  -- Partial failure during ignore_signal restores prior handlers and closes kq.
  local partial_restored = {}
  local partial_closed = 0
  local fail_partial = osx.KqueueBackend.new(0, {
    kqueue = function() return 92 end,
    ignore_signal = function(sig)
      if sig == osx.SIGINT then return sig_err end
      return "saved_" .. tostring(sig)
    end,
    restore_signal = function(sig, handler)
      partial_restored[#partial_restored + 1] = { sig = sig, handler = handler }
    end,
    close = function() partial_closed = partial_closed + 1 end,
    kevent = function() return 0 end,
  })
  check(fail_partial == nil, "SIG_ERR should fail KqueueBackend.new")
  check(partial_closed == 1, "partial ignore failure should close kq")
  check(#partial_restored == 1 and partial_restored[1].sig == osx.SIGWINCH,
    "partial ignore failure should restore previously saved SIGWINCH")

  -- Terminal:_poll_events_kqueue surfaces SIGTERM and arms _pending_term_signal.
  local fake_kq = {
    poll = function() return 1, false, false, osx.SIGTERM end,
    close = function() return true end,
  }
  local term = Terminal.new(0, 1, { kqueue_backend = fake_kq })
  local ev, sig = term:poll_events(1)
  check(ev == "signal" and sig == osx.SIGTERM,
    "Terminal kqueue poll_events should return signal, SIGTERM")
  check(term._pending_term_signal == osx.SIGTERM,
    "Terminal kqueue poll_events should record _pending_term_signal")
  term:close()
end

local function check_f25_and_f53_terminal()
  local fake_kq = {
    closed = 0,
    poll = function() return 0, false, false, nil end,
    close = function(self) self.closed = self.closed + 1; return true end,
  }
  local term = Terminal.new(0, 1, { kqueue_backend = fake_kq })

  -- EINTR retry in tcgetattr and tcsetattr (enter_raw_mode & exit_raw_mode).
  local getattr_calls, setattr_calls = 0, 0
  with_patched(posix, {
    tcgetattr = function(fd, out)
      getattr_calls = getattr_calls + 1
      if getattr_calls == 1 then return nil, "interrupted", posix.EINTR end
      out[0].c_iflag = posix.ICRNL
      out[0].c_oflag = posix.OPOST
      out[0].c_lflag = bor(posix.ECHO, posix.ICANON)
      out[0].c_cflag = posix.CS8
      return true
    end,
    tcsetattr = function(fd, action, p)
      setattr_calls = setattr_calls + 1
      if setattr_calls == 1 or setattr_calls == 3 then
        return nil, "interrupted", posix.EINTR
      end
      return true
    end,
  }, function()
    local ok, err = term:enter_raw_mode()
    check(ok == true, "enter_raw_mode should retry EINTR: " .. tostring(err))
    check(getattr_calls == 2 and setattr_calls == 2,
      "enter_raw_mode did not retry EINTR on tcgetattr/tcsetattr")
    ok, err = term:exit_raw_mode()
    check(ok == true, "exit_raw_mode should retry EINTR: " .. tostring(err))
    check(setattr_calls == 4, "exit_raw_mode did not retry EINTR on tcsetattr")
  end)

  -- write_all rejects negative, NaN, infinite, and oversized lengths,
  -- and writes Lua strings without allocating a uint8_t[?] copy.
  local cbuf = ffi.new("uint8_t[4]")
  for _, bad in ipairs({ -1, -100, 0 / 0, math.huge }) do
    local w1, e1 = term:write_all("hello", bad)
    check(w1 == nil and e1 ~= nil, "string write_all should reject len=" .. tostring(bad))
    local w2, e2 = term:write_all(cbuf, bad)
    check(w2 == nil and e2 ~= nil, "cdata write_all should reject len=" .. tostring(bad))
  end
  check(term:write_all("hello", 6) == nil, "write_all should reject len > #buf")
  check(term:write_all("hello", 0) == 0, "write_all zero string length")
  check(term:write_all(cbuf, 0) == 0, "write_all zero cdata length")

  local captured = {}
  local write_calls = 0
  with_patched(posix, {
    write = function(fd, ptr, count)
      write_calls = write_calls + 1
      if write_calls == 1 then return nil, "interrupted", posix.EINTR end
      local take = count > 2 and 2 or count
      captured[#captured + 1] = ffi.string(ptr, take)
      return take
    end,
  }, function()
    local n, err = term:write_all("hello")
    check(n == 5 and err == nil, "write_all string failed: " .. tostring(err))
    check(table.concat(captured) == "hello", "write_all string bytes mismatch")
    captured = {}
    local n2, err2 = term:write_all("hello", 3)
    check(n2 == 3 and err2 == nil, "write_all partial string failed: " .. tostring(err2))
    check(table.concat(captured) == "hel", "write_all partial bytes mismatch")
  end)

  -- get_size reuses self._winsize buffer across calls (F-53 terminal slice).
  local ioctl_ptrs = {}
  with_patched(posix, {
    ioctl = function(fd, req, arg)
      ioctl_ptrs[#ioctl_ptrs + 1] = tostring(arg)
      local ws = ffi.cast("struct winsize *", arg)
      ws[0].ws_row = 24
      ws[0].ws_col = 80
      ws[0].ws_xpixel = 640
      ws[0].ws_ypixel = 480
      return 0
    end,
  }, function()
    local r1, c1 = term:get_size()
    local r2, c2 = term:get_size()
    check(r1 == 24 and c1 == 80 and r2 == 24 and c2 == 80, "get_size values mismatch")
    check(#ioctl_ptrs == 2 and ioctl_ptrs[1] == ioctl_ptrs[2],
      "get_size should reuse self._winsize buffer")
  end)

  -- close() still closes kqueue and returns exit_raw_mode error (return failure & throw).
  term.saved_termios = ffi.new("struct termios[1]")
  term.is_raw = true
  with_patched(posix, {
    tcsetattr = function() return nil, "tcsetattr boom", posix.EBADF end,
  }, function()
    local ok, err = term:close()
    check(ok == nil and tostring(err):find("tcsetattr boom", 1, true) ~= nil,
      "close() should surface exit_raw_mode error")
    check(fake_kq.closed == 1, "close() must still close kqueue when exit_raw_mode fails")
  end)

  local fake_kq2 = {
    closed = 0,
    close = function(self) self.closed = self.closed + 1; return true end,
  }
  local term_throw = Terminal.new(0, 1, { kqueue_backend = fake_kq2 })
  term_throw.saved_termios = ffi.new("struct termios[1]")
  term_throw.is_raw = true
  with_patched(posix, {
    tcsetattr = function() error("tcsetattr threw") end,
  }, function()
    local ok, err = term_throw:close()
    check(ok == nil and tostring(err):find("tcsetattr threw", 1, true) ~= nil,
      "close() should surface thrown exit_raw_mode error")
    check(fake_kq2.closed == 1,
      "close() must still close kqueue when exit_raw_mode throws")
  end)

  -- Linux signalfd refcounting and cleanup resilience when exit_raw_mode fails.
  if posix.backend == "signalfd" then
    local next_sfd = 100
    local closed_fds = {}
    local block_with_old = 0
    local restored_masks = {}
    local saved_oldmask_ptr = nil

    with_patched(posix, {
      sigemptyset = function() return true end,
      sigaddset = function() return true end,
      sigprocmask = function(how, set, oldset)
        if how == posix.SIG_BLOCK then
          if oldset ~= nil then
            block_with_old = block_with_old + 1
            saved_oldmask_ptr = tostring(oldset)
          end
        elseif how == posix.SIG_SETMASK then
          restored_masks[#restored_masks + 1] = tostring(set)
        end
        return true
      end,
      signalfd = function()
        next_sfd = next_sfd + 1
        return next_sfd
      end,
      close = function(fd)
        closed_fds[#closed_fds + 1] = fd
        return true
      end,
      tcsetattr = function() return nil, "exit raw fail", posix.EBADF end,
    }, function()
      local t1, e1 = Terminal.new(0, 1)
      check(t1 ~= nil, "t1 new failed: " .. tostring(e1))
      local t2, e2 = Terminal.new(0, 1)
      check(t2 ~= nil, "t2 new failed: " .. tostring(e2))

      check(block_with_old == 1, "only first Terminal should snapshot old sigmask")
      check(#restored_masks == 0, "sigmask should not be restored yet")

      t1.saved_termios = ffi.new("struct termios[1]")
      local c1, ce1 = t1:close()
      check(c1 == nil and tostring(ce1):find("exit raw fail", 1, true) ~= nil,
        "t1 close should surface exit_raw_mode error")
      check(#closed_fds == 1 and closed_fds[1] == 101,
        "t1 signalfd must still close when exit_raw_mode fails")
      check(#restored_masks == 0,
        "sigmask must not be restored while t2 is still open")

      local c1b, ce1b = t1:close()
      check(c1b == nil and tostring(ce1b):find("exit raw fail", 1, true) ~= nil,
        "t1 second close should keep surfacing unrestored termios error")
      check(#closed_fds == 1, "t1 signalfd must not be double-closed")
      check(#restored_masks == 0, "t1 second close must not decrement refcount twice")

      check(t2:close() == true, "t2 close failed")
      check(#closed_fds == 2 and closed_fds[2] == 102, "t2 signalfd not closed")
      check(#restored_masks == 1 and restored_masks[1] == saved_oldmask_ptr,
        "original sigmask should be restored exactly once when last Terminal closes")
    end)
  end
end

local function check_media_shim_contracts()
  local ext = ffi.os == "OSX" and ".dylib" or ".so"
  local shim_path = os.getenv("CURSED_MEDIA_SHIM")
  if not shim_path or shim_path == "" then
    local candidate = root .. "/libmedia_shim" .. ext
    local f = io.open(candidate, "r")
    if f then
      f:close()
      shim_path = candidate
    end
  end

  if shim_path then
    local ok_cdef, cdef_err = pcall(ffi.cdef, [[
      typedef struct MediaDecoder MediaDecoder;
      int media_resize(MediaDecoder *d, int target_w, int target_h);
      int media_next_frame(MediaDecoder *d, uint8_t *out_rgba, double *out_pts);
      int media_skip_frame(MediaDecoder *d, double *out_pts);
      int media_seek(MediaDecoder *d, double seconds);
    ]])
    if not ok_cdef and not tostring(cdef_err):match("redefine") then
      error(cdef_err, 0)
    end
    local lib = ffi.load(shim_path)
    check(lib.media_resize(nil, 0, 0) == -1, "media_resize(NULL) must return -1")
    check(lib.media_next_frame(nil, nil, nil) == -1, "media_next_frame(NULL) must return -1")
    check(lib.media_skip_frame(nil, nil) == -1, "media_skip_frame(NULL) must return -1")
    check(lib.media_seek(nil, 0 / 0) == -1, "media_seek(NULL, NaN) must return -1")
    check(lib.media_seek(nil, math.huge) == -1, "media_seek(NULL, inf) must return -1")
  else
    -- Verify hardened C shim contracts are present when binary is not built.
    local f = io.open(root .. "/csrc/media_shim.c", "r")
    check(f ~= nil, "csrc/media_shim.c missing")
    local src = f:read("*a")
    f:close()
    for _, marker in ipairs({
      "MEDIA_MAX_DIM",
      "MEDIA_MAX_PIXELS",
      "has_pending_pkt",
      "AVERROR_EOF",
      "isfinite",
      "media_skip_frame",
    }) do
      check(src:find(marker, 1, true) ~= nil,
        "csrc/media_shim.c missing expected guard/export: " .. marker)
    end
    print("[SKIP] libmedia_shim not built; live shim FFI check skipped")
  end
end

local ok, err = xpcall(function()
  check_f08_mmap_safety()
  check_f11_kqueue_signals()
  check_f25_and_f53_terminal()
  check_media_shim_contracts()
end, debug.traceback)

if not ok then error(err, 0) end

print("[PASS] test_sec_ffi_media.lua")
return true
