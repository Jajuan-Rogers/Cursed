-- Widget showcase. Route: globals, modal, menu, then the active tab.
local tui = require("cursed")

local ROWS, NOTES = 60, 36
local MODES = { "halfblock", "sextant", "braille", "block", "ascii" }
local MODE_H = { halfblock = 4, sextant = 3, braille = 2, block = 7, ascii = 7 }
local BACKENDS = { "auto", "pixel", "sextant", "halfblock", "braille", "ascii" }
local HINT = "C-q F10 quit  F1-4 tab  F9 menu  o dialog  m/b/d pie  Tab focus  q quit"
local NO_MODS = { ctrl = false, alt = false, shift = false, super = false }
local row_hit, row_line, row_off, row_on, note_line = {}, {}, {}, {}, {}
for i = 1, ROWS do
  local label = string.format("item %02d", i)
  row_off[i], row_on[i] = "[ ] " .. label, "[x] " .. label
  row_hit[i] = (i % 7 == 0)
  row_line[i] = row_hit[i] and row_on[i] or row_off[i]
end
for i = 1, NOTES do note_line[i] = string.format("line %02d   nested scroll text", i) end

local function nr() return { x = 1, y = 1, width = 1, height = 1 } end
local R = {
  menu = nr(), tabs = nr(), hint = nr(), body = nr(),
  t1h = nr(), t1head = nr(), t1side = nr(), t1pie = nr(),
  t2tree = nr(), t2sc = nr(), t2bar = nr(), t3t = nr(), t4r = nr(),
  cb = { nr(), nr(), nr(), nr() },
}
local S = {
  tab = 1, mx = 1, my = 1, cb = 1, tree_focus = true, mode_i = 1, back_i = 1,
  mode = "halfblock", backend = "auto", donut = "off", hover_n = "-",
  hover_v = "0", hover_p = "0", hiv = 0, hip = 0, tree_sel = "-",
  scroll_sel = 1, scroll_s = "1", scroll_n = 1, mf = 1,
  term_alive = true, term_code = nil, term_code_s = "-", pie_t = 0,
}
local pie_ready = false
local menu, tabs, header, pie, tree, scroll, vbar, term, repl, modal
local modal_pie, modal_scroll, mcb_a, mcb_b, mclose
local cbs = {}

local function place(r, x, y, w, h)
  if w < 0 then w = 0 end
  if h < 0 then h = 0 end
  r.x, r.y, r.width, r.height = x, y, w, h
end
local function inside(x, y, r)
  return r.width >= 1 and r.height >= 1 and x >= r.x and y >= r.y
    and x < r.x + r.width and y < r.y + r.height
end
local function box(g, w, r)
  if w ~= nil and r.width >= 4 and r.height >= 3 then g.draw(w, r) end
end
local function cell(g, w, r)
  if w ~= nil and r.width >= 1 and r.height >= 1 then g.draw(w, r) end
end
local function focus_cb(i)
  if i < 1 then i = 4 elseif i > 4 then i = 1 end
  S.cb = i
  for n = 1, 4 do cbs[n]:set_focused(n == i) end
end
local function focus_m(i)
  if i < 1 then i = 3 elseif i > 3 then i = 1 end
  S.mf = i
  mcb_a:set_focused(i == 1)
  mcb_b:set_focused(i == 2)
  mclose:set_checked(false)
  mclose:set_focused(i == 3)
end
local function cache_tree()
  local sel = tree:selected()
  if sel == nil or sel == "" then S.tree_sel = "-" else S.tree_sel = sel end
end
local function set_sel(i)
  if i < 1 then i = 1 elseif i > ROWS then i = ROWS end
  S.scroll_sel = i
  if S.scroll_n ~= i then S.scroll_n = i S.scroll_s = tostring(i) end
end
local function toggle_row(i)
  row_hit[i] = not row_hit[i]
  row_line[i] = row_hit[i] and row_on[i] or row_off[i]
