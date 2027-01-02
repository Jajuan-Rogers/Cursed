local ffi = require("ffi")
local bit = require("bit")
local app_error = require("cursed.core.app_error")

---Files and folders.
---
---Functions that can fail return `nil` and the reason instead of raising an error.
---@class Cursed.FsModule
local Fs = {}

local is_mac = ffi.os == "OSX"

-- opendir and readdir of old macOS on Intel have other names.
pcall(ffi.cdef, [[
typedef struct cursed_dir cursed_dir;
int cursed_access(const char *path, int mode) __asm__("access");
int cursed_mkdir(const char *path, unsigned int mode) __asm__("mkdir");
int cursed_closedir(cursed_dir *dir) __asm__("closedir");
int cursed_open_mode(const char *path, int flags, ...) __asm__("open");
char *cursed_getcwd(char *buf, size_t size) __asm__("getcwd");
char *cursed_strerror(int code) __asm__("strerror");
char *cursed_realpath(const char *path, char *buf) __asm__("realpath");
int cursed_chmod(const char *path, unsigned int mode) __asm__("chmod");
unsigned int cursed_geteuid(void) __asm__("geteuid");
]])
if is_mac then
  local suffix = ffi.arch == "x64" and "$INODE64" or ""
  pcall(ffi.cdef, ([[
struct cursed_dirent {
  uint64_t ino; uint64_t seekoff; uint16_t reclen; uint16_t namlen; uint8_t type; char name[1024];
};
cursed_dir *cursed_opendir(const char *path) __asm__("opendir%s");
struct cursed_dirent *cursed_readdir(cursed_dir *dir) __asm__("readdir%s");
struct cursed_stat {
  int32_t dev; uint16_t mode; uint16_t nlink; uint64_t ino; uint32_t uid; uint32_t gid;
  int32_t rdev; int32_t pad; int64_t atime[2]; int64_t mtime; int64_t mtime_nsec;
  int64_t ctime[2]; int64_t birthtime[2]; int64_t size; uint8_t rest[256];
};
int cursed_stat(const char *path, struct cursed_stat *buf) __asm__("stat%s");
]]):format(suffix, suffix, suffix))
else
  pcall(ffi.cdef, [[
struct cursed_dirent {
  uint64_t ino; int64_t off; uint16_t reclen; uint8_t type; char name[256];
};
cursed_dir *cursed_opendir(const char *path) __asm__("opendir");
struct cursed_dirent *cursed_readdir(cursed_dir *dir) __asm__("readdir64");
struct cursed_stat {
  uint32_t mask; uint32_t blksize; uint64_t attributes; uint32_t nlink; uint32_t uid;
  uint32_t gid; uint16_t mode; uint16_t pad; uint64_t ino; uint64_t size; uint64_t blocks;
  uint64_t attributes_mask; int64_t atime[2]; int64_t btime[2]; int64_t ctime[2];
  int64_t mtime; uint32_t mtime_nsec; int32_t pad2; uint8_t rest[256];
};
int cursed_statx(int dir, const char *path, int flags, unsigned int mask,
  struct cursed_stat *buf) __asm__("statx");
]])
end

local C = ffi.C
local NO_PERMISSION, IS_THERE = 13, 17
-- The kinds of entries in a folder.
local TYPE_DIRECTORY, TYPE_LINK, TYPE_UNKNOWN = 4, 10, 0
local MAX_WALK_DEPTH = 64

-- statx is the same on all processors, unlike stat.
local AT_FDCWD, STATX_BASIC = -100, 0x7FF
local found = ffi.new("struct cursed_stat")

-- Returns what the system knows about a file, until the next call, or nil.
local function stat(path)
  local ok, result
  if is_mac then
    ok, result = pcall(C.cursed_stat, path, found)
  else
    ok, result = pcall(function() return C.cursed_statx(AT_FDCWD, path, 0, STATX_BASIC, found) end)
  end
  if not ok or result ~= 0 then return nil end
  return found
end

local KINDS = { [0x8000] = "file", [0x4000] = "directory" }
local function kind_of(info) return KINDS[bit.band(info.mode, 0xF000)] or "other" end

