---@meta _
-- `tui.console`: printing to stdout, in-place regions and the log pane widget.

---@class (exact) Cursed.ConsoleOptions: Cursed.BlockOptions
---@field max_lines? integer Lines kept. Default `1000`, `1..65536`.
---@field style? Cursed.Style Text and background style.

---State for `draw_ctx.draw(log_pane, rect, state)`.
---@class (exact) Cursed.LogState
---@field scroll? integer Lines scrolled up from the newest. Default `0`.

---A scrolling log that shows its newest lines. Created by `tui.console()`.
---@class Cursed.LogPane: Cursed.WidgetBase
---Appends a line made of the arguments joined with spaces; returns `self`.
---
---`"\n"` starts a new line; tabs become single spaces.
---
---```lua
---event_log:print("connected to", host_name)
---```
---@field print fun(self: Cursed.LogPane, ...: any): Cursed.LogPane
---
---Removes all lines and returns `self`.
---@field clear fun(self: Cursed.LogPane): Cursed.LogPane
---
---Scrolls up to older lines, or down for a negative number. New lines do not move what is
---shown then. Returns whether anything moved.
---@field scroll fun(self: Cursed.LogPane, lines: integer): boolean
---
---Scrolls with the mouse wheel. `tui.graphics.draw` calls this for you.
---@field handle_wheel fun(self: Cursed.LogPane, dx: number, dy: number): boolean

---A line for an inline region: text, a number, or `{ text = ... }`.
---@alias Cursed.RegionLine string|number|{ text: string }

---@class (exact) Cursed.InlineRegionOptions
---@field max_lines? integer Most rows shown. Default: the terminal height.
---@field sync_output? boolean Use synchronized output. Default: console setting.
---@field allow_ansi? boolean Pass ANSI escapes through. Default: console setting.
---@field signals? boolean Watch for signals to restore the cursor. Default `true`.
---@field plain? boolean Plain mode: no in-place redraw. Default: if not a terminal.
---@field buffer_size? integer Initial output buffer bytes. Default `2048`.

---A block of lines below the cursor that is redrawn in place.
---@class Cursed.InlineRegion
local InlineRegion = {}

---Starts the region. Called by `update` and `run` when needed.
---
---@return boolean? ok
---@return string? err Message when `ok` is `nil`.
function InlineRegion:start() end

---Replaces the shown lines.
---
---```lua
---region:update({ "step 1 done", "step 2 running" })
---```
---
---@param lines Cursed.RegionLine|Cursed.RegionLine[]|fun(): Cursed.RegionLine[]
---@param count? integer Number of entries of `lines` to show. Default: all.
---@return boolean? ok
---@return string? err Message when `ok` is `nil`.
function InlineRegion:update(lines, count) end

---Draws the final lines and restores the cursor. Safe to call twice.
---
---@return boolean? ok
---@return string? err
function InlineRegion:stop() end

---Calls `render_fn(region)`, then always stops the region. Errors are re-raised.
---
---@param render_fn fun(region: Cursed.InlineRegion): any
---@return any result Values of `render_fn`, or `true` if it returns none.
function InlineRegion:run(render_fn) end

---`tui.console`. Calling it, `tui.console(options)`, creates a `Cursed.LogPane`.
---
---Its methods write to stdout; use them outside of a `tui.run` screen.
---@class Cursed.StdoutConsole
---@overload fun(options?: Cursed.ConsoleOptions): Cursed.LogPane
local StdoutConsole = {}

---@class Cursed.StdoutConsole
---Prints one line. This is not Lua's `print`: extra arguments are styling.
---
---- `print(text)`: parses markup such as `"[bold red]Error[/]"`.
---- `print(text, style)` or `print(text, fg_color, bg_color, attrs)`: literal text.
---- `print()` writes an empty line. Returns `true`, or `nil` and a message.
---
---```lua
---tui.console:print("[green]ok[/] build finished")
---tui.console:print("[not markup]", "yellow")
---```
---
---@field print fun(self: Cursed.StdoutConsole, text?: string|number|Cursed.StyledText, style?: Cursed.Style, bg_color?: Cursed.Color, attrs?: integer|Cursed.Attr): (boolean?, string?)
---
---Prints a horizontal line across the terminal.
---
---- `title`: text in the middle of the line. Default: none.
---- `style`: color and attributes. Default: terminal default.
---
---```lua
---tui.console:rule("Results", "cyan")
---```
---
---@field rule fun(self: Cursed.StdoutConsole, title?: string, style?: Cursed.Style): (boolean?, string?)

---Writes `text` without markup, styling or a trailing newline.
---
---@param text string Control sequences are stripped.
---@return boolean? ok
---@return string? err
function StdoutConsole:write(text) end

---Makes another console, for example for a file. See `tui.Console.new`.
---@param options? table
---@return Cursed.Raw.Console
function StdoutConsole.new(options) end

---Returns the terminal size, rows first. Falls back to `24, 80`.
---
---@return integer height
---@return integer width
---@nodiscard
function StdoutConsole:get_size() end

---Returns the terminal width in columns (`80` if unknown).
---
---@return integer width
---@nodiscard
function StdoutConsole:get_width() end

---Creates a region that redraws in place below the cursor.
---
---With `render_fn`, runs it and stops the region afterwards.
---
---```lua
---tui.console:inline_region(function(region)
---  region:update({ "working..." })
---end)
---```
---
---@overload fun(self: Cursed.StdoutConsole, render_fn: fun(region: Cursed.InlineRegion)): any
---@overload fun(self: Cursed.StdoutConsole, options: Cursed.InlineRegionOptions, render_fn: fun(region: Cursed.InlineRegion)): any
---@param options? Cursed.InlineRegionOptions Defaults described per field.
---@return Cursed.InlineRegion region When called without `render_fn`.
function StdoutConsole:inline_region(options) end

---@alias Cursed.ConsoleOpts Cursed.ConsoleOptions
