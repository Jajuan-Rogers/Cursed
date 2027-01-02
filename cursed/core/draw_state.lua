-- What drawing calls share while a frame is drawn: `g` (cursed.core.draw_context) and
-- `tui.graphics` (cursed.graphics) use the same colors, buffer and limits. There is one
-- table because only one frame is drawn at a time.
local Blend = require("cursed.core.blend")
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
  -- Whether something was drawn with a transparent text color in this frame.
  blended = false,
  -- Whether images were moved below the cells for the sake of a layer.
  lowered = false,
  -- The layers with a z that are still to be put on the frame, in the order of their z.
  layers = {},
  layer_count = 0,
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

-- Puts a layer on the frame when everything else is drawn. Higher z come later, and equal
-- ones in the order in which they were drawn.
function S.defer_layer(layer)
  local layers, count, z = S.layers, S.layer_count, layer:z()
  for i = 1, count do
    if layers[i] == layer then
      for j = i, count - 1 do layers[j] = layers[j + 1] end
      count = count - 1
      break
    end
  end
  local at = count + 1
  while at > 1 and layers[at - 1]:z() > z do
    layers[at] = layers[at - 1]
    at = at - 1
  end
  layers[at] = layer
  S.layer_count = count + 1
end

local function compose_layers()
  local layers, buffer, manager = S.layers, S.frame.buffer, S.frame.image_manager
  for i = 1, S.layer_count do
    layers[i]:_compose(buffer, manager)
    layers[i] = nil
  end
  S.layer_count = 0
end

local UNDER_CELLS = -1073741824

-- Gives the cells with the background `from` in front of lowered images the one `to`.
local function swap_lowered(from, to, text_to)
  local manager, buffer = S.frame.image_manager, S.buffer
  local list = manager and manager.curr_placements
  if list == nil then return end
  for i = 1, #list do
    local p = list[i]
    if p.z ~= nil and p.z < UNDER_CELLS then
      Blend.replace_bg(buffer, p.x, p.y, p.x + p.cols - 1, p.y + p.rows - 1, from, to, text_to)
    end
  end
end

-- Call after changing the background. `caps` tells what the terminal's own colors are.
function S.update_defaults()
  local frame = S.frame
  Blend.set_defaults(frame and frame.caps, S.background)
end

function S.reset(frame, context)
  S.frame, S.buffer, S.context = frame, frame.buffer, context
  S.fg, S.bg, S.attrs, S.decimals = 0, 0, 0, DEFAULT_DECIMALS
  S.line_style, S.tx, S.ty, S.stack_size, S.scissor = "plain", 0, 0, 0, nil
  S.blended, S.lowered, S.layer_count = false, false, 0
  S.update_defaults()
end

-- Also runs after an error, when a clip may still be active.
function S.finish()
  if S.frame == nil then return end
  S.end_scissor()
  if S.layer_count > 0 then compose_layers() end
  if S.blended then Blend.resolve(S.buffer) end
  if S.background ~= 0 then
    -- Images below the cells only show through cells without a background.
    if S.lowered then swap_lowered(0, Blend.CLEAR) end
    S.buffer:set_default_bg(S.background)
    if S.lowered then
      -- Sixel images can't be seen behind text, so there it is the background that fits.
      local manager = S.frame.image_manager
      swap_lowered(Blend.CLEAR, 0, manager and manager.is_sixel and S.background or nil)
    end
  end
  S.frame, S.buffer, S.context = nil, nil, nil
end

return S
