local ffi = require("ffi")
local unpack = table.unpack or unpack

local function source_dir()
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  return source:match("^(.*)[/\\][^/\\]+$")
end

local function load_src(relative_path, full_name, alt_name)
  for _, name in ipairs({ full_name, alt_name }) do
    if name then
      local loaded = package.loaded[name]
      if loaded and loaded ~= true then return loaded end
    end
  end
  local dir = source_dir()
  if dir then
    local loader, err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      if alt_name then package.loaded[alt_name] = mod end
      return mod
    end
    error(err, 0)
  end
  return require(full_name)
end

local Layout = load_src("layout/layout.lua", "src.layout.layout", "layout.layout")
local Constraint = Layout.Constraint
local Rect = load_src("layout/rect.lua", "src.layout.rect", "layout.rect")
local cell = load_src("core/cell.lua", "src.core.cell", "core.cell")
local Color = cell.Color
load_src("core/color_math.lua", "src.core.color_math", "core.color_math")
local Ease = load_src("anim/easing.lua", "src.anim.easing", "anim.easing")
local Anim = load_src("anim/anim.lua", "src.anim.anim", "anim.anim")
local Tween = Anim.Tween
local Spring = Anim.Spring
local AnimGroup = Anim.AnimGroup
local Style = cell.Style
local Buffer = load_src("core/buffer.lua", "src.core.buffer", "core.buffer")
local Frame = load_src("core/frame.lua", "src.core.frame", "core.frame")
local Renderer = load_src("core/renderer.lua", "src.core.renderer", "core.renderer")
local Capabilities = load_src("core/capabilities.lua", "src.core.capabilities", "core.capabilities")
local Terminal = load_src("ffi/terminal.lua", "src.ffi.terminal", "ffi.terminal")
local posix = load_src("ffi/posix.lua", "src.ffi.posix", "ffi.posix")
local Parser = load_src("input/parser.lua", "src.input.parser", "input.parser")
local ImageManager = load_src("kgp/manager.lua", "src.kgp.manager", "kgp.manager")
local Blitter = load_src("media/blitter.lua", "src.media.blitter", "media.blitter")
local Media = load_src("media/player.lua", "src.media.player", "media.player")
local Decoder = Media.Decoder
local VideoPlayer = Media.VideoPlayer

local Block = load_src("widgets/block.lua", "src.widgets.block", "widgets.block")
local Paragraph = load_src("widgets/paragraph.lua", "src.widgets.paragraph", "widgets.paragraph")
local List = load_src("widgets/list.lua", "src.widgets.list", "widgets.list")
local ListState = List.ListState
local Table = load_src("widgets/table.lua", "src.widgets.table", "widgets.table")
local TableState = Table.TableState
local Gauge = load_src("widgets/gauge.lua", "src.widgets.gauge", "widgets.gauge")
local Tabs = load_src("widgets/tabs.lua", "src.widgets.tabs", "widgets.tabs")
local Sparkline = load_src("widgets/sparkline.lua", "src.widgets.sparkline", "widgets.sparkline")
local BarChart = load_src("widgets/barchart.lua", "src.widgets.barchart", "widgets.barchart")
local Canvas = load_src("widgets/canvas.lua", "src.widgets.canvas", "widgets.canvas")
local Image = load_src("widgets/image.lua", "src.widgets.image", "widgets.image")
local Video = load_src("widgets/video.lua", "src.widgets.video", "widgets.video")

local Palette = load_src("core/palette.lua", "src.core.palette", "core.palette")
local Markup = load_src("core/markup.lua", "src.core.markup", "core.markup")
local OutBuf = load_src("core/outbuf.lua", "src.core.outbuf", "core.outbuf")
local Console = load_src("core/console.lua", "src.core.console", "core.console")
local Spinner = load_src("widgets/spinner.lua", "src.widgets.spinner", "widgets.spinner")
local Progress = load_src("widgets/progress.lua", "src.widgets.progress", "widgets.progress")
local RasterCanvas = load_src("media/raster_canvas.lua", "src.media.raster_canvas", "media.raster_canvas")
local Chart = load_src("widgets/chart.lua", "src.widgets.chart", "widgets.chart")
local ProgressTask = Progress.ProgressTask
local ProgressBar = Progress.ProgressBar
local IndeterminateBar = Progress.IndeterminateBar
local MultiProgress = Progress.MultiProgress

local function pack(...)
  return { n = select("#", ...), ... }
end

local function animations_active(animations)
  return type(animations) == "table"
    and type(animations.step) == "function"
    and type(animations.is_settled) == "function"
    and not animations:is_settled()
end

