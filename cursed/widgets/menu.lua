-- Immediate-mode menu. Popup geometry is recomputed into a preallocated
-- level stack; render and input allocate nothing.
local Options = require("cursed.core.options")
local Common = require("cursed.widgets.common")
local Block = require("cursed.widgets.block")
local Scratch = require("cursed.core.scratch")
local Keys = require("cursed.core.keys")

local from_love = Keys.from_love
local button_name = Keys.button_name

local WHERE = "tui.menu"
local KEYS = Options.set_of(
  "items mode max_depth border style selected_style disabled_style shortcut_style"
)
local ITEM_KEYS = Options.set_of("label shortcut disabled items action data separator")
local MODE_SET = Options.set_of("menubar popup context")
local BORDER_SET = Options.set_of("plain rounded double thick")

local MAX_DEPTH_CAP = 32
local MAX_ITEMS = 10000
local GAP = 2
local ARROW = " ▸"
local ARROW_W = 2
local PAD = 1
local SEP = "─"

local MENU = {}
MENU.__index = MENU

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

local function apply_styles(self)
  local fg, bg, attrs = Common.style_parts(self._style)
  self._fg, self._bg, self._attrs = fg, bg, attrs
  self._sel_fg, self._sel_bg, self._sel_attrs =
    Common.resolve_style(self._sel_style, fg, bg, attrs)
  self._dis_fg, self._dis_bg, self._dis_attrs =
    Common.resolve_style(self._dis_style, fg, bg, attrs)
  self._cut_fg, self._cut_bg, self._cut_attrs =
    Common.resolve_style(self._cut_style, fg, bg, attrs)
  if self._block ~= nil then
    self._block.border_style = self._style
  end
end

local function make_block(border)
  if not border then return nil end
  return Block.new({ borders = "all", border_type = border })
end

local function parse_border(value)
  if value == nil or value == true then return "plain" end
  if value == false then return false end
  if type(value) ~= "string" then
    error(WHERE .. ": border must be a boolean or a border type", 0)
  end
  return Options.choice(WHERE, "border", value, BORDER_SET)
end

local function parse_mode(value)
  if value == nil then value = "menubar" end
  return Options.choice(WHERE, "mode", value, MODE_SET)
end

local build_menu

local function build_item(value, depth, path, counter, max_depth)
  counter.n = counter.n + 1
  if counter.n > MAX_ITEMS then
    error(WHERE .. ": too many items", 0)
  end

  if type(value) == "string" or type(value) == "number" then
    if value == "-" then
      return {
        kind = "sep",
        label = "",
        label_width = 0,
        shortcut = "",
        shortcut_width = 0,
        disabled = false,
        has_sub = false,
        sub = nil,
        action = nil,
        data = nil,
        user = value,
        bar_text = " ",
        bar_width = 1,
        bar_x = 0,
        bar_w = 0,
      }
    end
    local label = Options.text(WHERE, "label", value) or ""
    local width = Common.text_width(label)
    return {
      kind = "item",
      label = label,
      label_width = width,
      shortcut = "",
      shortcut_width = 0,
      disabled = false,
      has_sub = false,
      sub = nil,
      action = nil,
      data = nil,
      user = value,
      bar_text = " " .. label .. " ",
      bar_width = width + 2,
      bar_x = 0,
      bar_w = 0,
    }
  end

  if type(value) ~= "table" then
    error(WHERE .. ": item must be text or a table", 0)
  end
  if path[value] then
    error(WHERE .. ": cyclic items", 0)
  end
  Options.table(WHERE, value, ITEM_KEYS)
  if value.action ~= nil and type(value.action) ~= "function" then
    error(WHERE .. ": action must be a function", 0)
  end

  local separator = Options.boolean(WHERE, "separator", value.separator, false)
  if separator then
    return {
      kind = "sep",
      label = "",
      label_width = 0,
      shortcut = "",
      shortcut_width = 0,
      disabled = false,
      has_sub = false,
      sub = nil,
      action = nil,
      data = nil,
      user = value,
      bar_text = " ",
      bar_width = 1,
      bar_x = 0,
      bar_w = 0,
    }
  end

  path[value] = true
  local label = Options.text(WHERE, "label", value.label) or ""
  local shortcut = Options.text(WHERE, "shortcut", value.shortcut) or ""
  local width = Common.text_width(label)
  local shortcut_width = Common.text_width(shortcut)
  local item = {
    kind = "item",
    label = label,
    label_width = width,
    shortcut = shortcut,
    shortcut_width = shortcut_width,
    disabled = Options.boolean(WHERE, "disabled", value.disabled, false),
    has_sub = false,
    sub = nil,
    action = value.action,
    data = value.data,
    user = value,
    bar_text = " " .. label .. " ",
    bar_width = width + 2,
    bar_x = 0,
    bar_w = 0,
  }

  local nested = value.items
  if nested ~= nil then
    if type(nested) ~= "table" then
      error(WHERE .. ": items must be a table", 0)
    end
    if path[nested] or nested == value then
      error(WHERE .. ": cyclic items", 0)
    end
    if #nested > 0 and depth >= max_depth then
      error(WHERE .. ": items are nested too deeply", 0)
    end
    path[nested] = true
    item.sub = build_menu(nested, depth + 1, path, counter, max_depth)
    path[nested] = nil
    item.has_sub = item.sub.count > 0
    if item.has_sub and item.action ~= nil then
      error(WHERE .. ": an item with a submenu cannot have an action", 0)
    end
  end
  path[value] = nil
  return item
