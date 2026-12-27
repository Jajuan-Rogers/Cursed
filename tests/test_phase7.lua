local function find_root()
  local script = (arg and arg[0]) or "tests/test_phase7.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/init.lua", "r")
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
local tui = require("cursed")
local Buffer = tui.Buffer
local Frame = tui.Frame
local Rect = tui.Rect
local Color = tui.Color
local Style = tui.Style
local Tabs = tui.Tabs
local Sparkline = tui.Sparkline
local BarChart = tui.BarChart
local Canvas = tui.Canvas

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function cell_bytes(buffer, x, y)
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
  for x = x1 or 1, x2 or buffer.width do
    parts[#parts + 1] = cell_bytes(buffer, x, y)
  end
  return table.concat(parts)
end

local function col_text(buffer, x, y1, y2)
  local parts = {}
  for y = y1 or 1, y2 or buffer.height do
    parts[#parts + 1] = cell_bytes(buffer, x, y)
  end
  return table.concat(parts)
end

local function make_frame(width, height)
  local buffer = Buffer.new(width, height)
  local frame = Frame.new({
    buffer = buffer,
    area = Rect.new(1, 1, width, height),
    cell_px = { w = 8, h = 16 },
  })
  return frame, buffer
end

local function braille_glyph(mask)
  local cp = 0x2800 + mask
  return string.char(
    0xE0 + math.floor(cp / 4096),
    0x80 + (math.floor(cp / 64) % 64),
    0x80 + (cp % 64)
  )
end

local function test_public_exports()
  local names = {
    "run", "Layout", "Constraint", "Rect", "Color", "Style",
    "Block", "Paragraph", "List", "ListState", "Table", "TableState",
    "Gauge", "Tabs", "Sparkline", "BarChart", "Canvas", "Image", "Video",
    "Terminal", "Renderer", "Buffer", "ImageManager", "Capabilities",
    "Blitter", "Media", "VideoPlayer", "Decoder", "Parser",
  }
  for i = 1, #names do
    check(tui[names[i]] ~= nil, "missing export: " .. names[i])
  end
  check(type(tui.run) == "function", "tui.run exported")
  check(type(tui.Tabs.new) == "function", "Tabs constructor")
  check(type(tui.Sparkline.new) == "function", "Sparkline constructor")
  check(type(tui.BarChart.new) == "function", "BarChart constructor")
  check(type(tui.Canvas.new) == "function", "Canvas constructor")
  check(type(tui.ImageManager.new) == "function", "ImageManager constructor")
  check(type(tui.Blitter.sextant) == "function", "Blitter.sextant")
end

local function test_tabs()
  local frame, buffer = make_frame(24, 3)
  local base = { fg = Color.rgb(10, 20, 30), bg = Color.rgb(40, 50, 60) }
  local hl = { fg = Color.rgb(200, 210, 220), bg = Color.rgb(5, 6, 7), attrs = Style.attrs("bold") }
  local tabs = Tabs.new({
    titles = { "A", "B", "C", "D" },
    selected = 2,
    style = base,
    highlight_style = hl,
  })
  check(tabs:render(frame, Rect.new(1, 1, 20, 1)) == true, "tabs render")
  check(row_text(buffer, 1, 1, 13) == "A │ B │ C │ D", "tabs default divider")
  check(buffer:get_cell(1, 1).fg == base.fg, "tabs base fg")
  check(buffer:get_cell(1, 1).bg == base.bg, "tabs base bg")
  local bc = buffer:get_cell(5, 1)
  check(cell_bytes(buffer, 5, 1) == "B", "tabs selected title cell")
  check(bc.fg == hl.fg and bc.bg == hl.bg and bc.attrs == hl.attrs,
    "tabs selected highlight style")
  check(buffer:get_cell(2, 1).fg == base.fg, "tabs divider base style")

  local rect = Rect.new(1, 1, 20, 1)
  check(tabs:tab_at_click(rect, 1) == 1 and tabs.selected == 1, "tabs click tab 1")
  check(tabs:tab_at_click(rect, 5) == 2 and tabs.selected == 2, "tabs click tab 2")
  check(tabs:tab_at_click(rect, 3) == nil, "tabs click divider")
  check(tabs:tab_at_click(rect, 13) == 4 and tabs.selected == 4, "tabs click tab 4")
  check(tabs:tab_at_click(rect, 40) == nil, "tabs click outside")

  local padded = Tabs.new({ titles = { "A", "B" }, padding = 1 })
  buffer:clear()
  padded:render(frame, Rect.new(1, 1, 20, 1))
  check(row_text(buffer, 1, 1, 9) == " A  │  B ", "tabs padding layout")
  check(padded:tab_at_click(Rect.new(1, 1, 20, 1), 1) == 1, "tabs padding clickable")
  check(padded:tab_at_click(Rect.new(1, 1, 20, 1), 4) == nil, "tabs padded divider")

  local overflow = Tabs.new({ titles = { "LongTitle", "Second" }, selected = 1 })
  buffer:clear()
  overflow:render(frame, Rect.new(1, 1, 6, 1))
  check(row_text(buffer, 1, 1, 6) == "LongTi", "tabs overflow truncation")

  local tiny = Tabs.new({ titles = { "Abc" } })
  check(tiny:render(frame, Rect.new(1, 1, 2, 1)) == true, "tabs tiny render")
  check(row_text(buffer, 1, 1, 2) == "Ab", "tabs tiny clip")

  local empty = Tabs.new({ titles = {}, selected = 1 })
  buffer:clear()
  check(empty:render(frame, Rect.new(1, 1, 10, 1)) == true, "tabs empty render")
  check(row_text(buffer, 1, 1, 10) == "          ", "tabs empty row")
  check(empty:tab_at_click(Rect.new(1, 1, 10, 1), 1) == nil, "tabs empty click")
  check(empty:render(frame, Rect.new(1, 1, 0, 0)) == false, "tabs zero rect")

  local blocked = Tabs.new({
    titles = { "One", "Two", "Three" },
    block = { border_type = "plain" },
  })
  buffer:clear()
  blocked:render(frame, Rect.new(1, 1, 16, 3))
  check(blocked:tab_at_click(Rect.new(1, 1, 16, 3), 2) == 1,
    "tabs block inner click")
end

local function test_sparkline()
  local frame, buffer = make_frame(12, 3)
  local style = { fg = Color.rgb(1, 200, 3), bg = Color.rgb(4, 5, 6) }
  local spark = Sparkline.new({
    data = { 0, 25, 50, 75, 100 },
    max = 100,
    style = style,
  })
  check(spark:render(frame, Rect.new(1, 1, 5, 1)) == true, "sparkline render")
  check(row_text(buffer, 1, 1, 5) == " ▂▄▆█", "sparkline eighth scaling")
  local c = buffer:get_cell(5, 1)
  check(c.fg == style.fg and c.bg == style.bg, "sparkline style")

  buffer:clear()
  local auto = Sparkline.new({ data = { 0, 25, 50, 75, 100 } })
  auto:render(frame, Rect.new(1, 1, 5, 1))
  check(row_text(buffer, 1, 1, 5) == " ▂▄▆█", "sparkline auto max")

  buffer:clear()
  local rtl = Sparkline.new({ data = { 100, 0, 50 }, max = 100, direction = "rtl" })
  rtl:render(frame, Rect.new(1, 1, 3, 1))
  check(row_text(buffer, 1, 1, 3) == "▄ █", "sparkline rtl direction")

  buffer:clear()
  local multi = Sparkline.new({ data = { 100, 50 }, max = 100 })
  multi:render(frame, Rect.new(1, 1, 2, 2))
  check(row_text(buffer, 1, 1, 2) == "█ ", "sparkline multi top row")
  check(row_text(buffer, 2, 1, 2) == "██", "sparkline multi bottom row")

  buffer:clear()
  local empty = Sparkline.new({ data = {} })
  check(empty:render(frame, Rect.new(1, 1, 4, 2)) == true, "sparkline empty")
  check(row_text(buffer, 1, 1, 4) == "    ", "sparkline empty row1")
  check(row_text(buffer, 2, 1, 4) == "    ", "sparkline empty row2")

  local zeros = Sparkline.new({ data = { 0, 0, 0 } })
  buffer:clear()
  zeros:render(frame, Rect.new(1, 1, 3, 1))
  check(row_text(buffer, 1, 1, 3) == "   ", "sparkline max zero")
  local neg = Sparkline.new({ data = { -10, -20 }, max = 100 })
  buffer:clear()
  neg:render(frame, Rect.new(1, 1, 2, 1))
  check(row_text(buffer, 1, 1, 2) == "  ", "sparkline negatives clamped")
  local tiny = Sparkline.new({ data = { 100 } })
  buffer:clear()
  check(tiny:render(frame, Rect.new(1, 1, 1, 1)) == true, "sparkline 1x1")
  check(row_text(buffer, 1, 1, 1) == "█", "sparkline 1x1 full")
  check(tiny:render(frame, Rect.new(1, 1, 0, 0)) == false, "sparkline 0x0")
end

local function test_barchart()
  local frame, buffer = make_frame(16, 10)
  local all = {}
  for i = 1, 8 do all[i] = { value = i } end
  local vertical = BarChart.new({
    bars = all,
    max = 8,
    bar_width = 1,
    bar_gap = 0,
  })
  check(vertical:render(frame, Rect.new(1, 1, 8, 1)) == true, "barchart vertical render")
  check(row_text(buffer, 1, 1, 8) == "▁▂▃▄▅▆▇█",
    "barchart vertical fractional blocks")

  buffer:clear()
  local multi = BarChart.new({
    bars = { { value = 4 }, { value = 8 } },
    max = 8,
    bar_width = 1,
    bar_gap = 1,
  })
  multi:render(frame, Rect.new(1, 1, 3, 3))
  check(col_text(buffer, 1, 1, 3) == " ▄█", "barchart vertical multi height")
  check(col_text(buffer, 3, 1, 3) == "███", "barchart vertical second bar")

  buffer:clear()
  local labels = BarChart.new({
    bars = { { label = "A", value = 8 } },
    max = 8,
    bar_width = 3,
    bar_gap = 1,
    value_style = { fg = Color.rgb(9, 8, 7) },
    label_style = { fg = Color.rgb(7, 8, 9) },
  })
  labels:render(frame, Rect.new(1, 1, 4, 3))
  check(row_text(buffer, 2, 1, 3) == "███", "barchart vertical bar width")
  check(buffer:get_cell(1, 2).fg == Color.rgb(9, 8, 7), "barchart value style")
  check(row_text(buffer, 3, 1, 4) == " A  ", "barchart vertical centered label")
  check(buffer:get_cell(2, 3).fg == Color.rgb(7, 8, 9), "barchart label style")

  buffer:clear()
  local horizontal_rows = {}
  for i = 1, 8 do horizontal_rows[i] = { value = i } end
  local horizontal = BarChart.new({
    bars = horizontal_rows,
    max = 8,
    direction = "horizontal",
    bar_width = 1,
    bar_gap = 0,
  })
  horizontal:render(frame, Rect.new(1, 1, 1, 8))
  local expected_col = "▏▎▍▌▋▊▉█"
  check(col_text(buffer, 1, 1, 8) == expected_col,
    "barchart horizontal fractional blocks")

  buffer:clear()
  local hbar = BarChart.new({
    bars = { { label = "A", value = 8 } },
    max = 8,
    direction = "horizontal",
    bar_width = 1,
    bar_gap = 0,
    label_style = { fg = Color.rgb(11, 12, 13) },
  })
  hbar:render(frame, Rect.new(1, 1, 10, 1))
  check(row_text(buffer, 1, 1, 10) == "A ████████", "barchart horizontal labels")
  check(buffer:get_cell(1, 1).fg == Color.rgb(11, 12, 13), "barchart horizontal label style")

  buffer:clear()
  local hhalf = BarChart.new({
    bars = { { value = 50 } },
    max = 100,
    direction = "horizontal",
    bar_width = 1,
  })
  hhalf:render(frame, Rect.new(1, 1, 1, 1))
  check(cell_bytes(buffer, 1, 1) == "▌", "barchart horizontal one-cell fraction")
  buffer:clear()
  hhalf:render(frame, Rect.new(1, 1, 4, 1))
  check(row_text(buffer, 1, 1, 4) == "██  ", "barchart horizontal multi-cell fraction")

  buffer:clear()
  local empty = BarChart.new({ bars = {} })
  check(empty:render(frame, Rect.new(1, 1, 4, 2)) == true, "barchart empty")
  check(row_text(buffer, 1, 1, 4) == "    ", "barchart empty row")

  local zeros = BarChart.new({ bars = { { value = 0 }, { value = -5 } }, max = 100 })
  buffer:clear()
  zeros:render(frame, Rect.new(1, 1, 4, 2))
  check(row_text(buffer, 1, 1, 4) == "    ", "barchart zero/negative blank")
  check(row_text(buffer, 2, 1, 4) == "    ", "barchart zero/negative blank 2")
  local max_zero = BarChart.new({ bars = { { value = 5 } }, max = 0 })
  buffer:clear()
  max_zero:render(frame, Rect.new(1, 1, 2, 2))
  check(row_text(buffer, 2, 1, 2) == "  ", "barchart max zero blank")

  local tiny = BarChart.new({ bars = { { label = "X", value = 1 } }, max = 1 })
  buffer:clear()
  check(tiny:render(frame, Rect.new(1, 1, 1, 1)) == true, "barchart 1x1 vertical")
  check(empty:render(frame, Rect.new(1, 1, 0, 0)) == false, "barchart 0x0")
  buffer:clear()
  check(tiny:render(frame, Rect.new(1, 1, 1, 1)) == true, "barchart tiny clip")
end

local function test_canvas()
  local frame, buffer = make_frame(6, 4)
  local red = Color.rgb(255, 0, 0)
  local green = Color.rgb(0, 255, 0)
  local blue = Color.rgb(0, 0, 255)
  local canvas = Canvas.new({
    x_bounds = { 0, 1 },
    y_bounds = { 0, 3 },
  })
  local rect1 = Rect.new(1, 1, 1, 1)

  local function paint_once(fn)
    buffer:clear()
    check(canvas:render(frame, rect1, fn) == true, "canvas render")
    local c = buffer:get_cell(1, 1)
    local mask = 0
    local bytes = cell_bytes(buffer, 1, 1)
    for m = 0, 255 do
      if bytes == braille_glyph(m) then mask = m; break end
    end
    return mask, c
  end

  local mask, c = paint_once(function() end)
  check(mask == 0, "canvas empty braille mask")
  check(c.ch_len == 3 and c.width == 1, "canvas empty glyph metadata")
  check(cell_bytes(buffer, 1, 1) == "\xE2\xA0\x80", "canvas U+2800 empty glyph")

  mask, c = paint_once(function(ctx) ctx:point(0, 3, red) end)
  check(mask == 0x01, "canvas top-left dot")
  check(c.fg == red, "canvas point color")
  mask = paint_once(function(ctx) ctx:point(1, 3, red) end)
  check(mask == 0x08, "canvas top-right dot")
  mask = paint_once(function(ctx) ctx:point(0, 0, red) end)
  check(mask == 0x40, "canvas bottom-left dot")
  mask = paint_once(function(ctx) ctx:point(1, 0, red) end)
  check(mask == 0x80, "canvas bottom-right dot")

  mask = paint_once(function(ctx) ctx:line(0, 1, 1, 1, red) end)
  check(mask == 0x24, "canvas horizontal line mask")
  mask = paint_once(function(ctx) ctx:line(0, 0, 0, 1, red) end)
  check(mask == 0x44, "canvas vertical line mask")
  mask = paint_once(function(ctx) ctx:rect(0, 0, 1, 3, red) end)
  check(mask == 0xFF, "canvas full rect mask")
  mask = paint_once(function(ctx)
    ctx:rect(0, 1, 1, 1, red)
  end)
  check(mask == 0x36, "canvas small rectangle mask")

  mask = paint_once(function(ctx) ctx:polyline({ 0, 0, 1 }, { 1, 1, 1 }, 3, red) end)
  check(mask == 0x24, "canvas polyline mask")
  mask = paint_once(function(ctx)
    ctx:line(-100, 1, 100, 1, green)
  end)
  check(mask == 0x24, "canvas line clipping mask")

  local point_mask = paint_once(function(ctx)
    check(ctx:point(5, 5, red) == false, "canvas out-of-bounds point clipped")
  end)
  check(point_mask == 0, "canvas out-of-bounds point no dot")
  local label_canvas = Canvas.new({
    x_bounds = { 0, 1 },
    y_bounds = { 0, 3 },
  })
  buffer:clear()
  label_canvas:render(frame, Rect.new(1, 1, 2, 1), function(ctx)
    ctx:point(0, 3, blue)
    ctx:label(0, 3, "HI", green, Color.rgb(3, 3, 3), Style.attrs("bold"))
  end)
  check(cell_bytes(buffer, 1, 1) == "H", "canvas label overlay cell 1")
  check(cell_bytes(buffer, 2, 1) == "I", "canvas label overlay cell 2")
  check(buffer:get_cell(1, 1).fg == green, "canvas label fg")
  check(buffer:get_cell(1, 1).bg == Color.rgb(3, 3, 3), "canvas label bg")
  check(buffer:get_cell(1, 1).attrs == Style.attrs("bold"), "canvas label attrs")

  local frame2, buffer2 = make_frame(4, 2)
  local circle_canvas = Canvas.new({
    x_bounds = { 0, 3 },
    y_bounds = { 0, 7 },
  })
  local circle_rect = Rect.new(1, 1, 2, 2)
  buffer2:clear()
  check(circle_canvas:render(frame2, circle_rect, function(ctx)
    ctx:circle(1.5, 3.5, 1, red)
  end) == true, "canvas circle render")
  check(cell_bytes(buffer2, 1, 1) == braille_glyph(0x80), "canvas circle cell 00")
  check(cell_bytes(buffer2, 2, 1) == braille_glyph(0xC0), "canvas circle cell 10")
  check(cell_bytes(buffer2, 1, 2) == braille_glyph(0x18), "canvas circle cell 01")
  check(cell_bytes(buffer2, 2, 2) == braille_glyph(0x1A), "canvas circle cell 11")

  local bits_before = canvas._bits
  local colors_before = canvas._colors
  local cap_before = canvas._cap_cells
  for i = 1, 50 do
    canvas:render(frame, rect1, function(ctx)
      ctx:point(0, 0, red)
      ctx:line(0, 3, 1, 0, green)
      ctx:label(0, 3, "A", red)
    end)
  end
  check(canvas._bits == bits_before and canvas._colors == colors_before
    and canvas._cap_cells == cap_before, "canvas buffers reused across frames")
  check(canvas._cap_cells >= 1, "canvas reusable backing capacity")

  check(canvas:render(frame, Rect.new(1, 1, 4, 2), function(ctx)
    ctx:point(0, 0, red)
  end) == true, "canvas grows for larger rect")
  check(canvas._cap_cells >= 8 and canvas._bits ~= bits_before,
    "canvas buffers grow on resize")
  local grown_bits = canvas._bits
  local grown_cap = canvas._cap_cells
  canvas:render(frame, rect1, function() end)
  check(canvas._bits == grown_bits and canvas._cap_cells == grown_cap,
    "canvas retains grown buffers on smaller rect")
  check(canvas:render(frame, Rect.new(1, 1, 0, 0)) == false, "canvas 0x0")
  check(canvas:render(frame, rect1) == true, "canvas render without paint fn")

  local held = Canvas.new({ x_bounds = { 0, 1 }, y_bounds = { 0, 1 } })
  held:set_paint(function(ctx) ctx:point(0, 0, red) end)
  buffer:clear()
  held:render(frame, rect1)
  check(cell_bytes(buffer, 1, 1) == braille_glyph(0x40), "canvas set_paint")
end

local function test_tui_run_lifecycle()
  local output = {}
  local function write_sink(ptr, len)
    local chunk
    if type(ptr) == "string" then
      chunk = ptr:sub(1, len or #ptr)
    else
      chunk = ffi.string(ptr, len)
    end
    output[#output + 1] = chunk
    return len or #chunk
  end

  local function make_terminal(poll_fn)
    local raw = false
    local closed = false
    local term = {
      raw = false,
      closed = false,
      writes = output,
      with_raw_mode = function(self, fn)
        raw = true
        self.raw = true
        local results = { n = 0 }
        local ok, err = xpcall(function()
          local packed = { fn() }
          results = { n = #packed, unpack(packed) }
        end, debug.traceback)
        raw = false
        self.raw = false
        if not ok then error(err, 0) end
        if results.n == 0 then return true end
        return unpack(results, 1, results.n)
      end,
      get_size = function()
        return 5, 20, 160, 80
      end,
      write_all = function(self, data, len)
        return write_sink(data, len)
      end,
      poll_events = poll_fn or function() return nil end,
      close = function(self)
        closed = true
        self.closed = true
        return true
      end,
    }
    return term
  end

  local caps = {
    kgp = true,
    kitty_keyboard = true,
    sync_output = true,
    truecolor = true,
    tmux = false,
    blitter = "kgp",
  }

  for i = #output, 1, -1 do output[i] = nil end
  local error_term = make_terminal()
  local draw_calls = 0
  local ok, err = pcall(tui.run, {
    terminal = error_term,
    write_fn = write_sink,
    detect_capabilities = false,
    caps = caps,
    blitter = "kgp",
    alt_screen = true,
    mouse = true,
    kitty_keyboard = true,
    image_manager_opts = { tmux_mode = false },
    close_video = false,
  }, {
    draw = function(frame, ctx)
      draw_calls = draw_calls + 1
      check(ctx.width == 20, "tui.run ctx width")
      error("draw failure")
    end,
  })
  check(ok == false and tostring(err):find("draw failure", 1, true) ~= nil,
    "tui.run propagates draw error")
  check(draw_calls == 1, "tui.run drew once before error")
  check(error_term.raw == false, "tui.run restored raw mode on error")
  check(error_term.closed == true, "tui.run closed terminal on error")
  local text = table.concat(output)
  check(text:find("\x1b[>3u", 1, true) ~= nil, "tui.run enables kitty keyboard")
  check(text:find("\x1b[<u", 1, true) ~= nil, "tui.run pops kitty keyboard on error")
  check(text:find(tui.Renderer.MOUSE_ENABLE, 1, true) ~= nil, "tui.run enables mouse")
  check(text:find(tui.Renderer.MOUSE_DISABLE, 1, true) ~= nil, "tui.run disables mouse on error")
  check(text:find(tui.Renderer.CURSOR_SHOW, 1, true) ~= nil, "tui.run shows cursor on error")
  check(text:find(tui.Renderer.ALT_SCREEN_EXIT, 1, true) ~= nil, "tui.run exits alt screen on error")
  check(text:find("d=A", 1, true) ~= nil, "tui.run KGP cleanup on error")

  for i = #output, 1, -1 do output[i] = nil end
  local normal_term = make_terminal()
  local frame_seen = nil
  local tick_seen = 0
  local res_ok, res_err = tui.run({
    terminal = normal_term,
    write_fn = write_sink,
    detect_capabilities = false,
    caps = caps,
    image_manager_opts = { tmux_mode = false },
    target_fps = 120,
    close_video = false,
  }, {
    on_tick = function(now, ctx)
      tick_seen = tick_seen + 1
      check(type(now) == "number" and type(ctx) == "table", "tui.run tick args")
    end,
    draw = function(frame, ctx)
      frame_seen = frame
      check(ctx.frame == frame, "tui.run ctx frame")
      ctx:quit()
    end,
  })
  check(res_ok == true and res_err == nil, "tui.run normal return")
  check(frame_seen ~= nil and tick_seen >= 1, "tui.run drew and ticked")
  check(normal_term.raw == false and normal_term.closed == true,
    "tui.run close on normal return")
  local normal_out = table.concat(output)
  check(normal_out:find("\x1b[<u", 1, true) ~= nil, "tui.run pops kitty on normal exit")

  for i = #output, 1, -1 do output[i] = nil end
  local signal_term = make_terminal(function()
    return "signal", 15
  end)
  local sig_ok, sig_name, sig_num = tui.run({
    terminal = signal_term,
    write_fn = write_sink,
    detect_capabilities = false,
    caps = caps,
    image_manager_opts = { tmux_mode = false },
    close_video = false,
  }, {
    draw = function() end,
  })
  check(sig_ok == false and sig_name == "signal" and sig_num == 15,
    "tui.run returns signal status")
  check(signal_term.raw == false and signal_term.closed == true,
    "tui.run signal restores raw and closes")
  local signal_out = table.concat(output)
  check(signal_out:find("\x1b[<u", 1, true) ~= nil,
    "tui.run signal pops kitty keyboard")

  local scene_ok = tui.run({
    terminal = make_terminal(),
    write_fn = write_sink,
    detect_capabilities = false,
    caps = caps,
    image_manager_opts = { tmux_mode = false },
    close_video = false,
  }, {
    setup = function(ctx)
      ctx.setup_called = true
      check(ctx.renderer ~= nil and ctx.parser ~= nil, "tui.run setup ctx")
    end,
    draw = function(frame, ctx)
      check(ctx.setup_called == true, "tui.run setup before draw")
      ctx:mark_dirty()
      ctx:quit()
    end,
  })
  check(scene_ok == true, "tui.run setup path")
end

local ok, err = xpcall(function()
  test_public_exports()
  test_tabs()
  test_sparkline()
  test_barchart()
  test_canvas()
  test_tui_run_lifecycle()
end, debug.traceback)

if not ok then error(err, 0) end
print("[PASS] test_phase7.lua")
return true
