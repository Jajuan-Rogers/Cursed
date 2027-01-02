--@ size: 66x12
--@ mode: shell
--@ play: 0.5
--@ command: luajit report.lua
local tui = require("cursed")
local console = tui.console

console:rule("Test results", "cyan")
console:print("[bold green]passed[/]  layout")
console:print("[bold red]failed[/]  sixel: [italic]2 pixels differ[/]")
console:print()
console:print("[no markup] with a style", "gold")
console:print("white on blue", "white", "blue", "bold")
console:rule()