local function min_defined(a, b)
  if a == nil then return b end
  if b == nil then return a end
  if a < b then return a end
  return b
end

local function timeout_number(value)
  local n = tonumber(value)
  if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
  return n
end

local function raw_with_mode(term, fn)
  if type(term.with_raw_mode) == "function" then
    return term:with_raw_mode(fn)
  end
  if type(term.enter_raw_mode) ~= "function" then
    return fn()
  end
  local ok, err = term:enter_raw_mode()
  if not ok then return nil, err end
  local results = pack(xpcall(fn, debug.traceback))
  local exit_ok, exit_err
  if type(term.exit_raw_mode) == "function" then
    exit_ok, exit_err = term:exit_raw_mode()
  else
    exit_ok = true
  end
  if not results[1] then
    error(results[2], 0)
  end
  if not exit_ok then return nil, exit_err end
  if results.n == 1 then return true end
  return unpack(results, 2, results.n)
end

local RunContext = {}
RunContext.__index = RunContext

function RunContext:quit()
  self.running = false
  return true
end

function RunContext:stop()
  return self:quit()
end

function RunContext:mark_dirty()
  self.dirty = true
  return true
end

function RunContext:request_redraw()
  return self:mark_dirty()
end

function RunContext:invalidate()
  self.dirty = true
  if self.renderer and type(self.renderer.invalidate) == "function" then
    pcall(self.renderer.invalidate, self.renderer)
  end
  return true
end

function RunContext:set_blitter(mode)
  if not self.renderer or type(self.renderer.set_blitter) ~= "function" then
    return nil, "renderer does not support blitter selection"
  end
  local ok, err = self.renderer:set_blitter(mode)
  if ok then
    self.blitter = self.renderer.blitter
    self.dirty = true
  end
  return ok, err
end

function RunContext:set_video(player)
  self.video = player
  self.player = player
  return player
end

-- EIO, EBADF, EPIPE. The terminal writer only reports the message.
local CLOSED_OUTPUT_ERRNOS = { 5, 9, 32 }

local function is_output_closed(err, errno)
  if err == "output closed" then return true end
  for i = 1, #CLOSED_OUTPUT_ERRNOS do
    local e = CLOSED_OUTPUT_ERRNOS[i]
    if errno == e or tostring(err):find(posix.strerror(e), 1, true) then
      return true
    end
  end
  return false
end

local function collect_caps(opts, term, renderer)
  local caps = opts.caps
  if opts.detect_capabilities ~= false and caps == nil then
    local cap_opts = opts.capabilities_opts
    if type(cap_opts) ~= "table" then cap_opts = {} end
    local detect_opts = {
      timeout_ms = cap_opts.timeout_ms or opts.capability_timeout_ms or 120,
      force_blitter = cap_opts.force_blitter or opts.blitter or "auto",
      tmux = cap_opts.tmux,
      term = cap_opts.term,
      colorterm = cap_opts.colorterm,
      write_fn = cap_opts.write_fn or opts.capability_write_fn,
      poll_fn = cap_opts.poll_fn or opts.capability_poll_fn or opts.poll_fn,
    }
    if detect_opts.write_fn == nil and opts.write_fn ~= nil then
      detect_opts.write_fn = opts.write_fn
    end
    if opts.colorterm ~= nil and detect_opts.colorterm == nil then
      detect_opts.colorterm = opts.colorterm
    end
    if opts.term ~= nil and detect_opts.term == nil then
      detect_opts.term = opts.term
    end
    if opts.tmux ~= nil and detect_opts.tmux == nil then
      detect_opts.tmux = opts.tmux
    end
    caps = Capabilities.detect(term, detect_opts)
  elseif caps == nil then
    local blitter = opts.blitter
    if blitter == nil or blitter == "auto" then blitter = "kgp" end
    caps = {
      kgp = blitter == "kgp",
      kitty_keyboard = false,
      sync_output = false,
      truecolor = true,
      tmux = opts.tmux == true,
      blitter = blitter,
    }
  end
  return caps
end

local function get_video_player(ctx, opts, app)
  local player = ctx.video or ctx.player
  if player == nil and opts then player = opts.video or opts.player end
  if player == nil and app then
    player = app.video or app.player
  end
  return player
end

