-- An interactive prompt with scrollback that evaluates Lua, by default in a sandbox, or
-- passes each line to a callback.
local ffi = require("ffi")
local bit = require("bit")

local Common = require("cursed.widgets.common")
local Options = require("cursed.core.options")
local Guard = require("cursed.core.jit_guard")
local Sanitize = require("cursed.core.sanitize")
local Scrollbar = require("cursed.widgets.scrollbar")
local cell = require("cursed.core.cell")
local monotonic_sec = require("cursed.ffi.posix").monotonic_sec
local Keys = require("cursed.core.keys")

local from_love = Keys.from_love
local button_name = Keys.button_name

-- Everything that runs near untrusted code is bound here.
local bxor = bit.bxor
local collectgarbage, error, loadstring, pairs = collectgarbage, error, loadstring, pairs
local pcall, select, setfenv, setmetatable = pcall, select, setfenv, setmetatable
local tonumber, tostring, type = tonumber, tostring, type
local floor, max = math.floor, math.max
local concat, insert, unpack = table.concat, table.insert, unpack
local gethook, sethook, getinfo = debug.gethook, debug.sethook, debug.getinfo
local debug_getmetatable, rawget = debug.getmetatable, rawget
local byte, find, format, gmatch = string.byte, string.find, string.format, string.gmatch
local gsub, match, rep, sub = string.gsub, string.match, string.rep, string.sub
local decode_utf8, char_width, is_combining = cell.decode_utf8, cell.char_width, cell.is_combining
local string_mt = getmetatable("")

local WHERE = "tui.repl"
local KEYS = Options.set_of("prompt mode eval sandbox env max_instructions max_history max_lines "
  .. "max_output_bytes show_scrollbar style prompt_style error_style title border border_style")
local MODES = Options.set_of("lua custom")
local REVERSE = cell.Style.REVERSE
local MAX_INPUT = 4096
local MAX_SOURCE = 65536
local WHEEL_LINES = 3
local TRUNCATED = "... output truncated"

local Repl = {}
Repl.__index = Repl

-- Sandbox -----------------------------------------------------------------------

local HOOK_STEP = 10
local MAX_STRING = 16777216
local MAX_MEMORY_KB = 65536
local MAX_MATCH_STEPS = 5e8
local MAX_QUANTIFIERS = 100
local MAX_PATTERN = 4096
local MAX_MATCHES = 1000000
local TIMEOUT, MEMORY = "timeout", "memory"

-- The running evaluation. Saved and restored around nested ones.
local used, limit, deadline, memory_limit = 0, 0, 0, 0
local abort = nil

-- Functions of this file that run while the hook is still set but the code isn't.
local HOST = {}

-- The code can catch the error of the hook. Therefore, after the first one, every
-- further instruction raises it again.
local function hook()
  if abort == nil then
    used = used + HOOK_STEP
    if used > limit or monotonic_sec() > deadline then
      abort = TIMEOUT
    elseif collectgarbage("count") > memory_limit then
      -- Garbage counts as well. Collecting it here would run finalizers of the host.
      abort = MEMORY
    end
    if abort == nil then return end
  end
  if HOST[getinfo(2, "f").func] then return end
  sethook(hook, "", 1)
  error(abort, 0)
end
Guard.off(hook)

local function rethrow(ok, ...)
  if abort ~= nil then error(abort, 0) end
  return ok, ...
end

local function safe_pcall(...)
  return rethrow(pcall(...))
end

local function handle_error(handler, ok, ...)
  if abort ~= nil then error(abort, 0) end
  if ok then return true, ... end
  local _, result = rethrow(pcall(handler, ...))
  return false, result
end

-- A real xpcall runs the handler inside of the hook that raised the error. There the
-- hook can't fire, so that a handler with an endless loop would never be stopped.
local function safe_xpcall(fn, handler, ...)
  return handle_error(handler, pcall(fn, ...))
end

local function to_text(value)
  if type(value) == "string" then return value end
  if type(value) == "number" then return tostring(value) end
  return nil
end

local function too_long()
  error("string is too long for the sandbox", 0)
end

