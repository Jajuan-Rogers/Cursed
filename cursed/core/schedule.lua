-- The functions that tui.timer.after and tui.timer.every call later. Session runs them
-- before each update.
local Schedule = { count = 0, next_due = math.huge }

-- In the order in which they were added.
local entries = {}

local function update(self)
  local due = math.huge
  for i = 1, self.count do
    local entry = entries[i]
    -- Those from before tui.run start to count with the first frame.
    local at = entry.due or -math.huge
    if at < due then due = at end
  end
  self.next_due = due
end

-- `now` is nil while no app is running.
function Schedule:add(now, seconds, fn, interval, times)
  local entry = { due = now and now + seconds, delay = seconds, fn = fn, interval = interval,
    times = times, active = true }
  self.count = self.count + 1
  entries[self.count] = entry
  update(self)
  return entry
end

function Schedule:cancel(entry)
  if not entry.active then return false end
  entry.active = false
  return true
end

-- Calls what is due. Returns whether anything was.
function Schedule:run(now)
  if self.count == 0 or now < self.next_due then return false end
  local called = false
  -- Those that are added meanwhile have to wait, even with a delay of 0.
  for i = 1, self.count do
    local entry = entries[i]
    if entry.due == nil then entry.due = now + entry.delay end
    if entry.active and entry.due <= now then
      called = true
      local interval = entry.interval
      if interval and entry.times ~= 1 then
        if entry.times then entry.times = entry.times - 1 end
        -- Keeps the beat, but does not catch up on what was missed.
        entry.due = entry.due + interval
        if entry.due <= now then entry.due = now + interval end
      else
        entry.active = false
      end
      entry.fn()
    end
  end
  local kept = 0
  for i = 1, self.count do
    local entry = entries[i]
    if entry.active then
      kept = kept + 1
      entries[kept] = entry
    end
  end
  for i = self.count, kept + 1, -1 do entries[i] = nil end
  self.count = kept
  update(self)
  return called
end

function Schedule:clear()
  for i = self.count, 1, -1 do entries[i] = nil end
  self.count, self.next_due = 0, math.huge
end

return Schedule
