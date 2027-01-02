-- Immediate-mode tree. The visible rows and the guides are prepared when the nodes
-- change, so render allocates nothing.
local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local Keys = require("cursed.core.keys")

local from_love = Keys.from_love
local button_name = Keys.button_name

local WHERE = "tui.tree"
local KEYS = Options.set_of(
  "nodes show_guides indent style selected_style guide_style title border border_style"
)
local NODE_KEYS = Options.set_of("label children expanded style data")

local MAX_DEPTH = 64
local MAX_NODES = 200000
local ARROW_OPEN = "▾ "
local ARROW_CLOSED = "▸ "
local ARROW_NONE = "  "
local ARROW_W = 2

local TREE = {}
TREE.__index = TREE

local function is_visible(node)
  local parent = node.parent
  while parent do
    if not parent.expanded then return false end
    parent = parent.parent
  end
  return true
end

local function append_visible(rows, list, n)
  for i = 1, #list do
    local node = list[i]
    n = n + 1
    rows[n] = node
    node.row = n
    if node.expanded and node.has_children then
      n = append_visible(rows, node.children, n)
    end
  end
  return n
end

local function clamp_offset(self, height)
  local span = height
  if span < 1 then span = 1 end
  local max_offset = self._row_count - span
  if max_offset < 0 then max_offset = 0 end
  local offset = self._offset
  if offset > max_offset then offset = max_offset end
  if offset < 0 then offset = 0 end
  self._offset = offset
end

local function ensure_visible(self, height)
  if height < 1 or self._selected < 1 then return end
  local index = self._selected - 1
  local offset = self._offset
  if index < offset then
    offset = index
  elseif index >= offset + height then
    offset = index - height + 1
  end
  self._offset = offset
end

local function rebuild(self)
  local n = append_visible(self._rows, self._roots, 0)
  local rows = self._rows
  for i = n + 1, self._row_count do
    rows[i] = nil
  end
  self._row_count = n
end

local function place(self, prefer)
  rebuild(self)
  while prefer ~= nil and not is_visible(prefer) do
    prefer = prefer.parent
  end
  local rows = self._rows
  local n = self._row_count
  if prefer ~= nil and rows[prefer.row] == prefer then
    self._selected = prefer.row
    self._selected_node = prefer
  elseif n > 0 then
    local selected = self._selected
    if selected < 1 then selected = 1 end
    if selected > n then selected = n end
    self._selected = selected
    self._selected_node = rows[selected]
  else
    self._selected = 0
    self._selected_node = nil
  end
  self._pin = true
  ensure_visible(self, self._view_h)
end

-- Every node keeps the guides on its left. Siblings share the strings.
local function set_guides(list, prefix, bar, tee, corner, blank)
  for i = 1, #list do
    local node = list[i]
    local below = prefix
    if node.depth > 1 then
      node.guides = prefix .. (node.is_last and corner or tee)
      below = prefix .. (node.is_last and blank or bar)
    end
    if node.has_children then
      set_guides(node.children, below, bar, tee, corner, blank)
    end
  end
end

local function apply_indent(self, indent)
  local pad = indent - 1
  self._indent = indent
  set_guides(self._roots, "", "│" .. string.rep(" ", pad), "├" .. string.rep("─", pad),
    "└" .. string.rep("─", pad), string.rep(" ", indent))
end

local function apply_styles(self)
  local fg, bg, attrs = Common.style_parts(self._style)
  self._fg, self._bg, self._attrs = fg, bg, attrs
  self._sel_fg, self._sel_bg, self._sel_attrs =
    Common.resolve_style(self._sel_style, fg, bg, attrs)
  self._g_fg, self._g_bg, self._g_attrs =
    Common.resolve_style(self._guide_style, fg, bg, attrs)
end

local build_node

local function build_list(list, depth, path, counter, parent)
  if type(list) ~= "table" then
    error(WHERE .. ": nodes must be a table", 0)
  end
  local n = #list
  local out = {}
  for i = 1, n do
    out[i] = build_node(list[i], depth, path, counter, parent, i == n)
  end
  return out
end

