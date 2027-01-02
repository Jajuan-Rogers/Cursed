local ffi = require("ffi")
local unpack = table.unpack or unpack

-- LuaJIT before November 2025 limits machine code to 512 KB. A pixel chart can need
-- more on arm64, and hitting the limit discards every trace and compiles them again.
-- 2048 KB is the default of newer versions. This applies to the whole process, so a
-- host that wants another limit sets it after loading cursed.
if jit.opt then jit.opt.start("maxmcode=2048") end

local Layout = require("cursed.layout.layout")
local Constraint = Layout.Constraint
local Rect = require("cursed.layout.rect")
local cell = require("cursed.core.cell")
local Color = cell.Color
require("cursed.core.color_math")
local Ease = require("cursed.anim.easing")
local Anim = require("cursed.anim.anim")
local Tween = Anim.Tween
local Spring = Anim.Spring
local AnimGroup = Anim.AnimGroup
local Style = cell.Style
local Buffer = require("cursed.core.buffer")
local Frame = require("cursed.core.frame")
local Renderer = require("cursed.core.renderer")
local Capabilities = require("cursed.core.capabilities")
local Terminal = require("cursed.ffi.terminal")
local posix = require("cursed.ffi.posix")
local Parser = require("cursed.input.parser")
local ImageManager = require("cursed.kgp.manager")
local RunSupport = require("cursed.core.run_support")
local collect_caps = RunSupport.collect_caps
local is_output_closed = RunSupport.is_output_closed
local Blitter = require("cursed.media.blitter")
local Media = require("cursed.media.player")
local Decoder = Media.Decoder
local VideoPlayer = Media.VideoPlayer

local Block = require("cursed.widgets.block")
local Paragraph = require("cursed.widgets.paragraph")
local List = require("cursed.widgets.list")
local ListState = List.ListState
local Table = require("cursed.widgets.table")
local TableState = Table.TableState
local Gauge = require("cursed.widgets.gauge")
local Tabs = require("cursed.widgets.tabs")
local Sparkline = require("cursed.widgets.sparkline")
local BarChart = require("cursed.widgets.barchart")
local Canvas = require("cursed.widgets.canvas")
local Image = require("cursed.widgets.image")
local Video = require("cursed.widgets.video")

local Palette = require("cursed.core.palette")
local Markup = require("cursed.core.markup")
local OutBuf = require("cursed.core.outbuf")
local Console = require("cursed.core.console")
local Spinner = require("cursed.widgets.spinner")
local Progress = require("cursed.widgets.progress")
local RasterCanvas = require("cursed.media.raster_canvas")
local Chart = require("cursed.widgets.chart")
local Checkbox = require("cursed.widgets.checkbox")
local BigText = require("cursed.widgets.big_text")
local Scrollbar = require("cursed.widgets.scrollbar")
local ScrollArea = require("cursed.widgets.scroll_area")
local Tree = require("cursed.widgets.tree")
local Menu = require("cursed.widgets.menu")
local Modal = require("cursed.widgets.modal")
local Pie = require("cursed.widgets.pie")
local VtScreen = require("cursed.widgets.vt_screen")
local PtyTerminal = require("cursed.widgets.terminal")
local Repl = require("cursed.widgets.repl")
local ProgressTask = Progress.ProgressTask
local ProgressBar = Progress.ProgressBar
local IndeterminateBar = Progress.IndeterminateBar
local MultiProgress = Progress.MultiProgress

-- After this many seconds without input, a paste that has not ended is taken as it is.
local PASTE_TIMEOUT = 2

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
      local caps = collect_caps(opts, term)

      local image_manager = opts.image_manager
      if not image_manager then
        image_manager = RunSupport.new_image_manager(opts, caps, opts.image_manager_opts or {})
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
        if opts.paste and type(renderer.enable_paste) == "function" then
          renderer:enable_paste()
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
        local esc_since, paste_since = nil, nil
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
          if paste_since then
            esc_to = min_defined(esc_to, math.max(0, (paste_since + PASTE_TIMEOUT - now) * 1000))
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
            paste_since = parser:has_pending_paste() and now or nil
          elseif event ~= nil then
            error("poll_events: unknown event " .. tostring(event), 0)
          elseif event_a ~= nil then
            error("poll_events: " .. tostring(event_a), 0)
          end
          if esc_since and (now - esc_since) * 1000 >= esc_timeout_ms then
            parser:flush_pending_esc(parser_events)
            esc_since = nil
          end
          if paste_since and now - paste_since >= PASTE_TIMEOUT then
            parser:flush_paste(parser_events)
            paste_since = nil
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
        elseif not t_ok and not ctx.signal then
          -- After a signal the terminal may be stalled or gone, so a failed
          -- write is expected and must not replace the signal result.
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

local Raw = {
  version = "0.8.0",
  run = TUI_run,
}

Raw.Layout = Layout
Raw.Constraint = Constraint
Raw.Rect = Rect
Raw.Color = Color
Raw.Ease = Ease
Raw.Tween = Tween
Raw.Spring = Spring
Raw.AnimGroup = AnimGroup
Raw.Style = Style
Raw.Cell = cell
Raw.Frame = Frame

Raw.Block = Block
Raw.Paragraph = Paragraph
Raw.List = List
Raw.ListState = ListState
Raw.Table = Table
Raw.TableState = TableState
Raw.Gauge = Gauge
Raw.Tabs = Tabs
Raw.Sparkline = Sparkline
Raw.BarChart = BarChart
Raw.Canvas = Canvas
Raw.Image = Image
Raw.Video = Video
Raw.Palette = Palette
Raw.Markup = Markup
Raw.OutBuf = OutBuf
Raw.Console = Console
Raw.console = Console.new()
Raw.Spinner = Spinner
Raw.ProgressTask = ProgressTask
Raw.ProgressBar = ProgressBar
Raw.IndeterminateBar = IndeterminateBar
Raw.MultiProgress = MultiProgress
Raw.Progress = Progress
Raw.RasterCanvas = RasterCanvas
Raw.Chart = Chart
Raw.Plot = Chart
--- Classes of the interactive widgets. `title` and `border` options need a Block
--- passed as the second argument of `new`.
Raw.Checkbox = Checkbox
Raw.BigText = BigText
Raw.Scrollbar = Scrollbar
Raw.ScrollArea = ScrollArea
Raw.Tree = Tree
Raw.Menu = Menu
Raw.Modal = Modal
Raw.Pie = Pie
Raw.VtScreen = VtScreen
Raw.PtyTerminal = PtyTerminal
Raw.Repl = Repl

Raw.Terminal = Terminal
Raw.Renderer = Renderer
Raw.Buffer = Buffer
Raw.ImageManager = ImageManager
Raw.Capabilities = Capabilities
Raw.Blitter = Blitter
Raw.Media = Media
Raw.VideoPlayer = VideoPlayer
Raw.Decoder = Decoder
Raw.Parser = Parser
Raw.Posix = posix

return Raw
