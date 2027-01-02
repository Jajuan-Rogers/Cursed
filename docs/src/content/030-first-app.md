id: first-app
title: Your first app
group: Start
lead: We build a watchlist: a list of films that you can add to, check off and save. Five steps, each one a program that runs.
---
## 1. Something on the screen {#step-1}

Make a file called `watchlist.lua`:

::demo start-1

Run it with `luajit watchlist.lua`, and press [[Esc]] to leave. Three things are going on:

- `tui.draw` is called many times per second. Whatever it draws is on the screen; whatever it does not draw is not.
- `tui.print` writes text at a **column and a row**. The top left corner is `1, 1`.
- `tui.keypressed` is called for every key. `tui.run` starts it all, so it comes last.

> tip: [[Ctrl+C]] always ends an app, also one that has no key for it yet.

## 2. Color and layout {#step-2}

Nobody wants to count columns. `tui.rows` cuts the screen into strips and returns a rect for each: here one that takes all there is (`"*"`), and one that is a single row high.

::demo start-2

`tui.panel` draws a border with a title and returns the rect **inside** it. Use that for what goes in the panel, and it fits at every size of the terminal. Try it: make your window smaller while the app runs.

`tui.setColor` counts for everything that you draw after it, until the next call.

## 3. A list you can use {#step-3}

Widgets are ready-made parts. Create one **once**, at the top of the file, and draw it in every frame.

::demo start-3

That one line, `tui.graphics.draw(films, inside)`, draws the list and makes it work: arrow keys, mouse clicks and the wheel. Click the picture and try.

## 4. Typing {#step-4}

Now there are two widgets, and both want keys. The one with the **focus** gets them: the first one at the start, then whichever you click or reach with [[Tab]].

::demo start-4

`entry.activated` is a function that **you** define and the text box calls when Enter is pressed. All widgets have such callbacks: `changed` when something changed, `activated` when it was confirmed.

`tui.str.isBlank` is one of more than 130 [helper functions](#str) that come along, because Lua has so few.

## 5. Check off, remove, save {#step-5}

With `multi_select`, a list lets you mark rows with [[Space]]. We show a mark as a tick, and keep everything in a JSON file.

::demo start-5

What is new here:

- `tui.fs.dataDirectory` returns the right folder for the data of an app, and `tui.fs.write` creates it if needed.
- Functions that can fail return `nil` and a message, as in the rest of Lua. That is why `save` can show `err`.
- `tui.timer.after` calls a function later. The message goes away after two seconds.

That is a complete app in about 70 lines. You now know the parts that all others are made of.

## Where to go next

- [How it works](#how-it-works) explains frames and cells. Five minutes, and nothing will surprise you later.
- [Widgets](#widgets) shows all that you can put on the screen.
- [Cookbook](#cookbook) has larger apps to take apart.
