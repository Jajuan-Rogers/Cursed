-- Octants: two by four pixels per cell, with the characters of Unicode 16.
package.path = "./?.lua;./?/init.lua;" .. package.path

local ffi = require("ffi")
local bit = require("bit")
local tui = require("cursed")
local Blitter = require("cursed.media.blitter")
local BigText = require("cursed.widgets.big_text")
local Buffer = require("cursed.core.buffer")
local Capabilities = require("cursed.core.capabilities")
local Color = require("cursed.core.cell").Color
local Frame = require("cursed.core.frame")
local support = require("tests.layer1_support")
local check, check_eq, check_error = support.check, support.check_eq, support.check_error

local STRETCH = { fit = "stretch" }
local WHITE, BLACK, CLEAR = { 255, 255, 255, 255 }, { 0, 0, 0, 255 }, { 9, 9, 9, 0 }

local tests = {}

-- Pixels from a function of x and y, from 0.
local function picture(width, height, color_at)
  local px = ffi.new("uint8_t[?]", width * height * 4)
  for y = 0, height - 1 do
    for x = 0, width - 1 do
      local c = color_at(x, y)
      for i = 0, 3 do px[(y * width + x) * 4 + i] = c[i + 1] end
    end
  end
  return px
end

-- Bit 0 is the top left pixel, bit 1 the one next to it.
local function from_mask(mask, on, off)
  return picture(2, 4, function(x, y)
    return bit.band(bit.rshift(mask, y * 2 + x), 1) == 1 and on or off
  end)
end

local function glyph(buffer, x, y)
  local c = buffer:get_cell(x, y)
  return ffi.string(c.ch, c.ch_len)
end

-- The pixels that a character covers, as far as it can be told from its number.
local OLDER = {
  [0x20] = 0, [0x2588] = 255, [0x2580] = 15, [0x2584] = 240, [0x258C] = 85, [0x2590] = 170,
  [0x2582] = 192, [0x2586] = 252, [0x2598] = 5, [0x259D] = 10, [0x2596] = 80, [0x2597] = 160,
  [0x259A] = 165, [0x259E] = 90, [0x259B] = 95, [0x259C] = 175, [0x2599] = 245, [0x259F] = 250,
  [0x1FB82] = 3, [0x1FB85] = 63, [0x1FBE6] = 20, [0x1FBE7] = 40,
  [0x1CEA8] = 1, [0x1CEAB] = 2, [0x1CEA3] = 64, [0x1CEA0] = 128,
}

local function number_of(text)
  local a, b, c, d = text:byte(1, 4)
  if #text == 1 then return a end
  if #text == 3 then return (a - 0xE0) * 4096 + (b - 128) * 64 + c - 128 end
  return (a - 0xF0) * 262144 + (b - 128) * 4096 + (c - 128) * 64 + d - 128
end

tests["every mask has its character"] = function()
  local older = {}
  for _, mask in pairs(OLDER) do older[mask] = true end
  local next_number, seen = 0x1CD00, {}
  for mask = 0, 255 do
    local number = number_of(ffi.string(Blitter.OCTANT_GLYPHS[mask], Blitter.OCTANT_LENGTHS[mask]))
    check(not seen[number], "used twice: " .. mask)
    seen[number] = true
    if older[mask] then
      check_eq(OLDER[number], mask, ("U+%X"):format(number))
    else
      check_eq(number, next_number, "mask " .. mask)
      next_number = next_number + 1
    end
  end
  check_eq(next_number, 0x1CDE6, "230 new characters")
end

-- The shape and both colors have to give the picture back, for each of the 256 shapes.
tests["two colors are drawn exactly"] = function()
  local buffer, rect = Buffer.new(1, 1), { x = 1, y = 1, width = 1, height = 1 }
  local mask_of = {}
  for mask = 0, 255 do
    mask_of[ffi.string(Blitter.OCTANT_GLYPHS[mask], Blitter.OCTANT_LENGTHS[mask])] = mask
  end
  local red, blue = { 200, 30, 20, 255 }, { 10, 40, 220, 255 }
  for _, pair in ipairs({ { WHITE, BLACK }, { red, blue }, { { 101, 100, 100, 255 }, { 100, 100, 100, 255 } } }) do
    for mask = 0, 255 do
      check(Blitter.octant(buffer, rect, from_mask(mask, pair[1], pair[2]), 2, 4, STRETCH))
      local c = buffer:get_cell(1, 1)
      local drawn = mask_of[glyph(buffer, 1, 1)]
      check(drawn, "an octant")
      for i = 0, 7 do
        local wanted = bit.band(bit.rshift(mask, i), 1) == 1 and pair[1] or pair[2]
        local got = bit.band(bit.rshift(drawn, i), 1) == 1 and c.fg or c.bg
        check_eq(got, Color.rgb(wanted[1], wanted[2], wanted[3]), "mask " .. mask .. " pixel " .. i)
      end
    end
  end
end

tests["transparent pixels keep what is there"] = function()
  local buffer, rect = Buffer.new(1, 1), { x = 1, y = 1, width = 1, height = 1 }
  local green = Color.rgb(0, 128, 0)
  buffer:set_string(1, 1, "x", nil, green)
  check(Blitter.octant(buffer, rect, from_mask(0, WHITE, CLEAR), 2, 4, STRETCH))
  check_eq(glyph(buffer, 1, 1), "x", "nothing to draw")
  Blitter.octant(buffer, rect, from_mask(85, WHITE, CLEAR), 2, 4, STRETCH)
  local c = buffer:get_cell(1, 1)
  check_eq(glyph(buffer, 1, 1), "\226\150\140", "the left half")
  check_eq(c.fg, Color.rgb(255, 255, 255))
  check_eq(c.bg, green)
