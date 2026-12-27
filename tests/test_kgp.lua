local function find_root()
  local script = (arg and arg[0]) or "tests/test_kgp.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/cursed/kgp/base64.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local ffi = require("ffi")
local base64 = require("cursed.kgp.base64")
local Protocol = require("cursed.kgp.protocol")
local ImageManager = require("cursed.kgp.manager")
local Renderer = require("cursed.core.renderer")
local posix = require("cursed.ffi.posix")

local function check(condition, message)
  if not condition then error(message or "assertion failed", 2) end
end

local function test_base64_vectors()
  local vectors = {
    { "", "" },
    { "f", "Zg==" },
    { "fo", "Zm8=" },
    { "foo", "Zm9v" },
    { "foob", "Zm9vYg==" },
    { "fooba", "Zm9vYmE=" },
    { "foobar", "Zm9vYmFy" },
  }
  for _, entry in ipairs(vectors) do
    local input, expected = entry[1], entry[2]
    local encoded, err = base64.encode(input)
    check(encoded == expected, "base64 encode " .. string.format("%q", input)
      .. " = " .. tostring(encoded) .. ", expected " .. expected .. " (" .. tostring(err) .. ")")
    local decoded = base64.decode(expected)
    check(decoded == input, "base64 decode " .. expected)
  end

  check(base64.encoded_length(0) == 0, "encoded_length(0)")
  check(base64.encoded_length(1) == 4, "encoded_length(1)")
  check(base64.encoded_length(2) == 4, "encoded_length(2)")
  check(base64.encoded_length(3) == 4, "encoded_length(3)")
  check(base64.encoded_length(4) == 8, "encoded_length(4)")

  local bytes = {}
  for i = 0, 255 do
    bytes[#bytes + 1] = string.char(i)
  end
  local binary = table.concat(bytes)
  local from_string = assert(base64.encode(binary))

  local cdata = ffi.new("uint8_t[?]", 256)
  for i = 0, 255 do
    cdata[i] = i
  end
  local from_cdata = assert(base64.encode(cdata, 256))
  check(from_string == from_cdata, "string and cdata base64 should match")
  check(#from_string == 344, "256-byte base64 length")
  check(base64.decode(from_string) == binary, "binary base64 round-trip")

  local scratch = ffi.new("uint8_t[?]", 4)
  local written = base64.encode_into("f", 1, scratch)
  check(written == 4, "encode_into length")
  check(ffi.string(scratch, written) == "Zg==", "encode_into bytes")
end

local function split_apc(stream)
  local sequences = {}
  local pos = 1
  while true do
    local start_pos = stream:find("\x1b_G", pos, true)
    if not start_pos then break end
    local end_pos = stream:find("\x1b\\", start_pos + 3, true)
    if not end_pos then break end
    sequences[#sequences + 1] = stream:sub(start_pos, end_pos + 1)
    pos = end_pos + 2
  end
  return sequences
end

local function parse_apc(sequence)
  check(sequence:sub(1, 3) == "\x1b_G", "APC prefix")
  check(sequence:sub(-2) == "\x1b\\", "APC suffix")
  local body = sequence:sub(4, #sequence - 2)
  local control, payload = body:match("^([^;]*);(.*)$")
  if not control then control = body; payload = "" end
  return control, payload
end

local function count_plain(text, needle)
  local count = 0
  local pos = 1
  while true do
    local found = text:find(needle, pos, true)
    if not found then break end
    count = count + 1
    pos = found + #needle
  end
  return count
end

local function test_direct_chunking()
  local bytes = {}
  for i = 0, 100 * 50 * 4 - 1 do
    bytes[#bytes + 1] = string.char((i * 37 + (i % 251)) % 256)
  end
  local data = table.concat(bytes)
  check(#data == 20000, "RGBA fixture size")

  local stream, sequences = Protocol.transmit_direct(data, 100, 50, {
    id = 77,
    fmt = 32,
    tmux_mode = false,
  })
  check(type(stream) == "string" and #stream > #data, "direct stream output")
  check(type(sequences) == "table" and #sequences > 1, "direct returns chunk list")

  local parsed = split_apc(stream)
  check(#parsed == #sequences, "all chunks are valid APC sequences")
  check(#parsed > 3, "large payload should split into multiple chunks")

  local payloads = {}
  local total_payload = 0
  for i = 1, #parsed do
    local control, payload = parse_apc(parsed[i])
    check(#payload <= 4096, "chunk payload must be <= 4096 bytes (chunk " .. i .. ")")
    total_payload = total_payload + #payload
    local m = tonumber(control:match("m=(%d+)"))
    check(m ~= nil, "chunk has m= (chunk " .. i .. ")")
    if i == #parsed then
      check(m == 0, "last chunk m=0")
    else
      check(m == 1, "non-final chunk m=1")
      check(#payload % 4 == 0, "non-final chunk payload multiple of 4")
    end
    if i == 1 then
      check(control:find("t=d", 1, true), "first chunk has t=d")
      check(control:find("f=32", 1, true), "first chunk has f=32")
      check(control:find("s=100", 1, true), "first chunk has s=100")
      check(control:find("v=50", 1, true), "first chunk has v=50")
      check(control:find("i=77", 1, true), "first chunk has i=77")
      check(control:find("q=2", 1, true), "first chunk has q=2")
    end
    payloads[#payloads + 1] = payload
  end

  check(total_payload == base64.encoded_length(#data), "payload total length")
  local decoded = base64.decode(table.concat(payloads))
  check(decoded == data, "direct chunking round-trip pixel data")

  local rgb = ffi.new("uint8_t[?]", 2 * 2 * 3)
  for i = 0, 11 do rgb[i] = i end
  local rgb_stream = assert(Protocol.transmit_direct(rgb, 2, 2, {
    id = 78,
    fmt = 24,
    tmux_mode = false,
  }))
  local rgb_seq = split_apc(rgb_stream)
  check(#rgb_seq == 1, "small RGB direct image fits one chunk")
  local rgb_control, rgb_payload = parse_apc(rgb_seq[1])
  check(rgb_control:find("f=24", 1, true), "f=24 metadata")
  local decoded_rgb = base64.decode(rgb_payload)
  check(#decoded_rgb == 12, "RGB cdata byte size derived from dimensions")

  local png = "\137PNG\r\n\26\nfake-png-payload"
  local png_stream = assert(Protocol.transmit_direct(png, 2, 2, {
    id = 79,
    fmt = 100,
    tmux_mode = false,
  }))
  local png_control, png_payload = parse_apc(split_apc(png_stream)[1])
  check(png_control:find("f=100", 1, true), "f=100 metadata")
  check(base64.decode(png_payload) == png, "PNG payload round-trip")
end

-- Reads a segment through shm_open: /dev/shm only exists on Linux.
local function read_shm(name, len)
  local fd = assert(posix.shm_open(name, posix.O_RDONLY, 0))
  local ptr, err = posix.mmap(nil, len, posix.PROT_READ, posix.MAP_SHARED, fd, 0)
  posix.close(fd)
  assert(ptr, err)
  local contents = ffi.string(ptr, len)
  assert(posix.munmap(ptr, len))
  return contents
end

local function test_shm_transmission()
  local rgba = ffi.new("uint8_t[?]", 64)
  local chars = {}
  for i = 0, 63 do
    local value = (i * 13 + 7) % 256
    rgba[i] = value
    chars[#chars + 1] = string.char(value)
  end
  local expected = table.concat(chars)

  local manager = ImageManager.new({ mode = "shm", tmux_mode = false })
  local shm_name
  local ok, err = xpcall(function()
    local image_id, upload_err = manager:upload_rgba(rgba, 4, 4)
    check(image_id == 1, "shm upload failed: " .. tostring(upload_err))

    local sink = {}
    local emitted = manager:diff_and_emit(sink)
    check(type(emitted) == "number" and emitted > 0, "sink emitted bytes")
    local stream = table.concat(sink)
    local sequences = split_apc(stream)
    check(#sequences == 1, "t=s emits a single APC sequence")

    local control, payload = parse_apc(sequences[1])
    check(control:find("t=s", 1, true), "shm control has t=s")
    check(control:find("S=64", 1, true), "shm control has S=64")
    check(control:find("f=32", 1, true), "shm control has f=32")
    check(control:find("s=4", 1, true), "shm control has s=4")
    check(control:find("v=4", 1, true), "shm control has v=4")
    check(control:find("i=1", 1, true), "shm control has i=1")
    check(control:find("q=2", 1, true), "shm control has q=2")

    shm_name = base64.decode(payload)
    check(type(shm_name) == "string" and #shm_name > 0, "decode shm name")
    check(shm_name:match("^/lt_%d+_%d+$") ~= nil,
      "shm name pattern: " .. tostring(shm_name))
    check(#shm_name <= 24, "shm name must be compact: " .. tostring(shm_name))

    check(read_shm(shm_name, #expected) == expected, "shm segment contains exact RGBA bytes")

    local cleanup_seq = manager:cleanup()
    check(cleanup_seq == "\x1b_Ga=d,d=A,q=2;\x1b\\", "manager cleanup sequence")
  end, debug.traceback)

  if shm_name then
    local unlinked, unlink_err = posix.shm_unlink(shm_name)
    if ok then
      check(unlinked == true, "shm_unlink cleanup failed: " .. tostring(unlink_err))
    end
  end
  if not ok then error(err, 0) end

  check(posix.shm_open(shm_name, posix.O_RDONLY, 0) == nil, "shm segment should be unlinked after cleanup")
end

local function test_placement_diffing()
  local manager = ImageManager.new({
    mode = "direct",
    tmux_mode = false,
  })
  local data = string.rep("R", 2 * 2 * 4)
  local image_id, err = manager:upload_rgba(data, 2, 2)
  check(image_id == 1, "upload failed: " .. tostring(err))

  local p1 = manager:place(image_id, 2, 3, 10, 5, { z = -1 })
  check(p1 ~= nil and p1.placement_id == 1, "auto placement id should start at 1")

  local frame1 = manager:diff_and_emit()
  check(frame1:find("t=d", 1, true), "first frame includes direct upload")
  check(frame1:find("a=p,i=1,p=1", 1, true), "first frame includes placement")
  check(frame1:find(",z=-1,", 1, true), "first frame includes z index")

  local p1_same = manager:place(image_id, 2, 3, 10, 5, { z = -1 })
  check(p1_same.placement_id == 1, "unchanged placement reuses auto placement id")
  local frame2 = manager:diff_and_emit()
  check(frame2 == "", "identical second frame emits zero KGP bytes")

  manager:place(image_id, 3, 3, 10, 5, { z = -1 })
  local frame3 = manager:diff_and_emit()
  local delete_old = frame3:find("a=d,d=i,i=1,p=1,q=2", 1, true)
  local place_new = frame3:find("a=p,i=1,p=1", 1, true)
  check(delete_old ~= nil, "move emits delete_placement for old position")
  check(place_new ~= nil, "move emits place for new position")
  check(delete_old < place_new, "delete is emitted before re-place")
  check(frame3:find("\x1b[3;3H", 1, true), "moved placement has new cursor position")

  local frame4 = manager:diff_and_emit()
  check(frame4:find("a=d,d=i,i=1,p=1,q=2", 1, true) ~= nil,
    "omitting placement on next frame emits delete")
  check(frame4:find("a=p", 1, true) == nil, "omitted frame emits no placement")
  check(manager:diff_and_emit() == "", "cleared placement diff emits nothing")

  manager:place(image_id, 4, 4, 2, 2)
  local frame5 = manager:diff_and_emit()
  check(frame5:find("a=p", 1, true) ~= nil, "new placement emits place")
  check(frame5:find("a=d", 1, true) == nil, "new placement has no stale delete")

  manager:invalidate()
  manager:place(image_id, 4, 4, 2, 2)
  local frame6 = manager:diff_and_emit()
  check(frame6:find("a=d,d=i,i=1,p=2,q=2", 1, true) ~= nil,
    "invalidate clears active placement before re-emitting")
  check(frame6:find("a=p,i=1,p=2", 1, true) ~= nil,
    "invalidate re-emits active placement")
  check(count_plain(frame6, "a=p") == 1, "invalidate emits one placement")
end

local function test_renderer_integration()
  local captured = {}
  local function sink(ptr, len)
    captured[#captured + 1] = ffi.string(ptr, len)
  end

  local renderer = Renderer.new(4, 1, sink)
  local manager = ImageManager.new({ mode = "direct", tmux_mode = false })
  renderer:set_image_manager(manager)
  renderer.curr:set_cell(1, 1, "T", 0, 0, 0)

  local image_id, err = manager:upload_rgba(string.rep("G", 16), 2, 2)
  check(image_id == 1, "renderer test upload failed: " .. tostring(err))
  manager:place(image_id, 2, 1, 2, 1)

  local function take_output()
    local out = table.concat(captured)
    captured = {}
    return out
  end

  renderer:flush()
  local out1 = take_output()
  check(out1:sub(1, #Renderer.SYNC_BEGIN) == Renderer.SYNC_BEGIN,
    "frame begins with synchronized output")
  check(out1:sub(-#Renderer.SYNC_END) == Renderer.SYNC_END,
    "frame ends with synchronized output")
  local kgp_pos = out1:find("\x1b_G", 1, true)
  check(kgp_pos ~= nil and kgp_pos > #Renderer.SYNC_BEGIN
    and kgp_pos <= #out1 - #Renderer.SYNC_END,
    "KGP command is inside synchronized output block")

  local function place_same()
    local placement, place_err = manager:place(image_id, 2, 1, 2, 1)
    check(placement ~= nil, "manager place failed: " .. tostring(place_err))
  end

  place_same()
  renderer:flush()
  check(#captured == 0, "identical renderer frame emits zero bytes")

  manager:place(image_id, 1, 1, 2, 1)
  renderer:flush()
  local out2 = take_output()
  check(out2 ~= "", "KGP-only frame should emit bytes")
  check(out2:sub(1, #Renderer.SYNC_BEGIN) == Renderer.SYNC_BEGIN,
    "KGP-only frame wraps in sync begin")
  check(out2:sub(-#Renderer.SYNC_END) == Renderer.SYNC_END,
    "KGP-only frame wraps in sync end")
  check(out2:find("a=d,d=i,i=1,p=1,q=2", 1, true), "KGP-only frame deletes old placement")
  check(out2:find("a=p,i=1,p=1", 1, true), "KGP-only frame places new placement")

  place_same()
  renderer:invalidate()
  renderer:flush()
  local out3 = take_output()
  check(out3:find("a=d,d=i,i=1,p=1,q=2", 1, true),
    "Renderer:invalidate() invalidates image placements (delete)")
  check(out3:find("a=p,i=1,p=1", 1, true),
    "Renderer:invalidate() invalidates image placements (place)")
  check(out3:find("T", 1, true), "Renderer:invalidate() forces full cell redraw")
end

local function test_tmux_passthrough()
  local plain = Protocol.delete_all(false)
  check(plain == "\x1b_Ga=d,d=A,q=2;\x1b\\", "plain delete_all sequence")

  local wrapped = Protocol.delete_all(true)
  local expected = "\x1bPtmux;\x1b\x1b_Ga=d,d=A,q=2;\x1b\x1b\\\x1b\\"
  check(wrapped == expected,
    "tmux delete_all mismatch: " .. string.format("%q", wrapped))

  local place = Protocol.place({
    image_id = 1,
    placement_id = 2,
    x = 3,
    y = 4,
    cols = 5,
    rows = 6,
    tmux_mode = true,
  })
  local expected_place = "\x1b[4;3H"
    .. "\x1bPtmux;\x1b\x1b_Ga=p,i=1,p=2,c=5,r=6,C=1,q=2;\x1b\x1b\\\x1b\\"
  check(place == expected_place,
    "tmux placement mismatch: " .. string.format("%q", place))

  check(Protocol.should_use_tmux(false) == false, "tmux_mode=false disables tmux")
  check(Protocol.should_use_tmux(true) == true, "tmux_mode=true enables tmux")
end

test_base64_vectors()
test_direct_chunking()
test_shm_transmission()
test_placement_diffing()
test_renderer_integration()
test_tmux_passthrough()

print("[PASS] test_kgp.lua")
return true