local function TUI_run(opts, app)
  if type(opts) == "table" and app == nil and (opts.draw or opts.on_event
    or opts.on_tick or opts.setup or opts.render) then
    app = opts
    opts = {}
  end
  if type(opts) ~= "table" then opts = {} end
  if type(app) ~= "table" then app = {} end

  local term = opts.terminal
  local owns_terminal = false
  if not term then
    local term_err
    term, term_err = Terminal.new(opts.fd_in or 0, opts.fd_out or 1)
    if not term then return nil, term_err end
    owns_terminal = true
  end

  local rows, cols, xpixel, ypixel
  if type(term.get_size) == "function" then
    local r, c, xp, yp = term:get_size()
    if r then
      rows, cols, xpixel, ypixel = r, c, xp, yp
    end
  end
  if not rows then rows = tonumber(opts.rows or opts.height) end
  if not cols then cols = tonumber(opts.cols or opts.width) end
  rows = math.floor(tonumber(rows) or 24)
  cols = math.floor(tonumber(cols) or 80)
  if rows < 0 then rows = 0 end
  if cols < 0 then cols = 0 end

  local draw_target = term
  if type(term.get_size) ~= "function" then
    draw_target = {
      rows = rows,
      cols = cols,
      xpixel = xpixel or 0,
      ypixel = ypixel or 0,
    }
  end

  local session_result
  local session_ok, session_err = pcall(function()
    session_result = pack(raw_with_mode(term, function()
      local caps = collect_caps(opts, term, nil)

      local image_manager = opts.image_manager
      if not image_manager then
        image_manager = ImageManager.new(opts.image_manager_opts or {})
      end

      local renderer = opts.renderer
      local renderer_caps = caps
      if opts.kitty_keyboard == false and caps and caps.kitty_keyboard then
        renderer_caps = {}
        for key, value in pairs(caps) do
          renderer_caps[key] = value
        end
        renderer_caps.kitty_keyboard = false
      end
      if renderer and type(renderer.set_image_manager) == "function" then
        renderer:set_image_manager(image_manager)
      end
      if image_manager and type(image_manager) == "table" then
        image_manager.blitter = image_manager.blitter or "kgp"
      end

      local parser = Parser.new()
      local logger = opts.logger

      local ctx = setmetatable({
        terminal = term,
        renderer = renderer,
        buffer = renderer and renderer.curr or nil,
        frame = renderer and renderer.frame or nil,
        image_manager = image_manager,
        parser = parser,
        caps = caps,
        capabilities = caps,
        blitter = renderer and renderer.blitter or nil,
        width = (renderer and renderer.width) or cols,
        height = (renderer and renderer.height) or rows,
        rows = rows,
        cols = cols,
        dirty = true,
        running = true,
        frame_count = 0,
        now = 0,
        signal = nil,
        video = nil,
        player = nil,
        animations = opts.animations or app.animations,
        logger = logger,
      }, RunContext)

      local output_err = nil
      local run_ok, run_err = xpcall(function()
        if not renderer then
          renderer = Renderer.new({
            width = cols,
            height = rows,
            terminal = term,
            write_fn = opts.write_fn,
            image_manager = image_manager,
            caps = renderer_caps,
            defer_kitty_keyboard = true,
          })
          ctx.renderer = renderer
          ctx.buffer = renderer.curr
          ctx.frame = renderer.frame
          ctx.blitter = renderer.blitter
          ctx.width = renderer.width or cols
          ctx.height = renderer.height or rows
        elseif type(renderer.set_caps) == "function" then
          renderer:set_caps(renderer_caps, true)
        end
        if renderer.alt_screen_active == nil then
          renderer.alt_screen_active = false
        end
        if opts.blitter and opts.blitter ~= "auto"
          and type(renderer.set_blitter) == "function" then
          renderer:set_blitter(opts.blitter)
        end
        ctx.blitter = renderer.blitter or ctx.blitter

        if type(app.setup) == "function" then
          app.setup(ctx)
        elseif type(app.on_start) == "function" then
          app.on_start(ctx)
        end

        if opts.alt_screen ~= false and type(renderer.enter_alt_screen) == "function" then
          renderer:enter_alt_screen()
        end
        if opts.kitty_keyboard ~= false and caps.kitty_keyboard
          and renderer.kitty_keyboard_enabled ~= true
          and type(renderer.enable_kitty_keyboard) == "function" then
          renderer:enable_kitty_keyboard(3)
        end
        if opts.mouse ~= false and type(renderer.enable_mouse) == "function" then
          renderer:enable_mouse()
        end
        if type(renderer.hide_cursor) == "function" then
          renderer:hide_cursor()
        end

        local parser_events = {}
        local esc_timeout_ms = tonumber(
          opts.esc_timeout_ms or opts.esc_timeout or 25
        )
        local poll_default_ms = tonumber(opts.poll_timeout_ms) or -1
        local target_fps = tonumber(opts.target_fps or 60)
        local tick_interval = nil
        if target_fps and target_fps > 0 then
          tick_interval = 1.0 / target_fps
        end
        local next_tick = nil
        local esc_since = nil
        local anim_last = nil
        local now = posix.monotonic_sec() or 0
        ctx.now = now
        ctx.dirty = true

        local function clear_events(list)
          for i = #list, 1, -1 do
            list[i] = nil
          end
        end

        local active_draw_fn = nil
        local function draw_wrapper(frame)
          ctx.frame = frame
          ctx.buffer = frame.buffer
          if frame.area then
            ctx.width = frame.area.width
            ctx.height = frame.area.height
          end
          ctx.blitter = renderer.blitter or ctx.blitter
          active_draw_fn(frame, ctx)
        end

        local function run_tick()
          local on_tick = app.on_tick or app.tick
          if not tick_interval or type(on_tick) ~= "function" then return end
          if next_tick == nil then
            next_tick = now + tick_interval
          elseif now >= next_tick then
            next_tick = next_tick + tick_interval
            if next_tick <= now then next_tick = now + tick_interval end
          else
            return
          end
          if on_tick(now, ctx) == true then ctx.dirty = true end
        end

        local function draw_frame()
          ctx.dirty = false
          local draw_fn = app.draw or app.render
          if type(draw_fn) ~= "function" then return end
          active_draw_fn = draw_fn
          local drawn, draw_err, draw_errno = renderer:draw(draw_target, draw_wrapper)
          if not drawn and draw_err ~= nil and is_output_closed(draw_err, draw_errno) then
            output_err = draw_err
            ctx.running = false
            return
          end
          if renderer.frame then
            ctx.frame = renderer.frame
            if renderer.frame.area then
              ctx.width = renderer.frame.area.width
              ctx.height = renderer.frame.area.height
            end
          end
          ctx.frame_count = ctx.frame_count + 1
          ctx.blitter = renderer.blitter or ctx.blitter
        end

        run_tick()
        if ctx.running then draw_frame() end

        while ctx.running do
          now = posix.monotonic_sec() or now
          ctx.now = now
          ctx.blitter = renderer.blitter or ctx.blitter

          local player = get_video_player(ctx, opts, app)
          local esc_to = nil
          if esc_since then
            esc_to = math.ceil(esc_timeout_ms - (now - esc_since) * 1000)
            if esc_to < 0 then esc_to = 0 end
          end
          local video_to = nil
          if player and type(player.next_timeout_ms) == "function" then
            video_to = timeout_number(player:next_timeout_ms(now))
          end
          local anim_to = nil
          local animations = ctx.animations or opts.animations or app.animations
          if animations and type(animations.next_timeout_ms) == "function" then
            anim_to = timeout_number(animations:next_timeout_ms(target_fps))
          end
          local anim_was_active = animations_active(animations)
          if type(app.next_timeout_ms) == "function" then
            local app_to = timeout_number(app.next_timeout_ms(target_fps, ctx))
            anim_to = min_defined(anim_to, app_to)
          end
          local tick_to = nil
          local on_tick = app.on_tick or app.tick
          if tick_interval and type(on_tick) == "function" then
            if next_tick == nil then
              tick_to = tick_interval * 1000
            else
              tick_to = (next_tick - now) * 1000
              if tick_to < 0 then tick_to = 0 end
            end
          end
          local timeout = min_defined(esc_to, video_to)
          timeout = min_defined(timeout, tick_to)
          timeout = min_defined(timeout, anim_to)
          if ctx.dirty then
            -- draw() asked for another frame.
            timeout = min_defined(timeout, tick_interval and tick_interval * 1000 or 0)
          end
          local timeout_ms
          if timeout == nil then
            timeout_ms = poll_default_ms
          else
            if timeout < 0 then timeout = 0 end
            timeout_ms = math.floor(timeout + 0.5)
          end

          local event, event_a = term:poll_events(timeout_ms)
          clear_events(parser_events)
          now = posix.monotonic_sec() or now
          ctx.now = now

          if event == "resize" then
            ctx.dirty = true
          elseif event == "signal" then
            ctx.signal = tonumber(event_a) or 15
            ctx.running = false
            break
          elseif event == "input" then
            parser:feed(event_a, nil, parser_events)
            esc_since = parser:has_pending_esc() and now or nil
          elseif event ~= nil then
            error("poll_events: unknown event " .. tostring(event), 0)
          elseif event_a ~= nil then
            error("poll_events: " .. tostring(event_a), 0)
          end
          if esc_since and (now - esc_since) * 1000 >= esc_timeout_ms then
            parser:flush_pending_esc(parser_events)
            esc_since = nil
          end

          if #parser_events > 0 then
            ctx.dirty = true
            local dispatch = app.on_event or app.handle_event
            if type(dispatch) == "function" then
              for i = 1, #parser_events do
                if not ctx.running then break end
                dispatch(parser_events[i], ctx)
              end
            end
            clear_events(parser_events)
          end
          if not ctx.running then break end

          now = posix.monotonic_sec() or now
          ctx.now = now
          player = get_video_player(ctx, opts, app)
          local video_updated = false
          if player and type(player.tick) == "function" then
            if player:tick(now) then
              video_updated = true
              ctx.dirty = true
            end
          end
          local video_due = video_updated
          if not video_due and player and type(player.next_timeout_ms) == "function" then
            local vt = player:next_timeout_ms(now)
            if vt ~= nil and vt <= 0 then video_due = true end
          end

          run_tick()
          if not ctx.running then break end

          animations = ctx.animations or opts.animations or app.animations
          if animations_active(animations) then
            -- Time spent settled must not count towards a newly started animation.
            if anim_was_active and anim_last then
              animations:step(now - anim_last)
            end
            anim_last = now
            ctx.dirty = true
          else
            anim_last = nil
          end

          if ctx.dirty or video_due then draw_frame() end
        end
      end, debug.traceback)

      local cleanup_err = nil
      if type(app.cleanup) == "function" then
        local ok, err = pcall(app.cleanup, ctx)
        if not ok and cleanup_err == nil then cleanup_err = err end
      elseif type(app.on_cleanup) == "function" then
        local ok, err = pcall(app.on_cleanup, ctx)
        if not ok and cleanup_err == nil then cleanup_err = err end
      end

      local player = get_video_player(ctx, opts, app)
      if player and opts.close_video ~= false
        and type(player.close) == "function" then
        pcall(player.close, player)
      end

      if renderer and type(renderer.teardown) == "function" then
        local ok, t_ok, t_err = pcall(function()
          return renderer:teardown()
        end)
        if not ok then
          if cleanup_err == nil then cleanup_err = t_ok end
        elseif not t_ok then
          if cleanup_err == nil then cleanup_err = t_err end
        end
      end
      if image_manager and type(image_manager.unlink_shm) == "function" then
        pcall(image_manager.unlink_shm, image_manager)
      end

      if not run_ok then
        error(run_err, 0)
      end
      if output_err ~= nil then
        return nil, output_err
      end
      if cleanup_err ~= nil then
        return nil, cleanup_err
      end
      if ctx.signal then
        return false, "signal", ctx.signal
      end
      return true
    end))
  end)

  if (owns_terminal or opts.close_terminal ~= false) and type(term.close) == "function" then
    pcall(term.close, term)
  end
  if not session_ok then
    error(session_err, 0)
  end
  if not session_result then return nil, "session failed" end
  return unpack(session_result, 1, session_result.n)
