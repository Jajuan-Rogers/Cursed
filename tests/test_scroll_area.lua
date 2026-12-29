local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Scrollbar = require("cursed.widgets.scrollbar")
local ScrollArea = require("cursed.widgets.scroll_area")

local function cell_text(buffer, x, y)
  local c = buffer:get_cell(x, y)
  if not c then return "" end
  return ffi.string(c.ch, c.ch_len)
end

-- Draws cell (x, y) as "A".."Z" cycling diagonally, so scrolling is visible.
local function grid_child(frame, r)
  local b = frame.buffer
  for y = 1, r.height do
    for x = 1, r.width do
      b:set_cell(x, y, string.char(65 + ((x - 1 + y - 1) % 26)), 0, 0, 0, 1)
    end
  end
end

local function frame20x5()
  return Frame.new({ buffer = Buffer.new(20, 5) })
end

local tests = {}

function tests.scrollbar_thumb()
  local frame = Frame.new({ buffer = Buffer.new(10, 10) })
  local rect = { x = 1, y = 1, width = 1, height = 10 }
  local bar = Scrollbar.new({ content_size = 100, viewport_size = 10 })

  check_eq(bar:max_offset(), 90, "max offset")

  bar:render(frame, rect)
  check_eq(cell_text(frame.buffer, 1, 1), "█", "thumb at 0")
  check_eq(cell_text(frame.buffer, 1, 2), "│", "track at 0")
  check_eq(cell_text(frame.buffer, 1, 10), "│", "track bottom at 0")

  bar:set_offset(90)
  bar:render(frame, rect)
  check_eq(cell_text(frame.buffer, 1, 10), "█", "thumb at end")
  check_eq(cell_text(frame.buffer, 1, 9), "│", "track above end")

  bar:set_offset(45)
  bar:render(frame, rect)
  check_eq(cell_text(frame.buffer, 1, 6), "█", "thumb middle")
  check_eq(cell_text(frame.buffer, 1, 1), "│", "no thumb at top")
  check_eq(cell_text(frame.buffer, 1, 10), "│", "no thumb at bottom")

  -- minimum thumb size and full track when content <= viewport.
  local bar2 = Scrollbar.new({ content_size = 1000, viewport_size = 10 })
  bar2:render(frame, rect)
  check_eq(cell_text(frame.buffer, 1, 1), "█", "minimum thumb")
  check_eq(cell_text(frame.buffer, 1, 2), "│", "minimum track")

  local bar3 = Scrollbar.new({ content_size = 5, viewport_size = 10 })
  check_eq(bar3:max_offset(), 0, "no scroll when content fits")
  bar3:render(frame, rect)
  check_eq(cell_text(frame.buffer, 1, 1), "█", "full track thumb")
  check_eq(cell_text(frame.buffer, 1, 10), "█", "full track bottom")
end

function tests.scrollbar_clamp_and_errors()
  local bar = Scrollbar.new({ content_size = 100, viewport_size = 10 })
  bar:set_offset(999)
  check_eq(bar:offset(), 90, "set_offset clamps")
  bar:scroll_to_ratio(1.5)
  check_eq(bar:offset(), 90, "ratio clamps high")
  bar:scroll_to_ratio(-1)
  check_eq(bar:offset(), 0, "ratio clamps low")
  bar:scroll_by(1000)
  check_eq(bar:offset(), 90, "scroll_by clamps high")
  bar:scroll_by(-1000)
  check_eq(bar:offset(), 0, "scroll_by clamps low")
  bar:set_metrics(20, 5)
  check_eq(bar:max_offset(), 15, "set_metrics")
  check_eq(bar:offset(), 0, "offset survives set_metrics")

  check_error("unknown option", function() Scrollbar.new({ foo = 1 }) end)
  check_error("finite", function() Scrollbar.new({ content_size = 0 / 0 }) end)
  check_error("finite", function() Scrollbar.new({ viewport_size = 1 / 0 }) end)
  check_error("orientation", function() Scrollbar.new({ orientation = "diagonal" }) end)
  check_error("integer", function() Scrollbar.new({ content_size = 1.5 }) end)
