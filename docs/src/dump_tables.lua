-- Writes what the page needs from the library itself: named colors and the octant characters.
--   luajit docs/src/dump_tables.lua out.json      (from the repository root)
package.path = "./?.lua;./?/init.lua;" .. package.path
local ffi = require("ffi")
local tui = require("cursed")
local Blitter = require("cursed.media.blitter")

local octants = {}
for mask = 0, 255 do
  octants[mask + 1] = ffi.string(Blitter.OCTANT_GLYPHS[mask], Blitter.OCTANT_LENGTHS[mask])
end
local colors = {}
for name in tui.fs.read("cursed/types/colors.lua"):gmatch('%-%-%-| "([%w_]+)"') do
  local packed = tui.Palette.resolve(name)
  colors[#colors + 1] = { name, packed }
end
assert(tui.fs.write(assert(arg[1]), tui.json.encode({ octants = octants, colors = colors,
  version = tui.version })))