end

build_menu = function(list, depth, path, counter, max_depth)
  if type(list) ~= "table" then
    error(WHERE .. ": items must be a table", 0)
  end
  if depth > max_depth and #list > 0 then
    error(WHERE .. ": items are nested too deeply", 0)
  end
  local n = #list
  local items = {}
  local max_label = 0
  local max_shortcut = 0
  local any_sub = false
  for i = 1, n do
    local item = build_item(list[i], depth, path, counter, max_depth)
    items[i] = item
    if item.kind ~= "sep" then
      if item.label_width > max_label then max_label = item.label_width end
      if item.shortcut_width > max_shortcut then max_shortcut = item.shortcut_width end
      if item.has_sub then any_sub = true end
    end
  end
  local arrow_w = 0
  if any_sub then arrow_w = ARROW_W end
  return {
    items = items,
    count = n,
    max_label = max_label,
    max_shortcut = max_shortcut,
    any_sub = any_sub,
    content_w = max_label + GAP + max_shortcut + arrow_w,
  }
end

local function first_enabled(menu)
  local items = menu.items
  for i = 1, menu.count do
    local item = items[i]
    if item.kind ~= "sep" and not item.disabled then return i end
  end
  return 0
end

local function last_enabled(menu)
  local items = menu.items
  for i = menu.count, 1, -1 do
    local item = items[i]
    if item.kind ~= "sep" and not item.disabled then return i end
  end
  return 0
end

local function move_enabled(menu, index, dir)
  local n = menu.count
  if n < 1 then return 0 end
  local i = index
  if i < 1 or i > n then
    if dir > 0 then i = 0 else i = n + 1 end
  end
  for _ = 1, n do
    i = i + dir
    if i > n then i = 1 end
    if i < 1 then i = n end
    local item = menu.items[i]
    if item.kind ~= "sep" and not item.disabled then return i end
  end
  return 0
end

local function popup_size(self, menu)
  local border = 0
  if self._bordered then border = 2 end
  local width = menu.content_w + PAD * 2 + border
  local height = menu.count + border
  if width < 1 then width = 1 end
  if height < 1 then height = 1 end
  return width, height
end

local function clamp_pos(px, py, pw, ph, view_x, view_y, view_w, view_h)
  local right = view_x + view_w - 1
  local bottom = view_y + view_h - 1
  if px < view_x then px = view_x end
  if py < view_y then py = view_y end
  if px + pw - 1 > right then px = right - pw + 1 end
  if py + ph - 1 > bottom then py = bottom - ph + 1 end
  if px < view_x then px = view_x end
  if py < view_y then py = view_y end
  return px, py
end