end

function tests.scrollbar_mouse()
  local frame = Frame.new({ buffer = Buffer.new(10, 10) })
  local rect = { x = 1, y = 1, width = 1, height = 10 }
  local bar = Scrollbar.new({ content_size = 30, viewport_size = 10 })

  -- page down on the track below the thumb.
  bar:render(frame, rect)
  check_eq(bar:handle_mouse(1, 8, "left"), true, "track press consumed")
  check_eq(bar:offset(), 10, "page down")

  -- page up on the track above the thumb.
  bar:set_offset(20)
  bar:render(frame, rect)
  check_eq(bar:handle_mouse(1, 2, "left"), true, "track above consumed")
  check_eq(bar:offset(), 10, "page up")

  -- drag from the thumb to the end.
  bar:set_offset(0)
  bar:render(frame, rect)
  check(bar:handle_mouse(1, 2, "left") == true, "thumb press consumed")
  check(bar:is_dragging(), "dragging started")
  check(bar:handle_drag(1, 10), "drag consumed")
  check_eq(bar:offset(), 20, "drag to end")
  check(bar:handle_release(), "release reports active")
  check(not bar:is_dragging(), "drag ended")
  check(not bar:handle_release(), "second release reports inactive")

  -- right button is not consumed.
  check(bar:handle_mouse(1, 2, "right") == false, "right button ignored")
end

function tests.scrollbar_arrows()
  local frame = Frame.new({ buffer = Buffer.new(10, 10) })
  local rect = { x = 1, y = 1, width = 1, height = 6 }
  local bar = Scrollbar.new({ content_size = 30, viewport_size = 10, show_arrows = true })
  bar:render(frame, rect)
  check_eq(cell_text(frame.buffer, 1, 1), "▲", "up arrow")
  check_eq(cell_text(frame.buffer, 1, 6), "▼", "down arrow")
  check_eq(bar:handle_mouse(1, 1, "left"), true, "up arrow consumed")
  check_eq(bar:offset(), 0, "up arrow clamped")
  check(bar:handle_mouse(1, 6, "left"), true, "down arrow consumed")
  check_eq(bar:offset(), 1, "down arrow scrolls one")
end

function tests.scroll_area_scrolling()
  local frame = frame20x5()
  local rect = { x = 1, y = 1, width = 10, height = 5 }
  local area = ScrollArea.new({
    content_width = 30, content_height = 20,
    show_v_bar = "never", show_h_bar = "never",
  })
  area:render(frame, rect)

  local w, h = area:viewport()
  check_eq(w, 10, "viewport width")
  check_eq(h, 5, "viewport height")
  local mx, my = area:max_offset()
  check_eq(mx, 20, "max offset x")
  check_eq(my, 15, "max offset y")

  check(area:handle_key("down"), "down consumed")
  local ox, oy = area:offset()
  check_eq(ox, 0, "down x")
  check_eq(oy, 1, "down y")
  check(area:handle_key("up"), "up consumed")
  check(area:handle_key("pagedown"), "pagedown consumed")
  oy = select(2, area:offset())
  check_eq(oy, 4, "pagedown offset")
  check(area:handle_key("pageup"), "pageup consumed")
  check(area:handle_key("end"), "end consumed")
  oy = select(2, area:offset())
  check_eq(oy, 15, "end offset")
  check(not area:handle_key("down"), "down at end not consumed")
  check(area:handle_key("home"), "home consumed")
  oy = select(2, area:offset())
  check_eq(oy, 0, "home offset")
  check(not area:handle_key("down", { ctrl = true }), "ctrl ignored")
  check(not area:handle_key("f5"), "unknown key ignored")
end

