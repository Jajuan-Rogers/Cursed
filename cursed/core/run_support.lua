-- Helpers shared by cursed.raw.run and the Layer 1 session.
local posix = require("cursed.ffi.posix")
local Capabilities = require("cursed.core.capabilities")
local ImageManager = require("cursed.kgp.manager")
local SixelManager = require("cursed.sixel.manager")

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

local function collect_caps(opts, term)
  local caps = opts.caps
  if opts.detect_capabilities ~= false and caps == nil then
    local cap_opts = opts.capabilities_opts
    if type(cap_opts) ~= "table" then cap_opts = {} end
    local detect_opts = {
      timeout_ms = cap_opts.timeout_ms or opts.capability_timeout_ms or 120,
      force_blitter = cap_opts.force_blitter or opts.blitter or "auto",
      tmux = cap_opts.tmux,
      cursor = opts.inline ~= nil and opts.inline ~= false,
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

local function new_image_manager(opts, caps, manager_opts)
  local blitter = opts.blitter
  if blitter == nil or blitter == "auto" then blitter = caps and caps.blitter end
  return (blitter == "sixel" and SixelManager or ImageManager).new(manager_opts)
end

return {
  new_image_manager = new_image_manager,
  is_output_closed = is_output_closed,
  collect_caps = collect_caps,
}
