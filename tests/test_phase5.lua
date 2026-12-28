local function find_root()
  local script = (arg and arg[0]) or "tests/test_phase5.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/input/parser.lua", "r")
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
local Parser = require("cursed.input.parser")
local Rect = require("cursed.layout.rect")
local Layout = require("cursed.layout.layout")
local Constraint = Layout.Constraint
local Buffer = require("cursed.core.buffer")
local cell = require("cursed.core.cell")
local Color = cell.Color
local Style = cell.Style
local Frame = require("cursed.core.frame")
local Renderer = require("cursed.core.renderer")
local ImageManager = require("cursed.kgp.manager")
local Media = require("cursed.media.player")
local Block = require("cursed.widgets.block")
local Paragraph = require("cursed.widgets.paragraph")
local List = require("cursed.widgets.list")
local ListState = List.ListState
local TableWidget = require("cursed.widgets.table")
local TableState = TableWidget.TableState
local Gauge = require("cursed.widgets.gauge")
local Image = require("cursed.widgets.image")
local Video = require("cursed.widgets.video")
local posix = require("cursed.ffi.posix")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function count_plain(text, needle)
  local count = 0
  local pos = 1
  while true do
    local found = text:find(needle, pos, true)
    if not found then break end
    count = count + 1
    pos = found + #needle
  end
  return count
end

local function clear_events(events)
  for i = #events, 1, -1 do
    events[i] = nil
  end
end

local function feed_with_parser(parser, text, step, events)
  local i = 1
  local len = #text
  while i <= len do
    local last = i + step - 1
    if last > len then last = len end
    parser:feed(string.sub(text, i, last), nil, events)
    i = last + 1
  end
end

local function split_feed(text, step)
  local parser = Parser.new()
  local events = {}
  feed_with_parser(parser, text, step or 1, events)
  return parser, events
end

