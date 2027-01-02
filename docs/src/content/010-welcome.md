id: welcome
title: Terminal apps that feel like LÖVE
nav: Welcome
group: Start
bare: yes
lead: What Cursed is, and where to start.
---
<div class="welcome"><h1 id="welcome/top">Terminal apps that feel like LÖVE</h1>
<p class="lead">Cursed is a Lua library for the terminal. You write <code>tui.update</code> and <code>tui.draw</code>, and it does the rest: shapes, colors, mouse, widgets, charts, images and video.</p>
<div class="go"><a href="#first-app">Build your first app</a><a href="#widgets">See the widgets</a><a href="#cookbook">Open the cookbook</a></div></div>

::hero hero

<h2>The whole idea in 15 lines</h2>

Save this as `hello.lua`, run `luajit hello.lua`, and you have an app. It takes over the screen, listens to the keyboard, and gives the terminal back the way it was.

::demo start-hello

## How this guide works

Every picture here was recorded from the library while it ran the code next to it, so what you see is what you get.

- **Recordings** play by themselves. The keys that were pressed light up below them, and you can pause or drag through time.
- **Examples with key buttons** are yours to use. Click one, then press the keys on your keyboard or click inside the picture.
- **Names in code** are links. Point at `tui.graphics.rectangle` to see what it takes, and click to read more.
- **Search** opens with [[/]]. It knows every function, option and lesson.

Try it: pick a planet.

::demo w-list

## Pick your path

<div class="paths">
<a href="#first-app"><b>I am new to this</b>Build a small app in five steps. You only need to know a little Lua.</a>
<a href="#love"><b>I know LÖVE</b>Most of it works as you expect. Read what differs, in one page.</a>
<a href="#cookbook"><b>I want to copy something</b>Twelve complete apps: a game, a file browser, a dashboard, a settings screen.</a>
<a href="#cheat-sheet"><b>I forgot a name</b>The cheat sheet has what you use every day on one page.</a>
</div>