function tests.scroll_area_wheel()
  local frame = frame20x5()
  local rect = { x = 1, y = 1, width = 10, height = 5 }
  local area = ScrollArea.new({
    content_width = 30, content_height = 20, wheel_step = 3,
    show_v_bar = "never", show_h_bar = "never",
  })
  area:render(frame, rect)

  check(not area:handle_wheel(0, 1), "wheel up at top not consumed")
  check(area:handle_wheel(0, -1), "wheel down consumed")
  local _, oy = area:offset()
  check_eq(oy, 3, "wheel down offset")
  check(area:handle_wheel(1, 0), "wheel right consumed")
  local ox = area:offset()
  check_eq(ox, 3, "wheel right offset")
end

function tests.scroll_area_visible_content()
  local frame = frame20x5()
  local rect = { x = 1, y = 1, width = 10, height = 5 }
  local area = ScrollArea.new({
    content_width = 30, content_height = 10,
    show_v_bar = "never", show_h_bar = "never",
  })

  area:render(frame, rect, grid_child)
  check_eq(cell_text(frame.buffer, 1, 1), "A", "top-left at 0,0")

  area:scroll_to(5, 2)
  area:render(frame, rect, grid_child)
  check_eq(cell_text(frame.buffer, 1, 1), "H", "scrolled cell")
  check_eq(cell_text(frame.buffer, 2, 1), "I", "scrolled neighbour")

  area:scroll_to(0, 5)
  area:render(frame, rect, grid_child)
  check_eq(cell_text(frame.buffer, 1, 1), "F", "vertical scroll")
end

function tests.scroll_area_clipping()
  local frame = frame20x5()
  frame.buffer:fill(1, 1, 20, 5, 0, 0, 0, "#")
  local area = ScrollArea.new({
    content_width = 20, content_height = 20,
    show_v_bar = "never", show_h_bar = "never",
  })
  local child = function(f, r)
    f.buffer:fill(1, 1, r.width, r.height, 0, 0, 0, "X")
    f.buffer:set_cell(0, 0, "X", 0, 0, 0, 1)
    f.buffer:set_cell(100, 100, "X", 0, 0, 0, 1)
  end
  area:render(frame, { x = 5, y = 2, width = 6, height = 3 }, child)

  check_eq(cell_text(frame.buffer, 5, 2), "X", "inside viewport")
  check_eq(cell_text(frame.buffer, 10, 4), "X", "inside viewport corner")
  check_eq(cell_text(frame.buffer, 4, 2), "#", "left of rect unchanged")
  check_eq(cell_text(frame.buffer, 11, 2), "#", "right of rect unchanged")
  check_eq(cell_text(frame.buffer, 5, 1), "#", "above rect unchanged")
  check_eq(cell_text(frame.buffer, 5, 5), "#", "below rect unchanged")
  check_eq(cell_text(frame.buffer, 1, 1), "#", "far corner unchanged")
end

function tests.scroll_area_wide_glyphs()
  local frame = frame20x5()
  local area = ScrollArea.new({
    content_width = 5, content_height = 1,
    show_v_bar = "never", show_h_bar = "never",
  })
  local child = function(f, r)
    f.buffer:set_string(1, 1, "中A中", 0, 0, 0, 5)
  end

  area:scroll_to(1, 0)
  area:render(frame, { x = 1, y = 1, width = 3, height = 1 }, child)
  check_eq(cell_text(frame.buffer, 1, 1), " ", "left cut half blanked")
  check_eq(cell_text(frame.buffer, 2, 1), "A", "middle intact")
  check_eq(cell_text(frame.buffer, 3, 1), " ", "right cut half blanked")
end

function tests.scroll_area_child_error()
  local frame = frame20x5()
  local area = ScrollArea.new({})
  local original = frame.buffer
  local bad = function() error("boom") end
  check_error("boom", function()
    area:render(frame, { x = 1, y = 1, width = 10, height = 3 }, bad)
  end)
  check(frame.buffer == original, "frame.buffer restored after error")
end

