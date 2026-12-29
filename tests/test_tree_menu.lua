local ffi = require("ffi")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Tree = require("cursed.widgets.tree")
local Menu = require("cursed.widgets.menu")
local Block = require("cursed.widgets.block")

local tests = {}

local REVERSE = 0x20
local DIM = 0x02

local function frame_of(w, h)
  local buffer = Buffer.new(w, h)
  return Frame.new({ buffer = buffer }), buffer
end

local function rect(x, y, w, h)
  return { x = x, y = y, width = w, height = h }
end

local function glyph(buffer, x, y)
  local cell = buffer:get_cell(x, y)
  if cell == nil or cell.ch_len == 0 then return "" end
  return ffi.string(cell.ch, cell.ch_len)
end

local function cells(buffer, x, y, n)
  local parts = {}
  for i = 0, n - 1 do
    parts[#parts + 1] = glyph(buffer, x + i, y)
  end
  return table.concat(parts)
end

local function attrs_at(buffer, x, y)
  local cell = buffer:get_cell(x, y)
  if cell == nil then return -1 end
  return cell.attrs
end

local function fill_x(buffer)
  buffer:fill(1, 1, buffer.width, buffer.height, 0, 0, 0, "X")
end

local function assert_outside(buffer, x, y, w, h)
  for row = 1, buffer.height do
    for col = 1, buffer.width do
      local inside = w > 0 and h > 0 and col >= x and col < x + w
        and row >= y and row < y + h
      if not inside then
        check_eq(glyph(buffer, col, row), "X", "outside " .. col .. "," .. row)
      end
    end
  end
end

local function assert_clean(buffer)
  for y = 1, buffer.height do
    for x = 1, buffer.width do
      local cell = buffer:get_cell(x, y)
      if cell ~= nil and cell.ch_len > 0 then
        local text = ffi.string(cell.ch, cell.ch_len)
        for i = 1, #text do
          local byte = text:byte(i)
          check(byte >= 0x20 and byte ~= 0x7F, "control in cell")
        end
      end
    end
  end
end

local function chain(depth)
  local node = { label = "leaf" }
  for i = 2, depth do
    node = { label = "n", expanded = true, children = { node } }
  end
  return node
end

function tests.tree_guides_and_selection()
  local frame, buffer = frame_of(40, 12)
  local tree = Tree.new({
    nodes = {
      { label = "src", expanded = true, children = {
        { label = "a.lua", expanded = true, children = { "main", "util" } },
        "b.lua",
      } },
      "README",
    },
    show_guides = true,
    indent = 2,
  })
  tree:render(frame, rect(1, 1, 40, 12))
  check_eq(cells(buffer, 1, 1, 5), "▾ src", "root")
  check_eq(cells(buffer, 1, 2, 9), "├─▾ a.lua", "branch")
  check_eq(cells(buffer, 1, 3, 10), "│ ├─  main", "nested")
  check_eq(cells(buffer, 1, 4, 10), "│ └─  util", "last nested")
  check_eq(cells(buffer, 1, 5, 9), "└─  b.lua", "last child")
  check_eq(cells(buffer, 1, 6, 8), "  README", "root leaf")
  check_eq(attrs_at(buffer, 1, 1), REVERSE, "selected row")
  check_eq(attrs_at(buffer, 6, 1), REVERSE, "selected fills the row")
  check_eq(attrs_at(buffer, 1, 2), DIM, "guide dim")
  local label, user, index = tree:selected()
  check_eq(label, "src", "selected label")
  check_eq(index, 1, "selected index")
  check(type(user) == "table", "selected node")
  tree:set_show_guides(false)
  buffer:clear()
  tree:render(frame, rect(1, 1, 40, 12))
  check_eq(cells(buffer, 1, 2, 9), "  ▾ a.lua", "guides off")
  check(tree:set_indent(4) == tree, "setter")
end

function tests.tree_keys_mouse_wheel()
  local frame, buffer = frame_of(30, 8)
  local root = { label = "root", expanded = true, children = {
    { label = "mid", expanded = true, children = { "leaf" } },
  } }
  local tree = Tree.new({ nodes = { root, "tail" } })
  tree:render(frame, rect(1, 1, 20, 6))
  check_eq(tree:row_count(), 4, "expanded count")
  tree:handle_key("down")
  tree:handle_key("down")
  check_eq(tree:selected(), "leaf", "down")
  tree:handle_key("left")
  check_eq(tree:selected(), "mid", "left to parent")
  check_eq(tree:row_count(), 4, "moving to the parent collapses nothing")
  tree:handle_key("left")
  check_eq(tree:selected(), "mid", "left keeps the collapsed node")
  check_eq(tree:row_count(), 3, "left collapsed")
  tree:handle_key("left")
  check_eq(tree:selected(), "root", "left again")
  tree:handle_key("right")
  check_eq(tree:selected(), "mid", "right to child")
  tree:handle_key("right")
  check_eq(tree:row_count(), 4, "right expanded")
  tree:handle_key("home")
  check_eq(select(3, tree:selected()), 1, "home")
  tree:handle_key("end")
  check_eq(tree:selected(), "tail", "end")
  local before = select(3, tree:selected())
  check(not tree:handle_key("down", { ctrl = true }), "ctrl ignored")
  check(not tree:handle_key("down", { alt = true }), "alt ignored")
  check(not tree:handle_key("up", { super = true }), "super ignored")
  check_eq(select(3, tree:selected()), before, "mods did not move")
  tree:select(1)
  tree:handle_key(" ")
  check_eq(tree:row_count(), 2, "space collapsed")
  tree:handle_key("enter")
  check(tree:row_count() > 2, "enter expanded")
  tree:collapse_all()
  check_eq(tree:selected(), "root", "collapse_all ancestor")
  check_eq(tree:row_count(), 2, "roots only")
  tree:expand_all()
  check(tree:row_count() >= 4, "expand_all")

  tree:select(1)
  tree:render(frame, rect(1, 1, 20, 6))
  check(tree:handle_mouse(1, 1, 1), "arrow click")
  check_eq(tree:row_count(), 2, "arrow collapsed")
  check(tree:handle_mouse(4, 1, 1), "selected row toggles")
  check(tree:row_count() > 2, "selected click expanded")
  local count = tree:row_count()
  check(tree:handle_mouse(5, 2, 1), "other row")
  check_eq(tree:row_count(), count, "non-arrow click does not toggle")
  check_eq(tree:selected(), "mid", "click selected child")
  check(not tree:handle_mouse(3, 8, 1), "miss")
  tree:render(frame, rect(1, 1, 0, 4))
  check(not tree:handle_mouse(1, 1, 1), "empty rect clears hits")

  local nodes = {}
  for i = 1, 20 do nodes[i] = string.format("i%02d", i) end
  local wide = Tree.new(nodes)
  wide:render(frame, rect(1, 1, 20, 6))
  wide:select(1)
  wide:handle_key("pagedown")
  check_eq(select(3, wide:selected()), 6, "page")
  wide:handle_key("pageup")
  check_eq(select(3, wide:selected()), 1, "pageup")
  wide:render(frame, rect(1, 1, 20, 5))
  wide:select(10)
  wide:render(frame, rect(1, 1, 20, 5))
  check(wide:handle_wheel(0, 1), "wheel")
  buffer:clear()
  wide:render(frame, rect(1, 1, 20, 5))
  check_eq(wide:selected(), "i10", "wheel keeps selection")
  check_eq(select(3, wide:selected()), 10, "wheel index")
  check_eq(cells(buffer, 1, 1, 5), "  i03", "wheel scrolled")
end

function tests.tree_edges_cycles_and_payloads()
  local frame, buffer = frame_of(40, 12)
  local node = { label = "a", data = 7 }
  local tree = Tree.new({ "a", { label = "b", children = { "c" } } })
  check_eq(tree:row_count(), 2, "shorthand")
  tree = Tree.new({
    nodes = { node },
    title = "T",
    border = "all",
    border_style = { attrs = "bold" },
  })
  check(node.expanded == nil, "user table untouched")
  local label, user, index = tree:selected()
  check_eq(label, "a", "label")
  check(user == node, "original node")
  check_eq(index, 1, "index")
  check_eq(user.data, 7, "data")
  tree:render(frame, rect(1, 1, 10, 3))
  check_eq(glyph(buffer, 1, 1), " ", "title ignored")

  local kept = Tree.new({ nodes = { "a", "b" } })
  local cyclic = { label = "c" }
  cyclic.children = { cyclic }
  check_error("cyclic nodes", function() kept:set_nodes({ cyclic }) end)
  check_eq(kept:row_count(), 2, "failed set_nodes")
  check_eq(kept:selected(), "a", "still usable")
  kept:handle_key("down")
  check_eq(kept:selected(), "b", "keys after failed set")
  check_error("nested too deeply", function()
    Tree.new({ nodes = { chain(65) } })
  end)
  local deep = Tree.new({ nodes = { chain(64) } })
  check_eq(deep:row_count(), 64, "depth 64")
  deep:select(64)
  deep:render(frame, rect(1, 1, 40, 12))

  local shared = { label = "s" }
  local both = Tree.new({ nodes = {
    { label = "a", expanded = true, children = { shared } },
    { label = "b", expanded = true, children = { shared } },
  } })
  check_eq(both:row_count(), 4, "shared subtable")

  local many = {}
  for i = 1, 5000 do many[i] = "n" end
  local big = Tree.new({ nodes = many })
  check_eq(big:row_count(), 5000, "5000 nodes")
  big:render(frame, rect(1, 1, 40, 12))
  big:select(5000)
  big:render(frame, rect(1, 1, 8, 3))

  check_error("unknown option", function() Tree.new({ foo = 1 }) end)
  check_error("unknown option", function()
    Tree.new({ nodes = { { label = "a", nope = 1 } } })
  end)
  check_error("finite", function() Tree.new({ indent = 0 / 0 }) end)
  check_error("integer", function() Tree.new({ indent = 1.5 }) end)
  check_error("from 1 to 8", function() Tree.new({ indent = 9 }) end)
  check_error("boolean", function() Tree.new({ show_guides = "yes" }) end)
  check_error("finite", function() tree:select(0 / 0) end)
  check(Tree.new({}) :selected() == nil, "empty")

  local boxed = Tree.new({ nodes = { "a", "b" } }, Block.new({ borders = "all" }))
  buffer:clear()
  boxed:render(frame, rect(1, 1, 10, 6))
  check_eq(glyph(buffer, 1, 1), "┌", "block")
  check_eq(cells(buffer, 2, 2, 3), "  a", "inner")

  fill_x(buffer)
  tree:render(frame, rect(100, 100, 5, 5))
  assert_outside(buffer, 1, 1, 0, 0)
  tree:render(frame, rect(-4, 1, 6, 3))
  tree:render(frame, rect(1, 1, 1, 1))
  tree:render(frame, rect(1, 1, 4, 3))
  tree:render(frame, rect(0 / 0, 1, 10, 5))
  local tiny = frame_of(0, 0)
  tree:render(tiny, rect(1, 1, 10, 5))
  local one = frame_of(1, 1)
  tree:render(one, rect(1, 1, 1, 1))
  local four = frame_of(4, 3)
  tree:render(four, rect(1, 1, 4, 3))

  buffer:clear()
  local wide = Tree.new({})
  local items = {}
  for i = 1, 20 do items[i] = "r" .. i end
  wide:set_nodes(items)
  wide:render(frame, rect(1, 1, 30, 10))
  wide:select(15)
  buffer:resize(10, 4)
  wide:render(frame, rect(1, 1, 10, 4))
  check_eq(select(3, wide:selected()), 15, "resize keeps selection")

  local payloads = {}
  for i = 1, #support.PAYLOADS do payloads[i] = support.PAYLOADS[i] end
  local dirty = Tree.new({ nodes = payloads })
  buffer:resize(40, 12)
  dirty:render(frame, rect(1, 1, 40, 12))
  assert_clean(buffer)
end

function tests.menu_keys_actions_and_skip()
  local seen = nil
  local open_during = nil
  local item = {
    label = "Go",
    data = 42,
    action = function(data)
      open_during = false
      seen = data
    end,
  }
  local frame = frame_of(40, 12)
  local menu = Menu.new({ mode = "popup", border = false, items = { item } })
  check(not menu:handle_key("enter"), "closed ignores keys")
  check(not menu:handle_mouse(2, 2, 1), "hit before render")
  menu:open(2, 2)
  check(menu:is_open(), "open")
  check_eq(menu:depth(), 1, "depth")
  menu:render(frame, rect(1, 1, 40, 12))
  local consumed, got = menu:handle_key("enter")
  check(consumed, "enter consumed")
  check(got == item, "returned item")
  check_eq(seen, 42, "action data")
  check(open_during == false, "closed before action")
  check(not menu:is_open(), "closed after activate")

  local skip = Menu.new({
    mode = "popup",
    border = false,
    items = {
      { label = "a", disabled = true },
      "-",
      "b",
      { label = "c", disabled = true },
      { separator = true },
      "d",
    },
  })
  skip:open(1, 1)
  local space_hit, space_got = skip:handle_key(" ")
  check(space_hit and space_got == nil, "space does not activate")
  check(skip:is_open(), "space stays open")
  skip:open(1, 1)
  local _, first = skip:handle_key("enter")
  check_eq(first, "b", "opens on first enabled")
  skip:open(1, 1)
  skip:handle_key("down")
  local _, wrapped = skip:handle_key("enter")
  check_eq(wrapped, "d", "down skips disabled")
  skip:open(1, 1)
  skip:handle_key("up")
  local _, up = skip:handle_key("enter")
  check_eq(up, "d", "up wraps")
  skip:open(1, 1)
  skip:handle_key("end")
  check_eq(select(2, skip:handle_key("enter")), "d", "end")
  skip:open(1, 1)
  skip:handle_key("home")
  check_eq(select(2, skip:handle_key("enter")), "b", "home")

  local dead = Menu.new({
    mode = "popup",
    items = { { label = "a", disabled = true }, "-", { label = "b", disabled = true } },
  })
  dead:open(1, 1)
  dead:render(frame, rect(1, 1, 40, 12))
  local used, none = dead:handle_key("down")
  check(used, "disabled key consumed")
  check(none == nil, "no item")
  used, none = dead:handle_key("enter")
  check(used and none == nil, "enter no-op")
  check(dead:is_open(), "stays open")

  local nested = Menu.new({
    mode = "popup",
    border = false,
    items = {
      { label = "File", items = {
        { label = "Recent", items = { "a.txt" } },
        "New",
      } },
    },
  })
  nested:open(1, 1)
  nested:handle_key("right")
  check_eq(nested:depth(), 2, "right opens")
  nested:handle_key("right")
  check_eq(nested:depth(), 3, "nested right")
  nested:handle_key("left")
  check_eq(nested:depth(), 2, "left closes one")
  nested:handle_key("esc")
  check_eq(nested:depth(), 1, "esc one level")
  nested:handle_key("esc")
  check(not nested:is_open(), "last esc")
  check(not nested:handle_key("down"), "ignored when closed")
  nested:open(1, 1)
  nested:handle_key(" ")
  check_eq(nested:depth(), 2, "space opens")
  local space_used, space_item = nested:handle_key("space")
  check(space_used and space_item == nil, "space does not activate")
  check(nested:is_open(), "still open")
end

function tests.menu_mouse_hover_flip_and_bar()
  local frame, buffer = frame_of(40, 12)
  local menu = Menu.new({
    mode = "popup",
    border = false,
    items = { { label = "No", disabled = true }, "Yes" },
  })
  menu:open(1, 1)
  check(menu:handle_mouse(2, 1, 1), "an open menu consumes clicks before its first render")
  check(menu:is_open(), "still open")
  menu:render(frame, rect(1, 1, 40, 12))
  check_eq(attrs_at(buffer, 2, 1), DIM, "disabled dim")
  check_eq(attrs_at(buffer, 2, 2), REVERSE, "selected reverse")
  local hit = menu:handle_mouse(2, 1, 1)
  check(hit, "disabled click consumed")
  check(menu:is_open(), "disabled does nothing")
  local _, yes = menu:handle_mouse(2, 2, 1)
  check_eq(yes, "Yes", "click activates")

  local sep = Menu.new({ mode = "popup", border = false, items = { "A", "-", "B" } })
  sep:open(1, 1)
  sep:render(frame, rect(1, 1, 40, 12))
  check_eq(cells(buffer, 1, 2, 5), "─────", "separator")
  check(sep:handle_mouse(1, 2, 1), "separator click")
  check(sep:is_open(), "separator no-op")

  local boxed = Menu.new({ mode = "popup", items = { "Hi" } })
  boxed:open(1, 1)
  buffer:clear()
  boxed:render(frame, rect(1, 1, 40, 12))
  check_eq(glyph(buffer, 1, 1), "┌", "plain border")
  check(boxed:handle_mouse(1, 1, 1), "border click")
  check(boxed:is_open(), "border no-op")
  local _, hi = boxed:handle_key("enter")
  check_eq(hi, "Hi", "enter leaf")

  local cut = Menu.new({
    mode = "popup",
    items = {
      { label = "Save", shortcut = "S" },
      { label = "Quit", shortcut = "Q" },
    },
  })
  cut:open(1, 1)
  buffer:clear()
  cut:render(frame, rect(1, 1, 40, 12))
  check_eq(glyph(buffer, 9, 3), "Q", "shortcut column")
  check_eq(attrs_at(buffer, 9, 3), DIM, "shortcut dim")

  local sub = Menu.new({
    mode = "popup",
    items = { { label = "File", items = { "New" } } },
  })
  sub:open(1, 1)
  buffer:clear()
  sub:render(frame, rect(1, 1, 40, 12))
  check_eq(glyph(buffer, 10, 2), "▸", "submenu arrow")

  local round = Menu.new({ mode = "popup", border = "rounded", items = { "Z" } })
  round:open(1, 1)
  buffer:clear()
  round:render(frame, rect(1, 1, 20, 8))
  check_eq(glyph(buffer, 1, 1), "╭", "rounded")

  fill_x(buffer)
  local edge = Menu.new({ mode = "context", items = { "Hello" } })
  edge:open(35, 2)
  edge:render(frame, rect(1, 1, 40, 12))
  check_eq(glyph(buffer, 24, 2), "┌", "flipped left")
  check_eq(glyph(buffer, 35, 2), "X", "unflipped cell")
  fill_x(buffer)
  edge:open(2, 11)
  edge:render(frame, rect(1, 1, 40, 12))
  check_eq(glyph(buffer, 2, 8), "┌", "flipped above")
  check_eq(glyph(buffer, 2, 11), "X", "below anchor unchanged")
  fill_x(buffer)
  edge:open(35, 11)
  edge:render(frame, rect(1, 1, 40, 12))
  check_eq(glyph(buffer, 24, 8), "┌", "corner flip")
  check_eq(glyph(buffer, 35, 11), "X", "corner anchor unchanged")

  local wide, wide_buffer = frame_of(30, 12)
  local parent = Menu.new({
    mode = "popup",
    items = { { label = "Go", items = { "LongLabel" } } },
  })
  parent:open(18, 2)
  parent:render(wide, rect(1, 1, 30, 12))
  parent:handle_key("right")
  parent:render(wide, rect(1, 1, 30, 12))
  check_eq(glyph(wide_buffer, 3, 3), "┌", "submenu flipped left")
  check_eq(parent:depth(), 2, "submenu open")

  local host, host_buffer = frame_of(30, 15)
  fill_x(host_buffer)
  local tiny = Menu.new({
    mode = "popup",
    items = { { label = "Go", items = { "LongLabelHere" } }, "Quit" },
  })
  tiny:open(10, 6)
  tiny:render(host, rect(5, 3, 8, 6))
  tiny:handle_key("right")
  tiny:render(host, rect(5, 3, 8, 6))
  assert_outside(host_buffer, 5, 3, 8, 6)
  fill_x(host_buffer)
  tiny:render(host, rect(80, 80, 10, 10))
  assert_outside(host_buffer, 1, 1, 0, 0)
  fill_x(host_buffer)
  tiny:render(host, rect(1, 1, 0, 0))
  assert_outside(host_buffer, 1, 1, 0, 0)
  fill_x(host_buffer)
  tiny:render(host, rect(2, 2, 1, 1))
  assert_outside(host_buffer, 2, 2, 1, 1)
  fill_x(host_buffer)
  tiny:render(host, rect(2, 2, 4, 3))
  assert_outside(host_buffer, 2, 2, 4, 3)

  local quit_seen = nil
  local quit = { label = "Quit", data = 9, action = function(data) quit_seen = data end }
  local bar = Menu.new({
    mode = "menubar",
    items = {
      { label = "File", items = { "New" } },
      "-",
      { label = "Hide", disabled = true },
      quit,
    },
  })
  bar:open(1)
  check_eq(bar:depth(), 1, "file open")
  bar:handle_key("right")
  check_eq(bar:depth(), 0, "leaf has no popup")
  check(not bar:is_open(), "popup closed")
  bar:render(frame, rect(1, 1, 40, 8))
  check_eq(attrs_at(buffer, 15, 1), REVERSE, "leaf selected")
  check(attrs_at(buffer, 2, 1) ~= REVERSE, "previous label not selected")
  local bar_used, bar_item = bar:handle_key("enter")
  check(bar_used, "enter consumed")
  check(bar_item == quit, "enter activates leaf")
  check_eq(quit_seen, 9, "leaf action")

  bar:open(1)
  bar:handle_key("left")
  check_eq(bar:depth(), 0, "left wraps to leaf")
  bar:handle_key("left")
  check_eq(bar:depth(), 1, "left back to menu")
  local _, newer = bar:handle_key("enter")
  check_eq(newer, "New", "popup leaf")

  local switch = Menu.new({
    mode = "menubar",
    items = {
      { label = "File", items = { "New" } },
      { label = "Edit", items = { "Copy" } },
    },
  })
  switch:open(1)
  switch:render(frame, rect(1, 1, 40, 12))
  check(switch:handle_hover(8, 1), "hover")
  local _, copy = switch:handle_key("enter")
  check_eq(copy, "Copy", "hover switched menu")
  switch:open(1)
  switch:render(frame, rect(1, 1, 40, 12))
  check(switch:handle_mouse(2, 1, 1), "toggle closed")
  check(not switch:is_open(), "click closed popup")
  check(switch:handle_mouse(2, 1, 1), "toggle open")
  check(switch:is_open(), "click opened")
  switch:render(frame, rect(1, 1, 40, 12))
  local outside = switch:handle_mouse(40, 12, 1)
  check(outside, "outside consumed")
  check(not switch:is_open(), "outside closed")

  -- A submenu opened by hovering is not on screen before the next frame.
  local quick = Menu.new({ mode = "popup", border = false,
    items = { "One", { label = "More", items = { "Two" } } } })
  quick:open(1, 1)
  quick:render(frame, rect(1, 1, 40, 12))
  check(quick:handle_hover(2, 2), "hover opens the submenu")
  check_eq(quick:depth(), 2, "submenu depth")
  check(quick:handle_mouse(30, 2, "left") and quick:is_open(), "not dismissed yet")
  quick:render(frame, rect(1, 1, 40, 12))
  check(quick:handle_mouse(30, 2, "left") and not quick:is_open(), "dismissed")
  check_error("cannot have an action", Menu.new,
    { items = { { label = "a", action = function() end, items = { "b" } } } })

  local tall_items = {}
  for i = 1, 9 do tall_items[i] = "Item " .. i end
  local short, short_buffer = frame_of(20, 6)
  local tall = Menu.new({ items = { { label = "Tall", items = tall_items } } })
  tall:open(1):handle_key("end")
  tall:render(short, rect(1, 1, 20, 1))
  check_eq(cells(short_buffer, 1, 1, 6), " Tall ", "a tall popup leaves the bar visible")
  check_eq(cells(short_buffer, 3, 5, 6), "Item 9", "it scrolls to the selection")

  check(not switch:handle_hover(2, 1), "hovering an idle menubar does nothing")
  check(not switch:handle_key("enter"), "an idle menubar leaves the keys alone")

  -- At the bottom right a menubar popup moves left and opens above its bar.
  local low, low_buffer = frame_of(12, 6)
  fill_x(low_buffer)
  local bottom = Menu.new({ items = { "Filler", { label = "Go", items = {
    { label = "Deep", items = { "Leaf" } } } } } })
  bottom:open(2)
  bottom:render(low, rect(1, 6, 12, 1))
  check_eq(glyph(low_buffer, 12, 5), "┘", "popup ends above the bar")
  check_eq(cells(low_buffer, 1, 6, 12), " Filler  Go ", "the bar stays visible")
  bottom:handle_key("right")
  check_eq(bottom:depth(), 2, "right opens a submenu")
  bottom:handle_key("right")
  check_eq(bottom:depth(), 0, "right on a leaf moves on in the bar")

  fill_x(buffer)
  local clipped = Menu.new({
    mode = "menubar",
    items = { { label = "FileMenu", items = { "New" } } },
  })
  clipped:render(frame, rect(2, 2, 4, 3))
  assert_outside(buffer, 2, 2, 4, 1)
end

function tests.menu_limits_sanitize_edges_and_alloc()
  check_error("nested too deeply", function()
    Menu.new({ max_depth = 1, items = { { label = "a", items = { "b" } } } })
  end)
  Menu.new({ max_depth = 2, items = { { label = "a", items = { "b" } } } })
  check_error("nested too deeply", function()
    Menu.new({
      max_depth = 2,
      items = { { label = "a", items = { { label = "b", items = { "c" } } } } },
    })
  end)
  local cyclic = { label = "c" }
  cyclic.items = { cyclic }
  check_error("cyclic items", function() Menu.new({ items = { cyclic } }) end)
  local kept = Menu.new({ mode = "popup", border = false, items = { "Keep" } })
  kept:open(1, 1)
  check_error("cyclic items", function() kept:set_items({ cyclic }) end)
  check(kept:is_open(), "failed set_items")
  check_eq(select(2, kept:handle_key("enter")), "Keep", "old items")
  kept:open(1, 1)
  kept:set_items({ "Z" })
  check(not kept:is_open(), "set_items closes")
  kept:open(1, 1)
  check_eq(select(2, kept:handle_key("enter")), "Z", "new items")

  check_error("unknown option", function() Menu.new({ extra = true }) end)
  check_error("unknown option", function()
    Menu.new({ items = { { label = "a", extra = 1 } } })
  end)
  check_error("unknown mode", function() Menu.new({ mode = "nope" }) end)
  check_error("unknown border", function() Menu.new({ border = "none" }) end)
  check_error("action must be a function", function()
    Menu.new({ items = { { label = "a", action = "no" } } })
  end)
  check_error("finite", function() Menu.new({ max_depth = 0 / 0 }) end)
  check_error("from 1 to 32", function() Menu.new({ max_depth = 0 }) end)
  local nan = Menu.new({ mode = "popup", items = { "a" } })
  check_error("finite", function() nan:open(0 / 0, 1) end)
  check_error("finite", function() nan:open(1, 0 / 0) end)

  local frame, buffer = frame_of(40, 12)
  local payloads = {}
  for i = 1, #support.PAYLOADS do
    payloads[i] = { label = support.PAYLOADS[i] }
  end
  local dirty = Menu.new({ mode = "popup", border = false, items = payloads })
  dirty:open(1, 1)
  dirty:render(frame, rect(1, 1, 40, 12))
  assert_clean(buffer)

  local zero = frame_of(0, 0)
  dirty:render(zero, rect(1, 1, 4, 4))
  local one = frame_of(1, 1)
  dirty:render(one, rect(1, 1, 1, 1))
  local four = frame_of(4, 3)
  dirty:render(four, rect(1, 1, 4, 3))
  dirty:render(frame, rect(0 / 0, 0 / 0, 0 / 0, 0 / 0))
  buffer:resize(12, 6)
  dirty:open(2, 2)
  dirty:render(frame, rect(1, 1, 12, 6))
  buffer:resize(6, 3)
  dirty:render(frame, rect(1, 1, 6, 3))

  local alloc_frame = frame_of(40, 12)
  local alloc_rect = rect(1, 1, 40, 12)
  local child = { label = "c", expanded = true, children = { "leaf" } }
  local root = { label = "root", expanded = true, style = { attrs = "bold" }, children = { child } }
  for i = 1, 6 do
    child = { label = "c", expanded = true, children = { child } }
  end
  root.children[1] = child
  local tree = Tree.new({ nodes = { root }, show_guides = true })
  tree:select(4)
  local alloc_menu = Menu.new({
    mode = "menubar",
    items = {
      { label = "File", items = { { label = "Recent", items = { "a" } }, "New" } },
    },
  })
  alloc_menu:open(1)
  alloc_menu:handle_key("enter")
  local function draw()
    tree:render(alloc_frame, alloc_rect)
    alloc_menu:render(alloc_frame, alloc_rect)
  end
  for _ = 1, 200 do draw() end
  collectgarbage("collect")
  collectgarbage("stop")
  local before = collectgarbage("count")
  for _ = 1, 200 do draw() end
  local delta = collectgarbage("count") - before
  collectgarbage("restart")
  check(delta < 32, "alloc delta " .. tostring(delta))
end

support.run_tests("tests/test_tree_menu.lua", tests)
