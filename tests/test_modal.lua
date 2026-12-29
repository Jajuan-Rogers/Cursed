local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local bit = require("bit")
local cell = require("cursed.core.cell")
local Modal = require("cursed.widgets.modal")
local RasterCanvas = require("cursed.media.raster_canvas")
local Scratch = require("cursed.core.scratch")
local tui = require("cursed")

local SCREEN = { x = 1, y = 1, width = 40, height = 12 }

local function new_frame(w, h, manager)
  return Frame.new({ buffer = Buffer.new(w or 40, h or 12), blitter = "halfblock",
    image_manager = manager })
end

local function glyph(buffer, x, y)
  local c = buffer:get_cell(x, y)
  return ffi.string(c.ch, c.ch_len)
end

local function dimmed(buffer, x, y)
  return bit.band(buffer:get_cell(x, y).attrs, cell.Style.DIM) ~= 0
end

local function sentinel(buffer)
  for y = 1, buffer.height do
    for x = 1, buffer.width do buffer:set_cell(x, y, "#", nil, nil, 0, 1) end
  end
end

local function scribble(frame)
  local buffer = frame.buffer
  for y = 1, buffer.height do
    for x = 1, buffer.width do buffer:set_cell(x, y, "Z", nil, nil, 0, 1) end
  end
end

local function contains(r, x, y)
  return x >= r.x and x < r.x + r.width and y >= r.y and y < r.y + r.height
end

local function check_rect(r, x, y, w, h, msg)
  check_eq(r.x, x, msg .. " x")
  check_eq(r.y, y, msg .. " y")
  check_eq(r.width, w, msg .. " width")
  check_eq(r.height, h, msg .. " height")
end

local tests = {}

function tests.backdrop_dims_and_keeps_glyphs()
  local frame = new_frame()
  local buffer = frame.buffer
  sentinel(buffer)
  local modal = Modal.new({ open = true })
  modal:render(frame, SCREEN)
  local outer = modal:outer_rect()
  check_rect(outer, 9, 4, 24, 6, "outer")
  check_rect(modal:content_rect(), 10, 5, 22, 4, "content")
  for y = 1, 12 do
    for x = 1, 40 do
      if not contains(outer, x, y) then
        check_eq(glyph(buffer, x, y), "#", "glyph kept")
        check(dimmed(buffer, x, y), "cell dimmed")
      end
    end
  end
  check(not dimmed(buffer, 10, 5), "box is not dimmed")
  check_eq(glyph(buffer, 9, 4), "╭", "rounded by default")
end

function tests.backdrop_blank_and_none()
  local frame = new_frame()
  sentinel(frame.buffer)
  Modal.new({ open = true, backdrop_dim = false }):render(frame, SCREEN)
  check_eq(glyph(frame.buffer, 1, 1), " ", "blanked")
  sentinel(frame.buffer)
  Modal.new({ open = true, backdrop = false }):render(frame, SCREEN)
  check_eq(glyph(frame.buffer, 1, 1), "#", "untouched")
  check(not dimmed(frame.buffer, 1, 1), "not dimmed")
end

function tests.body_cannot_bleed()
  local frame = new_frame()
  local buffer = frame.buffer
  sentinel(buffer)
  local modal = Modal.new({ open = true, backdrop = false })
  modal:render(frame, SCREEN, scribble)
  check(frame.buffer == buffer, "buffer restored")
  local content = modal:content_rect()
  for y = 1, 12 do
    for x = 1, 40 do
      if contains(content, x, y) then
        check_eq(glyph(buffer, x, y), "Z", "body drawn")
      else
        check(glyph(buffer, x, y) ~= "Z", "no bleed")
      end
    end
  end
end

function tests.begin_finish()
  local frame = new_frame()
  local buffer = frame.buffer
  local modal = Modal.new({ open = true })
  modal:finish()
  check(modal:begin(frame, SCREEN) ~= nil, "begins")
  check_error("tui.modal", modal.begin, modal, frame, SCREEN)
  modal:finish()
  modal:finish()
  check(frame.buffer == buffer, "buffer restored")
end

