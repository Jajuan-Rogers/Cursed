---@meta _
-- Embedded terminal, its VT screen model, and the REPL.

---@class (exact) Cursed.TerminalOptions: Cursed.BlockOptions
---@field cmd? string Program to run. Default `$SHELL`, else `"/bin/sh"`.
---@field args? (string|number)[] Program arguments.
---@field env? table<string, string|number|false> Overrides; `false` removes a name.
---@field cwd? string Working directory.
---@field scrollback? integer Lines kept, `0..100000`. Default `1000`.
---@field max_read_bytes? integer Most bytes read per `poll`. Default `65536`.
---@field auto_start? boolean Default `true`; a failed start raises an error.
---@field show_scrollbar? boolean Default `true`.
---@field style? Cursed.Style Default colors.

---A program in a pseudoterminal. Created by `tui.terminal`.
---
---Call `poll` in `update`, draw with `draw_ctx.draw`, and forward keys.
---@class Cursed.Terminal: Cursed.WidgetBase
local Terminal = {}

---Starts the command, or restarts it after it exited.
---@return boolean? ok
---@return string? err Message when `ok` is `nil`.
function Terminal:start() end

---Returns `true` while the program runs.
---@return boolean alive
function Terminal:is_alive() end

---Returns the exit code (`128 + n` for signal `n`), or `nil` while running.
---@return integer? code
---@nodiscard
function Terminal:exit_code() end

---Ends the program and frees the pseudoterminal. Safe to call twice.
function Terminal:close() end

---Reads pending output without blocking. Call it in `update`.
---
---```lua
---update = function() shell_pane:poll() end
---```
---
---@return integer byte_count Bytes read.
function Terminal:poll() end

---Sends `text` to the program as if it was typed.
---@param text string
---@return boolean sent `false` if it ended or does not read input.
function Terminal:write(text) end

---Sends one key in xterm encoding, without scroll shortcuts.
---@param key Cursed.Key
---@param modifiers? Cursed.KeyMods
---@return boolean sent
function Terminal:send_key(key, modifiers) end

---Like `send_key`, but Shift+PageUp / PageDown scroll, and other keys jump to the
---newest output.
---@param key Cursed.Key
---@param modifiers? Cursed.KeyMods
---@return boolean consumed
function Terminal:handle_key(key, modifiers) end

---Scrolls history. Full-screen programs receive arrow keys instead.
---@param delta_col number Ignored.
---@param delta_row number Positive is up (older).
---@return boolean consumed
function Terminal:handle_wheel(delta_col, delta_row) end

---Handles clicks on the scrollbar only.
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton
---@return boolean consumed
function Terminal:handle_mouse(col, row, button) end

---Passes pasted text on to the program.
---@param text string
---@return boolean used
function Terminal:handle_paste(text) end

---Shows or hides the cursor focus and returns `self`.
---@param focused boolean
---@return Cursed.Terminal terminal
function Terminal:set_focused(focused) end

---Returns whether it has the keyboard focus.
---@return boolean focused
---@nodiscard
function Terminal:is_focused() end

---Writes bytes to the screen as if the program had printed them; returns `self`.
---@param data string
---@param length? integer Bytes to use. Default: all.
---@return Cursed.Terminal terminal
function Terminal:feed(data, length) end

---Resizes the screen and tells the program; drawing does this too. Returns `self`.
---@param width integer Columns.
---@param height integer Rows.
---@return Cursed.Terminal terminal
function Terminal:resize(width, height) end

---Returns the size of the screen that the program sees.
---@return integer width Screen columns.
---@return integer height Screen rows.
---@nodiscard
function Terminal:size() end

---Scrolls history by `delta` lines; positive goes to older lines.
---@param delta number
---@return boolean moved
function Terminal:scroll(delta) end

---Returns to the newest output.
---@return boolean moved
function Terminal:scroll_to_bottom() end

---Returns the underlying screen model.
---@return Cursed.VtScreen screen
---@nodiscard
function Terminal:screen() end

---@class (exact) Cursed.VtScreenOptions
---@field cols? integer Columns. Default `80`.
---@field rows? integer Rows. Default `24`.
---@field scrollback? integer Lines kept, at most `100000`. Default `1000`.
---@field max_string_bytes? integer Longest control string. Default `1048576`.

---Colors and focus for `screen:render`.
---@class (exact) Cursed.VtRenderOptions
---@field fg? integer Packed default foreground color.
---@field bg? integer Packed default background color.
---@field focused? boolean Draw the cursor. Default `false`.

---VT100 / ANSI screen model (`tui.VtScreen.new(options)`). Rows are 1-based.
---@class Cursed.VtScreen
---@field cols integer Columns (read only).
---@field rows integer Rows (read only).
---@field cursor_x integer Cursor column (1-based).
---@field cursor_y integer Cursor row (1-based).
---@field cursor_visible boolean The program shows the cursor.
---@field app_cursor boolean Application cursor key mode.
---@field bracketed_paste boolean Bracketed paste mode.
---@field alt_active boolean The alternate screen is shown.
local VtScreen = {}

---Processes program output and returns `self`.
---@param data string|ffi.cdata* A string or an `unsigned char[]` buffer.
---@param length? integer Bytes to read.
---@return Cursed.VtScreen screen
function VtScreen:feed(data, length) end

---Resets the screen state and contents.
function VtScreen:reset() end

---Changes the size. Allocates; lines are not reflowed.
---@param width integer Columns.
---@param height integer Rows.
function VtScreen:resize(width, height) end