build_node = function(value, depth, path, counter, parent, is_last)
  if depth > MAX_DEPTH then
    error(WHERE .. ": nodes are nested too deeply", 0)
  end
  counter.n = counter.n + 1
  if counter.n > MAX_NODES then
    error(WHERE .. ": too many nodes", 0)
  end

  local node = {
    parent = parent,
    depth = depth,
    is_last = is_last,
    expanded = false,
    has_children = false,
    child_count = 0,
    children = nil,
    style = nil,
    label = "",
    label_width = 0,
    guides = "",
    user = value,
    row = 0,
  }

  if type(value) == "string" or type(value) == "number" then
    node.label = Options.text(WHERE, "label", value) or ""
    node.label_width = Common.text_width(node.label)
    return node
  end
  if type(value) ~= "table" then
    error(WHERE .. ": node must be text or a table", 0)
  end
  if path[value] then
    error(WHERE .. ": cyclic nodes", 0)
  end
  Options.table(WHERE, value, NODE_KEYS)
  path[value] = true

  node.label = Options.text(WHERE, "label", value.label) or ""
  node.label_width = Common.text_width(node.label)
  node.expanded = Options.boolean(WHERE, "expanded", value.expanded, false)
  node.style = Options.style(WHERE, "style", value.style)
  node.data = value.data

  local children = value.children
  if children ~= nil then
    if type(children) ~= "table" then
      error(WHERE .. ": children must be a table", 0)
    end
    if path[children] or children == value then
      error(WHERE .. ": cyclic nodes", 0)
    end
    path[children] = true
    node.children = build_list(children, depth + 1, path, counter, node)
    path[children] = nil
    node.child_count = #node.children
    node.has_children = node.child_count > 0
    if not node.has_children then node.expanded = false end
  end

  path[value] = nil
  return node
end

local function build_roots(nodes)
  if nodes == nil then return {} end
  return build_list(nodes, 1, {}, { n = 0 }, nil)
end

local function take_opts(opts)
  if opts == nil then return {} end
  if type(opts) ~= "table" then
    error(WHERE .. " expects a table, got " .. type(opts), 0)
  end
  if opts[1] ~= nil then
    local plain = true
    for key in pairs(opts) do
      if type(key) ~= "number" then
        plain = false
        break
      end
    end
    if plain then return { nodes = opts } end
  end
  return Options.table(WHERE, opts, KEYS)
end

local function as_block(value)
  if type(value) == "table" and type(value.render) == "function"
    and type(value.inner) == "function" then
    return value
  end
  return nil
end

local function opt_int(name, value, min, max, default)
  if value == nil then return default end
  local number = Options.number(WHERE, name, value, min, max)
  if number ~= math.floor(number) then
    error(WHERE .. ": " .. name .. " must be an integer", 0)
  end
  return number
end

local function style_or(name, value, default)
  if value == nil then value = default end
  return Options.style(WHERE, name, value)
end

local function clear_hit(self)
  self._hit_x = 0
  self._hit_y = 0
  self._hit_w = 0
  self._hit_h = 0
  self._view_h = 0
end

local function room_at(x, want, right)
  if want < 1 or x > right then return 0 end
  local room = right - x + 1
  if room < want then return room end
  return want
end

local function draw_row(self, buffer, x, y, right, node, selected)
  if self._show_guides and node.depth > 1 then
    if selected then
      buffer:set_string(x, y, node.guides, self._sel_fg, self._sel_bg, self._sel_attrs,
        right - x + 1)
    else
      buffer:set_string(x, y, node.guides, self._g_fg, self._g_bg, self._g_attrs,
        right - x + 1)
    end
  end

  local fg, bg, attrs = self._fg, self._bg, self._attrs
  if selected then
    fg, bg, attrs = self._sel_fg, self._sel_bg, self._sel_attrs
  elseif node.style ~= nil then
    fg, bg, attrs = Common.resolve_style(node.style, fg, bg, attrs)
  end

  local arrow_x = x + (node.depth - 1) * self._indent
  local arrow_w = room_at(arrow_x, ARROW_W, right)
  if arrow_w > 0 then
    local arrow = ARROW_NONE
    if node.has_children then
      arrow = ARROW_CLOSED
      if node.expanded then arrow = ARROW_OPEN end
    end
    buffer:set_string(arrow_x, y, arrow, fg, bg, attrs, arrow_w)
  end

  local label_x = arrow_x + ARROW_W
  local label_w = room_at(label_x, node.label_width, right)
  if label_w > 0 then
    buffer:set_string(label_x, y, node.label, fg, bg, attrs, label_w)
  end
end

local function modified(mods)
  if type(mods) ~= "table" then return false end
  return mods.ctrl or mods.alt or mods.super or false
end

