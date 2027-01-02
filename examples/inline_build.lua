-- Inline mode: a build that shows its progress below the prompt and prints above it.
--   luajit examples/inline_build.lua
local tui = require("cursed")

local FILES = { "main", "parser", "lexer", "renderer", "layout", "buffer", "session", "widgets",
  "chart", "image", "audio", "network", "config", "theme", "keys", "mouse" }
local JOBS = 3

local queue, jobs = {}, {}
local done, warnings, elapsed = 0, 0, 0

local function start_job(slot)
  jobs[slot] = queue[1] and { name = table.remove(queue, 1), progress = 0,
    speed = 0.5 + math.random() * 2 } or false
end

function tui.load()
  math.randomseed(os.time())
  for i = 1, #FILES do queue[i] = FILES[i] .. ".lua" end
  for slot = 1, JOBS do start_job(slot) end
end

function tui.update(dt)
  elapsed = elapsed + dt
  for slot = 1, JOBS do
    local job = jobs[slot]
    if job then
      job.progress = job.progress + dt * job.speed
      if job.progress >= 1 then
        done = done + 1
        tui.window.printAbove({ "green", "  compiled ", "white", job.name })
        if math.random() < 0.2 then
          warnings = warnings + 1
          tui.window.printAbove({ "yellow", "   warning ", "gray", job.name .. ": unused variable" })
        end
        start_job(slot)
      end
    end
  end
  if done == #FILES then tui.event.quit() end
end

local function draw_bar(x, y, width, part)
  tui.setColor("cyan")
  tui.rectangle("fill", x, y, width * part, 1)
  tui.setColor()
end

function tui.draw()
  -- The last frame stays on the screen, so it has the result and no bars.
  if done == #FILES then
    tui.setColor("green")
    tui.print(("Built %d files in %.1f s, %d warnings"):format(done, elapsed, warnings), 1, 1)
    return
  end
  local width = tui.getWidth()
  tui.setStyle("bold")
  tui.print(("%d of %d files, %d warnings, %.1f s"):format(done, #FILES, warnings, elapsed), 1, 1)
  tui.setStyle()
  draw_bar(1, 2, width, done / #FILES)
  for slot = 1, JOBS do
    local job = jobs[slot]
    if job then
      tui.setColor("gray")
      tui.print(job.name, 3, slot + 2)
      draw_bar(18, slot + 2, math.max(0, width - 18), math.min(1, job.progress))
    end
  end
end

tui.run({ inline = JOBS + 2, target_fps = 30 })