end
local function sync_bar()
  local _, oy = scroll:offset()
  vbar:set_offset(oy or 0)
end
local function take_hover(name, value, percent)
  if name == nil then
    S.hover_n = "-"
    if S.hiv ~= 0 then S.hiv = 0 S.hover_v = "0" end
    if S.hip ~= 0 then S.hip = 0 S.hover_p = "0" end
    return
  end
  S.hover_n = name
  local v, p = value or 0, percent or 0
  if v ~= v then v = 0 end
  if p ~= p then p = 0 end
  v, p = math.floor(v + 0.5), math.floor(p + 0.5)
  if v ~= S.hiv then S.hiv = v S.hover_v = tostring(v) end
  if p ~= S.hip then S.hip = p S.hover_p = tostring(p) end
end
local function refresh_term()
  if term:is_alive() then S.term_alive = true return end
  S.term_alive = false
  local code = term:exit_code()
  if code == nil then code = -1 end
  if code ~= S.term_code then S.term_code = code S.term_code_s = tostring(code) end
end
local function goto_tab(i)
  S.tab, tabs.selected = i, i
  menu:close()
  if modal:is_open() then modal:close() end
  term:set_focused(i == 3)
  repl:set_focused(i == 4)
end
local function go1() goto_tab(1) end
local function go2() goto_tab(2) end
local function go3() goto_tab(3) end
local function go4() goto_tab(4) end
local function request_quit()
  if term ~= nil then term:close() end
  tui.quit()
end
local function cycle_mode()
  S.mode_i = S.mode_i % #MODES + 1
  S.mode = MODES[S.mode_i]
  header:set_mode(S.mode)
end
local function cycle_backend()
  S.back_i = S.back_i % #BACKENDS + 1
  S.backend = BACKENDS[S.back_i]
  pie:set_backend(S.backend)
end
local function toggle_donut()
  if S.donut == "on" then S.donut = "off" pie:set_inner_radius(0)
  else S.donut = "on" pie:set_inner_radius(0.55) end
end
local function open_modal()
  menu:close()
  mclose:set_checked(false)
  focus_m(1)
  modal:open()
end

local function list_body(g, content)
  for i = 1, ROWS do
    if i == S.scroll_sel then g.color("black", "cyan") g.attr("bold")
    else g.color("white", "black") g.attr("dim") end
    g.print(1, i, row_line[i])
  end
end
local function notes_body(g, content)
  g.color("white", "black")
  g.attr("dim")
  for i = 1, NOTES do g.print(1, i, note_line[i]) end
end
local function modal_body(g, area)
  if area == nil or area.width == nil or area.width < 1 or area.height < 1 then return end
  g.color("white", "black")
  g.attr("bold")
  if area.width < 12 or area.height < 8 then
    g.print(area.x, area.y, "SHOWCASE DIALOG")
    return
  end
  local left, right = g.split_h(area, "46%", "*")
  local title, first, second, chart = g.split_v(left, 1, 1, 1, "*")
  local notes, close = g.split_v(right, "*", 1)
  g.print(title.x, title.y, "SHOWCASE DIALOG")
  cell(g, mcb_a, first)
  cell(g, mcb_b, second)
  box(g, modal_pie, chart)
  if notes.width >= 4 and notes.height >= 3 then
    g.scroll_area(modal_scroll, notes, notes_body)
  end
  cell(g, mclose, close)
end

local function chrome(w, h)
  if h >= 4 then
    place(R.menu, 1, 1, w, 1) place(R.tabs, 1, 2, w, 1)
    place(R.hint, 1, h, w, 1) place(R.body, 1, 3, w, h - 3)
  elseif h == 3 then
    place(R.menu, 1, 1, w, 1) place(R.tabs, 1, 2, w, 1)
    place(R.hint, 1, 1, 0, 0) place(R.body, 1, 3, w, 1)
  elseif h == 2 then
    place(R.menu, 1, 1, w, 1) place(R.tabs, 1, 1, 0, 0)
    place(R.hint, 1, 1, 0, 0) place(R.body, 1, 2, w, 1)
  else
    place(R.menu, 1, 1, 0, 0) place(R.tabs, 1, 1, 0, 0)
    place(R.hint, 1, 1, 0, 0) place(R.body, 1, 1, w, 1)
  end
