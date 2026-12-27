local function find_root()
  local script = (arg and arg[0]) or "tests/test_phase9_anim.lua"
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
local tui = require("cursed")
local Color = tui.Color
local Ease = tui.Ease
local Tween = tui.Tween
local Spring = tui.Spring
local AnimGroup = tui.AnimGroup
local RasterCanvas = tui.RasterCanvas
local Chart = tui.Chart

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function approx(a, b, tol)
  return math.abs(a - b) <= (tol or 1e-6)
end

local function components(c)
  local r, g, b = Color.components(c)
  return r, g, b
end

local function luma(c)
  local r, g, b = components(c)
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
end

local function test_color_math()
  local red = Color.rgb(255, 0, 0)
  local blue = Color.rgb(0, 0, 255)
  local green = Color.rgb(0, 255, 0)
  local mid = Color.rgb(123, 75, 201)

  local function assert_endpoints(fn, label)
    local r, g, b = components(fn(red, blue, 0))
    check(r == 255 and g == 0 and b == 0, label .. " t=0 exact")
    r, g, b = components(fn(red, blue, 1))
    check(r == 0 and g == 0 and b == 255, label .. " t=1 exact")
    r, g, b = components(fn(red, blue, -4))
    check(r == 255 and g == 0 and b == 0, label .. " t<0 clamp")
    r, g, b = components(fn(red, blue, 9))
    check(r == 0 and g == 0 and b == 255, label .. " t>1 clamp")
    local nan = 0 / 0
    local c = fn(red, blue, nan)
    check(type(c) == "number" and finite(c), label .. " NaN finite")
    local r2, g2, b2 = components(c)
    check(r2 == 255 and g2 == 0 and b2 == 0, label .. " NaN clamps to start")
    r, g, b = components(fn(red, blue, -math.huge))
    check(r == 255 and b == 0, label .. " -Inf clamps to start")
    r, g, b = components(fn(red, blue, math.huge))
    check(r == 0 and b == 255, label .. " +Inf clamps to end")
  end

  assert_endpoints(Color.lerp_rgb, "lerp_rgb")
  assert_endpoints(Color.lerp_oklab, "lerp_oklab")

  local rgb_mid = Color.lerp_rgb(red, blue, 0.5)
  local rr, gg, bb = components(rgb_mid)
  check(rr == 128 and gg == 0 and bb == 128, "lerp_rgb midpoint")

  local c1 = Color.lerp_oklab(mid, mid, 0.5)
  local r1, g1, b1 = components(c1)
  local mr, mg, mb = components(mid)
  check(math.abs(r1 - mr) <= 1 and math.abs(g1 - mg) <= 1
    and math.abs(b1 - mb) <= 1, "lerp_oklab round-trip")

  for i = 0, 20 do
    local r = (i * 37) % 256
    local g = (i * 71 + 13) % 256
    local b = (i * 113 + 29) % 256
    local c = Color.rgb(r, g, b)
    local q = Color.lerp_oklab(c, c, 0.5)
    local qr, qg, qb = components(q)
    check(math.abs(qr - r) <= 1 and math.abs(qg - g) <= 1
      and math.abs(qb - b) <= 1, "Oklab round-trip grid " .. i)
  end

  local rg_rgb = Color.lerp_rgb(red, green, 0.5)
  local rg_oklab = Color.lerp_oklab(red, green, 0.5)
  check(luma(rg_oklab) > luma(rg_rgb) + 20,
    "Oklab red->green midpoint is brighter than RGB")

  local buf = ffi.new("uint8_t[?]", 16 * 4)
  local stops = {
    { 1, blue },
    { 0, red },
  }
  check(Color.gradient_into(buf, 16, stops, { space = "rgb" }) == true,
    "gradient_into unsorted accepted")
  check(buf[0] == 255 and buf[1] == 0 and buf[2] == 0 and buf[3] == 255,
    "gradient_into first stop")
  local last = (16 - 1) * 4
  check(buf[last] == 0 and buf[last + 1] == 0 and buf[last + 2] == 255
    and buf[last + 3] == 255, "gradient_into last stop")
  for i = 0, 15 do
    local off = i * 4
    check(buf[off + 3] == 255, "gradient_into alpha opaque")
    check(buf[off] <= 255 and buf[off + 1] <= 255 and buf[off + 2] <= 255,
      "gradient_into byte bounds")
  end

  local clamp_stops = {
    { -2, red },
    { 3, blue },
  }
  check(Color.gradient_into(buf, 16, clamp_stops, { space = "rgb" }),
    "gradient_into clamped positions")
  check(buf[0] == 255 and buf[last + 2] == 255,
    "gradient_into clamped endpoint colors")

  local solid = ffi.new("uint8_t[?]", 5 * 4)
  check(Color.gradient_into(solid, 5, { green }) == true, "one stop gradient")
  for i = 0, 4 do
    local off = i * 4
    check(solid[off] == 0 and solid[off + 1] == 255 and solid[off + 2] == 0
      and solid[off + 3] == 255, "one stop fills solid")
  end
  check(Color.gradient_into(solid, 0, { green }) == false,
    "gradient_into steps<=0 safe")
  local empty_buf = ffi.new("uint8_t[?]", 4 * 4)
  ffi.fill(empty_buf, 16, 77)
  check(Color.gradient_into(empty_buf, 4, {}) == false,
    "gradient_into empty stops safe")
  check(empty_buf[0] == 0 and empty_buf[15] == 0, "empty stops zero buffer")

  local rgb3 = ffi.new("uint8_t[?]", 3 * 4)
  check(Color.gradient_into(rgb3, 3, { red, blue }, { space = "rgb" }),
    "gradient_into rgb explicit")
  check(rgb3[4] == 128 and rgb3[5] == 0 and rgb3[6] == 128,
    "gradient_into rgb midpoint")

  local grad = Color.gradient({ red, blue }, 256)
  check(grad.steps == 256 and grad.ptr ~= nil, "gradient object fields")
  check(grad:sample(0) == red, "gradient sample t=0")
  check(grad:sample(1) == blue, "gradient sample t=1")
  check(grad:sample(-3) == red and grad:sample(4) == blue,
    "gradient sample clamped")
  local nan_color = grad:sample(0 / 0)
  check(type(nan_color) == "number" and finite(nan_color),
    "gradient sample NaN safe")
  check(grad:sample(0 / 0) == red, "gradient sample NaN -> start")
  local mid_sample = grad:sample(0.5)
  local mr2, mg2, mb2 = components(mid_sample)
  local off = 128 * 4
  local gr, gg, gb = Color.components(
    Color.rgb(grad.ptr[off], grad.ptr[off + 1], grad.ptr[off + 2]))
  check(mr2 == gr and mg2 == gg and mb2 == gb,
    "gradient sample matches LUT bytes")

  local rc = RasterCanvas.new(256, 1)
  for i = 0, 255 do
    rc:heatmap_tile(i, 0, 1, 1, i / 255, grad.ptr, grad.steps)
  end
  for i = 0, 255 do
    local pr, pg, pb, pa = rc:get_pixel(i, 0)
    local sr, sg, sb = components(grad:sample(i / 255))
    check(pa == 255 and pr == sr and pg == sg and pb == sb,
      "RasterCanvas accepts gradient LUT ptr at " .. i)
  end

  local rc2 = RasterCanvas.new(4, 4)
  rc2:heatmap_tile(0, 0, 4, 4, 0.5, grad)
  local xr, xg, xb, xa = rc2:get_pixel(1, 1)
  check(xa == 255, "RasterCanvas accepts gradient object")
  local tmp = RasterCanvas.new(1, 1)
  check(tmp:heatmap_tile(0, 0, 1, 1, 0.5, grad.ptr, grad.steps),
    "RasterCanvas LUT ptr")
  check(tonumber(tmp.buf[3]) == 255, "RasterCanvas LUT alpha")

  local buffer = tui.Buffer.new(40, 12)
  local frame = tui.Frame.new({
    buffer = buffer,
    area = tui.Rect.new(1, 1, 40, 12),
    cell_px = { w = 4, h = 4 },
    blitter = "sextant",
  })
  local chart = Chart.new({ backend = "sextant" })
  chart:heatmap({ { 0, 0.5, 1 }, { 0.25, 0.75, 0.5 } }, {
    colormap = grad.ptr, colormap_steps = grad.steps, min = 0, max = 1, rows = 2, cols = 3,
  })
  check(chart:render(frame, tui.Rect.new(1, 1, 40, 12)) == true,
    "Chart accepts gradient LUT ptr")
  local chart2 = Chart.new({ backend = "braille", colormap = grad })
  chart2:heatmap({ { 0, 1 }, { 1, 0 } }, { rows = 2, cols = 2, min = 0, max = 1 })
  check(chart2:render(frame, tui.Rect.new(1, 1, 40, 12)) == true,
    "Chart accepts gradient object")

  check(Color.gradient({}, 0).steps == 0, "zero-step gradient object safe")
  check(Color.gradient({ red }, 1):sample(0.5) == red,
    "one-step gradient sample")
