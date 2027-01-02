local ffi = require("ffi")

local posix = require("cursed.ffi.posix")
local base64 = require("cursed.kgp.base64")
local Protocol = require("cursed.kgp.protocol")

local Capabilities = {}

local KGP_QUERY = "\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\"
-- One f=24 pixel; the payload is the name of a segment created for the probe.
local KGP_SHM_QUERY_PREFIX = "\x1b_Gi=32,s=1,v=1,a=q,t=s,S=3,f=24;"
local KITTY_KEYBOARD_QUERY = "\x1b[?u"
local SYNC_OUTPUT_QUERY = "\x1b[?2026$p"
-- The default text and background colors, which transparent colors are mixed with.
local DEFAULT_COLORS_QUERY = "\x1b]10;?\x1b\\\x1b]11;?\x1b\\"
-- How many colors a sixel image may have (XTSMGRAPHICS).
local SIXEL_COLORS_QUERY = "\x1b[?1;1;0S"
-- The largest sixel image, and the size of a cell in pixels for terminals that do not tell the
-- kernel.
local SIXEL_SIZE_QUERY = "\x1b[?2;1;0S"
local CELL_SIZE_QUERY = "\x1b[16t"
-- The name and version of the terminal (XTVERSION).
local VERSION_QUERY = "\x1b[>0q"
local CURSOR_QUERY = "\x1b[6n"
local DA1_QUERY = "\x1b[c"

local KGP_OK = "\x1b_Gi=31;OK\x1b\\"
local KGP_OK_TMUX = "\x1b\x1b_Gi=31;OK\x1b\x1b\\"
local KGP_SHM_OK = "\x1b_Gi=32;OK\x1b\\"
local KGP_SHM_OK_TMUX = "\x1b\x1b_Gi=32;OK\x1b\x1b\\"
local SYNC_SET = "\x1b[?2026;1$y"
local SYNC_RESET = "\x1b[?2026;2$y"

Capabilities.KGP_QUERY = KGP_QUERY
Capabilities.KGP_SHM_QUERY_PREFIX = KGP_SHM_QUERY_PREFIX
Capabilities.KITTY_KEYBOARD_QUERY = KITTY_KEYBOARD_QUERY
Capabilities.SYNC_OUTPUT_QUERY = SYNC_OUTPUT_QUERY
Capabilities.DA1_QUERY = DA1_QUERY

local function wrap_tmux(sequence)
  local doubled = sequence:gsub("\27", "\27\27")
  return "\x1bPtmux;" .. doubled .. "\x1b\\"
end

Capabilities.wrap_tmux = wrap_tmux

local function lower(value)
  if type(value) ~= "string" then return "" end
  return string.lower(value)
end

local function contains(haystack, needle)
  return haystack:find(needle, 1, true) ~= nil
end

-- The parameters of the answer `CSI ? ... final`, or nil.
local function find_answer(response, final)
  return response:match("\27%[%?(%d[%d;]*)" .. final)
end

-- DA1 lists 4 when the terminal draws sixel images. The first number is the kind of terminal.
local function has_sixel(da1)
  return da1 ~= nil and (da1 .. ";"):find(";4;", 1, true) ~= nil
end