end

local function draw_tab1(g)
  local x, y, w, h = R.body.x, R.body.y, R.body.width, R.body.height
  if w > 40 and h >= 1 then place(R.t1h, x + 40, y, w - 40, 1) else place(R.t1h, x, y, 0, 0) end
  local rest_h = h - 1
  if rest_h < 0 then rest_h = 0 end
  local hh = MODE_H[S.mode] or 4
  if hh > rest_h then hh = rest_h end
  if rest_h >= 8 and hh > rest_h - 5 then hh = rest_h - 5 end
  if hh < 0 then hh = 0 end
  local mid_y, mid_h = y + 1 + hh, rest_h - hh
  if mid_h < 0 then mid_h = 0 end
  local side_w = 0
  if w >= 40 and mid_h >= 1 then side_w = 26 if side_w > w - 10 then side_w = w - 10 end end
  place(R.t1head, x, y + 1, w, hh)
  place(R.t1side, x, mid_y, side_w, mid_h)
  place(R.t1pie, x + side_w, mid_y, w - side_w, mid_h)
  if hh >= 1 and w >= 1 then g.draw(header, R.t1head) end
  box(g, pie, R.t1pie)
  if R.t1pie.width >= 4 and R.t1pie.height >= 3 then pie_ready = true end
  if side_w >= 4 then
    for i = 1, 4 do
      if i <= mid_h then
        place(R.cb[i], x, mid_y + i - 1, side_w, 1)
        g.draw(cbs[i], R.cb[i])
      end
    end
  end
  if h >= 1 then
    g.color("cyan", "black") g.attr("bold")
    g.print(x, y, "PIE-PANEL")
    g.color("white", "black") g.attr("dim")
    if w >= 20 then g.print(x + 10, y, S.mode) end
    if w >= 30 then g.print(x + 20, y, S.backend) end
    if w >= 40 then g.print(x + 30, y, "donut ", S.donut) end
  end
  if R.t1h.width >= 16 and R.t1h.height >= 1 then
    g.color("yellow", "black")
    g.text(R.t1h, "   hover: ", S.hover_n, "  ", S.hover_v, "  ", S.hover_p, "%")
  end
end

local function draw_tab2(g)
  local x, y, w, h = R.body.x, R.body.y, R.body.width, R.body.height
  local rest_h = h - 1
  if rest_h < 0 then rest_h = 0 end
  local rest_y = y + 1
  if w < 18 or rest_h < 1 then
    place(R.t2tree, x, rest_y, w, rest_h)
    place(R.t2sc, x, rest_y, 0, 0)
    place(R.t2bar, x, rest_y, 0, 0)
  else
    local tree_w = math.floor(w * 0.40)
    if tree_w < 14 then tree_w = 14 end
    if tree_w > w - 10 then tree_w = w - 10 end
    if tree_w < 8 then tree_w = 8 end
    place(R.t2tree, x, rest_y, tree_w, rest_h)
    place(R.t2sc, x + tree_w, rest_y, w - tree_w - 1, rest_h)
    if rest_h >= 3 then place(R.t2bar, x + w - 1, rest_y + 1, 1, rest_h - 2)
    else place(R.t2bar, x + w - 1, rest_y, 1, rest_h) end
  end
  box(g, tree, R.t2tree)
  if R.t2sc.width >= 4 and R.t2sc.height >= 3 then
    g.scroll_area(scroll, R.t2sc, list_body)
    local _, vh = scroll:viewport()
    if vh == nil or vh < 1 then vh = 1 end
    vbar:set_metrics(ROWS, vh)
    sync_bar()
  end
  if R.t2bar.width >= 1 and R.t2bar.height >= 1 then g.draw(vbar, R.t2bar) end
  if h < 1 then return end
  g.color("green", "black") g.attr("bold")
  g.print(x, y, "TREE-PANEL")
  g.color("white", "black") g.attr("dim")
  if w >= 28 then g.print(x + 12, y, S.tree_sel) end
  if w >= 40 then g.print(x + 32, y, S.tree_focus and "tree" or "list") end
  if w >= 48 then g.print(x + 40, y, S.scroll_s) end