-- The first popup opens at the anchor. If it does not fit there, it ends above row
-- `above`, and left of the anchor or, below a menubar, at the right edge.
local function place_level(self, level, anchor_x, anchor_y, above, parent,
  view_x, view_y, view_w, view_h)
  local menu = level.menu
  local pw, ph = popup_size(self, menu)
  if pw > view_w then pw = view_w end
  if ph > view_h then ph = view_h end
  local right = view_x + view_w - 1
  local bottom = view_y + view_h - 1
  local px, py

  if parent == nil then
    px, py = anchor_x, anchor_y
    if self._mode == "menubar" then
      -- Rather scroll than cover the bar, if there is room for a border and an item.
      local room = bottom - anchor_y + 1
      if above - view_y > room then room = above - view_y end
      if room >= 3 and ph > room then ph = room end
    end
    if py + ph - 1 > bottom then py = above - ph end
    if px + pw - 1 > right then
      px = self._mode == "menubar" and right - pw + 1 or anchor_x - pw
    end
  else
    local item_y = parent.inner_y
    if parent.selected >= 1 then
      item_y = parent.inner_y + parent.selected - 1 - parent.scroll
    end
    py = item_y
    local open_right = parent.x + parent.width
    if open_right + pw - 1 <= right then
      px = open_right
    else
      local open_left = parent.x - pw
      if open_left >= view_x then
        px = open_left
      else
        px = view_x
        if px + pw - 1 > right then px = right - pw + 1 end
        if px < view_x then px = view_x end
      end
    end
    if py + ph - 1 > bottom then py = bottom - ph + 1 end
  end

  px, py = clamp_pos(px, py, pw, ph, view_x, view_y, view_w, view_h)
  level.x, level.y, level.width, level.height = px, py, pw, ph

  local inset = 0
  if self._bordered then inset = 1 end
  local inner_w = pw - inset * 2
  local inner_h = ph - inset * 2
  if inner_w < 0 then inner_w = 0 end
  if inner_h < 0 then inner_h = 0 end
  level.inner_x = px + inset
  level.inner_y = py + inset
  level.inner_w = inner_w
  level.inner_h = inner_h

  local scroll = level.scroll
  local selected = level.selected
  if selected >= 1 and inner_h > 0 then
    if selected - 1 < scroll then scroll = selected - 1 end
    if selected - 1 >= scroll + inner_h then scroll = selected - inner_h end
  end
  local max_scroll = menu.count - inner_h
  if max_scroll < 0 then max_scroll = 0 end
  if scroll > max_scroll then scroll = max_scroll end
  if scroll < 0 then scroll = 0 end
  level.scroll = scroll
end

local function viewport_of(self, buffer, rx, ry, rw, rh)
  if self._mode == "menubar" then
    if rw < 1 or rh < 1 or ry < 1 or ry > buffer.height then return 0, 0, 0, 0 end
    local bw = buffer.width or 0
    local bh = buffer.height or 0
    if bw < 1 or bh < 1 then return 0, 0, 0, 0 end
    return 1, 1, bw, bh
  end
  if rw < 1 or rh < 1 then return 0, 0, 0, 0 end
  local bw = buffer.width or 0
  local bh = buffer.height or 0
  if bw < 1 or bh < 1 then return 0, 0, 0, 0 end
  local x1 = rx
  if x1 < 1 then x1 = 1 end
  local y1 = ry
  if y1 < 1 then y1 = 1 end
  local x2 = rx + rw - 1
  if x2 > bw then x2 = bw end
  local y2 = ry + rh - 1
  if y2 > bh then y2 = bh end
  if x2 < x1 or y2 < y1 then return 0, 0, 0, 0 end
  return x1, y1, x2 - x1 + 1, y2 - y1 + 1
end

local function draw_item(self, buffer, level, item, y, selected)
  local fg, bg, attrs = self._fg, self._bg, self._attrs
  local sfg, sbg, sattrs = self._cut_fg, self._cut_bg, self._cut_attrs
  if item.disabled then
    fg, bg, attrs = self._dis_fg, self._dis_bg, self._dis_attrs
    sfg, sbg, sattrs = fg, bg, attrs
  elseif selected then
    fg, bg, attrs = self._sel_fg, self._sel_bg, self._sel_attrs
    sfg, sbg, sattrs = fg, bg, attrs
    buffer:fill(level.inner_x, y, level.inner_x + level.inner_w - 1, y, fg, bg, attrs)
  end

  if item.kind == "sep" then
    if level.inner_w > 0 then
      buffer:fill(level.inner_x, y, level.inner_x + level.inner_w - 1, y, fg, bg, attrs, SEP)
    end
    return
  end

  local pad = PAD
  if level.inner_w < 2 then pad = 0 end
  local cx = level.inner_x + pad
  local cw = level.inner_w - pad * 2
  if cw < 1 then return end
  local right = cx + cw - 1
  local menu = level.menu

  local label_w = item.label_width
  if label_w > cw then label_w = cw end
  if label_w > 0 then
    buffer:set_string(cx, y, item.label, fg, bg, attrs, label_w)
  end

  if item.shortcut_width > 0 then
    local sx = cx + menu.max_label + GAP + menu.max_shortcut - item.shortcut_width
    if sx <= right then
      local avail = right - sx + 1
      buffer:set_string(sx, y, item.shortcut, sfg, sbg, sattrs, avail)
    end
  end

  if item.has_sub then
    local ax = cx + menu.max_label + GAP + menu.max_shortcut
    if ax <= right then
      buffer:set_string(ax, y, ARROW, fg, bg, attrs, right - ax + 1)
    end
  end
