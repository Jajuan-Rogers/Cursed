-- What drawing calls share while a frame is drawn: `g` (cursed.core.draw_context) and
-- `tui.graphics` (cursed.graphics) use the same colors, buffer and limits. There is one
-- table because only one frame is drawn at a time.
local OutBuf = require("cursed.core.outbuf")
local Scratch = require("cursed.core.scratch")

local DEFAULT_DECIMALS = 2

---@class Cursed.DrawState
local S = {
  -- nil outside of tui.draw.
  frame = nil,
  buffer = nil,
  context = nil,
  gui = nil,
  out = OutBuf.new(1024),
  fg = 0,
  bg = 0,
  attrs = 0,
  decimals = DEFAULT_DECIMALS,
  line_style = "plain",
  tx = 0,
  ty = 0,
  stack_size = 0,
  -- The clip of setScissor that is active at this level of nesting.
  scissor = nil,
  -- Kept between frames. 0 is the terminal's own background.
  background = 0,
}

-- Unused clips. Nested ones are needed when a modal or scroll area is drawn in between.
local free_clips, free_count = {}, 0

function S.begin_scissor(x, y, width, height)
  S.end_scissor()
  local clip
  if free_count > 0 then
    clip = free_clips[free_count]
    free_count = free_count - 1
  else
    clip = Scratch.new()
  end
  -- When nothing is visible, drawing goes to a buffer without cells.
  clip.hidden = not clip:begin_clip(S.frame, x, y, width, height)
  clip.hidden_from = S.frame.buffer
  if clip.hidden then S.frame.buffer = clip.nothing or Scratch.new().buffer end
  if clip.hidden then clip.nothing = S.frame.buffer end
  S.scissor, S.buffer = clip, S.frame.buffer
end

function S.end_scissor()
  local clip = S.scissor
  if clip == nil then return end
  S.scissor = nil
  if clip.hidden then S.frame.buffer = clip.hidden_from else clip:finish() end
  clip.hidden_from = nil
  S.buffer = S.frame.buffer
  free_count = free_count + 1
  free_clips[free_count] = clip
end

function S.reset(frame, context)
  S.frame, S.buffer, S.context = frame, frame.buffer, context
  S.fg, S.bg, S.attrs, S.decimals = 0, 0, 0, DEFAULT_DECIMALS
  S.line_style, S.tx, S.ty, S.stack_size, S.scissor = "plain", 0, 0, 0, nil
end

-- Also runs after an error, when a clip may still be active.
function S.finish()
  if S.frame == nil then return end
  S.end_scissor()
  if S.background ~= 0 then S.buffer:set_default_bg(S.background) end
  S.frame, S.buffer, S.context = nil, nil, nil
end

return S
