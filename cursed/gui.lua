-- tui.gui: brings input to the widgets that tui.graphics.draw drew in the last frame.
-- A widget takes part by having the methods: handle_key, handle_mouse, handle_wheel,
-- handle_drag, handle_release and handle_hover. Those that use the input return true.
local to_love = require("cursed.core.keys").to_love

local Gui = {}
Gui.__index = Gui

function Gui.new()
  return setmetatable({
    -- What was drawn, in order. Entries are reused, `count` is how many are valid.
    entries = {},
    count = 0,
    container = 0,
    -- The open modal that was drawn last, and the first entry inside of it.
    modal = nil,
    modal_from = 1,
    -- The widget chosen by a click, Tab or tui.gui.setFocus. It counts while it is drawn.
    chosen = nil,
    -- The widget that was told that it has the focus.
    focused = nil,
    grabbed = nil,
    grabbed_entry = 0,
    hovers = false,
    -- The entries from front to back, when layers with a z change that. See `in_front`.
    order = {},
    raised = false,
  }, Gui)
end

function Gui:begin_frame()
  self.count, self.container, self.modal, self.modal_from, self.hovers = 0, 0, nil, 1, false
  self.raised = false
end

function Gui:add(widget, x, y, width, height)
  local n = self.count + 1
  local entry = self.entries[n]
  if entry == nil then
    entry = { widget = widget, x = 0, y = 0, width = 0, height = 0, container = 0,
      is_container = false, z = false }
    self.entries[n] = entry
  end
  self.count = n
  entry.widget, entry.container, entry.is_container = widget, self.container, false
  entry.z = false
  entry.x, entry.y, entry.width, entry.height = x, y, width, height
  if widget.handle_hover ~= nil then self.hovers = true end
  return entry
end

-- Returns what to pass to end_container. Only layers have a `z`. They are in front of
-- everything else then, and not inside of anything.
function Gui:begin_container(widget, x, y, width, height, z)
  local entry, outer = self:add(widget, x, y, width, height), self.container
  entry.is_container = true
  if z ~= nil then entry.z, entry.container, self.raised = z, 0, true end
  self.container = self.count
  return outer
end

function Gui:end_container(outer) self.container = outer end

function Gui:begin_modal(modal)
  self.modal, self.modal_from, self.container = modal, self.count + 1, 0
end

-- The z of the outermost layer around an entry.
local function z_of(entries, entry)
  while entry.container > 0 do entry = entries[entry.container] end
  return entry.z or -math.huge
end

-- Sorts the entries by z. Those with the same z stay in the order of drawing.
local function sort_entries(self)
  local entries, order = self.entries, self.order
  for i = 1, self.count do
    local z, at = z_of(entries, entries[i]), i
    while at > 1 and z_of(entries, entries[order[at - 1]]) > z do
      order[at] = order[at - 1]
      at = at - 1
    end
    order[at] = i
  end
end

-- The index of the entry at place `i` from back to front.
local function in_front(self, i)
  if self.raised then return self.order[i] end
  return i
end

-- Forgets widgets that are no longer drawn, so that they can be collected.
function Gui:end_frame()
  local entries = self.entries
  if self.raised then sort_entries(self) end
  for i = self.count + 1, #entries do entries[i].widget = false end
  local entry = self:focus_entry()
  local widget = entry and entry.widget or nil
  if widget == self.focused then return false end
  local old = self.focused
  self.focused = widget
  if old and old.set_focused then old:set_focused(false) end
  if widget and widget.set_focused then widget:set_focused(true) end
  return true
end

-- Focus -----------------------------------------------------------------------------

local function takes_keys(entry)
  local widget = entry.widget
  return widget.handle_key ~= nil and widget.interactive ~= false and widget.disabled ~= true
    and not widget.is_menu and entry.width > 0 and entry.height > 0
end

-- The chosen widget, else the first one that takes keys. Scroll areas come last.
function Gui:focus_entry()
  local first, container = nil, nil
  for i = self.modal_from, self.count do
    local entry = self.entries[i]
    if takes_keys(entry) then
      if entry.widget == self.chosen then return entry end
      if entry.is_container then container = container or entry else first = first or entry end
    end
  end
  if self.chosen == false then return nil end
  return first or container
end

-- Returns false if there is nothing to move to.
function Gui:move_focus(step)
  local first, last, previous, following, seen = nil, nil, nil, nil, false
  local current = self:focus_entry()
  for i = self.modal_from, self.count do
    local entry = self.entries[i]
    if takes_keys(entry) and not entry.is_container then
      if entry == current then
        seen = true
      elseif seen then
        following = following or entry
      else
        previous = entry
      end
      first, last = first or entry, entry
    end
  end
  if first == last then return false end
  local entry
  if step > 0 then entry = following or first else entry = previous or last end
  self.chosen = entry.widget
  return true
end

-- Input -------------------------------------------------------------------------------

-- Calls `widget.changed` and `widget.activated`, which apps set.
-- `column` is that of a table whose cells can be selected.
local function notify(widget, before, activated, column)
  if widget._value ~= nil and widget.changed ~= nil then
    local now = widget:_value()
    if now ~= before then
      -- The value of a text box is a number that counts its changes: joining its lines for
      -- each key would be slow.
      local second
      if widget._changed_value then now, second = widget:_changed_value() end
      widget.changed(widget, now, second)
    end
  end
  if widget._notify ~= nil then widget:_notify() end
  if (activated or column) and widget.activated ~= nil then
    widget.activated(widget, activated or nil, column)
  end
