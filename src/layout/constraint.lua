local function load_layout()
  for _, name in ipairs({ "src.layout.layout", "layout.layout" }) do
    local loaded = package.loaded[name]
    if loaded and loaded ~= true then return loaded end
  end
  local info = debug.getinfo(1, "S")
  local source = info.source:sub(1, 1) == "@" and info.source:sub(2) or info.source
  local dir = source:match("^(.*)[/\\][^/\\]+$")
  if dir then
    local loader, err = loadfile(dir .. "/layout.lua")
    if loader then
      local mod = loader()
      package.loaded["src.layout.layout"] = mod
      package.loaded["layout.layout"] = mod
      return mod
    end
    error(err, 0)
  end
  return require("src.layout.layout")
end

return load_layout().Constraint