end

local function test_easing()
  local names = {
    "linear", "in_quad", "out_quad", "in_out_quad",
    "in_cubic", "out_cubic", "in_out_cubic",
    "out_expo", "in_out_expo", "out_back", "out_bounce",
  }
  for i = 1, #names do
    local name = names[i]
    local fn = Ease[name]
    check(type(fn) == "function", "easing exists: " .. name)
    check(fn(0) == 0, name .. " t=0")
    check(fn(1) == 1, name .. " t=1")
    check(fn(-1) == 0, name .. " t<0")
    check(fn(2) == 1, name .. " t>1")
    local nan = 0 / 0
    check(finite(fn(nan)), name .. " NaN finite")
    check(fn(nan) == 0, name .. " NaN -> 0")
    check(finite(fn(math.huge)) and fn(math.huge) == 1, name .. " +Inf -> 1")
    check(finite(fn(-math.huge)) and fn(-math.huge) == 0, name .. " -Inf -> 0")
    for k = 0, 20 do
      local v = fn(k / 20)
      check(finite(v), name .. " finite sample")
    end
  end
  check(approx(Ease.linear(0.25), 0.25), "linear value")
  check(approx(Ease.in_quad(0.5), 0.25), "in_quad value")
  check(approx(Ease.out_quad(0.5), 0.75), "out_quad value")
  check(approx(Ease.in_out_quad(0.5), 0.5), "in_out_quad midpoint")
  check(approx(Ease.in_cubic(0.5), 0.125), "in_cubic value")
  check(approx(Ease.out_cubic(0.5), 0.875), "out_cubic value")
  check(approx(Ease.in_out_cubic(0.5), 0.5), "in_out_cubic midpoint")
  check(approx(Ease.out_expo(0.5), 1 - 2 ^ -5), "out_expo value")
  check(approx(Ease.in_out_expo(0.5), 0.5), "in_out_expo midpoint")

  local overshoot = false
  for k = 1, 99 do
    local v = Ease.out_back(k / 100)
    if v > 1.01 then overshoot = true end
  end
  check(overshoot, "out_back overshoots")
  check(Ease.out_back(1) == 1, "out_back settles exactly")

  local bounce_low, bounce_high = 10, -10
  for k = 1, 99 do
    local v = Ease.out_bounce(k / 100)
    if v < bounce_low then bounce_low = v end
    if v > bounce_high then bounce_high = v end
  end
  check(bounce_low < 0.9 and bounce_high > 0.97, "out_bounce oscillates")
  check(Ease.out_bounce(1) == 1, "out_bounce settles exactly")
