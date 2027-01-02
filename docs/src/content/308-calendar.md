id: calendar
title: Calendar
group: Widgets
thumb: w-calendar right right
lead: One month to pick a day from, with marks, limits and week numbers.
---
::demo w-calendar

Days are texts such as `"2027-01-31"`. They sort correctly, fit in a file, and [tui.date](#date) calculates with them.

[[Page Up]] and [[Page Down]] change the month, with [[Shift]] the year. The wheel and the arrows at the top show another month without selecting anything.

## Limits and marks

::demo w-calendar-range

## Other languages

```lua
local kalender = tui.calendar({
  month_names = { "Januar", "Februar", "März", "April", "Mai", "Juni", "Juli",
    "August", "September", "Oktober", "November", "Dezember" },
  day_names = { "Mo", "Di", "Mi", "Do", "Fr", "Sa", "So" },
})
```

## Options

::create calendar

::options Cursed.CalendarOptions

## Callbacks and methods

::class Cursed.Calendar calendar:
