id: app-files
title: File browser
group: Cookbook
thumb: app-files down down
lead: Folders on the left, a preview on the right.
---
::demo app-files

- `tui.fs.list` returns folders and files as two lists.
- `list.changed` keeps the preview up to date, and `list.activated` opens a folder.
- It reads files when the selection changes, and not in every frame.

**Try this:** show the size with `tui.fs.info` and `tui.str.bytes`.
