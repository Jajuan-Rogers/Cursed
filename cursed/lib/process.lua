local app_error = require("cursed.core.app_error")

---Runs other programs.
---@class Cursed.ProcessModule
local Process = {}

---Makes a text safe as one argument of a shell command, whatever is in it.
---
---```lua
---os.execute("wc -l " .. tui.process.quote(path))
---```
---@param text string|number
---@return string quoted
---@nodiscard
function Process.quote(text)
  if type(text) ~= "string" and type(text) ~= "number" then
    app_error("tui.process.quote: expected text, got " .. type(text))
  end
  text = tostring(text)
  -- The command would end there.
  if text:find("\0", 1, true) then app_error("tui.process.quote: the text has a NUL byte") end
  return "'" .. text:gsub("'", "'\\''") .. "'"
end

---@class Cursed.ProcessResult
---@field ok boolean Whether the exit code is `0`.
---@field code integer The exit code. `127` if there is no such program.
---@field output string What the program printed.
---@field errors string What it printed as errors (stderr).

---@class (exact) Cursed.ProcessOptions
---@field directory? string The folder to run it in.
---@field input? string What the program reads from stdin. Default: nothing.

---Runs a program and waits until it ends. Returns what it printed.
---
---No shell is involved: each value of `args` arrives as it is, so spaces, quotes and `$` in
---file names do no harm.
---
---The app is frozen in the meantime. For programs that take long or ask for something, use
---`tui.terminal`.
---
---```lua
---local git = tui.process.run({ "git", "status", "--short" }, { directory = project })
---if git.ok then
---  changes:set_items(tui.str.lines(git.output))
---end
---```
---@param args (string|number)[] The program and its arguments.
---@param options? Cursed.ProcessOptions
---@return Cursed.ProcessResult result
function Process.run(args, options)
  if type(args) ~= "table" or args[1] == nil then
    app_error("tui.process.run: expected an array with the program and its arguments")
  end
  options = options == nil and {} or options
  if type(options) ~= "table" then app_error("tui.process.run: the options must be a table") end
  for name, value in pairs(options) do
    if name ~= "directory" and name ~= "input" then
      app_error("tui.process.run: unknown option: " .. tostring(name))
    end
    if type(value) ~= "string" then app_error("tui.process.run: " .. name .. " must be text") end
  end
  local words = {}
  for i = 1, #args do words[i] = Process.quote(args[i]) end

  -- os.tmpname makes the files, and only the user can read them.
  local errors_path = os.tmpname()
  local input_path = options.input and os.tmpname() or nil
  local function finish(result)
    os.remove(errors_path)
    if input_path then os.remove(input_path) end
    return result
  end
  if input_path then
    local file, err = io.open(input_path, "wb")
    if file then
      local ok
      ok, err = file:write(options.input)
      local closed, close_err = file:close()
      if not ok or not closed then file, err = nil, err or close_err end
    end
    if not file then return finish({ ok = false, code = 126, output = "", errors = tostring(err) }) end
  end
  -- `exec` in parentheses, so that the program cannot be a function or builtin of the shell.
  -- The exit code comes after the output, because io.popen does not always tell it.
  local folder = ""
  if options.directory then
    -- A path such as "-" would be an option.
    local path = options.directory
    if path:sub(1, 1) ~= "/" then path = "./" .. path end
    folder = "cd " .. Process.quote(path) .. " && "
  end
  local command = ("(%sexec %s) <%s 2>%s; printf '\\n%%d' $?"):format(folder,
    table.concat(words, " "), Process.quote(input_path or "/dev/null"), Process.quote(errors_path))
  local pipe, err = io.popen(command, "r")
  if not pipe then return finish({ ok = false, code = 126, output = "", errors = tostring(err) }) end
  local output = pipe:read("*a") or ""
  pipe:close()
  local text, code = output:match("^(.*)\n(%d+)$")
  code = tonumber(code) or 126
  local errors = ""
  local file = io.open(errors_path, "rb")
  if file then
    errors = file:read("*a") or ""
    file:close()
  end
  return finish({ ok = code == 0, code = code, output = text or output, errors = errors })
end

---Returns where a program is, or `nil` if it is not installed.
---
---```lua
---if tui.process.find("git") then end
---```
---@param name string
---@return string? path
---@nodiscard
function Process.find(name)
  if type(name) ~= "string" or name == "" then
    app_error("tui.process.find: expected the name of a program")
  end
  if name:find("[/%z]") then return nil end
  local result = Process.run({ "sh", "-c", 'command -v -- "$1"', "sh", name })
  local path = result.output:match("^(/[^\n]*)")
  return result.ok and path or nil
end

return Process
