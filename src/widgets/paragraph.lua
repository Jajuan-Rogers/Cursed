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

local PARAGRAPH = {}
PARAGRAPH.__index = PARAGRAPH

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

local function split_string_to_spans(str, style, out)
  if type(str) ~= "string" then return end
  local start = 1
  local len = #str
  local i = 1
  while i <= len do
    local b = string.byte(str, i)
    if b == 10 then
      local text = string.sub(str, start, i - 1)
      if #text > 0 and string.byte(text, #text) == 13 then
        text = string.sub(text, 1, #text - 1)
      end
      out[#out + 1] = {
        spans = { { text = text, style = style } },
        style = nil,
      }
      start = i + 1
    end
    i = i + 1
  end
  local text = string.sub(str, start, len)
  if #text > 0 and string.byte(text, #text) == 13 then
    text = string.sub(text, 1, #text - 1)
  end
  out[#out + 1] = {
    spans = { { text = text, style = style } },
    style = nil,
  }
end

local function parse_span(item, line_style)
  if type(item) == "string" then
    return { text = item, style = line_style }
  elseif type(item) == "table" then
    local text = item.text
    if text == nil then text = item.content end
    if text == nil then text = item.value end
    if text == nil and type(item[1]) == "string" then
      text = item[1]
    end
    if type(text) ~= "string" then return nil end
    local style = item.style or item.style_override
    if style == nil and (item.fg ~= nil or item.bg ~= nil or item.attrs ~= nil) then
      style = item
    end
    return {
      text = text,
      style = style or line_style,
    }
  end
  return nil
end

local function add_line_spans(out, spans, line_style)
  local line_spans = {}
  if type(spans) == "string" then
    local parsed = parse_span(spans, line_style)
    if parsed then line_spans[1] = parsed end
  elseif type(spans) == "table" then
    for i = 1, #spans do
      local parsed = parse_span(spans[i], line_style)
      if parsed then line_spans[#line_spans + 1] = parsed end
    end
  end
  out[#out + 1] = { spans = line_spans, style = line_style }
end

local function parse_input(input)
  local lines = {}
  if type(input) == "string" then
    split_string_to_spans(input, nil, lines)
    return lines
  end
  if type(input) ~= "table" then
    return lines
  end

  if input.text ~= nil or input.content ~= nil then
    local text = input.text
    if text == nil then text = input.content end
    if type(text) == "string" then
      local before = #lines
      split_string_to_spans(text, nil, lines)
      for i = before + 1, #lines do
        lines[i].style = input.style
        if lines[i].spans[1] then
          lines[i].spans[1].style = input.style or lines[i].spans[1].style
        end
      end
      return lines
    end
  end

  if input.spans ~= nil and input[1] == nil then
    add_line_spans(lines, input.spans, input.style)
    return lines
  end

  for i = 1, #input do
    local item = input[i]
    if type(item) == "string" then
      split_string_to_spans(item, nil, lines)
    elseif type(item) == "table" then
      if item.text ~= nil or item.content ~= nil then
        local text = item.text
        if text == nil then text = item.content end
        if type(text) == "string" then
          local before = #lines
          split_string_to_spans(text, item.style, lines)
          for j = before + 1, #lines do
            lines[j].style = item.style
          end
        end
      elseif item.spans ~= nil then
        add_line_spans(lines, item.spans, item.style)
      elseif item[1] ~= nil then
        add_line_spans(lines, item, item.style)
      else
        lines[#lines + 1] = { spans = {}, style = item.style }
      end
    end
  end
  return lines
end

local function is_options_table(t)
  if type(t) ~= "table" then return false end
  if t.text ~= nil or t.lines ~= nil or t.content ~= nil or t.spans ~= nil
    or t.block ~= nil or t.style ~= nil or t.wrap ~= nil or t.align ~= nil
    or t.scroll_y ~= nil or t.tab_width ~= nil then
    return true
  end
  return false
end

-- Expand '\t' to spaces aligned to deterministic tab stops (every `tab_width`
-- columns from the start of each source line), tracking the display column
-- across spans so the measured width matches what gets rendered.
local function expand_tabs(lines, tab_width)
  if tab_width <= 0 then return lines end
  local cell = Common.cell
  for i = 1, #lines do
    local line = lines[i]
    if line and type(line.spans) == "table" then
      local col = 0
      for j = 1, #line.spans do
        local span = line.spans[j]
        local text = span.text
        if type(text) == "string" then
          local out = {}
          local out_n = 0
          local k = 1
          local len = #text
          while k <= len do
            local b = string.byte(text, k)
            if b == 9 then
              local spaces = tab_width - (col % tab_width)
              if spaces <= 0 then spaces = tab_width end
              out_n = out_n + 1
              out[out_n] = string.rep(" ", spaces)
              col = col + spaces
              k = k + 1
            else
              local cp, next_i = cell.decode_utf8(text, k)
              if not cp or next_i <= k then next_i = k + 1 end
              local n = next_i - k
              if n < 1 then n = 1 end
              out_n = out_n + 1
              out[out_n] = string.sub(text, k, next_i - 1)
              col = col + cell.char_width(cp)
              k = next_i
            end
          end
          if out_n > 0 then
            span.text = table.concat(out)
          end
        end
      end
    end
  end
  return lines
end

function PARAGRAPH.new(a, b)
  local opts
  local input
  if type(a) == "string" then
    opts = type(b) == "table" and b or {}
    input = a
  elseif is_options_table(a) then
    opts = a
    input = a.text
    if input == nil then input = a.lines end
    if input == nil then input = a.content end
  elseif type(a) == "table" then
    opts = type(b) == "table" and b or {}
    input = a
  else
    opts = {}
  end

  if input == nil and type(opts) == "table" then
    input = opts.text
    if input == nil then input = opts.lines end
    if input == nil then input = opts.content end
    if input == nil and opts.spans ~= nil then
      input = { spans = opts.spans, style = opts.style }
    end
  end

  local self = setmetatable({
    block = as_block(opts.block),
    wrap = opts.wrap == true,
    align = opts.align or "left",
    scroll_y = Common.to_int(opts.scroll_y, 0),
    tab_width = Common.to_int(opts.tab_width, 4),
    style = opts.style,
    _source_lines = expand_tabs(parse_input(input), Common.to_int(opts.tab_width, 4)),
    _source_count = 0,
    _cache_width = -1,
    _wrapped = {},
    _wrapped_count = 0,
    _inner_rect = { x = 0, y = 0, width = 0, height = 0 },
  }, PARAGRAPH)
  self._source_count = #self._source_lines
  return self
end

PARAGRAPH.Paragraph = PARAGRAPH

function PARAGRAPH:set_text(input)
  self._source_lines = expand_tabs(parse_input(input), self.tab_width)
  self._source_count = #self._source_lines
  self._cache_width = -1
  return self
end

local function new_visual()
  return { segments = {}, width = 0, count = 0 }
end

local function push_segment(visual, text, style, line_style, width)
  if type(text) ~= "string" or #text == 0 then return end
  local index = visual.count + 1
  visual.segments[index] = {
    text = text,
    style = style,
    line_style = line_style,
    width = width,
  }
  visual.count = index
  visual.width = visual.width + width
end

function PARAGRAPH:_ensure_layout(width)
  width = Common.non_negative(width)
  if self._cache_width == width then return end
  self._cache_width = width

  local source = self._source_lines
  local source_count = self._source_count
  local wrapped = self._wrapped
  local out_index = 0

  if not self.wrap or width <= 0 then
    for i = 1, source_count do
      local line = source[i]
      out_index = out_index + 1
      local visual = wrapped[out_index]
      if not visual then
        visual = new_visual()
        wrapped[out_index] = visual
      else
        visual.count = 0
        visual.width = 0
      end
      local spans = line.spans
      for j = 1, #spans do
        local span = spans[j]
        local text = span.text
        local sw = Common.text_width(text)
        push_segment(visual, text, span.style, line.style, sw)
      end
    end
  else
    local cell = Common.cell
    for i = 1, source_count do
      local line = source[i]
      local spans = line.spans
      out_index = out_index + 1
      local visual = wrapped[out_index]
      if not visual then
        visual = new_visual()
        wrapped[out_index] = visual
      else
        visual.count = 0
        visual.width = 0
      end
      local used = 0

      for j = 1, #spans do
        local span = spans[j]
        local text = span.text
        local len = #text
        local byte_pos = 1
        local segment_start = 1
        local last_end = 1
        while byte_pos <= len do
          local cp, next_i = cell.decode_utf8(text, byte_pos)
          if not cp or not next_i or next_i <= byte_pos then
            next_i = byte_pos + 1
            cp = nil
          end
          local cw = cp and cell.char_width(cp) or 1
          if cw > 0 and used > 0 and used + cw > width then
            if last_end > segment_start then
              local slice = string.sub(text, segment_start, last_end - 1)
              push_segment(visual, slice, span.style, line.style, Common.text_width(slice))
            end
            out_index = out_index + 1
            visual = wrapped[out_index]
            if not visual then
              visual = new_visual()
              wrapped[out_index] = visual
            else
              visual.count = 0
              visual.width = 0
            end
            used = 0
            segment_start = byte_pos
          end
          last_end = next_i
          if cw > 0 then used = used + cw end
          byte_pos = next_i
        end
        if last_end > segment_start then
          local slice = string.sub(text, segment_start, last_end - 1)
          local seg_width = Common.text_width(slice)
          push_segment(visual, slice, span.style, line.style, seg_width)
        end
      end
    end
  end

  for i = #wrapped, out_index + 1, -1 do
    wrapped[i] = nil
  end
  self._wrapped_count = out_index
end

function PARAGRAPH:render(frame, rect)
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

  if self.style then
    Common.fill_rect(buffer, inner, self.style)
  end

  self:_ensure_layout(iw)
  local wrapped = self._wrapped
  local wrapped_count = self._wrapped_count
  local scroll = Common.to_int(self.scroll_y, 0)
  if scroll < 0 then scroll = 0 end

  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local y_start = iy
  if y_start < 1 then y_start = 1 end
  local y_end = iy + ih - 1
  if y_end > buffer.height then y_end = buffer.height end
  if y_end < y_start then return true end

  local max_x = ix + iw - 1
  for y = y_start, y_end do
    local row_offset = y - iy
    local index = scroll + row_offset + 1
    if index > wrapped_count then break end
    local visual = wrapped[index]
    if visual then
      local line_offset = 0
      if self.align == "center" then
        line_offset = math.floor((iw - visual.width) / 2)
      elseif self.align == "right" then
        line_offset = iw - visual.width
      end
      if line_offset < 0 then line_offset = 0 end
      local x = ix + line_offset
      local segments = visual.segments
      for s = 1, visual.count do
        if x > max_x then break end
        local segment = segments[s]
        local fg, bg, attrs = Common.resolve_style(
          segment.line_style, base_fg, base_bg, base_attrs
        )
        fg, bg, attrs = Common.resolve_style(segment.style, fg, bg, attrs)
        local remaining = max_x - x + 1
        local written = buffer:set_string(
          x, y, segment.text, fg, bg, attrs, remaining
        )
        if written <= 0 then break end
        x = x + written
      end
    end
  end

  return true
end

return PARAGRAPH