function tests.scroll_area_nested()
  local frame = frame20x5()
  local outer = ScrollArea.new({
    content_width = 20, content_height = 10,
    show_v_bar = "never", show_h_bar = "never",
  })
  local inner = ScrollArea.new({
    content_width = 40, content_height = 20,
    show_v_bar = "never", show_h_bar = "never",
  })
  local nested = function(f, r)
    inner:render(f, r, grid_child)
  end
  outer:render(frame, { x = 1, y = 1, width = 10, height = 5 }, nested)
  check_eq(frame.buffer.width, 20, "frame restored after nesting")
  check_eq(cell_text(frame.buffer, 1, 1), "A", "nested content visible")
end

function tests.scroll_area_resize_clamp()
  local frame = frame20x5()
  local rect = { x = 1, y = 1, width = 10, height = 5 }
  local area = ScrollArea.new({
    content_width = 50, content_height = 50,
    show_v_bar = "never", show_h_bar = "never",
  })

  area:scroll_to(40, 40)
  area:render(frame, rect)
  local ox, oy = area:offset()
  check_eq(ox, 40, "pre-shrink x")
  check_eq(oy, 40, "pre-shrink y")

  area:set_content_size(20, 20)
  area:render(frame, rect)
  ox, oy = area:offset()
  check_eq(ox, 10, "shrunk x clamped")
  check_eq(oy, 15, "shrunk y clamped")

  area:set_content_size(50, 50)
  area:scroll_to(30, 30)
  area:render(frame, { x = 1, y = 1, width = 5, height = 3 })
  ox, oy = area:offset()
  check_eq(ox, 30, "resize keeps x")
  check_eq(oy, 30, "resize keeps y")
end

function tests.scroll_area_offsets_survive_first_render()
  local frame = frame20x5()
  local area = ScrollArea.new({
    content_width = 30, content_height = 10,
    show_v_bar = "never", show_h_bar = "never",
  })
  area:scroll_to(7, 3)
  area:render(frame, { x = 1, y = 1, width = 10, height = 5 }, grid_child)
  check_eq(cell_text(frame.buffer, 1, 1), "K", "pre-set offset applied")
end

function tests.scroll_area_edges()
  local frame = Frame.new({ buffer = Buffer.new(4, 3) })
  local area = ScrollArea.new({})

  area:render(frame, { x = 1, y = 1, width = 0, height = 0 })
  local w, h = area:viewport()
  check_eq(w, 0, "0x0 width")
  check_eq(h, 0, "0x0 height")

  area:render(frame, { x = 1, y = 1, width = 1, height = 1 })
  w, h = area:viewport()
  check_eq(w, 1, "1x1 width")
  check_eq(h, 1, "1x1 height")

  area:render(frame, { x = 1, y = 1, width = 4, height = 3 })
  w, h = area:viewport()
  check_eq(w, 4, "4x3 width")
  check_eq(h, 3, "4x3 height")

  area:render(frame, { x = 10, y = 10, width = 5, height = 5 })
  w, h = area:viewport()
  check_eq(w, 0, "off-buffer width")
  check_eq(h, 0, "off-buffer height")

  -- partly off-buffer: writes stay inside the visible region.
  frame.buffer:fill(1, 1, 4, 3, 0, 0, 0, "#")
  local child = function(f, r)
    f.buffer:fill(1, 1, r.width, r.height, 0, 0, 0, "X")
  end
  area:render(frame, { x = 3, y = 1, width = 4, height = 3 }, child)
  check_eq(cell_text(frame.buffer, 3, 1), "X", "partial visible")
  check_eq(cell_text(frame.buffer, 4, 3), "X", "partial corner")
  check_eq(cell_text(frame.buffer, 1, 1), "#", "partial off unchanged")
  check_eq(cell_text(frame.buffer, 2, 3), "#", "partial off unchanged 2")
end