---Drops the history.
function VtScreen:clear_scrollback() end

---Returns how many lines are kept above the screen.
---@return integer count History lines (`0` on the alternate screen).
---@nodiscard
function VtScreen:scrollback_count() end

---Returns how many lines it is scrolled up.
---@return integer offset Lines scrolled up from the newest.
---@nodiscard
function VtScreen:scroll_offset() end

---Scrolls history by `delta` lines; positive goes to older lines.
---@param delta number
---@return boolean moved
function VtScreen:scroll(delta) end

---Returns to the newest output.
---@return boolean moved
function VtScreen:scroll_to_bottom() end

---Draws into a cell buffer such as `frame.buffer`.
---@param buffer Cursed.CellBuffer
---@param rect Cursed.RectLike Target area (1-based).
---@param options? Cursed.VtRenderOptions Default: terminal colors, no cursor.
function VtScreen:render(buffer, rect, options) end

---Returns the text of a row without its colors.
---@param row integer Screen row (1-based).
---@return string text Row text without trailing spaces; `""` if out of range.
---@nodiscard
function VtScreen:line_text(row) end

---Returns how many bytes wait to be sent to the program.
---@return integer byte_count Pending bytes to send back to the program.
---@nodiscard
function VtScreen:reply_length() end

---Discards the pending reply bytes.
function VtScreen:clear_reply() end

---Returns whether a row changed since `clear_dirty`.
---@param row integer Screen row (1-based).
---@return boolean dirty The row changed since `clear_dirty`.
---@nodiscard
function VtScreen:is_dirty(row) end

---Marks all rows as unchanged.
function VtScreen:clear_dirty() end

---@alias Cursed.ReplMode "lua"|"custom"

---@class (exact) Cursed.ReplOptions: Cursed.BlockOptions
---@field prompt? string Default `"> "`.
---@field mode? Cursed.ReplMode Evaluate Lua, or call `eval`. Default `"lua"`.
---
---Required for, and only for, `"custom"`. A non-`nil` result is printed.
---@field eval? fun(line: string, repl: Cursed.Repl): any
---@field sandbox? boolean Restrict Lua globals. Default `true`.
---@field env? table<string, any> Extra globals.
---@field max_instructions? integer Lua instruction limit. Default `200000`.
---@field max_history? integer Input history entries. Default `200`.
---@field max_lines? integer Output lines kept. Default `1000`.
---@field max_output_bytes? integer Per evaluation. Default `16384`.
---@field show_scrollbar? boolean Default `true`.
---@field style? Cursed.Style Output style.
---@field prompt_style? Cursed.Style Prompt style.
---@field error_style? Cursed.Style Error lines. Default `"red"`.

---An interactive prompt. Created by `tui.repl`, drawn by `draw_ctx.draw`.
---@class Cursed.Repl: Cursed.WidgetBase
local Repl = {}

---Evaluates `line` as if it had been entered.
---@param line string
---@return boolean accepted `false` while another evaluation runs.
function Repl:submit(line) end

---Edits the input line: Enter runs it, Up / Down browse history, PageUp / Down
---scroll, and Ctrl+A, E, K, U, L, W work as in a shell.
---@param key Cursed.Key
---@param modifiers? Cursed.KeyMods
---@return boolean consumed
function Repl:handle_key(key, modifiers) end

---Scrolls with the mouse wheel. `tui.graphics.draw` calls this for you.
---@param delta_col number Ignored.
---@param delta_row number Positive scrolls up.
---@return boolean moved
function Repl:handle_wheel(delta_col, delta_row) end

---Handles clicks on the scrollbar only.
---@param col number Screen column (1-based).
---@param row number Screen row (1-based).
---@param button? Cursed.MouseButton
---@return boolean consumed
function Repl:handle_mouse(col, row, button) end

---@class Cursed.Repl
---Adds output lines and returns `self`.
---
---`text` is converted to a string; `"\n"` starts a new line. `style` applies to
---these lines only.
---
---@field append fun(self: Cursed.Repl, text: any, style?: Cursed.Style): Cursed.Repl

---Removes all output and returns `self`.
---@return Cursed.Repl repl
function Repl:clear() end

---Changes the prompt and returns `self`. `nil` means no prompt.
---@param prompt? string
---@return Cursed.Repl repl
function Repl:set_prompt(prompt) end

---Returns the lines entered so far, oldest first.
---@return string[] history A copy of the entered lines, oldest first.
---@nodiscard
function Repl:history() end

---Returns how many lines of output there are.
---@return integer count Output lines held.
---@nodiscard
function Repl:lines_count() end

---Returns the line that is being typed.
---@return string text The unsubmitted input.
---@nodiscard
function Repl:input() end

---Replaces the input line and returns `self`.
---@param text string
---@return Cursed.Repl repl
function Repl:set_input(text) end

---Puts pasted text at the cursor. Line breaks become spaces.
---@param text string
---@return boolean used
function Repl:handle_paste(text) end

---Gives or takes the keyboard focus. `tui.graphics.draw` does this for you.
---@param focused boolean Show the input cursor.
---@return Cursed.Repl repl
function Repl:set_focused(focused) end

---Returns whether it has the keyboard focus.
---@return boolean focused
---@nodiscard
function Repl:is_focused() end

---@alias Cursed.TerminalOpts Cursed.TerminalOptions
---@alias Cursed.VtScreenOpts Cursed.VtScreenOptions
---@alias Cursed.ReplOpts Cursed.ReplOptions
