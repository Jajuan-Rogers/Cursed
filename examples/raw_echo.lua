local function find_root()
  local script = (arg and arg[0]) or "examples/raw_echo.lua"
  local dir = script:match("^(.*)[/\\][^/\\]+$") or "."
  for _, candidate in ipairs({ ".", dir .. "/..", dir }) do
    local f = io.open(candidate .. "/src/ffi/terminal.lua", "r")
    if f then
      f:close()
      return candidate
    end
  end
  return "."
end

local root = find_root()
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;" .. package.path

local Terminal = require("src.ffi.terminal")
local term, term_err = Terminal.new(0, 1)
if not term then
  io.stderr:write("failed to initialize terminal: " .. tostring(term_err) .. "\n")
  os.exit(1)
end

local function out(s)
  local ok, err = term:write_all(s, #s)
  if not ok then
    io.stderr:write("write failed: " .. tostring(err) .. "\n")
  end
end

local ok, run_err = term:with_raw_mode(function()
  out("Press keys to see their bytes; press q to quit.\r\n")

  local rows, cols = term:get_size()
  if rows then
    out(string.format("size: rows=%d cols=%d\r\n", rows, cols))
  end

  while true do
    local event, a, b = term:poll_events(1000)
    if event == "resize" and type(a) == "number" then
      out(string.format("resize: rows=%d cols=%d\r\n", a, b))
    elseif event == "signal" then
      out("signal\r\n")
      return
    elseif type(event) == "string" then
      for i = 1, #event do
        local byte = event:byte(i)
        if byte == 113 then
          out("quit\r\n")
          return
        end
        local shown = (byte >= 32 and byte <= 126) and string.char(byte) or "."
        out(string.format("key: 0x%02x '%s'\r\n", byte, shown))
      end
    elseif event == nil and a ~= nil then
      out("event error: " .. tostring(a) .. "\r\n")
      return
    end
  end
end)

if not ok then
  io.stderr:write("terminal error: " .. tostring(run_err) .. "\n")
  term:close()
  os.exit(1)
end

term:close()