end

local function draw_popup(self, frame, level)
  local buffer = frame.buffer
  local x, y = level.x, level.y
  local w, h = level.width, level.height
  if w < 1 or h < 1 then return end
  Scratch.drop_images(frame.image_manager, 1, x, y, w, h)
  buffer:fill(x, y, x + w - 1, y + h - 1, self._fg, self._bg, self._attrs)
  if self._block ~= nil then
    local box = self._box
    box.x, box.y, box.width, box.height = x, y, w, h
    self._block:render(frame, box)
  end
  local menu = level.menu
  local row = level.inner_y
  local last = level.inner_y + level.inner_h - 1
  local index = level.scroll + 1
  local items = menu.items
  local count = menu.count
  local selected = level.selected
  while row <= last and index <= count do
    draw_item(self, buffer, level, items[index], row, index == selected)
    row = row + 1
    index = index + 1
  end
end

local function layout_bar(self, buffer, rx, ry, rw, rh)
  local items = self._root.items
  local count = self._root.count
  local x = rx
  for i = 1, count do
    local item = items[i]
    item.bar_x = x
    item.bar_w = item.bar_width
    x = x + item.bar_width
  end
  self._bar_x = rx
  self._bar_y = ry
  self._bar_w = rw
  self._bar_h = 0
  if rh > 0 then self._bar_h = 1 end
  if rh < 1 or rw < 1 then return end
  if ry < 1 or ry > buffer.height then return end

  local right = rx + rw - 1
  local open_index = 0
  if self._bar_nav or self._depth > 0 then open_index = self._bar_index end
  for i = 1, count do
    local item = items[i]
    local ix = item.bar_x
    if ix > right then break end
    local maxw = right - ix + 1
    if maxw > item.bar_w then maxw = item.bar_w end
    if maxw > 0 then
      local fg, bg, attrs = self._fg, self._bg, self._attrs
      if item.disabled or item.kind == "sep" then
        fg, bg, attrs = self._dis_fg, self._dis_bg, self._dis_attrs
      elseif i == open_index then
        fg, bg, attrs = self._sel_fg, self._sel_bg, self._sel_attrs
      end
      buffer:set_string(ix, ry, item.bar_text, fg, bg, attrs, maxw)
    end
  end
end

local function contains(level, x, y)
  return level.width > 0 and x >= level.x and y >= level.y
    and x < level.x + level.width and y < level.y + level.height
end

local function item_at(level, x, y)
  if level.inner_w < 1 or level.inner_h < 1 then return "border" end
  if x < level.inner_x or y < level.inner_y then return "border" end
  if x >= level.inner_x + level.inner_w or y >= level.inner_y + level.inner_h then
    return "border"
  end
  local index = level.scroll + (y - level.inner_y) + 1
  local menu = level.menu
  if index < 1 or index > menu.count then return "border" end
  return "item", menu.items[index], index
end

local function bar_hit(self, x, y)
  if self._bar_h < 1 or y ~= self._bar_y then return nil end
  if x < self._bar_x or x >= self._bar_x + self._bar_w then return nil end
  local items = self._root.items
  for i = 1, self._root.count do
    local item = items[i]
    if x >= item.bar_x and x < item.bar_x + item.bar_w then
      return item, i
    end
  end
  return nil
end

local function activate(self, item)
  self._depth = 0
  self._bar_nav = false
  local action = item.action
  if action ~= nil then action(item.data) end
  return true, item.user
end