-- The hook can't interrupt a pattern match, which may take exponential time. `steps` is
-- an upper bound: the number of ways to split the text among the quantifiers.
local function check_pattern(text, pattern, plain, every)
  local n, size = #text, #pattern
  local steps = max(1, size / 16)
  local quantifiers, optional = 0, 0
  if plain then
    quantifiers = 1
  elseif size > MAX_PATTERN then
    steps = math.huge
  else
    if every or byte(pattern, 1) ~= 94 then quantifiers = 1 end
    local i = 1
    while i <= size do
      local b = byte(pattern, i)
      if b == 37 then -- % escapes, %b, %f, back references
        i = i + 1
        local class = byte(pattern, i)
        if class == 98 or class == 102 or (class and class >= 48 and class <= 57) then
          quantifiers = quantifiers + 1
        end
      elseif b == 91 then -- [
        i = i + 1
        if byte(pattern, i) == 94 then i = i + 1 end
        repeat
          if byte(pattern, i) == 37 then i = i + 1 end
          i = i + 1
        until i > size or byte(pattern, i) == 93
      elseif b == 42 or b == 43 or b == 45 then -- * + -
        quantifiers = quantifiers + 1
      elseif b == 63 then -- ?
        optional = optional + 1
        steps = steps * 2
      end
      if steps > MAX_MATCH_STEPS or quantifiers + optional > MAX_QUANTIFIERS then break end
      i = i + 1
    end
  end
  -- Each one can take a level of C recursion, even for an empty text.
  if quantifiers + optional > MAX_QUANTIFIERS then steps = math.huge end
  for j = 1, quantifiers do
    steps = steps * (n + j) / j
    if steps > MAX_MATCH_STEPS then break end
  end
  if steps > MAX_MATCH_STEPS then error("pattern too complex for the sandbox", 0) end
end

local function check_match(text, pattern, plain, every)
  text, pattern = to_text(text), to_text(pattern)
  if text and pattern then check_pattern(text, pattern, plain, every) end
end

-- Stands in for the function or table given to gsub, which collects the results in one C
-- call. `size` is what the text itself adds.
local function limit_replacement(replacement, size)
  local is_table, matches = type(replacement) == "table", 0
  return function(...)
    matches = matches + 1
    if matches > MAX_MATCHES then error("too many matches for the sandbox", 0) end
    local value
    if is_table then value = replacement[(...)] else value = replacement(...) end
    local text = to_text(value)
    if text then
      size = size + #text
      if size > MAX_STRING then too_long() end
    end
    return value
  end
end

-- The most text that string.format could return for these arguments.
local function check_format(...)
  local args = { ... }
  local text = to_text(args[1])
  if text == nil then return end
  local size, arg, at = #text, 1, 1
  while true do
    at = find(text, "%", at, true)
    if at == nil then break end
    at = at + 1
    if byte(text, at) == 37 then -- %%
      at = at + 1
    else
      local b = byte(text, at)
      while b == 45 or b == 43 or b == 32 or b == 35 or b == 48 do -- - + space # 0
        at = at + 1
        b = byte(text, at)
      end
      local width, precision = 0, 0
      while b and b >= 48 and b <= 57 do
        width = width * 10 + b - 48
        at = at + 1
        b = byte(text, at)
      end
      if b == 46 then -- .
        at = at + 1
        b = byte(text, at)
        while b and b >= 48 and b <= 57 do
          precision = precision * 10 + b - 48
          at = at + 1
          b = byte(text, at)
        end
      end
      arg = arg + 1
      local value = to_text(args[arg])
      -- %q can take four bytes for one, and %f more than 300 digits.
      size = size + width + precision + (value and #value or 0) * (b == 113 and 4 or 1) + 512
    end
    if size > MAX_STRING then too_long() end
  end
end

local SAFE_STRING = {
  byte = string.byte,
  char = string.char,
  len = string.len,
  lower = string.lower,
  reverse = string.reverse,
  sub = string.sub,
  upper = string.upper,
  find = function(text, pattern, init, plain)
    check_match(text, pattern, plain, false)
    return find(text, pattern, init, plain)
  end,
  match = function(text, pattern, init)
    check_match(text, pattern, false, false)
    return match(text, pattern, init)
  end,
  gmatch = function(text, pattern)
    check_match(text, pattern, false, true)
    return gmatch(text, pattern)
  end,
  gsub = function(text, pattern, replacement, count)
    check_match(text, pattern, false, true)
    local subject, new = to_text(text), to_text(replacement)
    if subject and new and (#subject + 1) * max(#new, 1) > MAX_STRING then too_long() end
    if subject and (type(replacement) == "table" or type(replacement) == "function") then
      replacement = limit_replacement(replacement, #subject)
    end
    return gsub(text, pattern, replacement, count)
  end,
  rep = function(text, count, separator)
    local value, n = to_text(text), tonumber(count)
    if value and n then
      local size = #value + #(to_text(separator) or "")
      if not (n * size <= MAX_STRING) or n > 2147483647 then too_long() end
      if n < 1 or size == 0 then return "" end
    end
    return rep(text, count, separator)
  end,
  format = function(...)
    check_format(...)
    return format(...)
  end,
}

local SAFE_TABLE = {
  maxn = table.maxn,
  remove = table.remove,
  sort = table.sort,
  concat = function(list, separator, first, last)
    if type(list) == "table" then
      local i, j = tonumber(first) or 1, tonumber(last) or #list
      local gap, size = #(to_text(separator) or ""), 0
      while i <= j do
        local value = to_text(list[i])
        if value == nil then break end
        size = size + #value + gap
        if size > MAX_STRING then too_long() end
        i = i + 1
      end
    end
    return concat(list, separator, first, last)
  end,
  -- LuaJIT moves everything down to any position, however far below 1.
  insert = function(list, ...)
    if type(list) == "table" and select("#", ...) == 2 then
      local position = tonumber((...))
      if position and not (position >= 1 and position <= #list + 1) then
        error("bad argument #2 to 'insert' (position out of bounds)", 0)
      end
    end
    return insert(list, ...)
  end,
}

local function pick(library, names)
  local copy = {}
  for name in names:gmatch("%S+") do copy[name] = library[name] end
  return copy
end

local SAFE_MATH = pick(math, "abs acos asin atan atan2 ceil cos cosh deg exp floor fmod frexp "
  .. "huge ldexp log log10 max min modf pi pow rad random sin sinh sqrt tan tanh")
local SAFE_BIT = pick(bit, "tobit tohex bnot band bor bxor lshift rshift arshift rol ror bswap")

-- Compiled code doesn't call hooks. These would only be a way around the limits. Builtins
-- are left alone, because the host uses them as well.
local SOURCE = getinfo(1, "S").source
for _, library in pairs({ SAFE_STRING, SAFE_TABLE }) do
  for _, fn in pairs(library) do
    if getinfo(fn, "S").source == SOURCE then Guard.off(fn, true) end
  end
end
for _, fn in pairs({ rethrow, safe_pcall, handle_error, safe_xpcall, check_pattern,
  check_match, limit_replacement, check_format }) do
  Guard.off(fn, true)
end

local function read_only(library)
  return setmetatable({}, {
    __index = library,
    __newindex = function() error("the library is read-only", 0) end,
    __metatable = false,
  })
end

local function sandbox_env(print_fn, extra)
  local env = {
    assert = assert, error = error, ipairs = ipairs, next = next, pairs = pairs,
    pcall = safe_pcall, xpcall = safe_xpcall, select = select, tonumber = tonumber,
    tostring = tostring, type = type, unpack = unpack, _VERSION = _VERSION, print = print_fn,
    math = read_only(SAFE_MATH), table = read_only(SAFE_TABLE), bit = read_only(SAFE_BIT),
    string = read_only(SAFE_STRING),
  }
  if extra then
    for name, value in pairs(extra) do env[name] = value end
  end
  env._G = env
  return env
end

local function pack(...)
  return { n = select("#", ...), ... }
end

-- Must start by removing the hook.
local function capture(old_hook, old_mask, old_count, old_index, ...)
  if type(old_hook) == "function" then
    sethook(old_hook, old_mask, old_count)
  else
    sethook()
  end
  string_mt.__index = old_index
  return pack(...)
end

-- Returns the results of pcall in a table, and why the code was stopped, if it was.
local function run_limited(chunk, max_instructions)
  jit.off(chunk, true)
  local old_used, old_limit, old_deadline = used, limit, deadline
  local old_memory, old_abort = memory_limit, abort
  local old_hook, old_mask, old_count = gethook()
  local old_index = string_mt.__index
  used, limit, abort = 0, max_instructions, nil
  deadline = monotonic_sec() + max(2, max_instructions / 1e7)
  memory_limit = collectgarbage("count") + MAX_MEMORY_KB
  -- Methods such as ("").dump don't use the environment.
  string_mt.__index = SAFE_STRING
  sethook(hook, "", HOOK_STEP)
  local results = capture(old_hook, old_mask, old_count, old_index, pcall(chunk))
  local stopped = abort
  used, limit, deadline = old_used, old_limit, old_deadline
  memory_limit, abort = old_memory, old_abort
  return results, stopped
end
Guard.off(capture)
Guard.off(run_limited)
HOST[capture], HOST[run_limited] = true, true

-- Output --------------------------------------------------------------------------

local function add_line(self, text, style)
  local last = self._last % self._max_lines + 1
  self._lines[last], self._styles[last] = text, style or false
  self._last = last
  if self._count < self._max_lines then self._count = self._count + 1 end
  -- Keeps the visible lines in place. Drawing limits it.
  if self._scroll > 0 then self._scroll = self._scroll + 1 end
end

local function add_text(self, text, style)
  local clean = gsub(Sanitize.text(text, true), "\t", "    ")
  for line in gmatch(clean .. "\n", "([^\n]*)\n") do add_line(self, line, style) end
end

-- Output of an evaluation, which has a limited size.
local function emit(self, text, style)
  if self._left < 0 then return end
  local size = #text
  if size > self._left then text = sub(text, 1, self._left) end
  self._left = self._left - size - 1
  if #text > 0 or size == 0 then add_text(self, text, style) end
  if self._left < 0 then add_line(self, TRUNCATED, self._error_style) end
end

local function safe_tostring(value)
  local ok, text = pcall(tostring, value)
  if ok and type(text) == "string" then return text end
  return "(" .. type(value) .. ")"
end

-- Joins values with tabs, without building more text than can be shown.
local function join(self, first, last, values)
  local parts, size = {}, 0
  for i = first, last do
    local text = safe_tostring(values[i])
    if #text > self._left + 1 then text = sub(text, 1, max(self._left, 0) + 1) end
    size = size + #text + 1
    parts[#parts + 1] = text
    if size > self._left + 1 then break end
  end
  return concat(parts, "\t")
end

local function make_print(self)
  return function(...)
    if self._left < 0 then return end
    emit(self, join(self, 1, select("#", ...), { ... }))
  end
end

-- Input ---------------------------------------------------------------------------

-- Splits prompt and input into glyphs and keeps what drawing needs: the bytes and, for
-- each glyph, where it starts and its column. Zero-width marks belong to the glyph
-- before them.
local function sync_input(self)
  local prompt_size = #self._prompt
  local text = self._prompt .. self._text
  local size = #text
  if size > self._buf_cap then
    local cap = self._buf_cap
    while cap < size do cap = cap * 2 end
    self._buf, self._buf_cap = ffi.new("uint8_t[?]", cap), cap
  end
  ffi.copy(self._buf, text, size)

  local starts, cols = self._starts, self._cols
  local n, col, i, prompt_glyphs = 0, 0, 1, 0
  while i <= size do
    local cp, next_i = decode_utf8(text, i)
    local width = char_width(cp)
    if width > 0 or n == 0 or i == prompt_size + 1 then
      n = n + 1
      starts[n], cols[n] = i - 1, col
      if i <= prompt_size then prompt_glyphs = n end
    end
    col = col + width
    i = next_i
  end
  starts[n + 1], cols[n + 1] = size, col
  self._glyphs, self._prompt_glyphs = n, prompt_glyphs

  local cursor = prompt_glyphs + 1
  while cursor <= n and starts[cursor] < prompt_size + self._pos do cursor = cursor + 1 end
  self._cursor = cursor
  self._pos = starts[cursor] - prompt_size
end

local function set_text(self, text, pos)
  self._text, self._pos = text, pos
  sync_input(self)
end

local function move_cursor(self, glyph)
  if glyph <= self._prompt_glyphs or glyph > self._glyphs + 1 then return end
  self._cursor = glyph
  self._pos = self._starts[glyph] - #self._prompt
end

-- Removes the bytes from..to (0-indexed, `to` exclusive) of the input.
local function cut(self, from, to)
  if from < to then set_text(self, sub(self._text, 1, from) .. sub(self._text, to + 1), from) end
end

local function insert_text(self, key)
  local cp, next_i = decode_utf8(key, 1)
  if cp == nil or next_i ~= #key + 1 or (cp == 0xFFFD and #key ~= 3) then return false end
  if char_width(cp) == 0 and not is_combining(cp) then return false end
  if #self._text + #key <= MAX_INPUT then
    local pos = self._pos
    set_text(self, sub(self._text, 1, pos) .. key .. sub(self._text, pos + 1), pos + #key)
  end
  return true
end

local function browse_history(self, step)
  local entries = self._history
  local index = self._history_index + step
  if index < 1 or index > #entries + 1 then return end
  if self._history_index == #entries + 1 then self._draft = self._text end
  self._history_index = index
  local text = entries[index] or self._draft
  set_text(self, text, #text)
end

local function remember(self, line)
  local entries = self._history
  local clean = sub(Sanitize.text(line), 1, MAX_INPUT)
  if self._max_history > 0 and find(clean, "%S") and entries[#entries] ~= clean then
    if #entries >= self._max_history then table.remove(entries, 1) end
    entries[#entries + 1] = clean
  end
  self._history_index, self._draft = #entries + 1, ""
end

-- Construction ----------------------------------------------------------------------

local function integer(name, value, min, max_value, default)
  Options.number(WHERE, name, value, min, max_value)
  if value == nil then return default end
  if value ~= floor(value) then error(WHERE .. ": " .. name .. " must be an integer", 0) end
  return value
end

-- `block` is a Block, or a function(where, opts) that makes one from the options.
Repl.new = Options.guard(function(opts, block)
  if opts == nil then opts = {} end
  Options.table(WHERE, opts, KEYS)
  if type(block) == "function" then block = block(WHERE, opts) end
  local mode = Options.choice(WHERE, "mode", opts.mode or "lua", MODES)
  if mode == "custom" and type(opts.eval) ~= "function" then
    error(WHERE .. ": mode custom needs an eval function", 0)
  elseif mode == "lua" and opts.eval ~= nil then
    error(WHERE .. ": eval needs mode = \"custom\"", 0)
  end
  if opts.env ~= nil and type(opts.env) ~= "table" then
    error(WHERE .. ": env must be a table", 0)
  end

  local self = setmetatable({
    _mode = mode,
    _eval = opts.eval,
    _sandbox = Options.boolean(WHERE, "sandbox", opts.sandbox, true),
    _max_instructions = integer("max_instructions", opts.max_instructions, 1, 1e9, 200000),
    _max_history = integer("max_history", opts.max_history, 0, 65536, 200),
    _max_lines = integer("max_lines", opts.max_lines, 1, 65536, 1000),
    _max_output = integer("max_output_bytes", opts.max_output_bytes, 1, 16777216, 16384),
    _show_scrollbar = Options.boolean(WHERE, "show_scrollbar", opts.show_scrollbar, true),
    _style = Options.style(WHERE, "style", opts.style),
    _prompt_style = Options.style(WHERE, "prompt_style", opts.prompt_style),
    _error_style = Options.style(WHERE, "error_style", opts.error_style or "red"),
    _block = block,
    _prompt = Options.text(WHERE, "prompt", opts.prompt) or "> ",
    _text = "",
    _pos = 0,
    _buf = ffi.new("uint8_t[?]", 256),
    _buf_cap = 256,
    _starts = {},
    _cols = {},
    _glyphs = 0,
    _prompt_glyphs = 0,
    _cursor = 1,
    _shift = 0,
    _history = {},
    _history_index = 1,
    _draft = "",
    _lines = {},
    _styles = {},
    _last = 0,
    _count = 0,
    _scroll = 0,
    _height = 0,
    _left = 0,
    _busy = false,
    _focused = true,
    _bar = Scrollbar.new({ orientation = "vertical" }),
    _bar_shown = false,
    _bar_rect = { x = 1, y = 1, width = 1, height = 0 },
    _inner = { x = 1, y = 1, width = 0, height = 0 },
  }, Repl)

  if mode == "lua" then
    local print_fn = make_print(self)
    if self._sandbox then
      self._env = sandbox_env(print_fn, opts.env)
    else
      self._env = setmetatable({ print = print_fn }, { __index = opts.env or _G })
    end
  end
  sync_input(self)
  return self
end)

-- Evaluation ------------------------------------------------------------------------

-- One `a .. b .. c` is a single instruction. The hook can't interrupt it, and it can build
-- hundreds of times the text that exists so far. Therefore, sandboxed code is compiled as
-- `a ..K.. b ..K.. c`, where K is this value. It looks at each operand, from the right.
local CONCAT = "__cursed_concat"
local SMALL = 4096

local function check_type(value)
  local kind = type(value)
  if kind == "string" or kind == "number" then return end
  local mt = debug_getmetatable(value)
  if type(mt) ~= "table" or rawget(mt, "__concat") == nil then
    error("attempt to concatenate a " .. kind .. " value", 3)
  end
end

local long_operand = {}
function long_operand.__concat(left, operand)
  local right, text = operand[1], to_text(left)
  if text == nil then check_type(left) end
  if text and #text + #right > MAX_STRING then
    abort = MEMORY
    error(abort, 0)
  end
  return left .. right
end

local function check_operand(_, right)
  local text = to_text(right)
  if text == nil then check_type(right) end
  if text == nil or #text <= SMALL then return right end
  return setmetatable({ text }, long_operand)
end
Guard.off(check_operand)
Guard.off(check_type)
Guard.off(long_operand.__concat)

local concat_check = setmetatable({}, {
  __concat = check_operand,
  __metatable = false,
})

-- Returns the position after the string, comment or other token at `i`, and whether the
-- token is `..`. `source` is known to be valid Lua.
local function next_token(source, i)
  local b = byte(source, i)
  if b == 34 or b == 39 then -- quoted string
    i = i + 1
    local c = byte(source, i)
    while c and c ~= b do
      i = i + (c == 92 and 2 or 1)
      c = byte(source, i)
    end
    return i + 1
  end
  local comment = b == 45 and byte(source, i + 1) == 45
  if comment or b == 91 then
    local level = match(source, "^%[(=*)%[", comment and i + 2 or i)
    if level then
      local _, last = find(source, "]" .. level .. "]", i + 2, true)
      return (last or #source) + 1
    end
    if comment then return (find(source, "[\r\n]", i) or #source) + 1 end
    return i + 1
  end
  if find(source, "^%.?%d", i) then -- number
    local c = byte(source, i)
    while c do
      local sign = find(source, "^[eEpP][+-]", i)
      if not sign and not find(source, "^[%w_.]", i) then break end
      i = i + (sign and 2 or 1)
      c = byte(source, i)
    end
    return i
  end
  if find(source, "^[%a_\128-\255]", i) then return (select(2, find(source, "^[%w_\128-\255]+", i))) + 1 end
  if find(source, "^%.%.%.", i) then return i + 3 end
  if find(source, "^%.%.", i) then return i + 2, true end
  return i + 1
end

local function guard_concat(source)
  if not find(source, "..", 1, true) then return source end
  local parts, from, i, size = {}, 1, 1, #source
  while i <= size do
    local next_i, is_concat = next_token(source, i)
    if is_concat then
      parts[#parts + 1] = sub(source, from, next_i - 1)
      parts[#parts + 1] = CONCAT .. ".. "
      from = next_i
    end
    i = next_i
  end
  parts[#parts + 1] = sub(source, from)
  return concat(parts)
end

local function compile_sandboxed(source)
  local chunk, err = loadstring(source, "=repl", "t")
  if not chunk then return nil, err end
  chunk, err = loadstring("local " .. CONCAT .. " = ... return function(...) "
    .. guard_concat(source) .. "\nend", "=repl", "t")
  if not chunk then return nil, err end
  return chunk(concat_check)
end

local function load_text(source) return loadstring(source, "=repl", "t") end

local function compile(self, line)
  if #line > MAX_SOURCE then return nil, "the line is too long" end
  if self._sandbox and find(line, "[%z\27]") then return nil, "bytecode is not allowed" end
  if self._sandbox and find(line, CONCAT, 1, true) then
    return nil, CONCAT .. " is reserved"
  end
  local load = self._sandbox and compile_sandboxed or load_text
  local chunk = load("return " .. line)
  if chunk then return chunk end
  return load(line)
end

local function eval_lua(self, line)
  local chunk, err = compile(self, line)
  if not chunk then return emit(self, "syntax error: " .. err, self._error_style) end
  setfenv(chunk, self._env)
  local results, stopped
  if self._sandbox then
    results, stopped = run_limited(chunk, self._max_instructions)
  else
    results = pack(pcall(chunk))
  end
  -- Reported even after too much output.
  if stopped == TIMEOUT then
    add_line(self, "timeout: the evaluation took too long", self._error_style)
  elseif stopped == MEMORY then
    add_line(self, "error: memory limit exceeded", self._error_style)
  elseif not results[1] then
    emit(self, "error: " .. join(self, 2, 2, results), self._error_style)
  elseif results.n > 1 then
    emit(self, join(self, 2, results.n, results))
  end
end

local function eval_custom(self, line)
  local ok, result = pcall(self._eval, line, self)
  if not ok then
    emit(self, "error: " .. safe_tostring(result), self._error_style)
  elseif result ~= nil then
    emit(self, safe_tostring(result))
  end
end

-- Evaluates a line as if it had been entered. Returns false while another one runs.
function Repl:submit(line)
  if type(line) ~= "string" then error(WHERE .. ": submit expects a string", 2) end
  if self._busy then
    add_line(self, "error: already evaluating", self._error_style)
    return false
  end
  self._scroll = 0
  add_text(self, self._prompt .. sub(line, 1, MAX_SOURCE))
  remember(self, line)
  self._left = self._max_output
  self._busy = true
  local ok, err = pcall(self._mode == "lua" and eval_lua or eval_custom, self, line)
  self._busy = false
  self._scroll = 0
  if not ok then add_text(self, "error: " .. safe_tostring(err), self._error_style) end
  return true
end

-- Interaction -------------------------------------------------------------------------

local function max_scroll(self)
  local hidden = self._count + 1 - self._height
  if self._height <= 0 or hidden < 0 then return 0 end
  return hidden
end

local function scroll_by(self, delta)
  local limit_scroll = max_scroll(self)
  local old = self._scroll
  if old > limit_scroll then old = limit_scroll end
  local new = old + delta
  if new > limit_scroll then new = limit_scroll end
  if new < 0 then new = 0 end
  self._scroll = new
  return new ~= old
end

local CTRL_KEYS = {
  a = function(self) move_cursor(self, self._prompt_glyphs + 1) end,
  e = function(self) move_cursor(self, self._glyphs + 1) end,
  k = function(self) cut(self, self._pos, #self._text) end,
  u = function(self) cut(self, 0, self._pos) end,
  l = function(self) self:clear() end,
  w = function(self)
    local before = sub(self._text, 1, self._pos)
    cut(self, #match(before, "^(.-)%S*%s*$"), self._pos)
  end,
}

local PLAIN_KEYS = {
  enter = function(self)
    local line = self._text
    set_text(self, "", 0)
    self:submit(line)
  end,
  backspace = function(self)
    if self._cursor > self._prompt_glyphs + 1 then
      cut(self, self._starts[self._cursor - 1] - #self._prompt, self._pos)
    end
  end,
  delete = function(self)
    if self._cursor <= self._glyphs then
      cut(self, self._pos, self._starts[self._cursor + 1] - #self._prompt)
    end
  end,
  left = function(self) move_cursor(self, self._cursor - 1) end,
  right = function(self) move_cursor(self, self._cursor + 1) end,
  home = CTRL_KEYS.a,
  ["end"] = CTRL_KEYS.e,
  up = function(self) browse_history(self, -1) end,
  down = function(self) browse_history(self, 1) end,
  pageup = function(self) scroll_by(self, max(self._height - 1, 1)) end,
  pagedown = function(self) scroll_by(self, -max(self._height - 1, 1)) end,
}

-- Takes the arguments of keypressed. Returns false for keys that aren't used.
function Repl:handle_key(key, mods)
  key = from_love(key)
  if type(key) ~= "string" or key == "" then return false end
  if type(mods) == "table" and (mods.ctrl or mods.alt or mods.super) then
    local action = CTRL_KEYS[key]
    if not action or not mods.ctrl or mods.alt or mods.super then return false end
    action(self)
    return true
  end
  local action = PLAIN_KEYS[key]
  if action then
    action(self)
    return true
  end
  return insert_text(self, key)
end

-- The input has one line, so line breaks become spaces.
function Repl:handle_paste(text)
  if type(text) ~= "string" then return false end
  text = Sanitize.text((text:gsub("[\r\n\t]+", " ")))
  local room = MAX_INPUT - #self._text
  if #text > room then text = Sanitize.text(sub(text, 1, room)) end
  local pos = self._pos
  set_text(self, sub(self._text, 1, pos) .. text .. sub(self._text, pos + 1), pos + #text)
  return true
end

function Repl:handle_wheel(_, dy)
  if not Options.is_finite(dy) then return false end
  return scroll_by(self, floor(dy * WHEEL_LINES))
end

function Repl:handle_mouse(x, y, button)
  button = button_name(button)
  local bar = self._bar
  if not self._bar_shown or not bar:handle_mouse(x, y, button) then return false end
  self._scroll = bar:max_offset() - bar:offset()
  bar:handle_release()
  return true
end

-- Adds output. "\n" starts a new line.
function Repl:append(text, style)
  add_text(self, safe_tostring(text), Options.style(WHERE, "style", style))
  return self
end

function Repl:clear()
  self._lines, self._styles = {}, {}
  self._last, self._count, self._scroll = 0, 0, 0
  return self
end

local set_prompt = Options.guard(function(self, prompt)
  self._prompt = Options.text(WHERE, "prompt", prompt) or ""
  sync_input(self)
  return self
end)

function Repl:set_prompt(prompt)
  return set_prompt(self, prompt)
end

function Repl:history()
  local copy = {}
  for i = 1, #self._history do copy[i] = self._history[i] end
  return copy
end

function Repl:lines_count()
  return self._count
end

function Repl:input()
  return self._text
end

function Repl:set_input(text)
  local clean = Sanitize.text(text)
  if #clean > MAX_INPUT then clean = Sanitize.text(sub(clean, 1, MAX_INPUT)) end
  set_text(self, clean, #clean)
  return self
end

function Repl:set_focused(focused)
  self._focused = focused and true or false
  return self
end

function Repl:is_focused()
  return self._focused
end

-- Drawing -----------------------------------------------------------------------------

-- Draws the glyphs first..last of the prompt line that are in view.
local function draw_glyphs(self, buffer, x, y, width, first, last, fg, bg, attrs)
  local starts, cols, shift = self._starts, self._cols, self._shift
  while first <= last and cols[first] < shift do first = first + 1 end
  if first > last then return end
  local at = cols[first] - shift
  if at >= width then return end
  buffer:set_bytes(x + at, y, self._buf, starts[last + 1] - starts[first], fg, bg, attrs,
    width - at, starts[first])
end

local function draw_input(self, buffer, x, y, width, fg, bg, attrs)
  local starts, cols, cursor = self._starts, self._cols, self._cursor
  local n, prompt_glyphs = self._glyphs, self._prompt_glyphs
  local col, cursor_width = cols[cursor], 1
  if cursor <= n and cols[cursor + 1] - col == 2 then cursor_width = 2 end

  -- Scrolls as little as possible, and back when text at the end was removed.
  local shift = self._shift
  if shift > cols[n + 1] + 1 - width then shift = cols[n + 1] + 1 - width end
  if shift < col + cursor_width - width then shift = col + cursor_width - width end
  if shift > col then shift = col end
  if shift < 0 then shift = 0 end
  self._shift = shift

  local pfg, pbg, pattrs = Common.resolve_style(self._prompt_style, fg, bg, attrs)
  draw_glyphs(self, buffer, x, y, width, 1, prompt_glyphs, pfg, pbg, pattrs)
  draw_glyphs(self, buffer, x, y, width, prompt_glyphs + 1, n, fg, bg, attrs)

  if not self._focused then return end
  local at = x + col - shift
  attrs = bxor(attrs, REVERSE)
  if cursor > n or cursor_width > width then
    buffer:fill(at, y, at, y, fg, bg, attrs)
  else
    buffer:set_bytes(at, y, self._buf, starts[cursor + 1] - starts[cursor], fg, bg, attrs,
      cursor_width, starts[cursor])
  end
end

function Repl:render(frame, rect)
  self._bar_shown = false
  if type(rect) ~= "table" then return false end
  local buffer, inner = frame.buffer, self._inner
  if self._block then
    self._block:render(frame, rect)
    self._block:inner(rect, inner)
  else
    inner.x, inner.y = Common.to_int(rect.x, 1), Common.to_int(rect.y, 1)
    inner.width = Common.non_negative(rect.width)
    inner.height = Common.non_negative(rect.height)
  end
  local x, y, width, height = inner.x, inner.y, inner.width, inner.height
  if width <= 0 or height <= 0 then return false end
  local fg, bg, attrs = Common.style_parts(self._style)
  buffer:fill(x, y, x + width - 1, y + height - 1, fg, bg, attrs)

  self._height = height
  local total = self._count + 1
  local hidden = max_scroll(self)
  if self._scroll > hidden then self._scroll = hidden end
  local top = hidden - self._scroll

  if self._show_scrollbar and hidden > 0 and width >= 2 then
    width = width - 1
    local bar_rect = self._bar_rect
    bar_rect.x, bar_rect.y, bar_rect.height = x + width, y, height
    self._bar:_update(total, height, top)
    self._bar:render(frame, bar_rect)
    self._bar_shown = true
  end

  local lines, styles, max_lines = self._lines, self._styles, self._max_lines
  local oldest = self._last - self._count
  local rows = total - top
  if rows > height then rows = height end
  for row = 0, rows - 1 do
    local index = top + row + 1
    if index < total then
      local slot = (oldest + index - 1) % max_lines + 1
      local style = styles[slot]
      if style then
        local lfg, lbg, lattrs = Common.resolve_style(style, fg, bg, attrs)
        buffer:set_string(x, y + row, lines[slot], lfg, lbg, lattrs, width)
      else
        buffer:set_string(x, y + row, lines[slot], fg, bg, attrs, width)
      end
    end
  end
  if top + rows == total then
    draw_input(self, buffer, x, y + rows - 1, width, fg, bg, attrs)
  end
  return true
end

Repl.Repl = Repl
return Repl
