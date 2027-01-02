id: app-quit
title: Unsaved changes
group: Cookbook
thumb: app-quit
lead: Ask before the app ends, and take no for an answer.
---
::demo app-quit

Define `tui.quit`, and it is called before the app ends, also for [[Ctrl+C]]. Return `true` to stay.
