rockspec_format = "3.0"
package = "cursed"
version = "0.8.0-1"
source = {
  url = "git+https://github.com/Jajuan-Rogers/Cursed.git",
  tag = "v0.8.0",
}
description = {
  summary = "Immediate-mode terminal UI engine for LuaJIT 2.1",
  detailed = [[
Widgets, direct cell-buffer rendering, Kitty graphics and FFmpeg-backed media.
Requires LuaJIT 2.1, a C compiler, pkg-config and the FFmpeg development libraries.
]],
  homepage = "https://github.com/Jajuan-Rogers/Cursed",
  license = "MIT",
}
supported_platforms = { "linux", "macosx" }
dependencies = {
  "lua == 5.1",
}
build = {
  type = "make",
  build_target = "shim",
  install_target = "install",
  install_variables = {
    LUADIR = "$(LUADIR)",
  },
}
