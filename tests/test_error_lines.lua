-- A mistake in an app is reported at the line of the app, not at a line inside of Cursed.
package.path = "./?.lua;./?/init.lua;" .. package.path

local tui = require("cursed")
local support = require("tests.layer1_support")
local check = support.check

local NAN = 0 / 0
local RECT = { x = 1, y = 1, width = 5, height = 3 }
local BAD_RECT = { x = 1, y = 1, width = "5", height = 3 }
local function nothing() end

-- Fails unless `fn`, which is written on a single line, raises an error at that line.
local function check_line(label, fn)
  local ok, err = pcall(fn)
  check(not ok, label .. ": expected an error")
  local info = debug.getinfo(fn, "S")
  local prefix = info.short_src .. ":" .. info.linedefined .. ": "
  err = tostring(err)
  check(err:sub(1, #prefix) == prefix, label .. ": expected " .. prefix .. " in front of: " .. err)
  check(not err:find("%.lua:%d+: ", #prefix + 1), label .. ": two positions: " .. err)
end

local function check_lines(label, cases)
  for i = 1, #cases do check_line(label .. " " .. i, cases[i]) end
end

-- Runs `fn` once in tui.draw.
local function in_draw(fn)
  local code, err = support.run({ draw = function(g)
    fn(g)
    tui.quit()
  end })
  check(code == 0, tostring(err))
end

-- Every function of tui.graphics is either here or in NEVER_FAILS.
local GRAPHICS = {
  setColor = {
    function() tui.setColor("nope") end,
    function() tui.setColor("red", "nope") end,
    function() tui.setColor({ 1, 2 }) end,
    function() tui.setColor(NAN, 0, 0) end,
  },
  setBackgroundColor = {
    function() tui.setBackgroundColor("nope") end,
    function() tui.setBackgroundColor({ 1 }) end,
    function() tui.setBackgroundColor(1, 2, "x") end,
  },
  setStyle = { function() tui.setStyle("bold", "nope") end },
  setLineStyle = { function() tui.setLineStyle("nope") end },
  translate = { function() tui.translate(1) end },
  push = {
    function() tui.push("nope") end,
    function() for _ = 1, 100 do tui.push() end end,
  },
  pop = { function() for _ = 1, 100 do tui.pop() end end },
  setScissor = {
    function() tui.setScissor(1, 2) end,
    function() tui.setScissor(BAD_RECT) end,
  },
  print = {
    function() tui.print("a", "b") end,
    function() tui.print("a", 1, NAN) end,
    function() tui.print(nil, 1, 1) end,
    function() tui.print(nothing, 1, 1) end,
    function() tui.print({ "nope", "a" }, 1, 1) end,
    function() tui.print({ "red", "a", "nope", "b" }, 1, 1) end,
    function() tui.print({ "red", "a", "red", "b", "red", nothing }, 1, 1) end,
    function() tui.print({ { 1 }, "a" }, 1, 1) end,
  },
  printf = {
    function() tui.printf("a", 1, 1) end,
    function() tui.printf("a", 1, NAN, 5) end,
    function() tui.printf("a", 1, 1, 5, "nope") end,
    function() tui.printf("a", BAD_RECT) end,
    function() tui.printf({}, RECT) end,
  },
  setDecimals = { function() tui.setDecimals(7) end },
  getTextWidth = { function() local _ = tui.getTextWidth(nil) end },
  rectangle = {
    function() tui.rectangle("nope", 1, 1, 2, 2) end,
    function() tui.rectangle("fill", 1, 1, 2) end,
    function() tui.rectangle("fill", BAD_RECT) end,
  },
  line = {
    function() tui.line(1, 1) end,
    function() tui.line({ 1, 1, 2 }) end,
    function() tui.line(1, 1, 2, NAN) end,
  },
  points = {
    function() tui.points(1) end,
    function() tui.points({ 1, 2, 3, "x" }) end,
  },
  circle = {
    function() tui.circle("nope", 1, 1, 2) end,
    function() tui.circle("fill", 1, NAN, 2) end,
    function() tui.circle("fill", 1, 1) end,
    function() tui.circle("fill", 1, 1, -2) end,
  },
  ellipse = {
    function() tui.ellipse("nope", 1, 1, 2, 2) end,
    function() tui.ellipse("fill", 1, NAN, 2, 2) end,
    function() tui.ellipse("fill", 1, 1, 2) end,
  },
  polygon = {
    function() tui.polygon("nope", 1, 1, 2, 2, 3, 3) end,
    function() tui.polygon("fill", 1, 1, 2, 2) end,
    function() tui.polygon("fill", { 1, 1, 2, 2, 3, NAN }) end,
  },
  clear = { function() tui.clear("nope") end },
  rows = {
    function() local _ = tui.rows() end,
    function() local _ = tui.rows(-1) end,
    function() local _ = tui.rows("nope", 1) end,
    function() local _ = tui.rows(BAD_RECT, 1) end,
    function() local _ = tui.rows(1, 1, 1, 1, 1, 1, 1, 1, 1) end,
    function() for _ = 1, 5000 do local _ = tui.rows(1) end end,
  },
  columns = {
    function() local _ = tui.columns() end,
    function() local _ = tui.columns({}, "nope") end,
    function() local _ = tui.columns(RECT, "nope") end,
  },
  inset = {
    function() local _ = tui.inset(nil, 1) end,
    function() local _ = tui.inset(BAD_RECT, 1) end,
    function() local _ = tui.inset(RECT, -1) end,
  },
  panel = {
    function() tui.panel() end,
    function() tui.panel(BAD_RECT) end,
    function() tui.panel(RECT, nothing) end,
  },
  draw = {
    function() tui.graphics.draw(nil) end,
    function() tui.graphics.draw({}, RECT) end,
    function() tui.graphics.draw(nothing, BAD_RECT) end,
    function() tui.graphics.draw(nothing, "x") end,
  },
  layer = {
    function() tui.graphics.layer(nil, nothing) end,
    function() tui.graphics.layer(tui.layer(), 1) end,
    function() tui.graphics.layer(tui.layer({ width = 1e6, height = 1e6 }), nothing) end,
  },
  modal = {
    function() tui.graphics.modal(nil, nothing) end,
    function() tui.graphics.modal(tui.modal({}), nil) end,
  },
  scrollArea = {
    function() tui.graphics.scrollArea(nil, RECT, nothing) end,
    function() tui.graphics.scrollArea(tui.scroll_area({}), BAD_RECT, nothing) end,
    function() tui.graphics.scrollArea(tui.scroll_area({}), RECT) end,
  },
}
local NEVER_FAILS = { getColor = true, getBackgroundColor = true, origin = true,
  getDimensions = true, getWidth = true, getHeight = true }
-- These work outside of tui.draw.
local ANYWHERE = { setBackgroundColor = true, getBackgroundColor = true, getTextWidth = true }

local tests = {}

tests["graphics"] = function()
  for name in pairs(tui.graphics) do
    check(GRAPHICS[name] or NEVER_FAILS[name], "no case for tui.graphics." .. name)
  end
  for name, cases in pairs(GRAPHICS) do
    in_draw(function() check_lines(name, cases) end)
  end
end

tests["graphics_outside_of_draw"] = function()
  for name, fn in pairs(tui.graphics) do
    if not ANYWHERE[name] then check_line(name, function() local _ = fn() end) end
  end
end

tests["draw_context"] = function()
  in_draw(function(g)
    check_lines("g", {
      function() g.color("nope") end,
      function() g.attr("nope") end,
      function() g.decimals(7) end,
      function() local _ = g.split_v() end,
      function() local _ = g.split_h("nope") end,
      function() local _ = g.split_h(BAD_RECT, 1) end,
      function() local _ = g.inset(RECT, -1) end,
      function() g.text(BAD_RECT, "a") end,
      function() g.text(RECT, "a", nothing) end,
      function() g.print(1, NAN, "a") end,
      function() g.print(1, 1, nothing) end,
      function() g.fill(BAD_RECT) end,
      function() g.box(BAD_RECT) end,
      function() g.box(RECT, nothing) end,
      function() g.draw({}, RECT) end,
      function() g.draw(nothing, BAD_RECT) end,
      function() g.modal({}, nothing) end,
      function() g.scroll_area({}, RECT, nothing) end,
      function() g.scroll_area(tui.scroll_area({}), BAD_RECT, nothing) end,
    })
  end)
end

tests["modules"] = function()
  check_lines("not running", {
    function() tui.window.setTitle("x") end,
    function() tui.window.printAbove("x") end,
    function() tui.window.setInlineHeight(3) end,
    function() tui.gui.setFocus(nil) end,
    function() local _ = tui.gui.getFocus() end,
    function() tui.gui.focusNext() end,
    function() tui.event.quit() end,
    function() tui.event.quit(-1) end,
    function() tui.event.redraw() end,
    function() tui.quit() end,
    function() tui.quit(-1) end,
    function() tui.redraw() end,
    function() tui.sleep(-1) end,
    function() tui.timer.sleep(NAN) end,
    function() tui.image("x.png") end,
    function() tui.image.blank(1, 1) end,
    function() tui.video("x.mp4") end,
    function() tui.run() end,
    function() tui.run(1) end,
    function() tui.run({ draw = 1 }) end,
    function() tui.run({ draw = nothing, nope = 1 }) end,
  })
  in_draw(function()
    check_lines("running", {
      function() tui.window.setTitle({}) end,
      function() local _ = tui.keyboard.isDown(1) end,
      function() local _ = tui.keyboard.isDown("a", 1) end,
      function() local _ = tui.mouse.isDown("x") end,
      function() local _ = tui.mouse.isDown(1, "x") end,
      function() tui.run({ draw = nothing }) end,
      function() tui.image("") end,
      function() tui.image("/nonexistent.png") end,
      function() tui.image.blank(0, 1) end,
      function() tui.video("") end,
      function() tui.video("/nonexistent.mp4") end,
      function() tui.image.blank(1, 1):fill_fn(1) end,
      function() local i = tui.image.blank(1, 1); i:close(); i:fill(1, 1, 1) end,
    })
  end)
end

tests["helpers"] = function()
  check_lines("helpers", {
    function() local _ = tui.str.split(nil) end,
    function() local _ = tui.str.padEnd("a", "x") end,
    function() local _ = tui.str.number("x") end,
    function() local _ = tui.tbl.keys(nil) end,
    function() local _ = tui.tbl.map({ 1 }, {}) end,
    function() local _ = tui.tbl.range(1, 5, 0) end,
    function() local _ = tui.math.clamp(1, "x", 2) end,
    function() local _ = tui.math.sum({ "x" }) end,
    function() local _ = tui.date.add("nope", 1) end,
    function() local _ = tui.date.format("2027-01-01", "%Q") end,
    function() local _ = tui.fs.read(nil) end,
    function() local _ = tui.fs.configDirectory("../x") end,
    function() local _ = tui.json.encode({ nothing }) end,
    function() local _ = tui.json.encode({ { { 0 / 0 } } }) end,
    function() local _ = tui.json.decode(nil) end,
    function() local _ = tui.process.run("ls") end,
    function() local _ = tui.process.run({ "ls" }, { nope = 1 }) end,
    function() local _ = tui.class("X", {}) end,
    function() tui.timer.after("x", nothing) end,
    function() tui.timer.every(1) end,
  })
end

tests["widgets"] = function()
  for _, name in ipairs({ "chart", "list", "table", "tabs", "paragraph", "gauge", "sparkline",
    "barchart", "canvas", "progress", "checkbox", "big_text", "scrollbar", "scroll_area", "tree",
    "textbox", "menu", "modal", "calendar", "layer", "pie", "terminal", "repl", "console" }) do
    check_line(name, function() local _ = tui[name]({ nope = 1 }) end)
  end
  local chart = tui.chart({ series = { { name = "a" }, { name = "h", kind = "heatmap" } } })
  local pie = tui.pie({ slices = { { name = "a", value = 1 } } })
  local area, bar = tui.scroll_area({}), tui.scrollbar({})
  check_lines("widget methods", {
    function() chart:set("nope", {}) end,
    function() chart:set("h", {}) end,
    function() chart:set("a", 1) end,
    function() chart:set("a", { "x" }) end,
    function() chart:set("a", { 1 }, { "x" }) end,
    function() chart:set_cells("nope", {}) end,
    function() chart:set_cells("a", {}) end,
    function() chart:set_cells("h", { { "x" } }) end,
    function() chart:hover(1) end,
    function() pie:set_slices(1) end,
    function() pie:set_value("nope", 1) end,
    function() pie:set_value("a", -1) end,
    function() pie:set_inner_radius("x") end,
    function() pie:set_backend("nope") end,
    function() area:set_content_size("x") end,
    function() area:scroll_to("x") end,
    function() area:scroll_by("x") end,
    function() bar:set_metrics("x", 1) end,
    function() bar:set_offset("x") end,
    function() bar:scroll_by("x") end,
    function() bar:scroll_to_ratio("x") end,
    function() tui.checkbox("a"):set_checked(1) end,
    function() tui.checkbox("a"):set_indeterminate(1) end,
    function() tui.checkbox("a"):set_disabled(1) end,
    function() tui.checkbox("a"):set_focused(1) end,
    function() tui.checkbox("a"):set_label({}) end,
    function() tui.list({ "a" }):select("x") end,
    function() tui.list({ "a" }):set_items(1) end,
    function() tui.list({ "a" }):mark(1) end,
    function() tui.list({ multi_select = true }):mark(1) end,
    function() tui.list({ "a" }):mark_all() end,
    function() tui.table({}):set_rows(1) end,
    function() tui.table({}):select_cell(1, 1) end,
    function() tui.table({ selection = "cell" }):select_cell(0) end,
    function() tui.calendar():select("x") end,
    function() tui.calendar():mark("x") end,
    function() tui.calendar():mark("2027-01-01", "nope") end,
    function() tui.calendar():show_month("x") end,
    function() tui.tabs({ "a" }):set_titles(1) end,
    function() tui.paragraph("a"):set_text({ { { nope = 1 } } }) end,
    function() tui.barchart({ 1 }):set_bars({ "x" }) end,
    function() tui.tree({}):select("x") end,
    function() tui.tree({}):set_nodes(1) end,
    function() tui.menu({}):set_items(1) end,
    function() tui.menu({}):open("x", 1) end,
    function() tui.textbox({}):set_text({}) end,
    function() tui.textbox({}):insert(nil) end,
    function() tui.textbox({}):set_cursor("x") end,
    function() tui.textbox({}):set_placeholder({}) end,
    function() tui.textbox({}):set_read_only(1) end,
    function() tui.layer({}):set_opacity(2) end,
    function() tui.layer({}):set_position("x") end,
    function() tui.layer({}):set_size(-1) end,
    function() tui.layer({}):set_z("x") end,
    function() tui.modal({}):set_title({}) end,
    function() tui.modal({}):set_size("x") end,
    function() tui.big_text("a"):set_text({}) end,
    function() tui.big_text("a"):set_mode("nope") end,
    function() tui.repl():submit(1) end,
    function() tui.repl():set_prompt({}) end,
    function() tui.terminal({ cmd = "true" }):write(1) end,
  })
  chart:close()
end

tests["widgets_in_a_frame"] = function()
  local canvas = tui.canvas(function(c)
    check_lines("canvas", {
      function() c:point(0, 0, "nope") end,
      function() c:line(0, 0, 1, 1, "nope") end,
      function() c:rect(0, 0, 1, 1, "nope") end,
      function() c:circle(0, 0, 1, "nope") end,
      function() c:polyline({ 0 }, { 0 }, 1, "nope") end,
      function() c:label(0, 0, "a", "nope") end,
    })
  end)
  local modal, area = tui.modal({}), tui.scroll_area({})
  modal:open()
  in_draw(function()
    tui.graphics.draw(canvas, RECT)
    tui.graphics.modal(modal, function()
      check_line("modal", function() tui.graphics.modal(modal, nothing) end)
      check_line("in modal", function() tui.setColor("nope") end)
    end)
    tui.graphics.scrollArea(area, RECT, function()
      check_line("area", function() tui.graphics.scrollArea(area, RECT, nothing) end)
      check_line("in area", function() tui.print("a", NAN) end)
    end)
  end)
end

tests["unusual_callers"] = function()
  in_draw(function()
    -- Compiled code, where the calls are inlined.
    check_line("trace", function() for i = 1, 500 do tui.print("a", i < 500 and 1 or NAN) end end)
    -- C functions have no line, so the line that calls them is the one to look at.
    local ok, err = pcall(tui.setColor, "nope")
    local line = debug.getinfo(1, "l").currentline - 1
    check(not ok and err:find("test_error_lines.lua:" .. line .. ": ", 1, true), err)
    -- Code that did not come from a file.
    ok, err = pcall(assert(loadstring("local tui = ...\ntui.print()", "=(app)")), tui)
    check(not ok and err:find("(app):2: ", 1, true) == 1, err)
    -- No app code on the stack: no line, rather than a wrong one.
    ok, err = coroutine.resume(coroutine.create(tui.setColor), "nope")
    check(not ok and err == "tui.graphics.setColor: unknown color: nope", err)
  end)
end

support.run_tests("test_error_lines.lua", tests)
