id: app-wizard
title: Setup wizard
group: Cookbook
thumb: app-wizard
lead: One question at a time.
---
::demo app-wizard

- Each step has a title and a widget. Only the widget of the current step is drawn, so it has the focus.
- The last step replaces `handle_key` of the checkbox. This works for every widget when you want a key for yourself first.