function tests.body_errors_restore_buffer()
  local frame = new_frame()
  local buffer = frame.buffer
  local modal = Modal.new({ open = true })
  check_error("boom", modal.render, modal, frame, SCREEN, function() error("boom") end)
  check(frame.buffer == buffer, "buffer restored")
  modal:render(frame, SCREEN)
end

function tests.sizes()
  local frame = new_frame()
  local function outer(opts)
    opts.open = true
    local modal = Modal.new(opts)
    modal:render(frame, SCREEN)
    return modal:outer_rect()
  end
  check_rect(outer({ width = 10, height = 4 }), 16, 5, 10, 4, "cells")
  check_rect(outer({ width = 0.5, height = "100%" }), 11, 1, 20, 12, "fraction")
  check_rect(outer({ width = 2, height = 2, min_width = 8, min_height = 4 }),
    17, 5, 8, 4, "min")
  check_rect(outer({ width = "100%", height = 12, max_width = 10, max_height = 4 }),
    16, 5, 10, 4, "max")
  check_rect(outer({ width = 100, height = 100, min_width = 90 }), 1, 1, 40, 12, "viewport wins")
  local modal = Modal.new({ open = true })
  modal:set_size(12, nil):render(frame, SCREEN)
  check_eq(modal:outer_rect().width, 12, "set_size width")
  check_eq(modal:outer_rect().height, 6, "height kept")
end

function tests.tiny_and_off_buffer()
  for _, size in ipairs({ { 0, 0 }, { 1, 1 }, { 4, 3 } }) do
    local frame = new_frame(size[1], size[2])
    local rect = { x = 1, y = 1, width = size[1], height = size[2] }
    for _, border in ipairs({ true, false }) do
      local modal = Modal.new({ open = true, border = border, title = "Title" })
      modal:render(frame, rect, scribble)
      check(modal:outer_rect().width <= size[1], "inside width")
      check(modal:outer_rect().height <= size[2], "inside height")
      check_eq(modal:handle_key("x"), true, "still consumes")
    end
  end
  local modal = Modal.new({ open = true, width = 100, height = 100 })
  local frame = new_frame(4, 3)
  modal:render(frame, { x = 1, y = 1, width = 4, height = 3 })
  check_rect(modal:outer_rect(), 1, 1, 4, 3, "clamped")
  frame = new_frame(0, 0)
  check(modal:begin(frame, SCREEN) == nil, "nothing visible")
  check_eq(modal:content_rect().width, 0, "zero content")
  check_eq(modal:outer_rect().width, 0, "zero outer")

  frame = new_frame()
  sentinel(frame.buffer)
  modal:render(frame, { x = -5, y = -5, width = 10, height = 10 }, scribble)
  check_eq(glyph(frame.buffer, 5, 5), "#", "outside viewport")
  modal:render(frame, { x = 100, y = 100, width = 10, height = 10 }, scribble)
  check_eq(modal:outer_rect().width, 0, "off buffer")
end

function tests.input_and_closing()
  local closed = 0
  local frame = new_frame()
  local modal = Modal.new({ on_close = function() closed = closed + 1 end })
  check_eq(modal:handle_key("a"), false, "closed key")
  local used, hit = modal:handle_mouse(1, 1, "left")
  check_eq(used, false, "closed mouse")
  check_eq(hit, false, "closed hit")
  check(modal:begin(frame, SCREEN) == nil, "closed begin")
  modal:close()
  check_eq(closed, 0, "close when closed is a no-op")

  modal:open():render(frame, SCREEN)
  check_eq(modal:handle_key("a"), true, "open key")
  used, hit = modal:handle_mouse(10, 5, "left")
  check(used and hit, "inside")
  used, hit = modal:handle_mouse(0 / 0, 5, "left")
  check(used and not hit, "NaN")
  used, hit = modal:handle_mouse("a", nil)
  check(used and not hit, "non-number")
  modal:handle_mouse(1, 1, "left")
  check(modal:is_open(), "backdrop ignored by default")
  check_eq(modal:handle_key("esc"), true, "esc consumed")
  check(not modal:is_open(), "esc closes")
  check_eq(closed, 1, "on_close")

  local kept = Modal.new({ open = true, close_on_esc = false })
  kept:handle_key("esc")
  check(kept:is_open(), "esc disabled")

  local clicky = Modal.new({ open = true, close_on_backdrop = true })
  clicky:render(frame, SCREEN)
  clicky:handle_mouse(9, 4, "left")
  check(clicky:is_open(), "border click")
  clicky:handle_mouse(1, 1, "right")
  check(clicky:is_open(), "other button")
  clicky:handle_mouse(1, 1, "left")
  check(not clicky:is_open(), "backdrop click")