end

local function send_key(widget, key, mods)
  local before = widget._value and widget:_value()
  local used, activated, column = widget:handle_key(key, mods)
  if used then notify(widget, before, activated, column) end
  return used
end

function Gui:key(key, mods)
  for i = self.count, self.modal_from, -1 do
    local widget = self.entries[i].widget
    if widget.is_menu and widget.interactive ~= false and send_key(widget, key, mods) then
      return true
    end
  end
  local entry = self:focus_entry()
  local at = entry
  while at do
    if at.widget.handle_key and send_key(at.widget, key, mods) then return true end
    at = at.container > 0 and self.entries[at.container] or nil
  end
  if key == "tab" or key == "backtab" then
    local back = key == "backtab" or mods.shift
    if not (mods.ctrl or mods.alt or mods.super) and self:move_focus(back and -1 or 1) then
      return true
    end
  end
  local modal = self.modal
  if modal then
    modal:handle_key(key)
    if modal.keypressed and modal:is_open() then modal.keypressed(modal, to_love(key), mods) end
    return true
  end
  return false
end

-- Returns true if a widget took the pasted text. Nothing behind an open dialog gets it.
function Gui:paste(text)
  local at = self:focus_entry()
  while at do
    local widget = at.widget
    if widget.handle_paste then
      local before = widget._value and widget:_value()
      if widget:handle_paste(text) then
        notify(widget, before)
        return true
      end
    end
    at = at.container > 0 and self.entries[at.container] or nil
  end
  return self.modal ~= nil
end

-- Converts a screen cell to the coordinates that the widget was drawn with. Returns nil
-- where a scroll area cuts it off.
function Gui:to_local(entry, x, y)
  if entry.container == 0 then return x, y end
  local container = self.entries[entry.container]
  x, y = self:to_local(container, x, y)
  if x == nil then return nil end
  return container.widget:to_content(x, y)
end

local function inside(entry, x, y)
  return x ~= nil and x >= entry.x and x < entry.x + entry.width
    and y >= entry.y and y < entry.y + entry.height
end

-- Whether a layer is in front of everything behind it at this place.
local function is_covered(entry, lx, ly)
  return entry.widget.covers ~= nil and entry.widget:covers(lx, ly)
end

function Gui:pressed(x, y, button)
  for i = self.count, self.modal_from, -1 do
    local entry = self.entries[i]
    local widget = entry.widget
    if widget.is_menu and widget.interactive ~= false and widget:is_open() then
      local lx, ly = self:to_local(entry, x, y)
      local used, item = false, nil
      if lx ~= nil then used, item = widget:handle_mouse(lx, ly, button) end
      if used then
        notify(widget, nil, item)
        return true
      end
    end
  end
  for place = self.count, 1, -1 do
    local i = in_front(self, place)
    local entry = self.entries[i]
    local lx, ly
    if i >= self.modal_from then lx, ly = self:to_local(entry, x, y) end
    if inside(entry, lx, ly) then
      local widget = entry.widget
      if widget.interactive ~= false and widget.handle_mouse then
        if button == "left" and takes_keys(entry) and not entry.is_container then
          self.chosen = widget
        end
        local before = widget._value and widget:_value()
        local used, activated, column = widget:handle_mouse(lx, ly, button)
        if used then
          self.grabbed, self.grabbed_entry = widget, i
          notify(widget, before, activated, column)
          return true
        end
      end
      if not entry.is_container and entry.container == 0 then break end
      -- The app still gets the click: what is on the layer may be its own drawing.
      if is_covered(entry, lx, ly) then return self.modal ~= nil end
    end
  end
  if self.modal then
    self.modal:handle_mouse(x, y, button)
    return true
  end
  return false
end

function Gui:released()
  local widget = self.grabbed
  self.grabbed = nil
  if widget and widget.handle_release then widget:handle_release() end
end

function Gui:moved(x, y)
  local widget = self.grabbed
  if widget and widget.handle_drag then
    local entry = self.entries[self.grabbed_entry]
    if entry and entry.widget == widget then
      local lx, ly = self:to_local(entry, x, y)
      if lx then
        local before = widget._value and widget:_value()
        if widget:handle_drag(lx, ly) then
          notify(widget, before)
          return
        end
      end
    end
  end
  if not self.hovers then return end
  for i = self.modal_from, self.count do
    local entry = self.entries[i]
    if entry.widget.handle_hover then
      local lx, ly = self:to_local(entry, x, y)
      entry.widget:handle_hover(lx, ly)
    end
  end
end

function Gui:wheel(x, y, dx, dy)
  for place = self.count, 1, -1 do
    local i = in_front(self, place)
    local entry = self.entries[i]
    local widget = entry.widget
    if i >= self.modal_from and (widget.handle_wheel or widget.covers)
      and widget.interactive ~= false then
      local lx, ly = self:to_local(entry, x, y)
      if inside(entry, lx, ly) then
        local before = widget._value and widget:_value()
        if widget.handle_wheel and widget:handle_wheel(dx, dy) then
          notify(widget, before)
          return true
        end
        if is_covered(entry, lx, ly) then return self.modal ~= nil end
      end
    end
  end
  return self.modal ~= nil
end

return Gui