end

local function test_tween()
  local t = Tween.new(0, 10, 0.1, Ease.linear)
  check(t:value() == 0, "tween initial value")
  check(t:is_settled() == false, "tween initially active")
  local tm = t:next_timeout_ms(60)
  check(type(tm) == "number" and tm == math.floor(tm) and tm > 0,
    "tween active timeout integer")
  check(approx(t:step(0.05), 5), "tween half step")
  check(not t:is_settled(), "tween mid active")
  check(approx(t:step(0.05), 10), "tween final step")
  check(t:is_settled(), "tween settled")
  check(t:value() == 10, "tween value final")
  check(t:next_timeout_ms(60) == nil, "tween settled timeout nil")

  local d0 = Tween.new(3, 9, 0)
  check(d0:is_settled() and d0:value() == 9, "tween zero duration snaps")
  check(d0:next_timeout_ms(60) == nil, "tween zero duration timeout nil")
  local dn = Tween.new(3, 9, -1)
  check(dn:is_settled() and dn:value() == 9, "tween negative duration snaps")

  local def = Tween.new(0, 1)
  check(def.duration == 0.25 and def.ease_fn == Ease.out_cubic,
    "tween defaults")
  check(approx(def:step(0.1), 1 - 0.6 ^ 3), "tween default ease")

  local stalled = Tween.new(0, 1, 1, Ease.linear)
  check(approx(stalled:step(10.0), 0.1), "tween dt clamped to 0.1")
  check(approx(stalled:step(0 / 0), 0.1), "tween NaN dt ignored")
  check(approx(stalled:step(-5), 0.1), "tween negative dt ignored")
  check(finite(stalled:value()), "tween stall finite")

  local rt = Tween.new(0, 10, 0.1, Ease.linear)
  rt:step(0.05)
  rt:retarget(20, 0.1)
  check(rt:value() == 5 and not rt:is_settled(), "tween retarget from current")
  check(approx(rt:step(0.05), 12.5), "tween retarget smooth midpoint")
  check(approx(rt:step(0.05), 20), "tween retarget completes")

  rt:reset(0, 4, 0.1)
  check(rt:value() == 0 and not rt:is_settled(), "tween reset")
  check(approx(rt:step(0.1), 4) and rt:is_settled(), "tween reset complete")
