-- Draws the text around and on a plot: tick labels, axis labels and the legend.
local Common = require("cursed.widgets.common")
local Colors = require("cursed.widgets.chart.colors")

local resolve_series_color = Colors.of_series

local Labels = {}

local function draw_buffer_text(buffer, x, y, text, max_w, fg, bg, attrs)
  if type(text) ~= "string" or #text == 0 then return false end
  local xi = math.floor(tonumber(x) or 0)
  local yi = math.floor(tonumber(y) or 0)
  local w = math.floor(tonumber(max_w) or 0)
  if xi < 1 then
    w = w + xi - 1
    xi = 1
  end
  if yi < 1 or yi > buffer.height or w <= 0 or xi > buffer.width then
    return false
  end
  if xi + w - 1 > buffer.width then w = buffer.width - xi + 1 end
  if w <= 0 then return false end
  buffer:set_string(xi, yi, text, fg, bg, attrs, w)
  return true
end

function Labels.draw(self, buffer, xmin, xmax, ymin, ymax, pw, ph, margin_left, margin_bottom, ascii_border)
  local base_fg, base_bg, base_attrs = Common.style_parts(self.style)
  local fg = Colors.LABEL
  local px0, py0 = self._plot_x, self._plot_y
  local ix = px0 - margin_left

  if margin_left > 0 then
    for i = 1, self._y_tick_count do
      local v = self._y_tick_vals[i]
      if v >= ymin and v <= ymax then
        local label = self._y_tick_labels[i]
        local row = ph > 1 and
          math.floor((ymax - v) / (ymax - ymin) * (ph - 1) + 0.5) or 0
        local lw = Common.text_width(label or "")
        local tx = px0 - lw
        if tx < ix then tx = ix end
        draw_buffer_text(buffer, tx, py0 + row, label, margin_left,
          fg, base_bg, base_attrs)
      end
    end
  end
  if margin_bottom > 0 then
    for i = 1, self._x_tick_count do
      local v = self._x_tick_vals[i]
      if v >= xmin and v <= xmax then
        local label = self._x_tick_labels[i]
        local col = pw > 1 and
          math.floor((v - xmin) / (xmax - xmin) * (pw - 1) + 0.5) or 0
        local lw = Common.text_width(label or "")
        local tx = px0 + col - math.floor(lw / 2)
        if tx < px0 then tx = px0 end
        if tx + lw - 1 > px0 + pw - 1 then tx = px0 + pw - lw end
        if tx < ix then tx = ix end
        draw_buffer_text(buffer, tx, py0 + ph, label, pw,
          fg, base_bg, base_attrs)
      end
    end
  end
  if type(self.x_label) == "string" and #self.x_label > 0
    and margin_bottom >= 2 then
    local lw = Common.text_width(self.x_label)
    local tx = px0 + math.floor((pw - lw) / 2)
    if tx < px0 then tx = px0 end
    draw_buffer_text(buffer, tx, py0 + ph + 1, self.x_label, pw,
      fg, base_bg, base_attrs)
  end
  if type(self.y_label) == "string" and #self.y_label > 0
    and margin_left > 0 then
    draw_buffer_text(buffer, ix, py0, self.y_label, margin_left,
      fg, base_bg, base_attrs)
  end

  if self.show_legend and pw >= 10 and ph >= 3 then
    local count = 0
    local max_name = 0
    for i = 1, self.series_count do
      local s = self.series[i]
      if type(s.name) == "string" and #s.name > 0 then
        count = count + 1
        local w = Common.text_width(s.name)
        if w > max_name then max_name = w end
      end
    end
    local box_w = max_name + 4
    local box_h = count + 2
    if count > 0 and box_w <= pw and box_h <= ph then
      local bx = px0 + pw - box_w
      local by = py0
      local tl = ascii_border and "+" or "┌"
      local tr = ascii_border and "+" or "┐"
      local bl = ascii_border and "+" or "└"
      local br = ascii_border and "+" or "┘"
      local hz = ascii_border and "-" or "─"
      local vt = ascii_border and "|" or "│"
      for r = 0, box_h - 1 do
        for c = 0, box_w - 1 do
          local ch = " "
          if r == 0 then ch = (c == 0 and tl or (c == box_w - 1 and tr or hz))
          elseif r == box_h - 1 then
            ch = (c == 0 and bl or (c == box_w - 1 and br or hz))
          elseif c == 0 then ch = vt
          elseif c == box_w - 1 then ch = vt end
          buffer:set_cell(bx + c, by + r, ch, fg, Colors.LEGEND_BG, base_attrs, 1)
        end
      end
      local row = 1
      for i = 1, self.series_count do
        local s = self.series[i]
        if type(s.name) == "string" and #s.name > 0 then
          local scol = resolve_series_color(s, i)
          local marker = ascii_border and "*" or "─"
          buffer:set_string(bx + 1, by + row, marker, scol, Colors.LEGEND_BG,
            base_attrs, 1)
          draw_buffer_text(buffer, bx + 3, by + row, s.name, box_w - 4,
            fg, Colors.LEGEND_BG, base_attrs)
          row = row + 1
        end
      end
    end
  end
end

Labels.text = draw_buffer_text

return Labels
