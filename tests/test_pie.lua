local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Pie = require("cursed.widgets.pie")
local Scratch = require("cursed.core.scratch")
local RasterCanvas = require("cursed.media.raster_canvas")

local SCREEN = { x = 1, y = 1, width = 40, height = 12 }
local CELL_BACKENDS = { "sextant", "halfblock", "braille", "ascii" }

local function new_manager()
  return require("cursed.kgp.manager").new({ tmux_mode = false })
end

local function new_frame(w, h, manager, blitter)
  return Frame.new({ buffer = Buffer.new(w or 40, h or 12), blitter = blitter or "halfblock",
    image_manager = manager })
end

local function snapshot(buffer, x, y)
  local c = buffer:get_cell(x, y)
  return ffi.string(c.ch, c.ch_len) .. ":" .. tonumber(c.fg) .. ":" .. tonumber(c.bg)
end

local function contains_text(buffer, needle)
  for y = 1, buffer.height do
    local row = {}
    for x = 1, buffer.width do
      local c = buffer:get_cell(x, y)
      row[#row + 1] = ffi.string(c.ch, c.ch_len)
    end
    if table.concat(row):find(needle, 1, true) then return true end
  end
  return false
end

local function quarters(extra)
  local opts = extra or {}
  opts.slices = { { "a", 1 }, { "b", 1 }, { "c", 1 }, { "d", 1 } }
  return Pie.new(opts)
end

-- Width and height in cells of everything that differs from the top-left corner.
local function extent(buffer)
  local blank = snapshot(buffer, 1, 1)
  local left, right, top, bottom = 1000, 0, 1000, 0
  for y = 1, buffer.height do
    for x = 1, buffer.width do
      if snapshot(buffer, x, y) ~= blank then
        left, right = math.min(left, x), math.max(right, x)
        top, bottom = math.min(top, y), math.max(bottom, y)
      end
    end
  end
  return right - left + 1, bottom - top + 1
end

local tests = {}

function tests.backends_draw_round()
  for _, mode in ipairs(CELL_BACKENDS) do
    local frame = new_frame()
    local pie = quarters({ backend = mode, show_legend = false, show_labels = false })
    pie:render(frame, SCREEN)
    check_eq(pie:active_backend(), mode, "active")
    local cols, rows = extent(frame.buffer)
    local cw, ch = frame.cell_px.w, frame.cell_px.h
    check(math.abs(cols * cw - rows * ch) <= 1.5 * math.max(cw, ch),
      mode .. " is round: " .. cols .. "x" .. rows)
  end
end

function tests.pixel_and_close()
  local manager = new_manager()
  local frame = new_frame(40, 12, manager)
  local pie = quarters({ backend = "pixel", show_legend = false })
  check(pie:active_backend() == nil, "nothing before render")
  pie:render(frame, SCREEN)
  check_eq(pie:active_backend(), "pixel", "active")
  check_eq(#manager.curr_placements, 1, "placed")

  local raster = pie._raster
  local left, right, top, bottom = raster.width, 0, raster.height, 0
  for y = 0, raster.height - 1 do
    for x = 0, raster.width - 1 do
      if raster.u32[y * raster.width + x] ~= 0 then
        left, right = math.min(left, x), math.max(right, x)
        top, bottom = math.min(top, y), math.max(bottom, y)
      end
    end
  end
  local sx = 40 * frame.cell_px.w / raster.width
  local sy = 12 * frame.cell_px.h / raster.height
  check(math.abs((right - left + 1) * sx - (bottom - top + 1) * sy)
    <= 1.5 * frame.cell_px.w, "round pixels")

  Scratch.drop_images(manager, 1, 1, 1, 40, 12)
  pie:set_backend("braille"):render(frame, SCREEN)
  check(pie._raster == nil, "raster freed")
  check_eq(#manager.curr_placements, 0, "no image")

  pie:set_backend("pixel"):render(frame, SCREEN)
  pie:close(manager)
  pie:close(manager)
  Scratch.drop_images(manager, 1, 1, 1, 40, 12)
  pie:render(frame, SCREEN)
  check_eq(#manager.curr_placements, 1, "usable after close")
  pie:close()
  manager:cleanup()
end

function tests.blit_failure_falls_back()
  local manager = new_manager()
  local frame = new_frame(40, 12, manager)
  local pie = quarters({ backend = "pixel", show_legend = false })
  local blit = RasterCanvas.blit_to_frame
  RasterCanvas.blit_to_frame = function() return false end
  local ok, err = pcall(pie.render, pie, frame, SCREEN)
  RasterCanvas.blit_to_frame = blit
  check(ok, tostring(err))
  check_eq(pie:active_backend(), "braille", "fallback")
  pie:close(manager)
  manager:cleanup()
end

function tests.auto_backend()
  local pie = quarters()
  local frame = new_frame()
  pie:render(frame, SCREEN)
  check_eq(pie:active_backend(), "halfblock", "frame blitter")
  frame.blitter = "kgp"
  pie:render(frame, SCREEN)
  check_eq(pie:active_backend(), "braille", "pixel without manager")
  frame.blitter = "mystery"
  pie:render(frame, SCREEN)
  check_eq(pie:active_backend(), "braille", "unknown")
  frame.blitter, frame.caps = nil, { blitter = "ascii" }
  pie:render(frame, SCREEN)
  check_eq(pie:active_backend(), "ascii", "caps")
end

function tests.hover()
  local frame = new_frame()
  local pie = quarters({ show_legend = false })
  check(pie:hover(25, 4) == nil, "not rendered yet")
  pie:render(frame, SCREEN)
  local points = { { 25, 4 }, { 25, 9 }, { 16, 9 }, { 16, 4 } }
  local names = { "a", "b", "c", "d" }
  for i = 1, 4 do
    local name, value, percent, index = pie:hover(points[i][1], points[i][2])
    check_eq(name, names[i], "name")
    check_eq(value, 1, "value")
    check_eq(percent, 25, "percent")
    check_eq(index, i, "index")
    check_eq(pie:hovered(), i, "hovered")
    pie:render(frame, SCREEN)
  end
  check(pie:hover(1, 1) == nil, "outside")
  check(pie:hovered() == nil, "cleared")
  check(pie:hover(0 / 0, 4) == nil, "NaN")
  check(pie:hover(math.huge, 4) == nil, "Inf")
  check(pie:hover() == nil, "no arguments")
  pie:set_inner_radius(0.5):render(frame, SCREEN)
  check(pie:hover(20, 6) == nil, "hole")
  check_eq(pie:hover(25, 4), "a", "ring")
end

function tests.donut_hole_is_empty()
  for _, mode in ipairs(CELL_BACKENDS) do
    local frame = new_frame()
    local pie = quarters({ backend = mode, show_legend = false, show_labels = false,
      inner_radius = 0.6 })
    pie:render(frame, SCREEN)
    check_eq(snapshot(frame.buffer, 20, 6), snapshot(frame.buffer, 1, 1), mode .. " hole")
    pie:set_inner_radius(0):render(frame, SCREEN)
    check(snapshot(frame.buffer, 20, 6) ~= snapshot(frame.buffer, 1, 1), mode .. " disc")
  end
end

function tests.legend_and_labels()
  local frame = new_frame()
  local pie = Pie.new({ backend = "braille", slices = {
    { name = "alpha", value = 3 }, { name = "beta", value = 1 } } })
  pie:render(frame, SCREEN)
  check(contains_text(frame.buffer, "alpha"), "legend name")
  check(contains_text(frame.buffer, "75%"), "percent")
  check(contains_text(frame.buffer, "■"), "marker")
  pie:set_backend("ascii"):render(frame, SCREEN)
  check(contains_text(frame.buffer, "# alpha"), "ascii marker")
  pie:set_value("beta", 3):render(frame, SCREEN)
  check(contains_text(frame.buffer, "50%"), "set_value")
end

function tests.no_data()
  local frame = new_frame()
  for _, pie in ipairs({ Pie.new(), Pie.new({ slices = { { "a", 0 } } }) }) do
    pie:render(frame, SCREEN)
    check(contains_text(frame.buffer, "No data"), "text")
    check(pie:hover(20, 6) == nil, "no hover")
    pie:render(frame, { x = 1, y = 1, width = 3, height = 1 })
  end
end

function tests.rejected_values()
  for _, bad in ipairs({ 0 / 0, math.huge, -math.huge, -1, "3" }) do
    check_error("tui.pie", Pie.new, { slices = { { "a", bad } } })
  end
  check_error("duplicate", Pie.new, { slices = { { "a", 1 }, { "a", 2 } } })
  check_error("array", Pie.new, { slices = { a = 1 } })
  check_error("array", Pie.new, { slices = { [2] = { "a", 1 } } })
  check_error("keys", Pie.new, { slices = { { "a", 1, name = "b" } } })
  check_error("keys", Pie.new, { slices = { { name = "a", value = 1, size = 2 } } })
  check_error("name", Pie.new, { slices = { { value = 1 } } })
  check_error("total", Pie.new, { slices = { { "a", 1.7e308 }, { "b", 1.7e308 } } })
  local many = {}
  for i = 1, 65 do many[i] = { "s" .. i, 1 } end
  check_error("64", Pie.new, { slices = many })
  check_error("tui.pie", Pie.new, { nope = true })
  check_error("tui.pie", Pie.new, { inner_radius = 0.96 })
  check_error("tui.pie", Pie.new, { backend = "vga" })

  local frame = new_frame()
  local pie = quarters()
  pie:render(frame, SCREEN)
  check_error("tui.pie", pie.set_slices, pie, { { "x", 1 }, { "y", -1 } })
  check_error("unknown", pie.set_value, pie, "zz", 1)
  check_error("value", pie.set_value, pie, "a", 0 / 0)
  check_eq(pie:hover(25, 4), "a", "unchanged after failures")
end

function tests.sanitizing()
  local frame = new_frame()
  for i, payload in ipairs(support.PAYLOADS) do
    local pie = Pie.new({ backend = "braille", slices = { { "p" .. i .. payload, 1 } } })
    pie:render(frame, SCREEN)
    for y = 1, 12 do
      for x = 1, 40 do
        local c = frame.buffer:get_cell(x, y)
        local text = ffi.string(c.ch, c.ch_len)
        for k = 1, #text do
          local b = text:byte(k)
          check(b >= 0x20 and b ~= 0x7F, "control byte")
        end
      end
    end
  end
end

function tests.tiny_off_buffer_and_resize()
  local rects = {
    { x = 1, y = 1, width = 0, height = 0 }, { x = 3, y = 3, width = 1, height = 1 },
    { x = 3, y = 3, width = 4, height = 3 }, { x = -5, y = -5, width = 10, height = 10 },
    { x = 100, y = 100, width = 10, height = 10 },
  }
  for _, mode in ipairs(CELL_BACKENDS) do
    local pie = quarters({ backend = mode })
    for _, rect in ipairs(rects) do
      local frame = new_frame()
      for y = 1, 12 do
        for x = 1, 40 do frame.buffer:set_cell(x, y, "#", nil, nil, 0, 1) end
      end
      pie:render(frame, rect)
      for y = 1, 12 do
        for x = 1, 40 do
          if x < rect.x or y < rect.y or x >= rect.x + rect.width
            or y >= rect.y + rect.height then
            local c = frame.buffer:get_cell(x, y)
            check_eq(ffi.string(c.ch, c.ch_len), "#", mode .. " bleed")
          end
        end
      end
    end
    for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 80, 30 }, { 4, 3 }, { 40, 12 } }) do
      pie:render(new_frame(size[1], size[2]),
        { x = 1, y = 1, width = size[1], height = size[2] })
    end
    pie:close()
  end
end

function tests.zero_allocation()
  local modes = { "pixel", "sextant", "halfblock", "braille", "ascii" }
  for _, mode in ipairs(modes) do
    local manager = mode == "pixel" and new_manager() or nil
    local frame = new_frame(40, 12, manager)
    local pie = quarters({ backend = mode })
    local function spin()
      for i = 1, 200 do
        Scratch.drop_images(manager, 1, 1, 1, 40, 12)
        pie:render(frame, SCREEN)
        pie:hover(12, 6)
        pie:set_value("a", 1)
      end
    end
    spin()
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    spin()
    local delta = collectgarbage("count") - before
    collectgarbage("restart")
    check(delta < 32, mode .. " allocated " .. delta .. " KB")
    pie:close(manager)
    if manager then manager:cleanup() end
  end
end

function tests.set_value_zero_allocation()
  local pie = quarters()
  local function spin()
    for i = 1, 200 do pie:set_value("a", i % 2 + 1) end
  end
  spin()
  collectgarbage("collect")
  collectgarbage("stop")
  local before = collectgarbage("count")
  spin()
  local delta = collectgarbage("count") - before
  collectgarbage("restart")
  check(delta < 32, "allocated " .. delta .. " KB")
end

support.run_tests("tests/test_pie.lua", tests)