local function move_selection(self, index)
  local n = self._row_count
  if n < 1 then
    self._selected = 0
    self._selected_node = nil
    return
  end
  if index < 1 then index = 1 end
  if index > n then index = n end
  self._selected = index
  self._selected_node = self._rows[index]
  self._pin = true
  ensure_visible(self, self._view_h)
end

local function page_size(self)
  local page = self._view_h - 1
  if page < 1 then page = 1 end
  return page
end

local function walk_all(list, expanded)
  for i = 1, #list do
    local node = list[i]
    if node.has_children then
      node.expanded = expanded
      walk_all(node.children, expanded)
    end
  end
end

-- `block` is a Block, or a function(where, opts) that makes one from the options.
TREE.new = Options.guard(function(opts, block)
  opts = take_opts(opts)
  if type(block) == "function" then block = block(WHERE, opts) end
  local show_guides = Options.boolean(WHERE, "show_guides", opts.show_guides, true)
  local indent = opt_int("indent", opts.indent, 1, 8, 2)
  local style = Options.style(WHERE, "style", opts.style)
  local selected_style = style_or("selected_style", opts.selected_style, { attrs = "reverse" })
  local guide_style = style_or("guide_style", opts.guide_style, { attrs = "dim" })
  local roots = build_roots(opts.nodes)

  local self = setmetatable({
    block = as_block(block),
    _show_guides = show_guides,
    _style = style,
    _sel_style = selected_style,
    _guide_style = guide_style,
    _roots = roots,
    _rows = {},
    _row_count = 0,
    _selected = 0,
    _selected_node = nil,
    _offset = 0,
    _pin = true,
    _view_h = 0,
    _hit_x = 0,
    _hit_y = 0,
    _hit_w = 0,
    _hit_h = 0,
    _rect = { x = 0, y = 0, width = 0, height = 0 },
    _inner = { x = 0, y = 0, width = 0, height = 0 },
  }, TREE)
  apply_indent(self, indent)
  apply_styles(self)
  place(self, nil)
  return self
end)

TREE.set_nodes = Options.guard(function(self, nodes)
  local roots = build_roots(nodes)
  self._roots = roots
  apply_indent(self, self._indent)
  self._selected = 0
  self._selected_node = nil
  self._offset = 0
  place(self, nil)
  return self
end)

TREE.set_show_guides = Options.guard(function(self, value)
  self._show_guides = Options.boolean(WHERE, "show_guides", value, true)
  return self
end)

TREE.set_indent = Options.guard(function(self, value)
  apply_indent(self, opt_int("indent", value, 1, 8, 2))
  return self
end)

TREE.set_style = Options.guard(function(self, value)
  self._style = Options.style(WHERE, "style", value)
  apply_styles(self)
  return self
end)

TREE.set_selected_style = Options.guard(function(self, value)
  self._sel_style = style_or("selected_style", value, { attrs = "reverse" })
  apply_styles(self)
  return self
end)

TREE.set_guide_style = Options.guard(function(self, value)
  self._guide_style = style_or("guide_style", value, { attrs = "dim" })
  apply_styles(self)
  return self
end)

function TREE:selected()
  local node = self._selected_node
  if node == nil or self._selected < 1 then return nil end
  return node.label, node.user, self._selected
end

function TREE:select(index)
  if not Options.is_finite(index) then
    error(WHERE .. ": index must be a finite number", 2)
  end
  move_selection(self, math.floor(index))
  return self
end

function TREE:toggle()
  local node = self._selected_node
  if node ~= nil and node.has_children then
    node.expanded = not node.expanded
    place(self, node)
  end
  return self
end

function TREE:expand()
  local node = self._selected_node
  if node ~= nil and node.has_children and not node.expanded then
    node.expanded = true
    place(self, node)
  end
  return self
end

function TREE:collapse()
  local node = self._selected_node
  if node ~= nil and node.expanded then
    node.expanded = false
    place(self, node)
  end
  return self
end

function TREE:expand_all()
  local node = self._selected_node
  walk_all(self._roots, true)
  place(self, node)
  return self
end

function TREE:collapse_all()
  local node = self._selected_node
  walk_all(self._roots, false)
  place(self, node)
  return self
end

function TREE:row_count()
  return self._row_count
end

