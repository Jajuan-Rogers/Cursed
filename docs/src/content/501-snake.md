id: app-snake
title: Snake
group: Cookbook
thumb: app-snake
lead: A game with a fixed step, a grid, and a way to lose.
---
::demo app-snake

- The snake moves ten times per second with `tui.timer.every`, no matter how many frames there are.
- A tile is two columns wide and one row high, which makes it a square.
- `tui.math.wrap` lets the snake leave on one side and come back on the other.

**Try this:** make it faster with every piece of food, or let the walls kill.
