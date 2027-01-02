-- Sixel images: the encoder against a decoder, and the image manager against a terminal that
-- draws them, where every frame has to look as if it was drawn from scratch.
local ffi = require("ffi")
local bit = require("bit")
local support = require("tests.layer1_support")
local Screen = require("tests.sixel_screen")
local tui = require("cursed")
local Encoder = require("cursed.sixel.encoder")
local OutBuf = require("cursed.core.outbuf")
local Renderer = require("cursed.core.renderer")
local SixelManager = require("cursed.sixel.manager")
local scale = require("cursed.sixel.scale")
local check, check_eq = support.check, support.check_eq
local CW, CH = Screen.CW, Screen.CH
local checks = 0

local function case(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then error(name .. ": " .. tostring(err), 0) end
  checks = checks + 1
end

local function rgba(r, g, b, a) return r + g * 256 + b * 65536 + (a or 255) * 16777216 end

-- Pixels from fn(x, y), 0-indexed.
local function picture(width, height, fn)
  local data = ffi.new("uint32_t[?]", width * height)
  for y = 0, height - 1 do
    for x = 0, width - 1 do data[y * width + x] = fn(x, y) end
  end
  return data
end

-- Encodes a picture and decodes it again on a screen of the same size.
local function round_trip(data, width, height, colors, still)
  local out = OutBuf.new(64)
  local count = Encoder.prepare(data, width, 0, 0, width, height, colors, still)
  local screen = Screen.new(math.ceil(width / CW), math.ceil(height / CH) + 1)
  if count > 0 then
    Encoder.append(out, width, 0, 0, width, height, count)
    screen:feed(out:get_string())
  end
  return screen, count, out.pos
end

local function channel(color, shift) return bit.band(bit.rshift(color, shift), 0xFF) end

case("few colors are exact", function()
  for _, size in ipairs({ { 1, 1 }, { 1, 7 }, { 7, 1 }, { 2, 6 }, { 3, 5 }, { 64, 40 }, { 1201, 13 } }) do
    local width, height = size[1], size[2]
    local data = picture(width, height, function(x, y)
      if (x * 7 + y * 3) % 11 == 0 then return 0 end
      return rgba((math.floor(x / 9) % 6) * 51, (y % 5) * 51, x % 97 == 0 and 255 or 0)
    end)
    local screen = round_trip(data, width, height)
    for y = 0, height - 1 do
      for x = 0, width - 1 do
        local got, want = screen:pixel(x, y), data[y * width + x]
        if want == 0 then
          check_eq(got, nil, "hole at " .. x .. "," .. y)
        else
          check(got, "nothing at " .. x .. "," .. y)
          for shift = 0, 16, 8 do
            check(math.abs(channel(got, shift) - channel(want, shift)) <= 2, "color at " .. x .. "," .. y)
          end
        end
      end
    end
  end
end)

case("many colors are close, and close on average", function()
  local width, height = 128, 96
  local data = picture(width, height, function(x, y)
    return rgba(x * 2, math.floor(y * 2.6), math.floor((x + y) * 1.1))
  end)
  for _, still in ipairs({ true, false }) do
    for _, setup in ipairs({ { 255, 14, 6 }, { 16, 60, 24 }, { 2, 200, 120 } }) do
      local screen, count = round_trip(data, width, height, setup[1], still)
      check(count <= setup[1], "too many colors")
      local blocks, square = 0, 0
      for by = 0, height / 8 - 1 do
        for bx = 0, width / 8 - 1 do
          local sum = 0
          for i = 0, 63 do
            local x, y = bx * 8 + i % 8, by * 8 + math.floor(i / 8)
            local difference = channel(screen:pixel(x, y), 8) - channel(data[y * width + x], 8)
            sum = sum + difference
            square = square + difference * difference
          end
          blocks = blocks + math.abs(sum / 64)
        end
      end
      local rms = math.sqrt(square / (width * height))
      local average = blocks / (width * height / 64)
      check(rms < setup[2], setup[1] .. " colors: rms " .. rms)
      check(average < setup[3], setup[1] .. " colors: average " .. average)
    end
  end
end)

case("random pictures are valid", function()
  math.randomseed(3)
  for _ = 1, 60 do
    local width, height = math.random(40), math.random(30)
    local colors = math.random(2, 300)
    local data = picture(width, height, function()
      if math.random(4) == 1 then return math.random(0, 127) * 16777216 end
      return rgba(math.random(colors) % 256, math.random(0, 255), math.random(2) * 90)
    end)
    local screen = round_trip(data, width, height, math.random(2, 400), math.random(2) == 1)
    for i = 0, width * height - 1 do
      local got = screen:pixel(i % width, math.floor(i / width))
      check_eq(got == nil, data[i] < 0x80000000, "hole")
    end
  end
  local _, count, size = round_trip(picture(9, 9, function() return 0 end), 9, 9)
  check_eq(count, 0)
  check_eq(size, 0)
end)

case("runs are short", function()
  local _, _, size = round_trip(picture(1000, 600, function() return rgba(1, 2, 3) end), 1000, 600)
  check(size < 1100, "a plain image takes " .. size .. " bytes")
end)

case("scaling", function()
  local function scaled(data, w, h, to_w, to_h, background)
    local out = ffi.new("uint32_t[?]", to_w * to_h)
    local solid = scale(data, w, h, out, to_w, to_h, background or 0)
    return out, solid
  end
  for _, size in ipairs({ { 1, 1 }, { 3, 2 }, { 10, 10 }, { 40, 7 }, { 7, 40 } }) do
    for _, to in ipairs({ { 1, 1 }, { 10, 10 }, { 33, 5 }, { 5, 33 }, { 80, 80 } }) do
      local plain = picture(size[1], size[2], function() return rgba(200, 100, 50) end)
      local out, solid = scaled(plain, size[1], size[2], to[1], to[2])
      check_eq(solid, true)
      for i = 0, to[1] * to[2] - 1 do check_eq(out[i], rgba(200, 100, 50)) end
      local half = picture(size[1], size[2], function() return rgba(200, 100, 50, 51) end)
      out, solid = scaled(half, size[1], size[2], to[1], to[2], 0x0000FF)
      check_eq(solid, true)
      for i = 0, to[1] * to[2] - 1 do check_eq(out[i], rgba(40, 20, 214), "mixed") end
      local clear = picture(size[1], size[2], function() return rgba(9, 9, 9, 3) end)
      out, solid = scaled(clear, size[1], size[2], to[1], to[2])
      check_eq(solid, false)
      for i = 0, to[1] * to[2] - 1 do check_eq(out[i], 0) end
    end
  end
  local out = scaled(picture(4, 1, function(x) return rgba(x < 2 and 0 or 200, 0, 0) end), 4, 1, 2, 1)
  check_eq(out[0], rgba(0, 0, 0))
  check_eq(out[1], rgba(200, 0, 0))
  out = scaled(picture(2, 1, function(x) return rgba(x * 200, 0, 0) end), 2, 1, 4, 1)
  check_eq(channel(out[1], 0), 50)
end)

-- A renderer with its own screen.
local function open(cols, rows, caps, inline)
  caps = caps or { truecolor = true, blitter = "sixel" }
  local self = { screen = Screen.new(cols, rows), manager = SixelManager.new({}), sent = 0 }
  self.renderer = Renderer.new({ width = cols, height = rows, caps = caps, blitter = "sixel",
    image_manager = self.manager, write_fn = function(ptr, len)
      if self.fail then
        self.fail = false
        return nil, "would block"
      end
      self.sent = self.sent + len
      self.screen:feed(ffi.string(ptr, len))
      return len
    end })
  if inline then self.renderer:enter_inline() end
  self.size = { cols = cols, rows = rows, xpixel = cols * CW, ypixel = rows * CH }
  function self.draw(fn)
    self.sent = 0
    return self.renderer:draw(self.size, function(frame) fn(frame, self.manager) end)
  end
  return self
end

local RED = picture(8, 8, function() return rgba(255, 0, 0) end)
local GREEN = picture(8, 8, function() return rgba(0, 255, 0) end)
local RED_PIXEL, GREEN_PIXEL = 0x0000FF, 0x00FF00

case("an image is drawn once", function()
  local term = open(20, 10)
  local id = term.manager:upload_rgba(RED, 8, 8)
  local function draw(frame, manager)
    frame.buffer:set_string(1, 1, "text", 0, 0, 0)
    manager:place(id, 3, 2, 4, 3)
  end
  term.draw(draw)
  check_eq(term.screen:pixel(2 * CW, CH), RED_PIXEL)
  check_eq(term.screen:pixel(6 * CW - 1, 4 * CH - 1), RED_PIXEL)
  check_eq(term.screen:pixel(6 * CW, 4 * CH - 1), nil)
  check_eq(term.screen.images, 1)
  for _ = 1, 3 do
    term.draw(draw)
    check_eq(term.sent, 0, "bytes for an unchanged frame")
  end
  term.manager:update_rgba(id, RED, 8, 8)
  term.draw(draw)
  check_eq(term.sent, 0, "bytes for the same pixels")
  term.manager:update_rgba(id, GREEN, 8, 8)
  term.draw(draw)
  check_eq(term.screen:pixel(2 * CW, CH), GREEN_PIXEL)
  term.manager:free_image(id)
  term.draw(function() end)
  check_eq(term.screen:pixel(2 * CW, CH), nil)
end)

case("only the rows that changed are sent", function()
  local term = open(40, 20)
  local function content(mark)
    return picture(40 * CW, 18 * CH, function(x, y)
      return y == mark and rgba(255, 255, 0) or rgba(x % 200, 0, math.floor(y / 2))
    end)
  end
  local id = term.manager:upload_rgba(content(-1), 40 * CW, 18 * CH)
  local function draw(_, manager) manager:place(id, 1, 1, 40, 18) end
  term.draw(draw)
  local all = term.sent
  term.manager:update_rgba(id, content(50), 40 * CW, 18 * CH)
  term.draw(draw)
  check(term.sent > 0 and term.sent < all / 4, "sent " .. term.sent .. " of " .. all)
  check_eq(term.screen:pixel(5, 50), 0x00FFFF)
  check_eq(channel(term.screen:pixel(5, 49), 0), 5)
end)

case("images are cut at the edges and never scroll the screen", function()
  for _, caps in ipairs({ { blitter = "sixel" }, { blitter = "sixel", sixel_scrolls = true } }) do
    for rows = 1, 12 do
      local term = open(10, 7, caps)
      local id = term.manager:upload_rgba(RED, 8, 8)
      term.draw(function(_, manager)
        manager:place(id, 8, 4, 6, rows)
        manager:place(id, 30, 4, 6, 1)
        manager:place(id, 1, 30, 6, 1)
      end)
      check_eq(term.screen.scrolled, 0)
      check_eq(term.screen:pixel(7 * CW, 3 * CH), RED_PIXEL)
      local last = rows >= 4 and not caps.sixel_scrolls
      check_eq(term.screen:pixel(10 * CW - 1, 6 * CH), last and RED_PIXEL or nil)
    end
  end
end)

case("large images are sent in parts", function()
  local term = open(30, 16, { blitter = "sixel", sixel_width = 50, sixel_height = 60 })
  local data = picture(30 * CW, 15 * CH, function(x, y) return rgba(x * 2, y * 2, 0) end)
  local id = term.manager:upload_rgba(data, 30 * CW, 15 * CH)
  term.draw(function(_, manager) manager:place(id, 1, 1, 30, 15) end)
  check_eq(term.screen.images, 9)
  for y = 0, 15 * CH - 1 do
    for x = 0, 30 * CW - 1 do check(term.screen:pixel(x, y), "a gap between the parts") end
  end
end)

case("a broken write is repaired", function()
  local term = open(20, 10)
  local id = term.manager:upload_rgba(RED, 8, 8)
  local function draw(_, manager) manager:place(id, 3, 2, 4, 3) end
  term.fail = true
  check_eq((term.draw(draw)), nil)
  local feed = term.screen.feed
  function term.screen:feed(data) return feed(self, (data:gsub("^\27\\", ""))) end
  term.draw(draw)
  check_eq(term.screen:pixel(2 * CW, CH), RED_PIXEL)
end)

-- Random scenes ------------------------------------------------------------------------------

local function random_picture()
  local width, height = math.random(20), math.random(20)
  local kind, tone = math.random(3), math.random(255)
  return picture(width, height, function(x, y)
    if kind == 1 then return rgba(tone, x * 8, 0) end
    if kind == 2 then return (x + y) % 3 == 0 and 0 or rgba(0, tone, y * 9) end
    return rgba(tone, 0, x * 5, math.random(0, 255))
  end), width, height
end

local ZS = { 0, 1, -1, -1073741825 }

-- A scene is a list of images and of texts, which can be drawn on any terminal.
local function change_scene(scene, cols, rows)
  local what = math.random(6)
  local images, texts = scene.images, scene.texts
  if what == 1 or #images == 0 then
    if #images > 3 then table.remove(images, math.random(#images)) end
    local data, width, height = random_picture()
    images[#images + 1] = { data = data, width = width, height = height, x = math.random(cols),
      y = math.random(rows), cols = math.random(8), rows = math.random(6), z = ZS[math.random(4)] }
  elseif what == 2 then
    local image = images[math.random(#images)]
    image.x, image.y = math.random(cols), math.random(rows)
  elseif what == 3 then
    local image = images[math.random(#images)]
    image.data, image.width, image.height = random_picture()
  elseif what == 4 then
    table.remove(images, math.random(#images))
  elseif #texts > 6 then
    table.remove(texts, math.random(#texts))
  else
    texts[#texts + 1] = { x = math.random(cols), y = math.random(rows), length = math.random(8),
      char = math.random(3) == 1 and " " or string.char(96 + math.random(26)),
      bg = math.random(2) == 1 and 0 or 0x02000000 + math.random(3) * 80 }
  end
end

local function draw_scene(term, scene)
  return term.draw(function(frame, manager)
    for i = 1, #scene.texts do
      local text = scene.texts[i]
      frame.buffer:set_string(text.x, text.y, text.char:rep(text.length), 0, text.bg, 0)
    end
    for i = 1, #scene.images do
      local image = scene.images[i]
      local id = term.ids and term.ids[image]
      if id == nil then
        id = assert(manager:upload_rgba(image.data, image.width, image.height))
        term.ids = term.ids or setmetatable({}, { __mode = "k" })
        term.ids[image] = id
        image.versions = image.versions or {}
      end
      if term.seen and term.seen[image] ~= image.data then
        assert(manager:update_rgba(id, image.data, image.width, image.height))
      end
      term.seen = term.seen or {}
      term.seen[image] = image.data
      manager:place(id, image.x, image.y, image.cols, image.rows, { z = image.z })
    end
  end)
end

for _, inline in ipairs({ false, true }) do
  case("every frame looks like one that is drawn from scratch" .. (inline and ", inline" or ""), function()
    for seed = 1, 12 do
      math.randomseed(seed)
      local cols, rows = math.random(4, 16), math.random(2, 10)
      local term, scene = open(cols, rows, nil, inline), { images = {}, texts = {} }
      for step = 1, 40 do
        for _ = 1, math.random(3) do change_scene(scene, cols, rows) end
        draw_scene(term, scene)
        local fresh = open(cols, rows, nil, inline)
        draw_scene(fresh, scene)
        local difference = term.screen:difference(fresh.screen)
        if difference then error(("seed %d, step %d: %s"):format(seed, step, difference)) end
        check_eq(term.screen.scrolled, 0)
        local images = term.screen.images
        draw_scene(term, scene)
        check_eq(term.sent, 0, "bytes for an unchanged frame")
        check_eq(term.screen.images, images)
      end
    end
  end)
end

case("widgets, charts and layers use it", function()
  local image, chart
  local opened = { kgp = false, truecolor = true, blitter = "sixel", cell_width = 8, cell_height = 16 }
  local code, err, term = support.run({
    caps = opened,
    load = function()
      image = tui.image.blank(8, 8):fill(255, 0, 0)
      chart = tui.chart({ series = { { name = "a", kind = "line" } } })
      chart:set("a", { 1, 2, 3, 4 }, { 1, 5, 2, 8 }, 4)
    end,
    draw = function(g)
      g.draw(image, { x = 1, y = 1, width = 10, height = 5 })
      g.draw(chart, { x = 12, y = 1, width = 28, height = 12 })
      g.draw(tui.pie({ slices = { { name = "a", value = 1 }, { name = "b", value = 2 } } }), { x = 1, y = 7, width = 10, height = 6 })
    end,
  }, { false, false }, 40, 14)
  check_eq(code, 143, err)
  local _, count = term:output():gsub("\27P0;1;0q", "")
  check(count >= 3, "only " .. count .. " images")
  check(not term:output():find("\27_G", 1, true), "used the protocol of Kitty")
end)

case("unchanged and changing images do not allocate", function()
  local term = open(40, 20)
  local pictures = {}
  for i = 1, 2 do
    pictures[i] = picture(80, 80, function(x, y) return rgba(x * 3, y * 3, i * 90) end)
  end
  local id = term.manager:upload_rgba(pictures[1], 80, 80)
  term.screen.feed = function() end
  term.renderer:set_write_fn(function(_, len) return len end)
  local options = {}
  local function draw(frame) frame.image_manager:place(id, 2, 2, 20, 10, options) end
  local function spin(changing)
    return support.allocated_kb(function()
      for i = 1, 300 do
        if changing then term.manager:update_rgba(id, pictures[i % 2 + 1], 80, 80) end
        term.renderer:draw(term.size, draw)
      end
    end)
  end
  local kb = spin(false)
  check(kb < 32, "unchanged: " .. kb .. " KB")
  kb = spin(true)
  check(kb < 64, "changing: " .. kb .. " KB")
end)

case("wrong uploads are refused", function()
  local manager = SixelManager.new({})
  check_eq(manager:upload_rgba(RED, 0, 8), nil)
  check_eq((manager:upload_rgba("abc", 8, 8)), nil)
  check_eq((manager:upload_rgba(RED, 100000, 100000)), nil)
  check_eq((manager:upload_rgba(RED, 8, 8, { byte_size = 10 })), nil)
  local id = manager:upload_rgba(("\1\2\3"):rep(4), 2, 2, { fmt = 24 })
  check_eq(manager.sources[id].data[0], rgba(1, 2, 3))
  check(manager:free_image(id))
  check_eq(manager.sources[id], nil)
end)

print("[PASS] tests/test_sixel.lua (" .. checks .. " checks)")