local function key_of(text)
  local _, events = split_feed(text, 1)
  check(#events == 1,
    "expected one key event for sequence, got " .. tostring(#events))
  local event = events[1]
  check(event.type == "key", "expected key event")
  return event
end

local function mouse_of(text)
  local _, events = split_feed(text, 1)
  check(#events == 1,
    "expected one mouse event for sequence, got " .. tostring(#events))
  local event = events[1]
  check(event.type == "mouse", "expected mouse event")
  return event
end

local function test_input_parser()
  local parser, events = split_feed("中", 1)
  check(#events == 1 and events[1].key == "中", "split 3-byte UTF-8 key")
  check(events[1].codepoint == 0x4E2D, "3-byte UTF-8 codepoint")

  parser, events = split_feed("😀", 1)
  check(#events == 1 and events[1].key == "😀", "split 4-byte UTF-8 key")
  check(events[1].codepoint == 0x1F600, "4-byte UTF-8 codepoint")

  local bytes = ffi.new("uint8_t[3]")
  bytes[0] = 0xE4
  bytes[1] = 0xB8
  bytes[2] = 0xAD
  local cdata_parser = Parser.new()
  local cdata_events = {}
  check(cdata_parser:feed(bytes, 3, cdata_events) == 1, "cdata buffer feed")
  check(cdata_events[1].key == "中", "cdata UTF-8 decode")

  parser = Parser.new()
  events = {}
  parser:feed("\xF0\x9F", nil, events)
  check(#events == 0, "incomplete UTF-8 waits for continuation")
  parser:feed("a", nil, events)
  check(#events == 1 and events[1].key == "a", "truncated UTF-8 recovers")

  parser = Parser.new()
  events = {}
  parser:feed("\xC0\xAF", nil, events)
  check(#events == 0, "overlong UTF-8 rejected")
  parser:feed("b", nil, events)
  check(#events == 1 and events[1].key == "b", "overlong UTF-8 recovers")

  parser = Parser.new()
  events = {}
  parser:feed("\xED\xA0\x80", nil, events)
  parser:feed("c", nil, events)
  check(#events == 1 and events[1].key == "c", "surrogate UTF-8 recovers")

  local event = key_of("\x1b[A")
  check(event.key == "up" and not event.ctrl and not event.alt and not event.shift,
    "CSI up")
  event = key_of("\x1b[B")
  check(event.key == "down", "CSI down")
  event = key_of("\x1b[C")
  check(event.key == "right", "CSI right")
  event = key_of("\x1b[D")
  check(event.key == "left", "CSI left")

  event = key_of("\x1b[1;5A")
  check(event.key == "up" and event.ctrl and not event.alt and not event.shift,
    "CSI ctrl+up")
  event = key_of("\x1b[1;2C")
  check(event.key == "right" and event.shift and not event.ctrl, "CSI shift+right")
  event = key_of("\x1b[1;3B")
  check(event.key == "down" and event.alt and not event.ctrl, "CSI alt+down")
  event = key_of("\x1b[1;8D")
  check(event.key == "left" and event.ctrl and event.alt and event.shift,
    "CSI all modifiers")

  event = key_of("\x1b[H")
  check(event.key == "home", "CSI H home")
  event = key_of("\x1b[F")
  check(event.key == "end", "CSI F end")
  event = key_of("\x1b[5~")
  check(event.key == "pageup", "CSI pageup")
  event = key_of("\x1b[6~")
  check(event.key == "pagedown", "CSI pagedown")
  event = key_of("\x1b[2~")
  check(event.key == "insert", "CSI insert")
  event = key_of("\x1b[3~")
  check(event.key == "delete", "CSI delete")
  event = key_of("\x1b[Z")
  check(event.key == "backtab" and event.shift, "CSI backtab")
  event = key_of("\x1b[5;2~")
  check(event.key == "pageup" and event.shift, "CSI modified pageup")

  event = key_of("\x1bOP")
  check(event.key == "f1", "SS3 f1")
  event = key_of("\x1bOQ")
  check(event.key == "f2", "SS3 f2")
  event = key_of("\x1bOR")
  check(event.key == "f3", "SS3 f3")
  event = key_of("\x1bOS")
  check(event.key == "f4", "SS3 f4")
  event = key_of("\x1bOA")
  check(event.key == "up", "SS3 up")
  event = key_of("\x1bOH")
  check(event.key == "home", "SS3 home")
  event = key_of("\x1bOF")
  check(event.key == "end", "SS3 end")

  local fkeys = {
    { "\x1b[15~", "f5" },
    { "\x1b[17~", "f6" },
    { "\x1b[18~", "f7" },
    { "\x1b[19~", "f8" },
    { "\x1b[20~", "f9" },
    { "\x1b[21~", "f10" },
    { "\x1b[23~", "f11" },
    { "\x1b[24~", "f12" },
  }
  for i = 1, #fkeys do
    event = key_of(fkeys[i][1])
    check(event.key == fkeys[i][2], "CSI F-key " .. fkeys[i][2])
  end
  event = key_of("\x1b[15;5~")
  check(event.key == "f5" and event.ctrl, "CSI modified f5")

  parser = Parser.new()
  events = {}
  parser:feed("\r\n\t\x7f\x08", nil, events)
  check(#events == 5, "special keys count")
  check(events[1].key == "enter" and events[2].key == "enter"
    and events[3].key == "tab" and events[4].key == "backspace"
    and events[5].key == "backspace", "special keys")

  clear_events(events)
  parser:feed("\1\26", nil, events)
  check(#events == 2 and events[1].key == "a" and events[1].ctrl
    and events[2].key == "z" and events[2].ctrl, "Ctrl+a..z")

  clear_events(events)
  parser:feed("\x1bx", nil, events)
  check(#events == 1 and events[1].key == "x" and events[1].alt,
    "Alt+x")

  parser = Parser.new()
  events = {}
  check(parser:feed("\x1b", nil, events) == 0, "lone ESC held")
  check(parser:has_pending_esc(), "has_pending_esc true")
  check(parser:flush_pending_esc(events) == 1, "flush pending ESC")
  check(#events == 1 and events[1].type == "key" and events[1].key == "esc",
    "flush emits esc")
  check(parser:flush_pending_esc(events) == 0, "second flush no event")
  check(not parser:has_pending_esc(), "pending ESC cleared")

  parser = Parser.new()
  events = {}
  parser:feed("\x1b", nil, events)
  check(parser:has_pending_esc(), "ESC prefix pending")
  parser:feed("x", nil, events)
  check(#events == 1 and events[1].key == "x" and events[1].alt,
    "ESC + x resolves Alt+x")
  check(not parser:has_pending_esc(), "Alt+x clears pending ESC")

  parser = Parser.new()
  events = {}
  parser:feed("\x1b[", nil, events)
  check(parser:has_pending_esc(), "CSI prefix is pending ESC")
  parser:feed("A", nil, events)
  check(#events == 1 and events[1].key == "up", "split CSI resolves up")

  parser = Parser.new()
  events = {}
  parser:feed("\x1b[", nil, events)
  check(#events == 0, "bare ESC [ holds no event while pending")
  check(parser:has_pending_esc(), "bare ESC [ is pending ESC")
  check(parser:flush_pending_esc(events) == 1, "flush bare ESC [ emits one event")
  check(#events == 1 and events[1].key == "[" and events[1].alt,
    "flush emits Alt+[")
  parser:feed("a", nil, events)
  check(#events == 2 and events[2].key == "a" and not events[2].alt,
    "Alt+[ flush does not swallow the next keypress")

  parser = Parser.new()
  events = {}
  parser:feed("\x1b[1", nil, events)
  check(parser:has_pending_esc(), "truncated CSI is pending ESC")
  check(parser:flush_pending_esc(events) == 0, "truncated CSI flush emits nothing")
  check(not parser:has_pending_esc(), "truncated CSI flush clears pending")
  parser:feed("b", nil, events)
  check(#events == 1 and events[1].key == "b",
    "truncated CSI does not swallow next key")

  local mouse = mouse_of("\x1b[<0;10;20M")
  check(mouse.kind == "down" and mouse.button == "left"
    and mouse.x == 10 and mouse.y == 20, "SGR mouse down")
  check(not mouse.shift and not mouse.alt and not mouse.ctrl, "mouse mods clear")

  mouse = mouse_of("\x1b[<0;10;20m")
  check(mouse.kind == "up" and mouse.button == "left", "SGR mouse up")
  mouse = mouse_of("\x1b[<1;11;21M")
  check(mouse.kind == "down" and mouse.button == "middle", "SGR mouse middle")
  mouse = mouse_of("\x1b[<2;11;21M")
  check(mouse.kind == "down" and mouse.button == "right", "SGR mouse right")
  mouse = mouse_of("\x1b[<32;12;22M")
  check(mouse.kind == "drag" and mouse.button == "left", "SGR mouse drag")
  mouse = mouse_of("\x1b[<35;12;22M")
  check(mouse.kind == "move" and mouse.button == "none", "SGR mouse move")
  mouse = mouse_of("\x1b[<64;5;6M")
  check(mouse.kind == "scroll_up" and mouse.button == "none", "SGR scroll up")
  mouse = mouse_of("\x1b[<65;5;6M")
  check(mouse.kind == "scroll_down" and mouse.button == "none", "SGR scroll down")
  mouse = mouse_of("\x1b[<28;7;8M")
  check(mouse.kind == "down" and mouse.button == "left"
    and mouse.shift and mouse.alt and mouse.ctrl, "SGR mouse modifiers")

  local escape_sequences = {
    "\x1b[999z",
    "\x1b[?25h",
    "\x1b[<garbageM",
    "\x1bO?",
  }
  for i = 1, #escape_sequences do
    local p = Parser.new()
    local e = {}
    p:feed(escape_sequences[i], nil, e)
  end

  parser = Parser.new()
  events = {}
  parser:feed("\x1b[" .. string.rep("1", 200) .. "A", nil, events)
  parser:feed("\x1b", nil, events)
  parser:feed("a", nil, events)
  check(events[#events] and events[#events].key == "a",
    "oversized CSI cleanly aborts and recovers")

  local data = ffi.new("uint8_t[10000]")
  local seed = 123456789
  for i = 0, 9999 do
    seed = (seed * 1103515245 + 12345) % 2147483648
    local value = math.floor(seed / 65536) % 256
    local mod = i % 293
    if mod == 0 then
      value = 0x1b
    elseif mod == 1 then
      value = 91
    elseif mod == 2 then
      value = 127
    elseif mod == 3 then
      value = 240
    elseif mod == 4 then
      value = 159
    end
    data[i] = value
  end
  parser = Parser.new()
  events = {}
  local offset = 0
  while offset < 10000 do
    local chunk = (offset % 23) + 1
    if offset + chunk > 10000 then chunk = 10000 - offset end
    parser:feed(data + offset, chunk, events)
    offset = offset + chunk
  end
  local before_a = #events
  parser:feed("a", nil, events)
  local saw_a = false
  for i = before_a + 1, #events do
    if events[i].type == "key" and events[i].key == "a" then
      saw_a = true
    end
  end
  if not saw_a then
    parser:feed("\x1b", nil, events)
    parser:feed("a", nil, events)
    check(events[#events] and events[#events].key == "a",
      "fuzz stream recovers valid key")
  end
end

local function test_layout()
  local r = Rect.new(1, 1, 10, 5)
  check(r.x == 1 and r.y == 1 and r.width == 10 and r.height == 5, "Rect.new")
  check(r:contains(1, 1) and r:contains(10, 5) and not r:contains(11, 5),
    "Rect.contains")
  check(not r:is_empty(), "Rect not empty")
  local zero = Rect.new(1, 1, -5, 0)
  check(zero.width == 0 and zero.height == 0 and zero:is_empty(), "Rect clamp")

  local inside = r:inner(1)
  check(inside.x == 2 and inside.y == 2 and inside.width == 8 and inside.height == 3,
    "Rect inner number")
  local asymmetric = r:inner({ top = 1, right = 2, bottom = 1, left = 3 })
  check(asymmetric.x == 4 and asymmetric.y == 2
    and asymmetric.width == 5 and asymmetric.height == 3, "Rect inner table")

  local overlap = r:intersection(Rect.new(5, 3, 10, 10))
  check(overlap.x == 5 and overlap.y == 3 and overlap.width == 6 and overlap.height == 3,
    "Rect intersection")
  local disjoint = r:intersection(Rect.new(30, 30, 2, 2))
  check(disjoint.width == 0 and disjoint.height == 0, "Rect disjoint intersection")

  check(Constraint.length(5).kind == "length", "Constraint.length")
  check(Constraint.percentage(50).kind == "percentage", "Constraint.percentage")
  check(Constraint.min(2).kind == "min", "Constraint.min")
  check(Constraint.max(9).kind == "max", "Constraint.max")
  check(Constraint.ratio(1, 2).kind == "ratio", "Constraint.ratio")
  check(Constraint.fill(2).kind == "fill", "Constraint.fill")

  local out = {}
  local rects, count = Layout.split(
    Rect.new(1, 1, 20, 3),
    "horizontal",
    { Constraint.length(5), Constraint.fill(1), Constraint.length(5) },
    { spacing = 1 },
    out
  )
  check(rects == out and count == 3, "split returns out_rects and count")
  check(out[1].x == 1 and out[1].width == 5, "split fixed 1")
  check(out[2].x == 7 and out[2].width == 8, "split fill")
  check(out[3].x == 16 and out[3].width == 5, "split fixed 2")
  check(out[1].height == 3 and out[2].y == 1, "split cross axis")

  Layout.split(Rect.new(1, 1, 100, 1), "horizontal",
    { Constraint.percentage(25), Constraint.percentage(75) }, nil, out)
  check(#out == 2 and out[1].width == 25 and out[2].width == 75,
    "split percentages")

  Layout.split(Rect.new(1, 1, 30, 1), "horizontal",
    { Constraint.ratio(1, 3), Constraint.ratio(2, 3) }, nil, out)
  check(#out == 2 and out[1].width == 10 and out[2].width == 20,
    "split ratios")

  Layout.split(Rect.new(1, 1, 30, 1), "horizontal",
    { Constraint.min(5), Constraint.max(10), Constraint.fill(1) }, nil, out)
  check(#out == 3 and out[1].width == 5 and out[2].width == 10
    and out[3].width == 15, "split min/max/fill")

  Layout.split(Rect.new(1, 1, 10, 1), "horizontal",
    { Constraint.fill(1), Constraint.fill(1), Constraint.fill(1) }, nil, out)
  check(out[1].width == 4 and out[2].width == 3 and out[3].width == 3,
    "deterministic equal fill remainder")

  local first_distribution = { out[1].width, out[2].width, out[3].width }
  Layout.split(Rect.new(1, 1, 10, 1), "horizontal",
    { Constraint.fill(1), Constraint.fill(1), Constraint.fill(1) }, nil, out)
  check(out[1].width == first_distribution[1]
    and out[2].width == first_distribution[2]
    and out[3].width == first_distribution[3], "fill distribution stable")

  Layout.split(Rect.new(1, 1, 10, 1), "horizontal",
    { Constraint.fill(1), Constraint.fill(2) }, nil, out)
  check(out[1].width == 3 and out[2].width == 7, "weighted fill remainder")

  Layout.split(Rect.new(1, 1, 11, 1), "horizontal",
    { Constraint.fill(1), Constraint.fill(1) }, nil, out)
  check(out[1].width == 6 and out[2].width == 5, "fill equal odd remainder")

  Layout.split(Rect.new(1, 1, 20, 5), "horizontal",
    { Constraint.fill(1), Constraint.fill(1) },
    { margin = 1, spacing = 1 }, out)
  check(out[1].x == 2 and out[1].y == 2 and out[1].height == 3, "margin origin")
  check(out[1].width == 9 and out[2].width == 8 and out[2].x == 12,
    "margin + spacing fill")

  Layout.split(Rect.new(1, 1, 12, 10), "vertical",
    { Constraint.length(2), Constraint.fill(1), Constraint.length(1) },
    { spacing = 1 }, out)
  check(out[1].y == 1 and out[1].height == 2 and out[1].width == 12, "vertical 1")
  check(out[2].y == 4 and out[2].height == 5, "vertical fill")
  check(out[3].y == 10 and out[3].height == 1, "vertical 2")

  local first_slot = out[1]
  Layout.split(Rect.new(2, 2, 8, 2), "horizontal",
    { Constraint.length(3), Constraint.fill(1) }, nil, out)
  check(#out == 2, "out_rects resized down")
  check(out[1] == first_slot, "out_rects slot reused")
  check(out[1].x == 2 and out[1].width == 3, "out_rects updated in place")

  Layout.split(Rect.new(1, 1, 0, 0), "horizontal",
    { Constraint.fill(1), Constraint.length(5) }, nil, out)
  check(#out == 2 and out[1].width == 0 and out[2].width == 0,
    "0x0 split yields zero sizes")

  Layout.split(Rect.new(1, 1, 1, 1), "horizontal",
    { Constraint.fill(1), Constraint.fill(1) }, { spacing = 5 }, out)
  check(#out == 2 and out[1].width == 0 and out[2].width == 0,
    "tiny 1x1 split deterministic")

  Layout.split(Rect.new(-5, -5, 2, 1), "horizontal",
    { Constraint.fill(1), Constraint.fill(1) }, { spacing = 4 }, out)
  check(out[1].width >= 0 and out[2].width >= 0
    and out[1].height >= 0 and out[2].height >= 0,
    "negative rect split non-negative")

  Layout.split(Rect.new(1, 1, 5, 1), "horizontal",
    { Constraint.length(10), Constraint.length(10) }, nil, out)
  check(out[1].width == 5 and out[2].width == 0,
    "oversized fixed constraints shrink deterministically")

  local outer = {}
  Layout.split(Rect.new(1, 1, 20, 10), "horizontal",
    { Constraint.length(8), Constraint.fill(1) }, nil, outer)
  local nested = {}
  Layout.split(outer[2], "vertical",
    { Constraint.length(3), Constraint.fill(1) }, nil, nested)
  check(outer[2].x == 9 and outer[2].width == 12, "nested horizontal parent")
  check(nested[1].x == 9 and nested[1].y == 1 and nested[1].width == 12
    and nested[1].height == 3, "nested vertical child")
  check(nested[2].y == 4 and nested[2].height == 7, "nested vertical remainder")
end

local function make_frame(width, height, cell_px)
  local buffer = Buffer.new(width, height)
  local frame = Frame.new({
    buffer = buffer,
    area = Rect.new(1, 1, width, height),
    cell_px = cell_px or { w = 8, h = 16 },
  })
  return frame, buffer
end

local function cell_string(buffer, x, y)
  local c = buffer:get_cell(x, y)
  if not c then return "" end
  local len = tonumber(c.ch_len) or 0
  if len <= 0 then return " " end
  local bytes = {}
  for i = 0, len - 1 do
    bytes[#bytes + 1] = string.char(c.ch[i])
  end
  return table.concat(bytes)
end

local function row_text(buffer, y, x1, x2)
  local parts = {}
  for x = x1, x2 do
    parts[#parts + 1] = cell_string(buffer, x, y)
  end
  return table.concat(parts)
end

local function test_block_widget()
  local frame, buffer = make_frame(12, 5)
  local block = Block.new({
    title = "T",
    title_align = "left",
    borders = "all",
    border_type = "rounded",
    style = { fg = 0x111111, bg = 0x222222 },
    border_style = { fg = 0x333333, bg = 0x444444 },
    title_style = { fg = 0x555555, bg = 0x666666 },
  })
  frame:render_widget(block, Rect.new(1, 1, 12, 5))
  check(cell_string(buffer, 1, 1) == "╭", "rounded top-left")
  check(cell_string(buffer, 12, 1) == "╮", "rounded top-right")
  check(cell_string(buffer, 1, 5) == "╰", "rounded bottom-left")
  check(cell_string(buffer, 12, 5) == "╯", "rounded bottom-right")
  check(cell_string(buffer, 1, 2) == "│", "rounded vertical")
  check(cell_string(buffer, 6, 1) == "─", "rounded horizontal")
  check(cell_string(buffer, 2, 1) == "T", "block title left")
  local border_cell = buffer:get_cell(6, 1)
  check(border_cell.fg == 0x333333 and border_cell.bg == 0x444444, "border style")
  local title_cell = buffer:get_cell(2, 1)
  check(title_cell.fg == 0x555555 and title_cell.bg == 0x666666, "title style")
  local bg_cell = buffer:get_cell(4, 3)
  check(bg_cell.fg == 0x111111 and bg_cell.bg == 0x222222, "block style fill")

  local inner = block:inner(Rect.new(1, 1, 12, 5))
  check(inner.x == 2 and inner.y == 2 and inner.width == 10 and inner.height == 3,
    "block inner")

  local center_block = Block.new({ title = "Hi", title_align = "center", borders = "all" })
  frame:render_widget(center_block, Rect.new(1, 1, 12, 3))
  check(cell_string(buffer, 1 + 1 + math.floor((10 - 2) / 2), 1) == "H",
    "center title start")

  local right_block = Block.new({ title = "R", title_align = "right", borders = "all" })
  frame:render_widget(right_block, Rect.new(1, 1, 12, 3))
  check(cell_string(buffer, 11, 1) == "R", "right title")

  local plain = Block.new({ borders = "all", border_type = "double" })
  frame:render_widget(plain, Rect.new(1, 1, 6, 3))
  check(cell_string(buffer, 1, 1) == "╔" and cell_string(buffer, 6, 1) == "╗",
    "double border")
  check(cell_string(buffer, 1, 3) == "╚" and cell_string(buffer, 6, 3) == "╝",
    "double bottom border")

  local thick = Block.new({ borders = Block.BORDER_TOP + Block.BORDER_LEFT, border_type = "thick" })
  frame:render_widget(thick, Rect.new(1, 1, 6, 3))
  check(cell_string(buffer, 1, 1) == "┏" and cell_string(buffer, 2, 1) == "━",
    "thick border mask")

  local none = Block.new({ borders = "none" })
  buffer:clear()
  frame:render_widget(none, Rect.new(1, 1, 6, 3))
  check(cell_string(buffer, 1, 1) == " ", "no border")
  check(none:inner(Rect.new(1, 1, 6, 3)).width == 6, "no border inner")

  frame:render_widget(block, Rect.new(1, 1, 1, 1))
  local tiny_inner = block:inner(Rect.new(1, 1, 1, 1))
  check(tiny_inner.width == 0 and tiny_inner.height == 0, "1x1 block inner empty")
  frame:render_widget(block, Rect.new(1, 1, 0, 0))
  frame:render_widget(block, Rect.new(-5, -5, 2, 2))
end

local function test_paragraph_widget()
  local frame, buffer = make_frame(12, 5)
  local p = Paragraph.new({ text = "hello\nworld" })
  frame:render_widget(p, Rect.new(1, 1, 10, 3))
  check(row_text(buffer, 1, 1, 5) == "hello", "paragraph plain line 1")
  check(row_text(buffer, 2, 1, 5) == "world", "paragraph plain line 2")

  local fg1 = Color.rgb(255, 0, 0)
  local fg2 = Color.rgb(0, 0, 255)
  local styled = Paragraph.new({
    lines = {
      {
        spans = {
          { text = "A", style = { fg = fg1 } },
          { text = "B", style = { fg = fg2 } },
        },
      },
    },
  })
  frame:render_widget(styled, Rect.new(1, 1, 10, 2))
  check(cell_string(buffer, 1, 1) == "A" and cell_string(buffer, 2, 1) == "B",
    "paragraph spans text")
  check(buffer:get_cell(1, 1).fg == fg1 and buffer:get_cell(2, 1).fg == fg2,
    "paragraph span styles")

  local wrap = Paragraph.new({ text = "abcdefgh", wrap = true })
  frame:render_widget(wrap, Rect.new(1, 1, 4, 3))
  check(row_text(buffer, 1, 1, 4) == "abcd", "paragraph wrap line 1")
  check(row_text(buffer, 2, 1, 4) == "efgh", "paragraph wrap line 2")

  local nowrap = Paragraph.new({ text = "abcdefgh", wrap = false })
  buffer:clear()
  frame:render_widget(nowrap, Rect.new(1, 1, 4, 2))
  check(row_text(buffer, 1, 1, 4) == "abcd", "paragraph no-wrap clips")
  check(cell_string(buffer, 1, 2) == " ", "paragraph no-wrap second line blank")

  local center = Paragraph.new({ text = "ab", align = "center" })
  frame:render_widget(center, Rect.new(1, 1, 6, 1))
  check(cell_string(buffer, 3, 1) == "a" and cell_string(buffer, 4, 1) == "b",
    "paragraph center align")
  local right = Paragraph.new({ text = "ab", align = "right" })
  frame:render_widget(right, Rect.new(1, 1, 6, 1))
  check(cell_string(buffer, 5, 1) == "a" and cell_string(buffer, 6, 1) == "b",
    "paragraph right align")

  local scroll = Paragraph.new({ lines = { "l1", "l2", "l3", "l4" }, scroll_y = 2 })
  frame:render_widget(scroll, Rect.new(1, 1, 6, 2))
  check(cell_string(buffer, 1, 1) == "l" and cell_string(buffer, 2, 1) == "3",
    "paragraph scroll row 1")
  check(cell_string(buffer, 1, 2) == "l" and cell_string(buffer, 2, 2) == "4",
    "paragraph scroll row 2")
  scroll.scroll_y = 1
  frame:render_widget(scroll, Rect.new(1, 1, 6, 2))
  check(cell_string(buffer, 2, 1) == "2" and cell_string(buffer, 2, 2) == "3",
    "paragraph dynamic scroll")

  local bordered = Paragraph.new({
    text = "X",
    block = { title = "P", borders = "all" },
  })
  frame:render_widget(bordered, Rect.new(1, 1, 8, 3))
  check(cell_string(buffer, 1, 1) == "┌" and cell_string(buffer, 2, 2) == "X",
    "paragraph with block")

  local invalid = Paragraph.new({ text = "\255\xC0 abc中", wrap = true })
  frame:render_widget(invalid, Rect.new(1, 1, 4, 2))
  local wide = Paragraph.new({ text = "中文测试", wrap = true })
  frame:render_widget(wide, Rect.new(1, 1, 4, 3))
  frame:render_widget(wide, Rect.new(1, 1, 0, 0))
  frame:render_widget(wide, Rect.new(1, 1, 1, 1))
end

local function test_list_widget()
  local frame, buffer = make_frame(12, 6)
  local items = { "one", "two", "three", "four", "five" }
  local highlight = { fg = 0xAA0000, bg = 0x00BB00 }
  local list = List.new({
    items = items,
    highlight_style = highlight,
    highlight_symbol = "> ",
  })
  local state = ListState.new({ selected = 1 })
  frame:render_stateful_widget(list, Rect.new(1, 1, 10, 3), state)
  check(state.item_count == 5, "list state item count")
  check(state.offset == 0, "list initial offset")
  check(cell_string(buffer, 1, 1) == ">" and cell_string(buffer, 2, 1) == " ",
    "list highlight symbol")
  check(row_text(buffer, 1, 3, 5) == "one", "list first item")
  check(buffer:get_cell(1, 1).fg == 0xAA0000
    and buffer:get_cell(1, 1).bg == 0x00BB00, "list highlight style")

  state.selected = 4
  frame:render_stateful_widget(list, Rect.new(1, 1, 10, 3), state)
  check(state.offset == 1, "list auto scroll offset")
  check(row_text(buffer, 1, 3, 5) == "two", "list scrolled row 1")
  check(row_text(buffer, 3, 3, 6) == "four", "list scrolled selected row")
  check(cell_string(buffer, 1, 3) == ">", "list selected symbol")

  state:select_next()
  check(state.selected == 5, "list select_next")
  state:select_next()
  check(state.selected == 5, "list select_next clamps")
  state:select_prev()
  check(state.selected == 4, "list select_prev")
  local inner_rect = Rect.new(1, 1, 10, 3)
  local clicked = state:select_at_click(inner_rect, 2)
  check(clicked == 3, "list select_at_click index")
  check(state.selected == 3, "list select_at_click selection")
  state:select_at_click(inner_rect, 99)
  check(state.selected == 3, "list click outside ignored")

  local bordered = List.new({
    items = { "a", "b" },
    block = { title = "L", borders = "all", border_type = "rounded" },
  })
  local bstate = ListState.new({ selected = 1 })
  frame:render_stateful_widget(bordered, Rect.new(1, 1, 10, 4), bstate)
  check(cell_string(buffer, 1, 1) == "╭" and cell_string(buffer, 2, 2) == "a",
    "list with block")

  frame:render_stateful_widget(list, Rect.new(1, 1, 0, 0), state)
  frame:render_stateful_widget(list, Rect.new(1, 1, 1, 1), state)
  local empty = List.new({ items = {} })
  frame:render_widget(empty, Rect.new(1, 1, 5, 2))
end

local function test_table_widget()
  local frame, buffer = make_frame(14, 6)
  local header = { { text = "Name", style = { fg = 0x010203 } }, "Value" }
  local rows = {
    { "alpha", "1" },
    { "beta", "2" },
    { "gamma", "3" },
    { "delta", "4" },
    { { text = "eps", style = { fg = 0xABCDEF } }, "5" },
  }
  local highlight = { fg = 0x112233, bg = 0x445566 }
  local table_widget = TableWidget.new({
    header = header,
    rows = rows,
    widths = { Constraint.length(5), Constraint.fill(1) },
    column_spacing = 1,
    highlight_style = highlight,
  })
  local state = TableState.new({ selected = 1 })
  frame:render_stateful_widget(table_widget, Rect.new(1, 1, 14, 4), state)
  check(row_text(buffer, 1, 1, 4) == "Name", "table header column 1")
  check(row_text(buffer, 1, 7, 11) == "Value", "table header column 2")
  check(buffer:get_cell(1, 1).fg == 0x010203, "table header cell style")
  check(row_text(buffer, 2, 1, 5) == "alpha", "table row 1")
  check(row_text(buffer, 2, 7, 7) == "1", "table row 1 value")
  check(buffer:get_cell(1, 2).fg == 0x112233
    and buffer:get_cell(1, 2).bg == 0x445566, "table highlight row style")

  state.selected = 5
  frame:render_stateful_widget(table_widget, Rect.new(1, 1, 14, 4), state)
  check(state.offset == 2, "table auto scroll offset")
  check(row_text(buffer, 2, 1, 5) == "gamma", "table scrolled first data row")
  check(row_text(buffer, 4, 1, 3) == "eps", "table scrolled selected row")
  check(buffer:get_cell(1, 4).fg == 0xABCDEF, "table cell style override")

  state:select_prev()
  check(state.selected == 4, "table select_prev")
  state:select_next()
  check(state.selected == 5, "table select_next clamps")
  local clicked = state:select_at_click(Rect.new(1, 1, 14, 4), 3)
  check(clicked == 4 and state.selected == 4, "table select_at_click with header")

  local bordered = TableWidget.new({
    header = { "A", "B" },
    rows = { { "1", "2" } },
    widths = { Constraint.fill(1), Constraint.fill(1) },
    block = { title = "T", borders = "all" },
  })
  frame:render_widget(bordered, Rect.new(1, 1, 12, 5))
  check(cell_string(buffer, 1, 1) == "┌" and cell_string(buffer, 2, 2) == "A",
    "table with block")

  frame:render_stateful_widget(table_widget, Rect.new(1, 1, 0, 0), state)
  frame:render_stateful_widget(table_widget, Rect.new(1, 1, 1, 1), state)
  local empty = TableWidget.new({ header = { "H" }, rows = {} })
  frame:render_widget(empty, Rect.new(1, 1, 5, 2))
end

local function test_gauge_widget()
  local frame, buffer = make_frame(12, 4)
  local gauge = Gauge.new({
    ratio = 0.55,
    gauge_style = { fg = 0x00FF00, bg = 0x001122 },
    style = { fg = 0x111111, bg = 0x334455 },
  })
  frame:render_widget(gauge, Rect.new(1, 1, 10, 1))
  for x = 1, 5 do
    check(cell_string(buffer, x, 1) == "█", "gauge full cell " .. x)
  end
  check(cell_string(buffer, 6, 1) == "▌", "gauge fractional cell")
  check(cell_string(buffer, 7, 1) == " ", "gauge unfilled cell")
  check(buffer:get_cell(1, 1).fg == 0x00FF00
    and buffer:get_cell(1, 1).bg == 0x001122, "gauge filled style")
  check(buffer:get_cell(7, 1).bg == 0x334455 and buffer:get_cell(7, 1).fg == 0x111111,
    "gauge base style")

  local labeled = Gauge.new({ ratio = 0.25, label = "L" })
  frame:render_widget(labeled, Rect.new(1, 1, 10, 1))
  check(cell_string(buffer, 5, 1) == "L", "gauge centered label")
  check(cell_string(buffer, 1, 1) == "█", "gauge label does not break bar")

  gauge.ratio = -1
  frame:render_widget(gauge, Rect.new(1, 1, 10, 1))
  check(cell_string(buffer, 1, 1) == " ", "gauge clamps below zero")
  gauge.ratio = 2
  frame:render_widget(gauge, Rect.new(1, 1, 10, 1))
  check(cell_string(buffer, 10, 1) == "█", "gauge clamps above one")
  gauge.ratio = 0 / 0
  frame:render_widget(gauge, Rect.new(1, 1, 10, 1))
  check(cell_string(buffer, 1, 1) == " ", "gauge NaN safe")

  local block_gauge = Gauge.new({
    ratio = 0.5,
    block = { title = "G", borders = "all" },
  })
  frame:render_widget(block_gauge, Rect.new(1, 1, 10, 3))
  check(cell_string(buffer, 1, 1) == "┌" and cell_string(buffer, 2, 2) == "█",
    "gauge with block")

  frame:render_widget(gauge, Rect.new(1, 1, 0, 0))
  frame:render_widget(gauge, Rect.new(1, 1, 1, 1))
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function generate_assets()
  local base = os.getenv("TMPDIR") or "/tmp"
  local pipe = io.popen("mktemp -d " .. shell_quote(base .. "/cursed_phase5.XXXXXX"))
  if not pipe then error("failed to create temp dir") end
  local tmp_dir = pipe:read("*l")
  pipe:close()
  if not tmp_dir or tmp_dir == "" then error("mktemp -d returned empty path") end
  local mp4 = tmp_dir .. "/test.mp4"
  local png = tmp_dir .. "/test.png"
  local function run(cmd)
    local status = os.execute(cmd)
    if status ~= true and status ~= 0 then
      os.execute("rm -rf " .. shell_quote(tmp_dir))
      error("command failed: " .. cmd)
    end
  end
  run("ffmpeg -y -loglevel error -f lavfi -i "
    .. "'testsrc=duration=1:size=64x64:rate=15' "
    .. "-pix_fmt yuv420p " .. shell_quote(mp4))
  run("ffmpeg -y -loglevel error -f lavfi -i 'color=c=red:s=32x32' "
    .. "-frames:v 1 " .. shell_quote(png))
  return mp4, png, tmp_dir
end

local function test_renderer_and_frame()
  local output = {}
  local function sink(ptr, len)
    output[#output + 1] = ffi.string(ptr, len)
  end
  local renderer = Renderer.new(8, 3, sink)
  local first_frame = renderer.frame
  check(first_frame ~= nil, "renderer has reusable frame")
  check(first_frame.buffer == renderer.curr, "frame.buffer wired")
  check(first_frame.area.x == 1 and first_frame.area.width == 8, "frame initial area")

  local fake_terminal = {
    get_size = function()
      return 12, 30, 240, 480
    end,
  }
  local seen_area_width = 0
  local seen_cell_w = 0
  local seen_cell_h = 0
  local same_frame = false
  local function draw_fn(frame)
    same_frame = (frame == first_frame)
    seen_area_width = frame.area.width
    seen_cell_w = frame.cell_px.w
    seen_cell_h = frame.cell_px.h
    frame.buffer:set_string(1, 1, "ok", 0, 0, 0, 2)
  end
  renderer:draw(fake_terminal, draw_fn)
  check(same_frame, "Renderer:draw reuses Frame")
  check(seen_area_width == 30 and seen_cell_w == 8 and seen_cell_h == 40,
    "Renderer:draw updates area and cell_px from terminal")
  local combined = table.concat(output)
  check(combined:find(Renderer.SYNC_BEGIN, 1, true) ~= nil, "draw emits sync begin")
  check(combined:find(Renderer.SYNC_END, 1, true) ~= nil, "draw emits sync end")

  output = {}
  renderer:draw({ cols = 10, rows = 4, xpixel = 100, ypixel = 80 }, function(frame)
    check(frame.area.width == 10 and frame.area.height == 4, "size table area")
    check(frame.cell_px.w == 10 and frame.cell_px.h == 20, "size table cell_px")
    frame.buffer:set_string(1, 1, "x", 0, 0, 0, 1)
  end)
  check(renderer.width == 10 and renderer.height == 4, "draw resizes renderer")
  check(renderer.frame == first_frame, "draw resize keeps Frame object")

  output = {}
  renderer:draw({ cols = 10, rows = 4, xpixel = 0, ypixel = 0 }, function(frame)
    check(frame.cell_px.w == 8 and frame.cell_px.h == 16, "fallback cell_px")
  end)

  output = {}
  renderer:enable_mouse()
  check(table.concat(output) == Renderer.MOUSE_ENABLE, "enable_mouse sequence")
  output = {}
  renderer:disable_mouse()
  check(table.concat(output) == Renderer.MOUSE_DISABLE, "disable_mouse sequence")

  output = {}
  renderer:enable_mouse()
  output = {}
  renderer:exit_alt_screen()
  local exit_out = table.concat(output)
  check(exit_out == Renderer.MOUSE_DISABLE .. Renderer.ALT_SCREEN_EXIT,
    "exit_alt_screen disables mouse first")

  output = {}
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  renderer:set_image_manager(manager)
  renderer:enable_mouse()
  output = {}
  renderer:teardown()
  local teardown_out = table.concat(output)
  check(teardown_out:find(Renderer.MOUSE_DISABLE, 1, true) ~= nil,
    "teardown disables mouse")
  check(teardown_out:find(Renderer.CURSOR_SHOW, 1, true) ~= nil,
    "teardown shows cursor")
  check(teardown_out:find(Renderer.ALT_SCREEN_EXIT, 1, true) ~= nil,
    "teardown exits alt screen")
end

local function test_image_widget(mp4, png)
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local frame = make_frame(20, 10, { w = 8, h = 16 })
  frame.image_manager = manager

  local rgba = ffi.new("uint8_t[?]", 64 * 32 * 4)
  for i = 0, 64 * 32 * 4 - 1 do rgba[i] = 200 end
  local image_id = assert(manager:upload_rgba(rgba, 64, 32))
  manager:diff_and_emit()

  local image = Image.new({
    image_id = image_id,
    fit = "contain",
    z = -2,
    offset_x = 1,
    block = { title = "I", borders = "all" },
    src_width = 64,
    src_height = 32,
  })
  frame:render_widget(image, Rect.new(1, 1, 20, 10))
  local placement = manager.curr_placements[#manager.curr_placements]
  check(placement ~= nil, "image placement created")
  check(placement.x == 3 and placement.y == 2, "image placement offset")
  check(placement.cols == 18 and placement.rows == 5, "image contain dimensions")
  check(placement.z == -2, "image z-index")
  manager.curr_placements = {}
  manager.prev_placements = {}

  local stretch = Image.new({
    image_id = image_id,
    fit = "stretch",
    offset_y = 1,
    src_width = 64,
    src_height = 32,
  })
  frame:render_widget(stretch, Rect.new(1, 2, 10, 5))
  placement = manager.curr_placements[#manager.curr_placements]
  check(placement.x == 1 and placement.y == 3, "image stretch offset")
  check(placement.cols == 10 and placement.rows == 5, "image stretch dimensions")
  manager.curr_placements = {}

  local from_file, err = Image.from_file(png, manager, {
    fit = "stretch",
    z = 3,
  })
  check(from_file ~= nil, "Image.from_file failed: " .. tostring(err))
  check(from_file.image_id ~= nil and from_file.src_width == 32
    and from_file.src_height == 32, "Image.from_file metadata")
  frame:render_widget(from_file, Rect.new(1, 1, 8, 4))
  placement = manager.curr_placements[#manager.curr_placements]
  check(placement ~= nil and placement.cols == 8 and placement.rows == 4,
    "Image.from_file placement")
  check(placement.z == 3, "Image.from_file z")
  local diff = manager:diff_and_emit()
  check(diff:find("t=d", 1, true) ~= nil, "Image.from_file upload emitted")

  frame:render_widget(image, Rect.new(1, 1, 0, 0))
  frame:render_widget(image, Rect.new(1, 1, 1, 1))
end

local function test_video_widget(mp4)
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  local player = assert(Media.VideoPlayer.open(mp4, manager, {
    target_w = 64,
    target_h = 64,
    loop = true,
  }))
  manager:diff_and_emit()

  local frame = make_frame(12, 8, { w = 8, h = 16 })
  frame.image_manager = manager
  local widget = Video.new({
    fit = "contain",
    z = 2,
    block = { title = "V", borders = "all", border_type = "rounded" },
  })

  local resize_count = 0
  local original_resize = player.resize
  player.resize = function(self, w, h)
    resize_count = resize_count + 1
    return original_resize(self, w, h)
  end

  frame:render_stateful_widget(widget, Rect.new(1, 1, 12, 8), player)
  check(resize_count == 0, "video first render is capped at the source size")
  check(player.width == 64 and player.height == 64,
    "video interior pixel target")
  local placement = manager.curr_placements[#manager.curr_placements]
  check(placement ~= nil, "video placement exists")
  check(placement.x == 2 and placement.y == 2, "video placement in block")
  check(placement.z == 2, "video placement z")
  check(placement.cols == 10 and placement.rows == 5,
    "video contain dimensions")
  manager.curr_placements = {}

  frame:render_stateful_widget(widget, Rect.new(1, 1, 12, 8), player)
  check(resize_count == 0, "video steady frame skips resize")
  placement = manager.curr_placements[#manager.curr_placements]
  check(placement ~= nil and placement.cols == 10 and placement.rows == 5,
    "video steady placement")
  manager.curr_placements = {}

  frame:render_stateful_widget(widget, Rect.new(1, 1, 8, 5), player)
  check(resize_count == 1, "video resize on rect change")
  check(player.width == 6 * 8 and player.height == 3 * 16,
    "video resized target pixels")
  placement = manager.curr_placements[#manager.curr_placements]
  check(placement ~= nil and placement.cols == 6, "video resized placement")
  manager.curr_placements = {}

  frame:render_stateful_widget(widget, Rect.new(1, 1, 0, 0), player)
  frame:render_stateful_widget(widget, Rect.new(1, 1, 1, 1), player)

  player:close()
  manager:diff_and_emit()

  local fake = {
    width = 100,
    height = 100,
    resize_calls = 0,
    place_calls = 0,
    resize = function(self, w, h)
      self.resize_calls = self.resize_calls + 1
      self.width = w
      self.height = h
      return true
    end,
    place = function(self, x, y, cols, rows, opts)
      self.place_calls = self.place_calls + 1
      return true
    end,
  }
  local fake_frame = make_frame(10, 4, { w = 9, h = 18 })
  local fake_widget = Video.new({ fit = "stretch" })
  fake_frame:render_stateful_widget(fake_widget, Rect.new(1, 1, 10, 4), fake)
  check(fake.resize_calls == 1 and fake.width == 90 and fake.height == 72,
    "fake video resize once")
  fake_frame:render_stateful_widget(fake_widget, Rect.new(1, 1, 10, 4), fake)
  check(fake.resize_calls == 1, "fake video resize debounced")
  check(fake.place_calls == 2, "fake video placed twice")
end

local function test_phase5_benchmark()
  local received = 0
  local function sink(ptr, len)
    received = received + len
  end
  local renderer = Renderer.new(80, 24, sink)

  local outer_block = Block.new({ title = "Cursed Phase 5", border_type = "rounded" })
  local paragraph = Paragraph.new({
    text = "Immediate-mode TUI engine with deterministic layout and widgets.",
    wrap = true,
  })
  local list = List.new({
    items = { "Dashboard", "Media", "Images", "Metrics", "Logs", "Settings" },
    highlight_symbol = "> ",
  })
  local list_state = ListState.new({ selected = 2 })
  local table_widget = TableWidget.new({
    header = { "Metric", "Value" },
    rows = {
      { "FPS", "60.0" },
      { "Frame", "0.5ms" },
      { "Layout", "0.1ms" },
      { "GC", "0KB" },
    },
    widths = { Constraint.length(10), Constraint.fill(1) },
    column_spacing = 1,
  })
  local table_state = TableState.new({ selected = 1 })
  local gauge = Gauge.new({ ratio = 0.65, label = "65%" })

  local vertical_constraints = {
    Constraint.length(1),
    Constraint.fill(1),
    Constraint.length(2),
  }
  local horizontal_constraints = {
    Constraint.length(22),
    Constraint.fill(1),
  }
  local right_constraints = {
    Constraint.fill(1),
    Constraint.length(1),
    Constraint.length(4),
  }
  local vertical_rects = {}
  local horizontal_rects = {}
  local right_rects = {}
  local vertical_opts = { spacing = 1 }
  local horizontal_opts = { spacing = 1 }
  local right_opts = { spacing = 1 }

  local bench_size = { cols = 80, rows = 24, xpixel = 800, ypixel = 480 }
  local bench_inner = { x = 0, y = 0, width = 0, height = 0 }
  local function draw_fn(frame)
    frame:render_widget(outer_block, frame.area)
    local inner = outer_block:inner(frame.area, bench_inner)
    Layout.split(inner, "vertical", vertical_constraints, vertical_opts, vertical_rects)
    Layout.split(vertical_rects[2], "horizontal", horizontal_constraints,
      horizontal_opts, horizontal_rects)
    Layout.split(horizontal_rects[2], "vertical", right_constraints,
      right_opts, right_rects)

    frame:render_widget(paragraph, vertical_rects[1])
    frame:render_stateful_widget(list, horizontal_rects[1], list_state)
    frame:render_stateful_widget(table_widget, right_rects[1], table_state)
    frame:render_widget(gauge, right_rects[2])
    frame:render_widget(paragraph, vertical_rects[3])
  end

  -- Compiled traces are GC memory (up to ~65 KB here), so the JIT has to settle
  -- before the measurement or its late traces look like a leak.
  for _ = 1, 10000 do
    renderer:draw(bench_size, draw_fn)
  end
  collectgarbage("collect")
  local before_kb = collectgarbage("count")
  local start = posix.monotonic_sec()
  local iterations = 10000
  for _ = 1, iterations do
    renderer:draw(bench_size, draw_fn)
  end
  local elapsed = posix.monotonic_sec() - start
  collectgarbage("collect")
  local after_kb = collectgarbage("count")
  local growth_kb = after_kb - before_kb
  local avg_us = elapsed * 1000000 / iterations
  print(string.format(
    "[BENCH] phase5 dashboard: frames=%d time=%.4fs avg=%.1fus/frame lua_gc_growth=%.1fKB",
    iterations, elapsed, avg_us, growth_kb
  ))
  check(elapsed > 0, "benchmark elapsed positive")
  check(growth_kb < 64,
    "phase5 steady-state Lua GC growth too high: " .. tostring(growth_kb) .. "KB")
  check(received >= 0, "benchmark sink sanity")
end

local mp4_path, png_path, tmp_dir = generate_assets()

local ok, err = xpcall(function()
  test_input_parser()
  test_layout()
  test_block_widget()
  test_paragraph_widget()
  test_list_widget()
  test_table_widget()
  test_gauge_widget()
  test_renderer_and_frame()
  test_image_widget(mp4_path, png_path)
  test_video_widget(mp4_path)
  test_phase5_benchmark()
end, debug.traceback)

os.remove(mp4_path)
os.remove(png_path)
os.execute("rm -rf " .. shell_quote(tmp_dir))

if not ok then
  error(err, 0)
end

print("[PASS] test_phase5.lua")
return true