function TREE:handle_key(key, mods)
  key = from_love(key)
  if modified(mods) then return false end
  if key == "up" then
    move_selection(self, self._selected - 1)
    return true
  elseif key == "down" then
    move_selection(self, self._selected + 1)
    return true
  elseif key == "home" then
    move_selection(self, 1)
    return true
  elseif key == "end" then
    move_selection(self, self._row_count)
    return true
  elseif key == "pageup" then
    move_selection(self, self._selected - page_size(self))
    return true
  elseif key == "pagedown" then
    move_selection(self, self._selected + page_size(self))
    return true
  elseif key == "right" then
    local node = self._selected_node
    if node ~= nil and node.has_children then
      if not node.expanded then
        node.expanded = true
        place(self, node)
      else
        move_selection(self, node.row + 1)
      end
    end
    return true
  elseif key == "left" then
    local node = self._selected_node
    if node ~= nil then
      if node.expanded and node.has_children then
        node.expanded = false
        place(self, node)
      elseif node.parent ~= nil then
        move_selection(self, node.parent.row)
      end
    end
    return true
  elseif key == "enter" or key == "space" or key == " " then
    local node = self._selected_node
    self:toggle()
    return true, node ~= nil and not node.has_children
  end
  return false
end

function TREE:handle_mouse(x, y, button)
  button = button_name(button)
  if self._hit_w < 1 or self._hit_h < 1 then return false end
  if button == "right" or button == "middle" then return false end
  if not Options.is_finite(x) or not Options.is_finite(y) then return false end
  x = math.floor(x)
  y = math.floor(y)
  if x < self._hit_x or y < self._hit_y then return false end
  if x >= self._hit_x + self._hit_w or y >= self._hit_y + self._hit_h then
    return false
  end
  local index = self._offset + (y - self._hit_y) + 1
  if index < 1 or index > self._row_count then return false end
  local node = self._rows[index]
  local was = self._selected
  local on_arrow = false
  if node.has_children then
    on_arrow = (x - self._hit_x) == (node.depth - 1) * self._indent
  end
  move_selection(self, index)
  if on_arrow or was == index then
    if node.has_children then
      node.expanded = not node.expanded
      place(self, node)
    end
  end
  return true, was == index and not node.has_children
end

function TREE:_value() return self._selected_node end

function TREE:handle_wheel(dx, dy)
  if not Options.is_finite(dy) or dy == 0 or self._row_count < 1 then
    return false
  end
  local delta = 3
  if dy > 0 then delta = -3 end
  self._offset = self._offset + delta
  self._pin = false
  clamp_offset(self, self._view_h)
  return true
end

function TREE:render(frame, rect)
  clear_hit(self)
  if type(frame) ~= "table" or type(frame.buffer) ~= "table" or type(rect) ~= "table" then
    return false
  end
  local rx = Common.to_int(rect.x, 1)
  local ry = Common.to_int(rect.y, 1)
  local rw = Common.non_negative(rect.width)
  local rh = Common.non_negative(rect.height)
  local buffer = frame.buffer
  local ix, iy, iw, ih = rx, ry, rw, rh

  if self.block ~= nil then
    local box = self._rect
    box.x, box.y, box.width, box.height = rx, ry, rw, rh
    self.block:render(frame, box)
    self.block:inner(box, self._inner)
    ix, iy = self._inner.x, self._inner.y
    iw, ih = self._inner.width, self._inner.height
  end

  if iw < 1 or ih < 1 then return false end

  self._hit_x, self._hit_y, self._hit_w, self._hit_h = ix, iy, iw, ih
  self._view_h = ih
  if self._pin then ensure_visible(self, ih) end
  clamp_offset(self, ih)

  local fg, bg, attrs = self._fg, self._bg, self._attrs
  if self._style ~= nil then
    buffer:fill(ix, iy, ix + iw - 1, iy + ih - 1, fg, bg, attrs)
  end

  local y1 = iy
  local y2 = iy + ih - 1
  local limit = buffer.height
  if y1 < 1 then y1 = 1 end
  if y2 > limit then y2 = limit end
  if y1 > y2 then return true end

  local right = ix + iw - 1
  local offset = self._offset
  local selected = self._selected
  local rows = self._rows
  local count = self._row_count
  for y = y1, y2 do
    local index = offset + (y - iy) + 1
    if index > count then break end
    if index >= 1 then
      if index == selected then
        buffer:fill(ix, y, right, y, self._sel_fg, self._sel_bg, self._sel_attrs)
      end
      draw_row(self, buffer, ix, y, right, rows[index], index == selected)
    end
  end
  return true
end

TREE.Tree = TREE

return TREE