local function reason(path)
  local code = ffi.errno()
  return nil, path .. ": " .. ffi.string(C.cursed_strerror(code))
end

local function check(name, path)
  if type(path) ~= "string" then
    app_error("tui.fs." .. name .. ": the path must be text, got " .. type(path))
  end
  -- The system would only see the part before it.
  if path:find("\0", 1, true) then app_error("tui.fs." .. name .. ": the path has a NUL byte") end
  return path
end

-- Paths ---------------------------------------------------------------------------------

---Joins parts of a path. A part that starts with `/` drops those before it.
---
---```lua
---tui.fs.join(tui.fs.home(), "notes", "today.md")
---```
---@param ... string
---@return string path
---@nodiscard
function Fs.join(...)
  local path = ""
  for i = 1, select("#", ...) do
    local part = check("join", (select(i, ...)))
    if part:sub(1, 1) == "/" or path == "" then path = part
    elseif part ~= "" then path = path .. (path:sub(-1) == "/" and "" or "/") .. part end
  end
  return path
end

---Returns the last part of a path: the name of the file.
---@param path string
---@return string name
---@nodiscard
function Fs.basename(path)
  path = check("basename", path):gsub("(.)/+$", "%1")
  return path:match("([^/]+)$") or path
end

---Returns a path without its last part: the folder that the file is in.
---@param path string
---@return string folder `"."` if the path has only one part.
---@nodiscard
function Fs.dirname(path)
  path = check("dirname", path):gsub("(.)/+$", "%1")
  local folder = path:match("^(.*)/[^/]*$")
  if folder == nil then return "." end
  folder = folder:gsub("/+$", "")
  return folder == "" and "/" or folder
end

---Returns the ending of a file name in lower case, without the dot. `""` if there is none.
---
---```lua
---tui.fs.extension("photo.JPG")  --> "jpg"
---tui.fs.extension(".bashrc")    --> ""
---```
---@param path string
---@return string extension
---@nodiscard
function Fs.extension(path)
  check("extension", path)
  return (Fs.basename(path):match("^.+%.([^%.]*)$") or ""):lower()
end

---Returns the name of a file without its ending.
---@param path string
---@return string name
---@nodiscard
function Fs.stem(path)
  check("stem", path)
  local name = Fs.basename(path)
  return name:match("^(.+)%.[^%.]*$") or name
end