end

local function settle_spring(s, dt, max_steps)
  for i = 1, max_steps do
    s:step(dt)
    if s:is_settled() then return i end
  end
  return nil
end

local function test_spring()
  local s = Spring.new(0)
  check(s.stiffness == 180 and s.damping == 24 and s.epsilon == 1e-3,
    "spring defaults")
  check(s:value() == 0 and s:is_settled(), "spring initial target equal settled")
  s:set_target(1)
  check(not s:is_settled(), "spring set_target activates")
  local tm = s:next_timeout_ms(60)
  check(type(tm) == "number" and tm == math.floor(tm) and tm > 0,
    "spring timeout integer")
  local steps = settle_spring(s, 1 / 120, 600)
  check(steps ~= nil, "spring default settles")
  check(s:value() == 1 and s.velocity == 0, "spring snaps on settle")
  check(s:next_timeout_ms(60) == nil, "spring settled timeout nil")

  local under = Spring.new(0, { stiffness = 180, damping = 6, epsilon = 1e-3 })
  under:set_target(1)
  local crossed = false
  local under_steps = nil
  for i = 1, 1200 do
    local v = under:step(1 / 120)
    if v > 1.0001 then crossed = true end
    if under:is_settled() then under_steps = i; break end
  end
  check(crossed, "underdamped spring overshoots")
  check(under_steps ~= nil, "underdamped spring settles")

  local critical = Spring.new(0, {
    stiffness = 100, damping = 20, epsilon = 1e-3,
  })
  critical:set_target(1)
  local crit_steps = settle_spring(critical, 1 / 120, 1200)
  check(crit_steps ~= nil, "critically damped spring settles")
  check(critical:value() == 1, "critically damped snaps")

  local over = Spring.new(0, {
    stiffness = 100, damping = 60, epsilon = 1e-3,
  })
  over:set_target(1)
  local over_max = 0
  local over_steps = nil
  for i = 1, 2400 do
    local v = over:step(1 / 120)
    if v > over_max then over_max = v end
    if over:is_settled() then over_steps = i; break end
  end
  check(over_steps ~= nil, "overdamped spring settles")
  check(over_max <= 1.001, "overdamped spring does not overshoot")
  check(over:value() == 1, "overdamped snaps")

  local stalled = Spring.new(0)
  stalled:set_target(1)
  for _ = 1, 120 do
    local v = stalled:step(10.0)
    check(finite(v), "spring stall dt finite")
  end
  check(stalled:is_settled() and stalled:value() == 1,
    "spring stall converges")

  local weird = Spring.new(0, { stiffness = 1e9, damping = 1 })
  weird:set_target(1)
  local wv = weird:step(10.0)
  check(finite(wv), "extreme spring finite")

  local sn = Spring.new(0)
  sn:snap(7)
  check(sn:value() == 7 and sn.target == 7 and sn.velocity == 0
    and sn:is_settled(), "spring snap")
  sn:set_target(10)
  check(not sn:is_settled(), "spring set_target after snap")
  sn:step(1 / 60)
  check(sn:value() > 7, "spring moves toward target")