local function push_level(self, menu)
  local depth = self._depth + 1
  if depth > self._max_depth or depth > MAX_DEPTH_CAP then return false end
  local level = self._levels[depth]
  level.menu = menu
  level.selected = first_enabled(menu)
  level.scroll = 0
  level.width = 0
  level.height = 0
  self._depth = depth
  return true
end

local function pop_level(self)
  if self._depth > 0 then self._depth = self._depth - 1 end
end

local function open_sub(self, level)
  local menu = level.menu
  local selected = level.selected
  if selected < 1 or selected > menu.count then return false end
  local item = menu.items[selected]
  if item.has_sub and not item.disabled then
    return push_level(self, item.sub)
  end
  return false
end

local function move_bar(self, dir)
  local root = self._root
  local n = root.count
  if n < 1 then return end
  local i = self._bar_index
  if i < 1 or i > n then
    if dir > 0 then i = 0 else i = n + 1 end
  end
  for _ = 1, n do
    i = i + dir
    if i > n then i = 1 end
    if i < 1 then i = n end
    local item = root.items[i]
    if item.kind ~= "sep" and not item.disabled then
      self._bar_index = i
      self._bar_nav = true
      self._depth = 0
      if item.has_sub then push_level(self, item.sub) end
      return
    end
  end
end

local function finite_point(x, y)
  return Options.is_finite(x) and Options.is_finite(y)
end

local function new_levels()
  local levels = {}
  for i = 1, MAX_DEPTH_CAP do
    levels[i] = {
      menu = nil,
      selected = 0,
      scroll = 0,
      x = 0,
      y = 0,
      width = 0,
      height = 0,
      inner_x = 0,
      inner_y = 0,
      inner_w = 0,
      inner_h = 0,
    }
  end
  return levels
end

MENU.new = Options.guard(function(opts)
  if opts == nil then opts = {} end
  opts = Options.table(WHERE, opts, KEYS)
  local mode = parse_mode(opts.mode)
  local max_depth = opt_int("max_depth", opts.max_depth, 1, MAX_DEPTH_CAP, 8)
  local border = parse_border(opts.border)
  local style = Options.style(WHERE, "style", opts.style)
  local selected_style = style_or("selected_style", opts.selected_style, { attrs = "reverse" })
  local disabled_style = style_or("disabled_style", opts.disabled_style, { attrs = "dim" })
  local shortcut_style = style_or("shortcut_style", opts.shortcut_style, { attrs = "dim" })
  local items = opts.items
  if items == nil then items = {} end
  local root = build_menu(items, 1, {}, { n = 0 }, max_depth)

  local self = setmetatable({
    _mode = mode,
    _max_depth = max_depth,
    _bordered = border ~= false,
    _border_type = border,
    _block = make_block(border),
    _style = style,
    _sel_style = selected_style,
    _dis_style = disabled_style,
    _cut_style = shortcut_style,
    _root = root,
    _levels = new_levels(),
    _depth = 0,
    _bar_index = 1,
    _anchor_x = 1,
    _anchor_y = 1,
    _bar_ok = false,
    _bar_nav = false,
    _bar_x = 0,
    _bar_y = 0,
    _bar_w = 0,
    _bar_h = 0,
    _box = { x = 0, y = 0, width = 0, height = 0 },
    _rect = { x = 0, y = 0, width = 0, height = 0 },
  }, MENU)
  apply_styles(self)
  return self
end)

MENU.set_items = Options.guard(function(self, items)
  if type(items) ~= "table" then
    error(WHERE .. ": items must be a table", 0)
  end
  local root = build_menu(items, 1, {}, { n = 0 }, self._max_depth)
  self._root = root
  self._depth = 0
  self._bar_ok = false
  self._bar_nav = false
  self._bar_index = 1
  return self
end)

MENU.set_mode = Options.guard(function(self, value)
  self._mode = parse_mode(value)
  self._depth = 0
  self._bar_nav = false
  return self
end)

MENU.set_max_depth = Options.guard(function(self, value)
  self._max_depth = opt_int("max_depth", value, 1, MAX_DEPTH_CAP, 8)
  return self
end)

MENU.set_border = Options.guard(function(self, value)
  local border = parse_border(value)
  self._border_type = border
  self._bordered = border ~= false
  self._block = make_block(border)
  apply_styles(self)
  return self
end)

MENU.set_style = Options.guard(function(self, value)
  self._style = Options.style(WHERE, "style", value)
  apply_styles(self)
  return self
end)