end

local function draw_tab3(g)
  local x, y, w, h = R.body.x, R.body.y, R.body.width, R.body.height
  local rh = h - 1
  if rh < 0 then rh = 0 end
  place(R.t3t, x, y + 1, w, rh)
  box(g, term, R.t3t)
  if h < 1 then return end
  g.color("green", "black") g.attr("bold")
  g.print(x, y, "TERMINAL-PANEL")
  g.color("white", "black") g.attr("dim")
  if S.term_alive then
    if w >= 24 then g.print(x + 16, y, "running") end
  else
    if w >= 24 then g.print(x + 16, y, "exited") end
    if w >= 32 then g.print(x + 24, y, S.term_code_s) end
    if w >= 48 then g.print(x + 32, y, "Enter restarts") end
  end
end

local function draw_tab4(g)
  local x, y, w, h = R.body.x, R.body.y, R.body.width, R.body.height
  local rh = h - 1
  if rh < 0 then rh = 0 end
  place(R.t4r, x, y + 1, w, rh)
  box(g, repl, R.t4r)
  if h < 1 then return end
  g.color("magenta", "black") g.attr("bold")
  g.print(x, y, "REPL-PANEL")
end

local function draw(g)
  local w, h = g.width, g.height
  if w < 1 or h < 1 then return end
  chrome(w, h)
  g.color("white", "black")
  g.fill(g.area)
  local typing = (not modal:is_open()) and (not menu:is_open())
  term:set_focused(typing and S.tab == 3)
  repl:set_focused(typing and S.tab == 4)
  if S.tab == 1 then draw_tab1(g)
  elseif S.tab == 2 then draw_tab2(g)
  elseif S.tab == 3 then draw_tab3(g)
  else draw_tab4(g) end
  if R.tabs.height >= 1 then g.draw(tabs, R.tabs) end
  if R.hint.height >= 1 then
    g.color("black", "cyan") g.fill(R.hint) g.attr("bold")
    g.text(R.hint, HINT)
  end
  if R.menu.height >= 1 then g.draw(menu, R.menu) end
  g.modal(modal, modal_body)
end

local function update(dt)
  S.pie_t = S.pie_t + dt
  if S.pie_t > 10000 then S.pie_t = 0 end
  local t = S.pie_t
  pie:set_value("Alpha", 24 + math.sin(t) * 8)
  pie:set_value("Beta", 20 + math.cos(t * 0.8) * 6)
  pie:set_value("Gamma", 16 + math.sin(t * 1.3 + 1) * 5)
  pie:set_value("Delta", 14 + math.cos(t * 0.5 + 2) * 4)
  pie:set_value("Epsilon", 12 + math.sin(t * 1.7 + 0.4) * 3)
  if pie_ready and S.tab == 1 and not modal:is_open() then
    take_hover(pie:hover(S.mx, S.my))
  end
  term:poll()
  refresh_term()
end

local function is_space(key) return key == " " or key == "space" end