end

local function test_anim_group()
  local t1 = Tween.new(0, 1, 0.1, Ease.linear)
  local s1 = Spring.new(0, { stiffness = 180, damping = 24 })
  s1:set_target(1)
  local group = AnimGroup.new({ t1, s1 })
  check(group:step(0.05) == true, "group active step true")
  check(type(group:next_timeout_ms(60)) == "number",
    "group active timeout integer")
  local guard = 0
  while group:step(0.05) and guard < 1000 do guard = guard + 1 end
  check(guard < 1000, "group eventually settles")
  check(t1:is_settled() and s1:is_settled(), "group members settled")
  check(group:step(0.05) == false, "group settled step false")
  check(group:next_timeout_ms(60) == nil, "group settled timeout nil")

  local empty = AnimGroup.new({})
  check(empty:step(0.016) == false, "empty group step false")
  check(empty:next_timeout_ms(60) == nil, "empty group timeout nil")

  local added = AnimGroup.new()
  added:add(Tween.new(0, 1, 0.2))
  check(added:step(0.016) == true, "group add active")
end

local function test_run_timeout_hook()
  local timeouts = {}
  local poll_count = 0
  local term = {
    with_raw_mode = function(self, fn) return fn() end,
    get_size = function() return 6, 30, 120, 120 end,
    write_all = function(self, data, len) return len or #data end,
    poll_events = function(self, timeout_ms)
      timeouts[#timeouts + 1] = timeout_ms
      poll_count = poll_count + 1
      if poll_count == 1 then return nil end
      return "signal", 15
    end,
    close = function() return true end,
  }
  local caps = {
    kgp = false,
    kitty_keyboard = false,
    sync_output = false,
    truecolor = true,
    tmux = false,
    blitter = "halfblock",
  }
  local anim_calls = 0
  local anim_fps = nil
  local animations = {
    next_timeout_ms = function(self, fps)
      anim_calls = anim_calls + 1
      anim_fps = fps
      if anim_calls == 1 then return 5 end
      return nil
    end,
  }
  local app_calls = 0
  local app = {
    next_timeout_ms = function(fps, ctx)
      app_calls = app_calls + 1
      check(fps == 10, "app timeout fps arg")
      check(ctx ~= nil, "app timeout ctx arg")
      if app_calls == 1 then return 7 end
      return nil
    end,
    draw = function() end,
  }
  local ok, reason = tui.run({
    terminal = term,
    write_fn = function(ptr, len) return len or #ptr end,
    detect_capabilities = false,
    caps = caps,
    blitter = "halfblock",
    alt_screen = false,
    mouse = false,
    kitty_keyboard = false,
    target_fps = 10,
    esc_timeout_ms = 1000,
    poll_timeout_ms = 1000,
    close_video = false,
    animations = animations,
  }, app)
  check(ok == false and reason == "signal", "run hook signal path")
  check(#timeouts == 2, "run hook polled twice")
  check(timeouts[1] == 5, "animation timeout folded into poll")
  check(timeouts[2] ~= nil and timeouts[2] > 5,
    "settled animation relaxes poll timeout")
  check(anim_calls == 2 and anim_fps == 10, "animation fps passed")
  check(app_calls == 2, "app next_timeout called each loop")
end

local ok, err = xpcall(function()
  check(Color.lerp_rgb ~= nil and Color.lerp_oklab ~= nil, "Color lerp exports")
  check(Color.gradient ~= nil and Color.gradient_into ~= nil, "Color gradient exports")
  check(Ease ~= nil and Tween ~= nil and Spring ~= nil and AnimGroup ~= nil,
    "anim exports")
  test_color_math()
  test_easing()
  test_tween()
  test_spring()
  test_anim_group()
  test_run_timeout_hook()
end, debug.traceback)
if not ok then error(err, 0) end
print("[PASS] test_phase9_anim.lua")
return true