-- A color of 1 to 4 hex digits per channel, as in rgb:ffff/8080/0000.
local function find_color(response, code)
  local channels = { response:match("\27%]" .. code .. ";rgba?:(%x+)/(%x+)/(%x+)") }
  if #channels ~= 3 then return nil end
  local color = 0
  for i = 1, 3 do
    local digits = channels[i]
    if #digits > 4 then return nil end
    color = color * 256 + math.floor(tonumber(digits, 16) / (16 ^ #digits - 1) * 255 + 0.5)
  end
  return color
end

-- The first versions that draw the octant characters of Unicode 16 themselves. With other
-- terminals it depends on the font, and nothing tells. VTE, which is inside of GNOME Terminal
-- and many more, calls 0.78.0 "VTE(7800)".
local OCTANTS_SINCE = {
  kitty = { 0, 40, 0 }, foot = { 1, 20, 0 }, ghostty = { 1, 1, 3 }, vte = { 7800, 0, 0 },
}

-- Whether the answer to VERSION_QUERY, as in "kitty(0.42.1)" or "ghostty 1.2.0", is from a
-- terminal that draws octants.
local function has_octants(version)
  local name, major, rest = version:match("^(%a+)[ %(]+(%d+)([%d%.]*)")
  local since = name and OCTANTS_SINCE[name:lower()]
  if since == nil then return false end
  local minor, patch = rest:match("^%.(%d+)%.?(%d*)")
  local found = { tonumber(major), tonumber(minor) or 0, tonumber(patch) or 0 }
  for i = 1, 3 do
    if found[i] ~= since[i] then return found[i] > since[i] end
  end
  return true
end

-- nil if the terminal did not answer, or nonsense.
local function positive(digits, most)
  local value = tonumber(digits)
  if value == nil or value < 1 or value > (most or 65535) then return nil end
  return value
end

local function analyze(response)
  local kgp = contains(response, KGP_OK)
  if not kgp then
    kgp = contains(response, KGP_OK_TMUX)
  end
  local da1 = find_answer(response, "c")
  local colors = response:match("\27%[%?1;0;(%d+)S")
  local sixel_width, sixel_height = response:match("\27%[%?2;0;(%d+);(%d+)S")
  local cell_height, cell_width = response:match("\27%[6;(%d+);(%d+)t")
  return {
    kgp = kgp,
    sixel = has_sixel(da1),
    sixel_colors = positive(colors),
    sixel_width = positive(sixel_width),
    sixel_height = positive(sixel_height),
    cell_width = positive(cell_width, 256),
    cell_height = positive(cell_height, 256),
    default_fg = find_color(response, "10"),
    default_bg = find_color(response, "11"),
    cursor_col = tonumber((response:match("\27%[%d+;(%d+)R"))),
    kgp_shm = contains(response, KGP_SHM_OK) or contains(response, KGP_SHM_OK_TMUX),
    kitty_keyboard = find_answer(response, "u") ~= nil,
    sync_output = contains(response, SYNC_SET) or contains(response, SYNC_RESET),
    octant = has_octants(response:match("\27P>|([^\27]*)\27") or ""),
    da1 = da1 ~= nil,
  }
end

-- The terminal may run on another host or in a sandbox where it can't open our
-- shared memory, and it would drop t=s images silently. Only a real segment
-- tells. Returns nil if none can be created.
local function shm_probe()
  local name = Protocol.create_shm("\0\0\0", 3)
  if not name then return nil end
  return KGP_SHM_QUERY_PREFIX .. base64.encode(name) .. "\x1b\\", name
end

local function sleep_ms(ms)
  if ms <= 0 then return end
  pcall(function()
    ffi.C.poll(nil, 0, ms)
  end)
end

local function env_value(opts, field, env_name)
  if opts[field] ~= nil then return tostring(opts[field]) end
  local value = os.getenv(env_name)
  if value == nil then return "" end
  return value
end

local function resolve_tmux(opts)
  if opts.tmux ~= nil then return opts.tmux ~= false end
  local value = os.getenv("TMUX")
  return value ~= nil and value ~= ""
end

local function run_probe(write_fn, poll_fn, probe, opts)
  local response = ""
  local analysis = analyze("")
  local wrote, write_err = write_fn(probe, #probe)
  local write_failed = (wrote == false) or (wrote == nil and write_err ~= nil)

  if not write_failed then
    local timeout_ms = tonumber(opts.timeout_ms)
    if timeout_ms == nil or timeout_ms ~= timeout_ms
      or timeout_ms == math.huge or timeout_ms == -math.huge then
      timeout_ms = 120
    end
    if timeout_ms < 0 then timeout_ms = 0 end

    local now_fn = opts.now_fn
    if type(now_fn) ~= "function" then
      now_fn = posix.monotonic_sec
    end
    local start = tonumber(now_fn()) or 0
    local deadline = start + timeout_ms / 1000
    local polled = false

    while true do
      local now = tonumber(now_fn()) or start
      local remaining = deadline - now
      if remaining < 0 then remaining = 0 end
      if polled and remaining <= 0 then break end

      local wait_ms = math.floor(remaining * 1000 + 0.999)
      local chunk, poll_err = poll_fn(wait_ms)
      polled = true

      if chunk == "resize" then
        -- Ignore terminal resize notifications during the probe.
      elseif type(chunk) == "string" then
        if #chunk > 0 then
          response = response .. chunk
          if #response > 131072 then
            response = response:sub(-131072)
          end
          analysis = analyze(response)
          if analysis.da1 then break end
        end
      end

      if (chunk == nil or chunk == "") and poll_err ~= nil then
        break
      end

      local after = tonumber(now_fn()) or now
      if (chunk == nil or chunk == "") and (after - now) < 0.0002 then
        local sleep_for = math.floor(remaining * 1000)
        if sleep_for <= 0 then break end
        if sleep_for > 1 then sleep_for = 1 end
        sleep_ms(sleep_for)
        after = tonumber(now_fn()) or after
      end
      if after >= deadline then break end
    end
  end
  return analysis
end

function Capabilities.detect(terminal, opts)
  opts = type(opts) == "table" and opts or {}

  local tmux = resolve_tmux(opts)
  local colorterm = lower(env_value(opts, "colorterm", "COLORTERM"))
  local term = lower(env_value(opts, "term", "TERM"))

  local write_fn = opts.write_fn
  if not write_fn and terminal and type(terminal.write_all) == "function" then
    write_fn = function(data, len)
      return terminal:write_all(data, len)
    end
  end

  local poll_fn = opts.poll_fn
  if not poll_fn and terminal and type(terminal.poll_events) == "function" then
    poll_fn = function(timeout_ms)
      local ev, err = terminal:poll_events(timeout_ms)
      if ev == "resize" then return nil, nil end
      if ev == "signal" then return nil, "signal " .. tostring(err) end
      if ev == "input" then return err, nil end
      if ev == nil then return nil, err end
      return nil, nil
    end
  end

  local analysis = analyze("")
  if write_fn and poll_fn then
    local kgp_probe = KGP_QUERY
    local shm_query, shm_name = shm_probe()
    if tmux then
      kgp_probe = wrap_tmux(kgp_probe)
      if shm_query then shm_query = wrap_tmux(shm_query) end
    end
    local probe = kgp_probe
      .. (shm_query or "")
      .. KITTY_KEYBOARD_QUERY
      .. SYNC_OUTPUT_QUERY
      .. DEFAULT_COLORS_QUERY
      .. SIXEL_COLORS_QUERY
      .. SIXEL_SIZE_QUERY
      .. CELL_SIZE_QUERY
      .. VERSION_QUERY
      .. (opts.cursor and CURSOR_QUERY or "")
      .. DA1_QUERY

    local ok, result = pcall(run_probe, write_fn, poll_fn, probe, opts)
    -- A terminal that read the segment has unlinked it already.
    if shm_name then posix.shm_unlink(shm_name) end
    if not ok then error(result, 0) end
    analysis = result
  end

  local kgp = analysis.kgp == true
  local kitty_keyboard = analysis.kitty_keyboard == true
  local sync_output = analysis.sync_output == true

  local modern_term = contains(term, "kitty")
    or contains(term, "wezterm")
    or contains(term, "foot")
    or contains(term, "ghostty")
    or contains(term, "alacritty")
    or contains(term, "contour")
    or contains(term, "rio")

  local truecolor = contains(colorterm, "truecolor")
    or contains(colorterm, "24bit")
    or contains(term, "truecolor")
    or contains(term, "24bit")
    or contains(term, "direct")
    or modern_term
    or kgp

  -- tmux says that it draws sixel images even when the terminal around it does not, and then
  -- shows a placeholder. So there they have to be asked for.
  local sixel = analysis.sixel == true and not kgp
  -- tmux answers with its own name, so octants have to be asked for there as well.
  local octant = analysis.octant == true
  local forced = opts.force_blitter
  local blitter
  if forced == "kgp" or forced == "sixel" or forced == "octant"
    or forced == "sextant" or forced == "halfblock" then
    blitter = forced
  elseif kgp then
    blitter = "kgp"
  elseif sixel and not tmux then
    blitter = "sixel"
  elseif octant then
    blitter = "octant"
  elseif truecolor then
    blitter = "sextant"
  else
    blitter = "halfblock"
  end

  return {
    kgp = kgp,
    kgp_shm = kgp and analysis.kgp_shm == true,
    kitty_keyboard = kitty_keyboard,
    sync_output = sync_output,
    truecolor = truecolor,
    tmux = tmux,
    octant = octant,
    blitter = blitter,
    sixel = analysis.sixel == true,
    sixel_colors = analysis.sixel_colors,
    sixel_width = analysis.sixel_width,
    sixel_height = analysis.sixel_height,
    cell_width = analysis.cell_width,
    cell_height = analysis.cell_height,
    -- These go to the next row after an image, which scrolls the screen at its bottom.
    sixel_scrolls = env_value(opts, "konsole", "KONSOLE_VERSION") ~= ""
      or env_value(opts, "vte", "VTE_VERSION") ~= "",
    default_fg = analysis.default_fg,
    default_bg = analysis.default_bg,
    cursor_col = analysis.cursor_col,
  }
end

return Capabilities