local function keypressed(key, mods)
  if mods == nil then mods = NO_MODS end
  if mods.ctrl and (key == "q" or key == "Q") then request_quit() return end
  if key == "f10" then request_quit() return end
  if key == "f1" then goto_tab(1) return end
  if key == "f2" then goto_tab(2) return end
  if key == "f3" then goto_tab(3) return end
  if key == "f4" then goto_tab(4) return end
  if modal:is_open() then
    if key == "c" then modal:close()
    elseif key == "up" then focus_m(S.mf - 1)
    elseif key == "down" or key == "tab" then focus_m(S.mf + 1)
    elseif is_space(key) or key == "enter" then
      if S.mf == 1 then mcb_a:toggle()
      elseif S.mf == 2 then mcb_b:toggle()
      else modal:close() end
    elseif key == "pageup" or key == "pagedown" or key == "home" or key == "end" then
      modal_scroll:handle_key(key, mods)
    end
    modal:handle_key(key)
    return
  end
  if key == "f9" then
    if menu:is_open() then menu:close() else menu:open(1) end
    return
  end
  if menu:is_open() then
    menu:handle_key(key, mods)
    return
  end
  if S.tab == 1 or S.tab == 2 then
    if key == "q" or key == "Q" then request_quit() return end
    if key == "1" then goto_tab(1) return end
    if key == "2" then goto_tab(2) return end
    if key == "3" then goto_tab(3) return end
    if key == "4" then goto_tab(4) return end
    if key == "o" then open_modal() return end
    if key == "b" then cycle_backend() return end
    if key == "d" then toggle_donut() return end
    if key == "m" then cycle_mode() return end
    if S.tab == 1 then
      if key == "up" then focus_cb(S.cb - 1)
      elseif key == "down" then focus_cb(S.cb + 1)
      elseif key == "home" then focus_cb(1)
      elseif key == "end" then focus_cb(4)
      elseif (is_space(key) or key == "enter") and S.cb < 4 then cbs[S.cb]:toggle() end
    elseif key == "tab" then S.tree_focus = not S.tree_focus
    elseif S.tree_focus then tree:handle_key(key, mods) cache_tree()
    elseif key == "up" then
      set_sel(S.scroll_sel - 1)
      scroll:ensure_visible(1, S.scroll_sel, 1, 1) sync_bar()
    elseif key == "down" then
      set_sel(S.scroll_sel + 1)
      scroll:ensure_visible(1, S.scroll_sel, 1, 1) sync_bar()
    elseif is_space(key) or key == "enter" then toggle_row(S.scroll_sel)
    else scroll:handle_key(key, mods) sync_bar() end
    return
  end
  if S.tab == 3 then
    if key == "enter" and not term:is_alive() then term:start() S.term_alive = true return end
    term:handle_key(key, mods)
    return
  end
  repl:handle_key(key, mods)
end

local function mousepressed(x, y, button, mods)
  S.mx, S.my = x, y
  if modal:is_open() then
    if mclose:handle_mouse(x, y, button) then mclose:set_checked(false) modal:close() return end
    if mcb_a:handle_mouse(x, y, button) then focus_m(1) return end
    if mcb_b:handle_mouse(x, y, button) then focus_m(2) return end
    modal_scroll:handle_mouse(x, y, button)
    modal:handle_mouse(x, y, button)
    return
  end
  if menu:is_open() then
    if not menu:handle_mouse(x, y, button) then menu:close() end
    return
  end
  if inside(x, y, R.menu) then menu:handle_mouse(x, y, button) return end
  if inside(x, y, R.tabs) then
    local idx = tabs:tab_at_click(R.tabs, x)
    if idx ~= nil then goto_tab(idx) end
    return
  end
  if S.tab == 1 then
    if inside(x, y, R.t1side) then
      for i = 1, 4 do
        if cbs[i]:handle_mouse(x, y, button) then focus_cb(i) return end
      end
    end
    return
  end
  if S.tab == 2 then
    if inside(x, y, R.t2tree) then
      tree:handle_mouse(x, y, button)
      S.tree_focus = true
      cache_tree()
      return
    end
    if inside(x, y, R.t2bar) and vbar:handle_mouse(x, y, button) then
      S.tree_focus = false
      scroll:scroll_to(nil, vbar:offset())
      return
    end
    local _, cy = scroll:to_content(x, y)
    if cy ~= nil then
      local row = math.floor(cy)
      if row >= 1 and row <= ROWS then
        S.tree_focus = false
        set_sel(row)
        toggle_row(row)
        scroll:ensure_visible(1, row, 1, 1)
        sync_bar()
      end
      return
    end
    if scroll:handle_mouse(x, y, button) then S.tree_focus = false sync_bar() end
    return
  end
  if S.tab == 3 then term:handle_mouse(x, y, button) else repl:handle_mouse(x, y, button) end