MENU.set_selected_style = Options.guard(function(self, value)
  self._sel_style = style_or("selected_style", value, { attrs = "reverse" })
  apply_styles(self)
  return self
end)

MENU.set_disabled_style = Options.guard(function(self, value)
  self._dis_style = style_or("disabled_style", value, { attrs = "dim" })
  apply_styles(self)
  return self
end)

MENU.set_shortcut_style = Options.guard(function(self, value)
  self._cut_style = style_or("shortcut_style", value, { attrs = "dim" })
  apply_styles(self)
  return self
end)

MENU.open = Options.guard(function(self, x, y)
  self._depth = 0
  if self._mode == "menubar" then
    local index = 1
    if x ~= nil then
      if not Options.is_finite(x) then
        error(WHERE .. ": x must be a finite number", 0)
      end
      index = math.floor(x)
    end
    local count = self._root.count
    if count < 1 then return self end
    if index < 1 then index = 1 end
    if index > count then index = count end
    self._bar_index = index
    self._bar_nav = true
    local item = self._root.items[index]
    if item.has_sub and not item.disabled and item.kind ~= "sep" then
      push_level(self, item.sub)
    end
    return self
  end

  local ax, ay = 1, 1
  if x ~= nil then
    if not Options.is_finite(x) then
      error(WHERE .. ": x must be a finite number", 0)
    end
    ax = math.floor(x)
  end
  if y ~= nil then
    if not Options.is_finite(y) then
      error(WHERE .. ": y must be a finite number", 0)
    end
    ay = math.floor(y)
  end
  self._anchor_x = ax
  self._anchor_y = ay
  if self._root.count > 0 then push_level(self, self._root) end
  return self
end)

function MENU:close()
  self._depth = 0
  self._bar_nav = false
  return self
end

function MENU:is_open()
  return self._depth > 0
end

function MENU:depth()
  return self._depth
end

function MENU:handle_key(key, mods)
  key = from_love(key)
  local bar_only = self._depth < 1 and self._mode == "menubar" and self._bar_nav
  if self._depth < 1 and not bar_only then return false end
  if type(mods) == "table" and (mods.ctrl or mods.alt or mods.super) then
    return true
  end
  if type(key) ~= "string" then return true end
  if bar_only then
    if key == "left" then
      move_bar(self, -1)
    elseif key == "right" then
      move_bar(self, 1)
    elseif key == "enter" then
      local item = self._root.items[self._bar_index]
      if item ~= nil and item.kind ~= "sep" and not item.disabled then
        if item.has_sub then
          push_level(self, item.sub)
        else
          return activate(self, item)
        end
      end
    elseif key == "esc" then
      self._bar_nav = false
    end
    return true
  end

  local level = self._levels[self._depth]
  local menu = level.menu
  if key == "up" then
    level.selected = move_enabled(menu, level.selected, -1)
    return true
  elseif key == "down" then
    level.selected = move_enabled(menu, level.selected, 1)
    return true
  elseif key == "home" then
    level.selected = first_enabled(menu)
    return true
  elseif key == "end" then
    level.selected = last_enabled(menu)
    return true
  elseif key == "left" then
    if self._mode == "menubar" and self._depth == 1 then
      move_bar(self, -1)
    else
      pop_level(self)
    end
    return true
  elseif key == "right" then
    if not open_sub(self, level) and self._mode == "menubar" then move_bar(self, 1) end
    return true
  elseif key == "enter" then
    if open_sub(self, level) then return true end
    local selected = level.selected
    if selected >= 1 and selected <= menu.count then
      local item = menu.items[selected]
      if item.kind ~= "sep" and not item.disabled and not item.has_sub then
        return activate(self, item)
      end
    end
    return true
  elseif key == "space" or key == " " then
    open_sub(self, level)
    return true
  elseif key == "esc" then
    pop_level(self)
    if self._depth < 1 then self._bar_nav = false end
    return true
  end
  return true
end

