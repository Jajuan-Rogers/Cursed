local ffi = require("ffi")

local function load_relative(full_name, alt_name, relative_path)
  for _, name in ipairs({ full_name, alt_name }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, load_err = loadfile(dir .. "/" .. relative_path)
    if loader then
      local mod = loader()
      package.loaded[full_name] = mod
      package.loaded[alt_name] = mod
      return mod
    end
    error(load_err, 0)
  end
  return require(full_name)
end

local posix = load_relative("src.ffi.posix", "ffi.posix", "../ffi/posix.lua")
local base64 = load_relative("src.kgp.base64", "kgp.base64", "../kgp/base64.lua")
local Protocol = load_relative("src.kgp.protocol", "kgp.protocol", "../kgp/protocol.lua")

local Capabilities = {}

local KGP_QUERY = "\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\"
-- One f=24 pixel; the payload is the name of a segment created for the probe.
local KGP_SHM_QUERY_PREFIX = "\x1b_Gi=32,s=1,v=1,a=q,t=s,S=3,f=24;"
local KITTY_KEYBOARD_QUERY = "\x1b[?u"
local SYNC_OUTPUT_QUERY = "\x1b[?2026$p"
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

local function find_da1(response)
  local pos = 1
  local len = #response
  while pos <= len do
    local start = response:find("\x1b[?", pos, true)
    if not start then return false end
    local i = start + 3
    local saw_digit = false
    while i <= len do
      local b = string.byte(response, i)
      if b >= 48 and b <= 57 then
        saw_digit = true
        i = i + 1
      elseif b == 59 then
        i = i + 1
      else
        break
      end
    end
    if saw_digit and i <= len and string.byte(response, i) == 99 then
      return true
    end
    pos = start + 1
  end
  return false
end

local function find_kitty_keyboard(response)
  local pos = 1
  local len = #response
  while pos <= len do
    local start = response:find("\x1b[?", pos, true)
    if not start then return false end
    local i = start + 3
    local saw_digit = false
    while i <= len do
      local b = string.byte(response, i)
      if b >= 48 and b <= 57 then
        saw_digit = true
        i = i + 1
      elseif b == 59 then
        i = i + 1
      else
        break
      end
    end
    if saw_digit and i <= len and string.byte(response, i) == 117 then
      return true
    end
    pos = start + 1
  end
  return false
end

local function analyze(response)
  local kgp = contains(response, KGP_OK)
  if not kgp then
    kgp = contains(response, KGP_OK_TMUX)
  end
  return {
    kgp = kgp,
    kgp_shm = contains(response, KGP_SHM_OK) or contains(response, KGP_SHM_OK_TMUX),
    kitty_keyboard = find_kitty_keyboard(response),
    sync_output = contains(response, SYNC_SET) or contains(response, SYNC_RESET),
    da1 = find_da1(response),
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

  local forced = opts.force_blitter
  local blitter
  if forced == "kgp" or forced == "sextant" or forced == "halfblock" then
    blitter = forced
  elseif forced == nil or forced == "auto" then
    if kgp then
      blitter = "kgp"
    elseif truecolor or modern_term then
      blitter = "sextant"
    else
      blitter = "halfblock"
    end
  else
    if kgp then
      blitter = "kgp"
    elseif truecolor or modern_term then
      blitter = "sextant"
    else
      blitter = "halfblock"
    end
  end

  return {
    kgp = kgp,
    kgp_shm = kgp and analysis.kgp_shm == true,
    kitty_keyboard = kitty_keyboard,
    sync_output = sync_output,
    truecolor = truecolor,
    tmux = tmux,
    blitter = blitter,
  }
end

return Capabilities
