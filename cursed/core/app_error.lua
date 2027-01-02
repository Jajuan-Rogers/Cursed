-- Errors about a wrong call from the app. They name the line of the app that made the
-- call, however many functions of Cursed are in between. Looking for that line costs
-- nothing until there is an error, and no function has to know how deep it is nested.
local error, getinfo = error, debug.getinfo

-- "@/path/to/cursed/", which the source of every file of Cursed starts with. It is nil
-- when the files were bundled under other names.
local ROOT = getinfo(1, "S").source:match("^(@.*[/\\])core[/\\]app_error%.lua$")

-- Call it as `return app_error(message)` or as a statement. It never returns.
---@param message string
local function app_error(message)
  -- Without ROOT: the caller of the function that found the mistake.
  if ROOT == nil then error(message, 3) end
  local level = 2
  local info = getinfo(level, "S")
  -- C functions, such as the pcall in pcall(tui.print, ...), have no line.
  while info ~= nil and (info.what == "C" or info.source:sub(1, #ROOT) == ROOT) do
    level = level + 1
    info = getinfo(level, "S")
  end
  error(message, info ~= nil and level or 0)
end

return app_error
