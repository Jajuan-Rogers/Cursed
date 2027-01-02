id: app-dashboard
title: Dashboard
group: Cookbook
thumb: app-dashboard
lead: Charts, a table, a gauge and a log, in a layout that fits every window.
---
::demo app-dashboard

- The layout is two calls: rows, then columns.
- One function, `sample`, collects all numbers. A timer calls it, and drawing only shows what is there.
- `panel` is four lines, and makes all boxes look alike.

**Try this:** read real numbers from `/proc/loadavg` with `tui.fs.read`.