end

local function mousereleased(x, y, button, mods)
  S.mx, S.my = x, y
  if vbar ~= nil then vbar:handle_release() end
  if scroll ~= nil then scroll:handle_release() end
  if modal_scroll ~= nil then modal_scroll:handle_release() end
end

local function mousemoved(x, y, dx, dy, mods)
  S.mx, S.my = x, y
  if modal:is_open() then modal_scroll:handle_drag(x, y) return end
  if R.menu.height >= 1 or menu:is_open() then menu:handle_hover(x, y) end
  if menu:is_open() then return end
  if S.tab == 1 and pie_ready then take_hover(pie:hover(x, y))
  elseif S.tab == 2 then
    if vbar:is_dragging() and vbar:handle_drag(x, y) then scroll:scroll_to(nil, vbar:offset()) end
    scroll:handle_drag(x, y)
  end
end

local function wheelmoved(dx, dy, mods)
  if dx == nil then dx = 0 end
  if dy == nil then dy = 0 end
  if modal:is_open() then modal_scroll:handle_wheel(dx, dy) return end
  if menu:is_open() then return end
  if S.tab == 2 then
    if inside(S.mx, S.my, R.t2sc) or inside(S.mx, S.my, R.t2bar) or not S.tree_focus then
      scroll:handle_wheel(dx, dy) sync_bar()
    else tree:handle_wheel(dx, dy) cache_tree() end
  elseif S.tab == 3 then term:handle_wheel(dx, dy)
  elseif S.tab == 4 then repl:handle_wheel(dx, dy) end
end

