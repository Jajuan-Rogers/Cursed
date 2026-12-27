-- Fails when VERSION, the rockspec and cursed.version disagree.
package.path = "./?.lua;./?/init.lua"

local f = assert(io.open("VERSION", "r"))
local version = f:read("*a"):match("^(%d+%.%d+%.%d+)\n$")
f:close()
assert(version, "VERSION must contain exactly one MAJOR.MINOR.PATCH line")

local rockspecs = {}
local pipe = assert(io.popen("ls *.rockspec 2>/dev/null"))
for name in pipe:lines() do rockspecs[#rockspecs + 1] = name end
pipe:close()
assert(#rockspecs == 1, "expected exactly one rockspec, found " .. #rockspecs)

local spec = {}
setfenv(assert(loadfile(rockspecs[1])), spec)()

local failed = false
local function check(label, actual, expected)
  if actual ~= expected then
    failed = true
    io.stderr:write(string.format("version drift: %s is %s, expected %s\n",
      label, tostring(actual), expected))
  end
end

local rock_version = tostring(spec.version)
check("rockspec version", rock_version:match("^(.*)%-%d+$"), version)
check("rockspec filename", rockspecs[1], "cursed-" .. rock_version .. ".rockspec")
check("rockspec source.tag", spec.source.tag, "v" .. version)
check("cursed.version", require("cursed").version, version)

if failed then os.exit(1) end
print("version OK: " .. version)