function tests.scroll_area_to_content()
  local frame = frame20x5()
  local area = ScrollArea.new({
    content_width = 30, content_height = 20,
    show_v_bar = "never", show_h_bar = "never",
  })
  area:render(frame, { x = 2, y = 1, width = 10, height = 5 })
  area:scroll_to(5, 2)
  area:render(frame, { x = 2, y = 1, width = 10, height = 5 })

  local cx, cy = area:to_content(2, 1)
  check_eq(cx, 6, "to_content x")
  check_eq(cy, 3, "to_content y")
  check(area:to_content(1, 1) == nil, "left of viewport nil")
  check(area:to_content(12, 1) == nil, "right of viewport nil")
end

function tests.scroll_area_ensure_visible()
  local frame = frame20x5()
  local area = ScrollArea.new({
    content_width = 30, content_height = 20,
    show_v_bar = "never", show_h_bar = "never",
  })
  area:render(frame, { x = 1, y = 1, width = 10, height = 5 })
  area:ensure_visible(25, 18, 2, 2)
  local ox, oy = area:offset()
  check_eq(ox, 16, "ensure_visible x")
  check_eq(oy, 14, "ensure_visible y")
end

function tests.scroll_area_block()
  local Block = require("cursed.widgets.block")
  local frame = frame20x5()
  local block = Block.new({ borders = "all" })
  local area = ScrollArea.new({
    content_width = 8, content_height = 3,
    show_v_bar = "never", show_h_bar = "never",
  }, block)
  area:render(frame, { x = 1, y = 1, width = 10, height = 5 }, grid_child)

  check_eq(cell_text(frame.buffer, 1, 1), "┌", "top-left border")
  check_eq(cell_text(frame.buffer, 10, 1), "┐", "top-right border")
  check_eq(cell_text(frame.buffer, 1, 5), "└", "bottom-left border")
  check_eq(cell_text(frame.buffer, 10, 5), "┘", "bottom-right border")
  check_eq(cell_text(frame.buffer, 1, 2), "│", "left border")
  check_eq(cell_text(frame.buffer, 2, 2), "A", "content inside border")
end

function tests.scroll_area_capped_content()
  local frame = frame20x5()
  local area = ScrollArea.new({ content_height = 2 ^ 31 }):scroll_to(0, 2 ^ 31)
  area:render(frame, { x = 1, y = 1, width = 20, height = 5 }, function(f, r)
    check(r.width * r.height <= 4194304, "content stays below the cell cap")
    f.buffer:set_cell(1, r.height, "Z", 0, 0, 0, 1)
  end)
  check_eq(cell_text(frame.buffer, 1, 5), "Z", "the last row is reachable")
end

function tests.scroll_area_errors()
  check_error("unknown option", function() ScrollArea.new({ wat = 1 }) end)
  check_error("finite", function() ScrollArea.new({ content_width = 0 / 0 }) end)
  check_error("cell cap", function()
    ScrollArea.new({ content_width = 100000, content_height = 100000 })
  end)
  check_error("wheel_step", function() ScrollArea.new({ wheel_step = 0 }) end)
  check_error("wheel_step", function() ScrollArea.new({ wheel_step = 1.5 }) end)
  check_error("show_v_bar", function() ScrollArea.new({ show_v_bar = "sometimes" }) end)
end

function tests.zero_allocation()
  local frame = frame20x5()
  local area = ScrollArea.new({ content_width = 30, content_height = 20 })
  local rect = { x = 1, y = 1, width = 20, height = 5 }
  local child = function(f, r)
    f.buffer:fill(1, 1, r.width, r.height, 0, 0, 0, ".")
  end
  -- Both times the same loop: another one would be compiled while it is measured, and
  -- its traces count as memory.
  local function render(count)
    for _ = 1, count do area:render(frame, rect, child) end
  end
  render(200)
  collectgarbage()
  collectgarbage()
  local before = collectgarbage("count")
  collectgarbage("stop")
  render(200)
  collectgarbage("restart")
  local after = collectgarbage("count")
  check(after - before < 32, "allocation delta " .. (after - before) .. " KB")
end

support.run_tests("tests/test_scroll_area.lua", tests)