---Cleans up a path: no `.`, no `..` where that is possible, and no doubled slashes.
---
---Does not look at the disk.
---@param path string
---@return string path
---@nodiscard
function Fs.normalize(path)
  check("normalize", path)
  local root, parts = path:sub(1, 1) == "/", {}
  for part in path:gmatch("[^/]+") do
    if part == ".." and #parts > 0 and parts[#parts] ~= ".." then
      parts[#parts] = nil
    elseif part == ".." and not root or part ~= ".." and part ~= "." then
      parts[#parts + 1] = part
    end
  end
  path = table.concat(parts, "/")
  return root and "/" .. path or path == "" and "." or path
end

---Returns the current folder.
---@return string? path
---@return string? err
---@nodiscard
function Fs.currentDirectory()
  local buffer = ffi.new("char[4096]")
  if C.cursed_getcwd(buffer, 4096) == nil then return reason("the current folder") end
  return ffi.string(buffer)
end

---Returns the home folder of the user.
---@return string path
---@nodiscard
function Fs.home()
  local home = os.getenv("HOME")
  return home ~= nil and home ~= "" and home or "/"
end

---Returns a clean path from `/`. A `~` at the start is the home folder.
---@param path string
---@return string? path
---@return string? err
---@nodiscard
function Fs.absolute(path)
  check("absolute", path)
  if path == "~" or path:sub(1, 2) == "~/" then path = Fs.home() .. path:sub(2) end
  if path:sub(1, 1) ~= "/" then
    local folder, err = Fs.currentDirectory()
    if not folder then return nil, err end
    path = folder .. "/" .. path
  end
  return Fs.normalize(path)
end

local function app_folder(name, app, variable, default)
  if type(app) ~= "string" or not app:find("^[%w_%-%.]+$") or app:find("^%.+$") then
    app_error("tui.fs." .. name .. ": the name of the app must be letters, digits, - and _")
  end
  local base = os.getenv(variable)
  -- The rules say that other paths are to be ignored.
  if base == nil or base:sub(1, 1) ~= "/" then base = Fs.join(Fs.home(), default) end
  return Fs.join(base, app)
end

---Returns where the settings of an app belong, such as `~/.config/myapp`.
---
---It may not exist yet: `tui.fs.write` makes it.
---@param app string
---@return string path
---@nodiscard
function Fs.configDirectory(app)
  return app_folder("configDirectory", app, "XDG_CONFIG_HOME", ".config")
end

---Returns where the data of an app belongs, such as `~/.local/share/myapp`.
---@param app string
---@return string path
---@nodiscard
function Fs.dataDirectory(app)
  return app_folder("dataDirectory", app, "XDG_DATA_HOME", ".local/share")
end

-- Looking ---------------------------------------------------------------------------------

---Returns whether there is a file or a folder at a path.
---@param path string
---@return boolean
---@nodiscard
function Fs.exists(path) return C.cursed_access(check("exists", path), 0) == 0 end

local function is_directory(path)
  if path == "" then return false end
  -- Only inside of a folder there is a ".".
  return C.cursed_access(path .. "/.", 0) == 0 or ffi.errno() == NO_PERMISSION
    and C.cursed_access(path, 0) == 0
end

---Returns whether there is a folder at a path.
---@param path string
---@return boolean
---@nodiscard
function Fs.isDirectory(path) return is_directory(check("isDirectory", path)) end

---Returns whether there is a file at a path, and not a folder.
---@param path string
---@return boolean
---@nodiscard
function Fs.isFile(path)
  return C.cursed_access(check("isFile", path), 0) == 0 and not is_directory(path)
end

---Returns the size of a file in bytes.
---@param path string
---@return integer? bytes
---@return string? err
---@nodiscard
function Fs.size(path)
  check("size", path)
  if is_directory(path) then return nil, path .. ": Is a directory" end
  local file, err = io.open(path, "rb")
  if not file then return nil, err end
  local size
  size, err = file:seek("end")
  file:close()
  return size, err
end

---Returns what the system knows about a file or folder.
---
---```lua
---local info = tui.fs.info("notes.txt")
---if info then tui.print(os.date("%c", info.modified), 1, 1) end
---```
---@param path string
---@return { type: "file"|"directory"|"other", size: integer, modified: number }? info `modified` is a time such as that of `os.time()`.
---@return string? err
---@nodiscard
function Fs.info(path)
  local info = stat(check("info", path))
  if info == nil then return reason(path) end
  return { type = kind_of(info), size = tonumber(info.size), modified = tonumber(info.mtime) }
end

-- Calls visit(name, type) for what is in a folder.
local function each_entry(path, visit)
  local dir = C.cursed_opendir(path == "" and "." or path)
  if dir == nil then return reason(path) end
  ffi.gc(dir, C.cursed_closedir)
  while true do
    ffi.errno(0)
    local entry = C.cursed_readdir(dir)
    if entry == nil then break end
    local name = ffi.string(entry.name)
    if name ~= "." and name ~= ".." then visit(name, entry.type) end
  end
  local code = ffi.errno()
  ffi.gc(dir, nil)
  C.cursed_closedir(dir)
  if code ~= 0 then return nil, path .. ": " .. ffi.string(C.cursed_strerror(code)) end
  return true
end

---Returns the names of what is in a folder, sorted: first the folders, then the files.
---
---```lua
---local folders, files = tui.fs.list(".")
---browser:set_items(tui.tbl.concat(folders, files))
---```
---@param path? string Default: the current folder.
---@param hidden? boolean Include names that start with a dot. Default `false`.
---@return string[]? folders
---@return string[]|string files The reason if the folder cannot be read.
---@nodiscard
function Fs.list(path, hidden)
  path = check("list", path == nil and "." or path)
  local folders, files = {}, {}
  local ok, err = each_entry(path, function(name, kind)
    if not hidden and name:sub(1, 1) == "." then return end
    local is_folder = kind == TYPE_DIRECTORY
      or (kind == TYPE_LINK or kind == TYPE_UNKNOWN) and is_directory(path .. "/" .. name)
    local out = is_folder and folders or files
    out[#out + 1] = name
  end)
  if not ok then return nil, err end
  table.sort(folders)
  table.sort(files)
  return folders, files
end

---Returns the paths of all files in a folder and the folders in it, such as `"src/main.lua"`.
---
---It does not follow links to folders, and skips folders that cannot be read.
---
---```lua
---local sources = tui.tbl.filter(tui.fs.walk("."), function(path)
---  return tui.fs.extension(path) == "lua"
---end)
---```
---@param path? string Default: the current folder.
---@param options? { hidden?: boolean, depth?: integer, limit?: integer } `depth` is how many levels of folders, `limit` the most files. Default: `64` and `100000`.
---@return string[]? paths
---@return string? err
---@nodiscard
function Fs.walk(path, options)
  path = check("walk", path == nil and "." or path)
  options = options or {}
  if type(options) ~= "table" then app_error("tui.fs.walk: the options must be a table") end
  local most, limit = options.depth or MAX_WALK_DEPTH, options.limit or 100000
  if type(most) ~= "number" or type(limit) ~= "number" then
    app_error("tui.fs.walk: depth and limit must be numbers")
  end
  local paths = {}
  local function visit(folder, prefix, depth)
    local names, is_folder = {}, {}
    local ok, err = each_entry(folder, function(name, kind)
      if not options.hidden and name:sub(1, 1) == "." then return end
      names[#names + 1] = name
      -- Some file systems do not tell the kind. Then a link cannot be told from a folder, but
      -- the depth is limited.
      is_folder[name] = kind == TYPE_DIRECTORY
        or kind == TYPE_UNKNOWN and is_directory(folder .. "/" .. name)
    end)
    if not ok then return nil, err end
    table.sort(names)
    for i = 1, #names do
      if #paths >= limit then return true end
      local name = names[i]
      if not is_folder[name] then
        paths[#paths + 1] = prefix .. name
      elseif depth < most then
        visit(folder .. "/" .. name, prefix .. name .. "/", depth + 1)
      end
    end
    return true
  end
  local ok, err = visit(path, "", 1)
  if not ok then return nil, err end
  return paths
end

-- Reading and writing -----------------------------------------------------------------------

---Returns everything that is in a file.
---
---```lua
---local text, err = tui.fs.read("notes.txt")
---if not text then status = err end
---```
---@param path string
---@return string? text
---@return string? err
---@nodiscard
function Fs.read(path)
  check("read", path)
  local file, err = io.open(path, "rb")
  if not file then return nil, err end
  local text
  text, err = file:read("*a")
  file:close()
  if text == nil then return nil, path .. ": " .. tostring(err or "cannot be read") end
  -- Reading a folder gives nothing, and no error.
  if text == "" and is_directory(path) then return nil, path .. ": Is a directory" end
  return text
end

---Returns the lines of a file.
---@param path string
---@return string[]? lines
---@return string? err
---@nodiscard
function Fs.lines(path)
  check("lines", path)
  local text, err = Fs.read(path)
  if not text then return nil, err end
  return require("cursed.lib.str").lines(text)
end

---Makes a folder, and those around it that are missing. Fine if it is there already.
---@param path string
---@return boolean? ok
---@return string? err
function Fs.makeDirectory(path)
  check("makeDirectory", path)
  if path == "" then return nil, "the path is empty" end
  if is_directory(path) then return true end
  local parent = Fs.dirname(path)
  if parent ~= path and parent ~= "." and parent ~= "/" then
    local ok, err = Fs.makeDirectory(parent)
    if not ok then return nil, err end
  end
  if C.cursed_mkdir(path, 0x1FF) ~= 0 then
    local code = ffi.errno()
    -- Something else may have made it in the meantime.
    if code == IS_THERE and is_directory(path) then return true end
    ffi.errno(code)
    return reason(path)
  end
  return true
end

local function write_all(file, path, text)
  local ok, err = file:write(text)
  -- A full disk may only show now.
  local closed, close_err = file:close()
  if ok and closed then return true end
  return nil, path .. ": " .. tostring(err or close_err)
end

local function check_text(name, text)
  if type(text) ~= "string" and type(text) ~= "number" then
    app_error("tui.fs." .. name .. ": expected text to write, got " .. type(text))
  end
end

local counter = 0

-- Makes a new file next to `path`, and returns it and its name. It never opens one that is
-- there, even if that is a link to somewhere else.
local function open_new(path, mode)
  for _ = 1, 100 do
    counter = counter + 1
    local name = ("%s.%d-%d.tmp"):format(path, os.time(), counter + math.random(1e6) * 1000)
    -- O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC
    local flags = is_mac and 0x1000A01 or 0x800C1
    local fd = C.cursed_open_mode(name, flags, ffi.cast("int", mode))
    if fd >= 0 then
      require("cursed.ffi.posix").close(fd)
      local file, err = io.open(name, "wb")
      if not file then
        os.remove(name)
        return nil, err
      end
      return file, name
    end
    if ffi.errno() ~= IS_THERE then return reason(path) end
  end
  return nil, path .. ": cannot make a file next to it"
end

---Writes a file, and makes the folder for it if that is missing.
---
---The file is either replaced completely or not at all: if the disk is full or the app is
---killed, the old one is still there. Its permissions stay, and links are followed.
---
---```lua
---local ok, err = tui.fs.write(tui.fs.configDirectory("myapp") .. "/config.json", text)
---```
---@param path string
---@param text string|number
---@return boolean? ok
---@return string? err
function Fs.write(path, text)
  check("write", path)
  check_text("write", text)
  if is_directory(path) then return nil, path .. ": Is a directory" end
  local target, mode = path, nil
  if C.cursed_access(path, 0) == 0 then
    local resolved = ffi.new("char[4097]")
    if C.cursed_realpath(path, resolved) ~= nil then target = ffi.string(resolved) end
    local info = stat(target)
    -- Not being allowed to write to a file should not be different because of how it is done.
    local file, err = io.open(target, "ab")
    if not file then return nil, err end
    file:close()
    -- A device cannot be replaced, and a file of someone else would become ours.
    if info == nil or kind_of(info) ~= "file" or info.uid ~= C.cursed_geteuid() then
      file, err = io.open(target, "wb")
      if not file then return nil, err end
      return write_all(file, path, text)
    end
    mode = bit.band(info.mode, 0xFFF)
  else
    local ok, err = Fs.makeDirectory(Fs.dirname(path))
    if not ok then return nil, err end
  end
  -- Until it has its permissions, nobody else can read it.
  local file, name = open_new(target, mode and 0x180 or 0x1B6)
  if not file then return nil, name end
  local ok, err = write_all(file, path, text)
  if ok and mode and C.cursed_chmod(name, mode) ~= 0 then ok, err = reason(path) end
  if ok then ok, err = os.rename(name, target) end
  if not ok then
    os.remove(name)
    return nil, err
  end
  return true
end

---Adds text at the end of a file. Makes the file if it is missing.
---@param path string
---@param text string|number
---@return boolean? ok
---@return string? err
function Fs.append(path, text)
  check("append", path)
  check_text("append", text)
  local file, err = io.open(path, "ab")
  if not file then return nil, err end
  return write_all(file, path, text)
end

---Copies a file.
---@param from string
---@param to string Replaced if it is there.
---@return boolean? ok
---@return string? err
function Fs.copy(from, to)
  check("copy", from)
  check("copy", to)
  local text, err = Fs.read(from)
  if not text then return nil, err end
  return Fs.write(to, text)
end

---Moves or renames a file or a folder. Only works on the same disk.
---@param from string
---@param to string Replaced if it is a file.
---@return boolean? ok
---@return string? err
function Fs.rename(from, to)
  check("rename", from)
  check("rename", to)
  local ok, err = os.rename(from, to)
  return ok and true or nil, err
end

---Deletes a file or an empty folder. There is no undo.
---@param path string
---@return boolean? ok
---@return string? err
function Fs.remove(path)
  check("remove", path)
  local ok, err = os.remove(path)
  return ok and true or nil, err
end

return Fs
