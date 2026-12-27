-- Compares `dump_abi` output with the FFI declarations and Lua constants.
-- Usage: luajit tools/check_abi.lua <dump_abi output file>
package.path = "./?.lua;./?/init.lua;" .. package.path

local ffi = require("ffi")
local posix = require("cursed.ffi.posix")
local Decoder = require("cursed.media.decoder")

local errors = {}
local function fail(...)
  errors[#errors + 1] = string.format(...)
end

local function read_file(path)
  local f = assert(io.open(path, "r"))
  local text = f:read("*a")
  f:close()
  return text
end

local dump = { SIZEOF = {}, OFFSETOF = {}, CONST = {} }
local count = 0
for line in read_file(assert(arg[1], "usage: check_abi.lua <dump file>")):gmatch("[^\n]+") do
  local kind, name, value = line:match("^(%u+) (.+) (%-?%d+)$")
  if kind and dump[kind] then
    dump[kind][name] = tonumber(value)
    count = count + 1
  else
    kind, value = line:match("^(%u+) (%w+)$")
    if kind == "OS" then
      if value ~= ffi.os then fail("OS: C=%s Lua=%s", value, ffi.os) end
    elseif kind == "ARCH" then
      if value ~= ffi.arch then fail("ARCH: C=%s Lua=%s", value, ffi.arch) end
    else
      fail("unrecognized dump_abi line: %s", line)
    end
  end
end

local function compare(label, c_value, lua_value)
  if c_value ~= lua_value then
    fail("%s: C=%s Lua=%s", label, tostring(c_value), tostring(lua_value))
  end
end

for name, value in pairs(dump.SIZEOF) do
  local ok, size = pcall(ffi.sizeof, name)
  compare("sizeof(" .. name .. ")", value, ok and size or nil)
end
for name, value in pairs(dump.OFFSETOF) do
  local ctype, field = name:match("^(.+) (%S+)$")
  local ok, offset = pcall(ffi.offsetof, ctype, field)
  compare("offsetof(" .. ctype .. ", " .. field .. ")", value, ok and offset or nil)
end

local constants = {
  MEDIA_MAX_DIM = Decoder.MAX_DIM,
  MEDIA_MAX_RGBA_BYTES = Decoder.MAX_RGBA_BYTES,
}
for name, value in pairs(posix.constants) do constants[name] = value end
for name, value in pairs(dump.CONST) do
  compare(name, value, constants[name])
end

-- The reverse direction: everything declared in Lua must be in the dump.
for name in pairs(constants) do
  if dump.CONST[name] == nil then fail("%s: missing from dump_abi.c", name) end
end
for name, body in posix.CDEF:gmatch("struct ([%w_]+) (%b{});") do
  local ctype = "struct " .. name
  if not dump.SIZEOF[ctype] then fail("sizeof(%s): missing from dump_abi.c", ctype) end
  for field in body:gmatch("([%a_][%w_]*)[%[%]%d]*;") do
    if field:sub(1, 2) ~= "__" and not dump.OFFSETOF[ctype .. " " .. field] then
      fail("offsetof(%s, %s): missing from dump_abi.c", ctype, field)
    end
  end
end
for name in posix.CDEF:gsub("%b{}", ""):gmatch("typedef [^;]-([%w_]+);") do
  if not dump.SIZEOF[name] then fail("sizeof(%s): missing from dump_abi.c", name) end
end

-- MediaDecoder is opaque, so the shim's ABI is its prototypes.
local function normalize(text)
  return (text:gsub("%s+", " "))
end
local shim = normalize(read_file("csrc/media_shim.c"))
for prototype in normalize(Decoder.CDEF):gmatch("[^;]+%b();") do
  prototype = prototype:gsub("^ ", ""):gsub(";$", " {")
  count = count + 1
  if not shim:find(prototype, 1, true) then
    fail("csrc/media_shim.c does not define: %s", (prototype:gsub(" {$", "")))
  end
end

if #errors > 0 then
  table.sort(errors)
  io.stderr:write(string.format("ABI mismatch on %s/%s (%d):\n  %s\n",
    ffi.os, ffi.arch, #errors, table.concat(errors, "\n  ")))
  os.exit(1)
end
print(string.format("ABI OK on %s/%s: %d entries match", ffi.os, ffi.arch, count))