end

tests["any size, and nothing outside"] = function()
  math.randomseed(2)
  local px = picture(13, 9, function() return { math.random(0, 255), math.random(0, 255),
    math.random(0, 255), math.random(0, 3) * 85 } end)
  local buffer = Buffer.new(12, 8)
  for width = 0, 9 do
    for height = 0, 6 do
      for _, fit in ipairs({ "stretch", "contain" }) do
        for _, at in ipairs({ 2, -3, 11 }) do
          buffer:clear()
          local rect = { x = at, y = at, width = width, height = height }
          Blitter.octant(buffer, rect, px, 13, 9, { fit = fit })
          for y = 1, 8 do
            for x = 1, 12 do
              local inside = x >= at and x < at + width and y >= at and y < at + height
              check(inside or glyph(buffer, x, y) == " ", "drew outside")
            end
          end
        end
      end
    end
  end
end

local ANSWERS = {
  ["kitty(0.39.1)"] = false, ["kitty(0.40.0)"] = true, ["kitty(0.42.1)"] = true, ["kitty(1.0)"] = true,
  ["foot(1.19.0)"] = false, ["foot(1.20.2)"] = true, ["ghostty 1.1.2"] = false,
  ["ghostty 1.1.3"] = true, ["ghostty 1.2.0-main+abc"] = true, ["VTE(7603)"] = false,
  ["VTE(7800)"] = true, ["tmux 3.5a"] = false, ["XTerm(390)"] = false, ["WezTerm 20240203"] = false,
  [""] = false, ["kitty"] = false, ["kitty()"] = false, ["kitty(99999999999999999999.9)"] = true,
}


local function detect(answer, opts)
  local parts = { "\27P>|" .. answer .. "\27\\\27[?62c" }
  opts = opts or {}
  opts.write_fn = function(data, len) opts.asked = (opts.asked or "") .. data return len or #data end
  opts.poll_fn = function() return table.remove(parts, 1) end
  opts.term, opts.colorterm = opts.term or "xterm-256color", opts.colorterm or "truecolor"
  if opts.tmux == nil then opts.tmux = false end
  return Capabilities.detect(nil, opts), opts.asked
end

tests["terminals that draw octants are found"] = function()
  for answer, expected in pairs(ANSWERS) do
    local caps = detect(answer)
    check_eq(caps.octant, expected, answer)
    check_eq(caps.blitter, expected and "octant" or "sextant", answer)
  end
  check_eq(detect("foot(1.20.2)", { force_blitter = "halfblock" }).blitter, "halfblock")
  check_eq(detect("XTerm(390)", { force_blitter = "octant" }).blitter, "octant", "asked for")
  check_eq(detect("tmux 3.5a", { tmux = true, term = "tmux-256color" }).blitter, "sextant")
  check(select(2, detect("")):find("\27[>0q", 1, true), "the question")
end

tests["big text"] = function()
  local big = BigText.new({ text = "H", mode = "octant" })
  local cols, rows = big:measure()
  check(rows == 2 and cols == 3, "5x8 pixels: " .. cols .. "x" .. rows)
  local buffer = Buffer.new(4, 2)
  big:render(Frame.new({ buffer = buffer }), { x = 1, y = 1, width = 4, height = 2 })
  check(glyph(buffer, 1, 1) ~= " ")
end

-- How a picture with one white pixel in the corner looks on the screen.
local function shown(app, draw)
  local found = {}
  app.draw = function()
    draw(tui.image.blank(2, 4):fill(0, 0, 0):set_pixel(1, 1, 255, 255, 255))
    tui.quit()
  end
  app.quit = function() found.glyph = glyph(support.last_buffer(), 1, 1) end
  local code, err = support.run(app)
  check(code == 0, tostring(err))
  return found.glyph
end

tests["images, and images in layers"] = function()
  local corner = ffi.string(Blitter.OCTANT_GLYPHS[1], Blitter.OCTANT_LENGTHS[1])
  local other = ffi.string(Blitter.OCTANT_GLYPHS[254], Blitter.OCTANT_LENGTHS[254])
  local function plain(image) tui.graphics.draw(image, 1, 1, 1, 1) end
  local function layered(image)
    tui.graphics.layer(tui.layer({ x = 1, y = 1, width = 2, height = 2 }), function() plain(image) end)
  end
  local function is_corner(text) return text == corner or text == other end
  check(is_corner(shown({ blitter = "octant" }, plain)), "blitter = octant")
  check(is_corner(shown({ caps = { blitter = "octant", truecolor = true } }, plain)), "auto")
  check(is_corner(shown({ caps = { blitter = "kgp", kgp = true, octant = true, truecolor = true } },
    layered)), "a layer over a terminal with real images")
  check(not is_corner(shown({ caps = { blitter = "kgp", kgp = true, truecolor = true } }, layered)),
    "only if the terminal has octants")
  check_error("octant", tui.run, { draw = print, blitter = "nope" })
end

support.run_tests("test_octant.lua", tests)