end

local TUI = {
  version = "0.8.0",
  run = TUI_run,
}

TUI.Layout = Layout
TUI.Constraint = Constraint
TUI.Rect = Rect
TUI.Color = Color
TUI.Ease = Ease
TUI.Tween = Tween
TUI.Spring = Spring
TUI.AnimGroup = AnimGroup
TUI.Style = Style
TUI.Cell = cell
TUI.Frame = Frame

TUI.Block = Block
TUI.Paragraph = Paragraph
TUI.List = List
TUI.ListState = ListState
TUI.Table = Table
TUI.TableState = TableState
TUI.Gauge = Gauge
TUI.Tabs = Tabs
TUI.Sparkline = Sparkline
TUI.BarChart = BarChart
TUI.Canvas = Canvas
TUI.Image = Image
TUI.Video = Video
TUI.Palette = Palette
TUI.Markup = Markup
TUI.OutBuf = OutBuf
TUI.Console = Console
TUI.console = Console.new()
TUI.Spinner = Spinner
TUI.ProgressTask = ProgressTask
TUI.ProgressBar = ProgressBar
TUI.IndeterminateBar = IndeterminateBar
TUI.MultiProgress = MultiProgress
TUI.Progress = Progress
TUI.RasterCanvas = RasterCanvas
TUI.Chart = Chart
TUI.Plot = Chart

TUI.Terminal = Terminal
TUI.Renderer = Renderer
TUI.Buffer = Buffer
TUI.ImageManager = ImageManager
TUI.Capabilities = Capabilities
TUI.Blitter = Blitter
TUI.Media = Media
TUI.VideoPlayer = VideoPlayer
TUI.Decoder = Decoder
TUI.Parser = Parser
TUI.Posix = posix

return TUI