function MENU:handle_mouse(x, y, button)
  button = button_name(button)
  if not finite_point(x, y) then return self._depth > 0 end
  x = math.floor(x)
  y = math.floor(y)

  for i = self._depth, 1, -1 do
    local level = self._levels[i]
    if contains(level, x, y) then
      local kind, item, index = item_at(level, x, y)
      if kind ~= "item" or item.kind == "sep" or item.disabled then
        return true
      end
      level.selected = index
      if item.has_sub then
        local child = self._levels[i + 1]
        if not (self._depth > i and child.menu == item.sub) then
          self._depth = i
          push_level(self, item.sub)
        end
        return true
      end
      return activate(self, item)
    end
  end

  if self._mode == "menubar" and self._bar_ok then
    local item, index = bar_hit(self, x, y)
    if item ~= nil then
      if item.kind == "sep" or item.disabled then return true end
      if item.has_sub then
        if self._depth > 0 and self._bar_index == index
          and self._levels[1].menu == item.sub then
          self:close()
          return true
        end
        self._bar_index = index
        self._depth = 0
        push_level(self, item.sub)
        return true
      end
      self._bar_index = index
      return activate(self, item)
    end
    if x >= self._bar_x and x < self._bar_x + self._bar_w
      and y == self._bar_y then
      return true
    end
  end

  -- A menu that was opened since the last frame is not on screen yet, so the click
  -- cannot be meant to dismiss it. It is still kept from whatever is behind.
  if self._depth > 0 then
    if self._levels[self._depth].width > 0 then self:close() end
    return true
  end
  self._bar_nav = false
  return false
end

MENU.is_menu = true

function MENU:handle_hover(x, y)
  if not finite_point(x, y) then return false end
  x = math.floor(x)
  y = math.floor(y)

  for i = self._depth, 1, -1 do
    local level = self._levels[i]
    if contains(level, x, y) then
      local kind, item, index = item_at(level, x, y)
      if kind == "item" and item.kind ~= "sep" and not item.disabled then
        level.selected = index
        if item.has_sub then
          local child = self._levels[i + 1]
          if not (self._depth == i + 1 and child.menu == item.sub) then
            self._depth = i
            push_level(self, item.sub)
          end
        else
          self._depth = i
        end
      end
      return true
    end
  end

  -- Hovering only switches between menus once the menubar is in use.
  if self._mode == "menubar" and self._bar_ok and (self._depth > 0 or self._bar_nav) then
    local item, index = bar_hit(self, x, y)
    if item == nil then return false end
    if item.kind == "sep" or item.disabled then return true end
    self._bar_index = index
    self._bar_nav = true
    if item.has_sub then
      if not (self._depth > 0 and self._levels[1].menu == item.sub) then
        self._depth = 0
        push_level(self, item.sub)
      else
        self._depth = 1
      end
    else
      self._depth = 0
    end
    return true
  end
  return false
end

-- Popups that are not visible cannot be hit.
local function hide_levels(self)
  for i = 1, self._depth do self._levels[i].width = 0 end
end

function MENU:render(frame, rect)
  if type(frame) ~= "table" or type(frame.buffer) ~= "table" or type(rect) ~= "table" then
    hide_levels(self)
    self._bar_ok = false
    return false
  end
  local rx = Common.to_int(rect.x, 1)
  local ry = Common.to_int(rect.y, 1)
  local rw = Common.non_negative(rect.width)
  local rh = Common.non_negative(rect.height)
  local buffer = frame.buffer
  local box = self._rect
  box.x, box.y, box.width, box.height = rx, ry, rw, rh

  if self._mode ~= "menubar" and self._depth < 1 then
    self._bar_ok = false
    return false
  end

  if self._mode == "menubar" then
    layout_bar(self, buffer, rx, ry, rw, rh)
    self._bar_ok = rh > 0 and rw > 0
  else
    self._bar_ok = false
    self._bar_h = 0
  end

  local vx, vy, vw, vh = viewport_of(self, buffer, rx, ry, rw, rh)
  if vw > 0 and vh > 0 then
    local ax, ay, above
    if self._mode == "menubar" then
      local item = self._root.items[self._bar_index]
      ax = rx
      if item ~= nil then ax = item.bar_x end
      ay, above = ry + 1, ry
    else
      ax = self._anchor_x
      ay = self._anchor_y
      above = ay
    end
    local parent = nil
    for i = 1, self._depth do
      local level = self._levels[i]
      place_level(self, level, ax, ay, above, parent, vx, vy, vw, vh)
      parent = level
    end
    for i = 1, self._depth do
      draw_popup(self, frame, self._levels[i])
    end
  else
    hide_levels(self)
  end
  return true
end

MENU.Menu = MENU

return MENU