end

function tests.stacked_and_nested()
  local frame = new_frame()
  local buffer = frame.buffer
  local first = Modal.new({ open = true, width = 30, height = 10 })
  local second = Modal.new({ open = true, width = 10, height = 4 })
  first:render(frame, SCREEN, scribble)
  second:render(frame, SCREEN, scribble)
  check(frame.buffer == buffer, "stacked restored")
  check_eq(glyph(buffer, 17, 6), "Z", "second body")
  check(dimmed(buffer, 7, 3), "first is dimmed by second")

  first:render(frame, SCREEN, function(inner, content)
    second:render(inner, content, scribble)
  end)
  check(frame.buffer == buffer, "nested restored")
  local r = second:content_rect()
  check_eq(glyph(buffer, r.x, r.y), "Z", "nested body")
  check(glyph(buffer, 1, 1) ~= "Z", "no bleed")
end

function tests.images_under_the_box_are_dropped()
  local manager = require("cursed.kgp.manager").new({ tmux_mode = false })
  local frame = new_frame(40, 12, manager)
  local pw, ph = RasterCanvas.native_size(4, 2, "kgp", frame.cell_px)
  local raster = RasterCanvas.new(pw, ph)
  raster.u32[0] = RasterCanvas.pack_rgba(255, 0, 0, 255)
  raster._dirty = true
  local rect = { x = 18, y = 6, width = 4, height = 2 }
  raster:blit_to_frame(frame, rect, { blitter = "kgp" })
  check_eq(#manager.curr_placements, 1, "placed")
  Modal.new({ open = true, backdrop = false }):render(frame, SCREEN)
  check_eq(#manager.curr_placements, 0, "dropped")
  raster:close(manager)
  manager:cleanup()
end

function tests.title_and_sanitizing()
  local frame = new_frame()
  local modal = Modal.new({ open = true, border = false, title = "Hi" })
  modal:render(frame, SCREEN)
  check_eq(glyph(frame.buffer, 9, 4), "H", "borderless title")
  check_eq(modal:content_rect().y, 5, "below title")
  for _, payload in ipairs(support.PAYLOADS) do
    for _, border in ipairs({ true, false }) do
      local m = Modal.new({ open = true, border = border })
      m:set_title(payload):render(frame, SCREEN)
      for y = 1, 12 do
        for x = 1, 40 do
          local text = glyph(frame.buffer, x, y)
          for i = 1, #text do
            local b = text:byte(i)
            check(b >= 0x20 and b ~= 0x7F, "control byte")
          end
        end
      end
    end
  end
end

function tests.validation()
  check_error("tui.modal", Modal.new, { nope = 1 })
  check_error("tui.modal", Modal.new, 5)
  for _, bad in ipairs({ 0, -1, 1.5, 0 / 0, math.huge, "wide", "0%", true }) do
    check_error("tui.modal", Modal.new, { width = bad })
  end
  check_error("tui.modal", Modal.new, { min_width = 0 })
  check_error("tui.modal", Modal.new, { max_height = 2.5 })
  check_error("min_width", Modal.new, { min_width = 5, max_width = 4 })
  check_error("tui.modal", Modal.new, { border = "wavy" })
  check_error("tui.modal", Modal.new, { on_close = 1 })
  check_error("tui.modal", Modal.new, { open = "yes" })
  local modal = Modal.new()
  check_error("tui.modal", modal.set_size, modal, 10, -1)
end

function tests.zero_allocation()
  local frame = new_frame()
  local modal = Modal.new({ open = true, title = "Stats" })
  local function body(f, r) f.buffer:set_string(r.x, r.y, "body", nil, nil, 0, r.width) end
  local function spin()
    for _ = 1, 200 do
      modal:render(frame, SCREEN, body)
      modal:handle_key("a")
      modal:handle_mouse(10, 5, "left")
    end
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

-- Layer 1 integration

local function new_panel()
  local panel = {
    dialog = tui.modal({ title = "Settings", width = 40, height = 14, open = true }),
    dark = tui.checkbox({ label = "Dark mode", checked = true }),
    tree = tui.tree({ { label = "src", expanded = true, children = { "a.lua", "b.lua" } } }),
    area = tui.scroll_area({ content_height = 30, show_v_bar = "always" }),
    pie = tui.pie({ backend = "halfblock", show_legend = false,
      slices = { { "a", 1, "red" }, { "b", 1, "blue" } } }),
    list = tui.list({ "one", "two" }),
  }
  function panel.rows(g, content)
    for row = 1, content.height do g.print(1, row, "row ", row) end
  end
  function panel.body(g, area)
    g.color("black", "olive")
    g.fill({ x = -50, y = -50, width = 500, height = 500 })
    g.print(1, 1, ("bleed"):rep(40))
    local left, right = g.split_h("*", "*")
    local check_row, tree_rect, list_rect = g.split_v(left, 1, "*", 2)
    g.draw(panel.dark, check_row)
    g.draw(panel.tree, tree_rect)
    g.draw(panel.list, list_rect)
    local scroll_rect, pie_rect = g.split_v(right, 4, "*")
    panel.drawn = g.scroll_area(panel.area, scroll_rect, panel.rows)
    g.draw(panel.pie, pie_rect)
    panel.x, panel.width = area.x, g.width
  end
  return panel
end

local function dots(frame, rect)
  frame.buffer:fill(rect.x, rect.y, rect.x + rect.width - 1, rect.y + rect.height - 1,
    0, 0, 0, ".")
end

function tests.layer1_modal_hosts_layouts_and_widgets()
  local panel = new_panel()
  panel.area:scroll_to(0, 10)
  local lines = support.draw_ok(function(g)
    g.draw(dots, g.area)
    g.color("cyan")
    local frame_area = g.area
    check(g.modal(panel.dialog, panel.body), "the body is drawn")
    check(g.area == frame_area and g.width == 60 and g.height == 20, "g is restored")
    g.draw(function(frame)
      local box = panel.dialog:outer_rect()
      for y = 1, 20 do
        for x = 1, 60 do
          local c = frame.buffer:get_cell(x, y)
          local within = x >= box.x and x < box.x + box.width
            and y >= box.y and y < box.y + box.height
          if not within then
            check_eq(ffi.string(c.ch, c.ch_len), ".", "bleed at " .. x .. "," .. y)
            check_eq(c.attrs, tui.Style.DIM, "backdrop at " .. x .. "," .. y)
          end
        end
      end
    end, g.area)
  end, 60, 20)
  check_eq(panel.width, 38, "g.width is the interior")
  check_eq(panel.x, 12, "g.area is the interior")
  check(panel.drawn, "the scroll area is drawn")
  local text = table.concat(lines, "\n")
  for _, needle in ipairs({ "╭Settings", "[x] Dark mode", "▾ src", "└─  b.lua", "one",
    "row 11", "row 14", "▀" }) do
    check(text:find(needle, 1, true), "missing " .. needle .. " in\n" .. text)
  end
  check(not text:find("row 15", 1, true) and not text:find("row 10 ", 1, true),
    "scrolled rows are clipped")
end

function tests.layer1_modal_survives_every_size()
  local panel = new_panel()
  for _, size in ipairs({ { 1, 1 }, { 4, 3 }, { 2, 9 }, { 30, 2 }, { 80, 24 } }) do
    support.draw_ok(function(g)
      g.draw(dots, g.area)
      g.modal(panel.dialog, panel.body)
    end, size[1], size[2])
  end
end

function tests.layer1_errors_restore_g()
  local dialog = tui.modal({ open = true, width = 10, height = 5 })
  local area = tui.scroll_area({ content_height = 50 })
  local lines = support.draw_ok(function(g)
    local whole = g.area
    local function fail() error("boom", 0) end
    check_error("boom", g.modal, dialog, fail)
    check_error("boom", g.modal, dialog, function() g.scroll_area(area, g.area, fail) end)
    check(g.area == whole and g.width == 30, "g is restored after an error")
    check(g.modal(dialog, function(_, content) g.text(content, "ok") end), "usable again")
    check_error("g.modal expects a tui.modal", g.modal, {}, fail)
    check_error("expects a function", g.scroll_area, area, whole, nil)
    dialog:close()
    check_eq(g.modal(dialog, fail), false, "a closed modal does not call its body")
    g.print(1, 10, "after")
  end, 30, 10)
  check_eq(lines[10]:sub(1, 5), "after", "drawing goes on")
end

function tests.layer1_modal_blocks_background_input()
  local dialog = tui.modal({ open = true, width = 10, height = 4 })
  local background = tui.checkbox("Background")
  local keys = 0
  local _, err = support.run({
    draw = function(g)
      g.draw(background, g.area)
      g.modal(dialog, function(_, area) g.text(area, "Hi") end)
    end,
    keypressed = function(key, mods)
      if dialog:handle_key(key, mods) then return end
      keys = keys + 1
      background:handle_key(key, mods)
    end,
    mousepressed = function(x, y, button)
      if dialog:handle_mouse(x, y, button) then return end
      background:handle_mouse(x, y, button)
    end,
  }, { false, " ", "\27[<0;2;1M", function()
    check(not background:is_checked(), "the open modal keeps the input")
    return "input", "\27[27u"
  end, function()
    check(not dialog:is_open(), "esc closes the modal")
    return "input", "\27[<0;2;1M"
  end, "x" }, 30, 10)
  check(err == nil, err)
  check(background:is_checked(), "the background is reachable again")
  check_eq(keys, 1, "keys after closing")
end

function tests.layer1_pixel_pie_is_closed_by_the_session()
  local before = support.shm_segments()
  local pie = tui.pie({ backend = "pixel", slices = { { "a", 1 }, { "b", 2 } } })
  local dialog = tui.modal({ open = true })
  local _, err, term = support.run({
    caps = { kgp = true, truecolor = true, blitter = "kgp" },
    draw = function(g) g.modal(dialog, function(_, area) g.draw(pie, area) end) end,
  }, { false, false, function(term)
    term.cols, term.rows = 24, 9
    return nil
  end, false }, 40, 12)
  check(err == nil, err)
  check_eq(pie:active_backend(), "pixel", "backend")
  check(term:output():find("\27_G", 1, true), "the image is sent")
  check(pie._raster == nil and pie._session == nil, "the session closes the pie")
  check_eq(support.shm_segments(), before, "leaked shared memory")
end

function tests.layer1_constructor_errors_point_at_the_caller()
  for _, name in ipairs({ "checkbox", "big_text", "scrollbar", "scroll_area", "tree", "menu",
    "modal", "pie" }) do
    local new = tui[name]
    check_error("test_modal.lua:", function() local _ = new({ bogus = 1 }) end)
    check_error("tui." .. name .. ": unknown option: bogus", new, { bogus = 1 })
  end
end

-- A placement dropped by a nested widget must not hide later ones from the outer clip.
function tests.nested_drops_keep_the_image_clip()
  local manager = { curr_placements = {}, curr_index = {}, placement_pool = {},
    placement_pool_count = 0 }
  local function place(id, x, y, cols, rows)
    local list = manager.curr_placements
    list[#list + 1] = { image_id = id, placement_id = 1, x = x, y = y, cols = cols, rows = rows }
    manager.curr_index[id] = { list[#list] }
  end
  local frame = Frame.new({ buffer = Buffer.new(40, 12), image_manager = manager })
  local clip = Scratch.new()
  place(1, 12, 4, 2, 2)
  place(2, 30, 1, 2, 2)
  check(clip:begin_clip(frame, 10, 3, 10, 6), "clip")
  Scratch.drop_images(manager, 1, 12, 4, 3, 3)
  place(3, 18, 4, 10, 2)
  place(4, 11, 4, 2, 2)
  clip:finish()
  check_eq(#manager.curr_placements, 2, "placements")
  check_eq(manager.curr_placements[1].image_id, 2, "drawn before the clip")
  check_eq(manager.curr_placements[2].image_id, 4, "inside the clip")
end

support.run_tests("tests/test_modal.lua", tests)