local function load()
  local hi = { fg = "black", bg = "cyan", attrs = "bold" }
  local fs = { fg = "black", bg = "yellow", attrs = "bold" }
  cbs[1] = tui.checkbox{ label = "Checked", checked = true, focused_style = fs }
  cbs[2] = tui.checkbox{ label = "Unchecked", focused_style = fs }
  cbs[3] = tui.checkbox{ label = "Indeterminate", indeterminate = true, focused_style = fs }
  cbs[4] = tui.checkbox{ label = "Disabled", disabled = true, checked = true, disabled_style = "bright_black", focused_style = fs }
  cbs[1]:set_focused(true)
  header = tui.big_text{ text = "CURSED", mode = "halfblock", align = "center", color = "cyan", bg = "black", spacing = 1, wrap = false }
  pie = tui.pie{
    slices = {
      { name = "Alpha", value = 24, color = "red" },
      { name = "Beta", value = 20, color = "green" },
      { name = "Gamma", value = 16, color = "blue" },
      { name = "Delta", value = 14, color = "yellow" },
      { name = "Epsilon", value = 12, color = "magenta" },
    },
    inner_radius = 0, backend = "auto", show_legend = true, show_labels = true, show_percent = true,
    title = "Slices", border = "rounded", border_style = "cyan",
  }
  tree = tui.tree{
    title = "Nodes", border = "rounded", border_style = "green", show_guides = true, indent = 2,
    selected_style = hi, guide_style = "bright_black",
    nodes = {
      { label = "src", expanded = true, children = {
        { label = "core", expanded = true, children = { "buffer", "cell", "renderer" } },
        { label = "widgets", children = { "list", "pie", "tree" } }, "main",
      } },
      { label = "examples", expanded = true, children = { "demo", { label = "media", children = { "image", "video" } } } },
      { label = "docs", children = { "guide", "notes" } }, "LICENSE",
    },
  }
  cache_tree()
  scroll = tui.scroll_area{
    content_width = 28, content_height = ROWS, show_v_bar = "never", show_h_bar = "never",
    wheel_step = 3, title = "Rows", border = "rounded", border_style = "yellow",
  }
  vbar = tui.scrollbar{ orientation = "vertical", content_size = ROWS, viewport_size = 8, offset = 0 }
  term = tui.terminal{ scrollback = 1000, show_scrollbar = true, auto_start = true, title = "Shell", border = "rounded", border_style = "green" }
  repl = tui.repl{
    sandbox = true, prompt = "> ", mode = "lua", show_scrollbar = true, title = "Lua",
    border = "rounded", border_style = "magenta", prompt_style = "cyan", error_style = "red",
  }
  repl:append("Expressions and print() work. Try: print(1 + 2)")
  repl:append("shell and file access (os, io) and endless loops are blocked")
  term:set_focused(false)
  repl:set_focused(false)
  mcb_a = tui.checkbox{ label = "Extra layer", focused_style = fs }
  mcb_b = tui.checkbox{ label = "Pin result", checked = true, focused_style = fs }
  mclose = tui.checkbox{ label = "Close", focused_style = fs }
  focus_m(1)
  modal_pie = tui.pie{
    slices = {
      { name = "One", value = 40, color = "cyan" },
      { name = "Two", value = 35, color = "yellow" },
      { name = "Three", value = 25, color = "magenta" },
    },
    show_legend = true, show_labels = false, show_percent = true, title = "Mix", border = "plain",
  }
  modal_scroll = tui.scroll_area{
    content_width = 36, content_height = NOTES, show_v_bar = "auto", show_h_bar = "never",
    wheel_step = 3, title = "Notes", border = "plain",
  }
  modal = tui.modal{
    title = "SHOWCASE DIALOG", width = "72%", height = "76%", min_width = 24, min_height = 10,
    border = "rounded", border_style = "cyan", close_on_esc = true, close_on_backdrop = true,
    backdrop = true, backdrop_dim = true, open = false,
  }
  tabs = tui.tabs{
    titles = { "1: Overview & Pie", "2: Tree & Scroll", "3: Terminal", "4: REPL" },
    selected = 1, highlight_style = hi,
  }
  menu = tui.menu{
    mode = "menubar", border = "rounded", selected_style = hi,
    disabled_style = "bright_black", shortcut_style = "yellow",
    items = {
      { label = "File", items = {
        { label = "Open Dialog", shortcut = "o", action = open_modal }, "-",
        { label = "Quit", shortcut = "F10", action = request_quit },
        { label = "Disabled Item", disabled = true },
      } },
      { label = "View", items = {
        { label = "Overview", shortcut = "F1", action = go1 },
        { label = "Tree", shortcut = "F2", action = go2 },
        { label = "Terminal", shortcut = "F3", action = go3 },
        { label = "REPL", shortcut = "F4", action = go4 },
      } },
      { label = "Pie", items = {
        { label = "Big Text", shortcut = "m", action = cycle_mode },
        { label = "Style", items = {
          { label = "Backend", shortcut = "b", action = cycle_backend },
          { label = "Donut", shortcut = "d", action = toggle_donut },
        } },
      } },
    },
  }
end

local function quit(reason)
  if term ~= nil then term:close() end
end

tui.run{
  -- The pie changes every frame and may be rasterized in pixels.
  target_fps = 30,
  load = load, update = update, draw = draw, keypressed = keypressed,
  mousepressed = mousepressed, mousereleased = mousereleased,
  mousemoved = mousemoved, wheelmoved = wheelmoved, quit = quit,
}
