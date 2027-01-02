id: install
title: Install and set up
nav: Install
group: Start
lead: You need LuaJIT and a copy of the library. Two more minutes give you hints and completion in your editor.
---
## Get LuaJIT

Cursed runs on Linux and macOS, with LuaJIT 2.1. The FFmpeg packages are only needed for image files and video.

```sh
# Debian, Ubuntu
sudo apt install luajit build-essential pkg-config \
  libavformat-dev libavcodec-dev libavutil-dev libswscale-dev

# Arch
sudo pacman -S luajit base-devel ffmpeg

# macOS
brew install luajit ffmpeg pkg-config
```

## Get Cursed

```sh
git clone https://github.com/Jajuan-Rogers/Cursed.git
cd Cursed
make shim                   # only for image files and video
luajit examples/pong.lua    # does it work?
```

If a game of Pong appears, you are ready. [[Esc]] ends it.

## Use it in your project

`require("cursed")` has to find the folder `cursed`. The simplest way is to have it next to your program:

```text
my-app/
  main.lua
  cursed/                 a copy of, or a link to, the folder "cursed"
  libmedia_shim.so        only for image files and video
```

```sh
cd my-app
luajit main.lua
```

To keep one copy for all projects, install it with LuaRocks or tell Lua where it is:

```sh
luarocks make                                   # in the folder of Cursed

export LUA_PATH="$HOME/Cursed/?.lua;$HOME/Cursed/?/init.lua;;"   # or this
```

## Teach your editor about it

Every function has a description and types for [lua-language-server](https://luals.github.io), which works in VS Code, Neovim, Zed, Helix and others. Put a file called `.luarc.json` in your project:

```json
{
  "runtime.version": "LuaJIT",
  "workspace.library": ["/home/me/Cursed"]
}
```

Now your editor completes names, shows the text that you also find in the reference of this guide, and warns about typos.

> tip: Create widgets at the top of the file, as in `local files = tui.list()`. Then the editor knows their type everywhere below.

## Which terminal?

Any modern terminal works. Some can do more, and Cursed uses what yours has without being told:

| | What you get |
| --- | --- |
| Every terminal | Text, colors, mouse, widgets, charts and images made of characters |
| kitty, Ghostty, WezTerm, foot | Exact [held keys](#input/held-keys), because they report when a key goes up |
| kitty, Ghostty, foot, WezTerm, Konsole, xterm | Images, video and charts in [real pixels](#pixels) |
