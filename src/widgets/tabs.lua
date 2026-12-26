local function load_widget(file)
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/" .. file)
    if loader then return loader() end
    error(err, 0)
  end
  return require("src.widgets." .. file:gsub("%.lua$", ""))
end

local Common = load_widget("common.lua")
local Block = load_widget("block.lua")

local TABS = {}
TABS.__index = TABS

local function as_block(value)
  if value == nil then return nil end
  if type(value) == "table" and type(value.render) == "function" then
    return value
  end
  if type(value) == "table" or type(value) == "string" then
    return Block.new(value)
  end
  return nil
end

local function normalize_padding(value)
  local left, right = 0, 0
  if type(value) == "number" then
    left = Common.non_negative(value)
    right = left
  elseif type(value) == "table" then
    left = Common.to_int(value.left or value.horizontal or value[1], 0)
    right = Common.to_int(value.right or value.horizontal or value[1], 0)
    if left < 0 then left = 0 end
    if right < 0 then right = 0 end
  end
  return left, right
end

local function normalize_title(value)
  if type(value) == "string" then return value end
  if type(value) == "table" then
    local text = value.text or value.title or value[1]
    if type(text) == "string" then return text end
  end
  if value == nil then return "" end
  return tostring(value)
end

function TABS.new(a, b)
  local opts
  if type(a) == "table" and a.titles == nil and a[1] ~= nil then
    opts = type(b) == "table" and b or {}
    opts.titles = a
  elseif type(a) == "table" then
    opts = a
  else
    opts = type(b) == "table" and b or {}
  end

  local source_titles = opts.titles
  if type(source_titles) ~= "table" then source_titles = {} end
  local titles = {}
  for i = 1, #source_titles do
    titles[i] = normalize_title(source_titles[i])
  end

  local divider = opts.divider
  if type(divider) ~= "string" then divider = " │ " end
  local pad_left, pad_right = normalize_padding(opts.padding)

  local self = setmetatable({
    titles = titles,
    selected = Common.to_int(opts.selected, 1),
    divider = divider,
    divider_width = Common.text_width(divider),
    padding = opts.padding,
    pad_left = pad_left,
    pad_right = pad_right,
    style = opts.style,
    highlight_style = opts.highlight_style or opts.selected_style,
    block = as_block(opts.block),
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, TABS)
  return self
end

TABS.Tabs = TABS

function TABS:set_titles(titles)
  local normalized = {}
  if type(titles) == "table" then
    for i = 1, #titles do
      normalized[i] = normalize_title(titles[i])
    end
  end
  self.titles = normalized
  return self
end

function TABS:tab_at_click(rect, mouse_x)
  if type(rect) ~= "table" then return nil end
  local mx = tonumber(mouse_x)
  if not mx then return nil end
  mx = math.floor(mx)

  local inner = rect
  if self.block then
    inner = self.block:inner(rect, self._inner_rect)
  end
  local ix = Common.to_int(inner.x, 1)
  local iw = Common.non_negative(inner.width)
  if iw <= 0 then return nil end
  local x_end = ix + iw - 1
  if mx < ix or mx > x_end then return nil end

  local titles = self.titles
  local count = #titles
  if count <= 0 then return nil end

  local x = ix
  local divider_width = self.divider_width
  local pad_left = self.pad_left
  local pad_right = self.pad_right

  for i = 1, count do
    if i > 1 then
      x = x + divider_width
      if x > x_end then return nil end
    end
    local tab_start = x
    x = x + pad_left
    local title = titles[i]
    local title_width = Common.text_width(title)
    local click_end = x + title_width + pad_right - 1
    if click_end > x_end then click_end = x_end end
    if mx >= tab_start and mx <= click_end then
      self.selected = i
      return i
    end
    x = x + title_width + pad_right
    if x > x_end then return nil end
  end
  return nil
end

local function draw_spaces(buffer, x, y, count, fg, bg, attrs, x_end)
  if count <= 0 then return 0 end
  if x > x_end then return 0 end
  local limit = x + count - 1
  if limit > x_end then limit = x_end end
  local written = 0
  for col = x, limit do
    buffer:set_cell(col, y, " ", fg, bg, attrs, 1)
    written = written + 1
  end
  return written
end

function TABS:render(frame, rect)
  if not frame or not frame.buffer or type(rect) ~= "table" then return false end
  local buffer = frame.buffer
  local inner = rect
  if self.block then
    self.block:render(frame, rect)
    inner = self.block:inner(rect, self._inner_rect)
  end

  local ix = Common.to_int(inner.x, 1)
  local iy = Common.to_int(inner.y, 1)
  local iw = Common.non_negative(inner.width)
  local ih = Common.non_negative(inner.height)
  if iw <= 0 or ih <= 0 then return false end
  if iy < 1 or iy > buffer.height then return true end

  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local hl_fg, hl_bg, hl_attrs = Common.resolve_style(
    self.highlight_style, base_fg, base_bg, base_attrs
  )

  local draw_end = ix + iw - 1
  if draw_end > buffer.width then draw_end = buffer.width end
  if ix <= draw_end then
    for x = ix, draw_end do
      buffer:set_cell(x, iy, " ", base_fg, base_bg, base_attrs, 1)
    end
  end

  local titles = self.titles
  local count = #titles
  if count <= 0 then return true end

  local selected = Common.to_int(self.selected, 1)
  if selected < 1 then selected = 1 end
  if selected > count then selected = count end

  local x = ix
  local divider = self.divider
  local divider_width = self.divider_width
  local pad_left = self.pad_left
  local pad_right = self.pad_right

  for i = 1, count do
    if x > draw_end then break end

    if i > 1 then
      local remaining = draw_end - x + 1
      if remaining <= 0 then break end
      if divider_width <= 0 then
        -- No divider to draw.
      elseif divider_width <= remaining then
        buffer:set_string(x, iy, divider, base_fg, base_bg, base_attrs, remaining)
        x = x + divider_width
      else
        buffer:set_string(x, iy, divider, base_fg, base_bg, base_attrs, remaining)
        break
      end
      if x > draw_end then break end
    end

    local is_selected = (i == selected)
    local fg, bg, attrs
    if is_selected then
      fg, bg, attrs = hl_fg, hl_bg, hl_attrs
    else
      fg, bg, attrs = base_fg, base_bg, base_attrs
    end

    if pad_left > 0 then
      local written = draw_spaces(
        buffer, x, iy, pad_left, fg, bg, attrs, draw_end
      )
      x = x + pad_left
      if written < pad_left or x > draw_end then break end
    end

    local title = titles[i]
    local title_width = Common.text_width(title)
    local remaining = draw_end - x + 1
    if remaining <= 0 then break end
    if title_width > 0 then
      local max_width = remaining
      buffer:set_string(x, iy, title, fg, bg, attrs, max_width)
      if title_width > remaining then
        x = draw_end + 1
        break
      end
      x = x + title_width
    end

    if pad_right > 0 then
      local written = draw_spaces(
        buffer, x, iy, pad_right, fg, bg, attrs, draw_end
      )
      x = x + pad_right
      if written < pad_right or x > draw_end then break end
    end
  end

  return true
end

return TABS
