-- Everything but the screen: requests, the queue of entries that wait to be sent, and the last known status.
-- Used by main.lua and background.lua, which never run at the same time. The server's side: documentation/tab5-api.md
local config = require("config")

local M = {
  changed = function() end,      -- something to redraw
  signed_out = function() end,
  notice = function(text) print(text) end,
  refused = function(id) end,    -- the server will never take this entry
  merged = function(id) end,     -- a sleep that turned out to be somebody else's
  on_idle = function() end,      -- the queue is empty, or cannot be sent now
  offline = false,
}

local BACKOFF = { 5, 15, 60, 300 }
local queue = store.get("queue", {})
local status = store.get("status")
local sending, fetching = false, false
local retries, next_try, unreachable = 0, 0, false
local waiting = 0                -- requests without an answer yet; the Tab5 allows four
local generation = 0             -- goes up with every entry the server accepted

function M.queue() return queue end
function M.signed_in() return secret.get("token") ~= nil end
function M.status() return status end
function M.device_name() return status and status.device and status.device.name or "This device" end

local function keep_queue() store.set("queue", queue) end

function M.erase()
  secret.set("token")
  queue, status = {}, nil
  sending, fetching, retries, next_try = false, false, 0, 0
  for _, k in ipairs{ "queue", "status", "status_at", "baby", "nursing", "bottle", "location" } do store.set(k, nil) end
  M.tile()
end

local function temporary(r) return r.status == 0 or r.status == 408 or r.status == 429 or r.status >= 500 end

function M.request(method, path, body, done)
  local token = secret.get("token")
  local headers = {}
  if waiting >= 4 then return time.after(1, function() done({ ok = false, status = 0 }) end) end
  waiting = waiting + 1
  if token then headers.Authorization = "Bearer " .. token end
  http.request{ url = config.base .. path, method = method, headers = headers, body = body, on_done = function(r)
    waiting = waiting - 1
    if token ~= secret.get("token") then return end        -- erased or replaced meanwhile
    M.offline = temporary(r)
    if unreachable and r.status ~= 0 then unreachable, retries, next_try = false, 0, 0 end   -- it is back: do not wait any longer
    if token and r.status == 401 then
      M.erase()
      M.signed_out()
      return
    end
    done(r)
  end }
end

function M.cut(s, n)             -- at most n letters, never half of one
  local e = utf8.len(s) and utf8.offset(s, n + 1)
  return e and e <= #s and s:sub(1, e - 1) .. "…" or s
end

-- Time ---------------------------------------------------------------------------------------------------------

function M.offset(t)             -- minutes from UTC in the household's zone at that moment
  if status and status.utcOffsetMinutes then
    local n = status.nextOffsetChange
    local at = n and time.parse(n.at)
    return at and t >= at and n.utcOffsetMinutes or status.utcOffsetMinutes
  end
  return time.zone() or 0
end

function M.day(t, offset) return (t + (offset or M.offset(t)) * 60) // 86400 end
function M.clock(t, offset) return time.format("%H:%M", t, offset or M.offset(t)) end

function M.ago(at, now)
  local m = math.max(0, now - at) // 60
  if m < 1 then return "Just now" end
  if m < 60 then return m .. " min ago" end
  if m < 48 * 60 then return string.format("%d h %02d ago", m // 60, m % 60) end
  return m // 1440 .. " days ago"
end

-- What the screen shows: the last status with the waiting entries on top ----------------------------------------

local function newer(last, at) return not last or (time.parse(last.at) or 0) <= time.parse(at) end

-- Minutes of this sleep, today, that the last status did not have yet: the server counts a running sleep as well.
local function more_sleep(s, till, now)
  local midnight = M.day(now) * 86400 - M.offset(now) * 60
  return math.max(0, till - math.max(time.parse(s.startedAt), store.get("status_at", 0), midnight)) // 60
end

local function put(b, e, now)
  local today = M.day(time.parse(e.at)) == M.day(now)
  local t = b.today
  if e.kind == "start" then
    if not b.activeSleep then b.activeSleep = { id = e.id, startedAt = e.at, loggedBy = M.device_name() } end
  elseif e.kind == "end" then
    local s = b.activeSleep
    if s and s.id == e.sleep then
      t.sleepMinutes = (t.sleepMinutes or 0) + more_sleep(s, time.parse(e.at), now)
      b.activeSleep = nil
    end
  elseif e.kind == "feed" then
    local f = e.body
    if newer(b.lastFeed, e.at) then
      b.lastFeed = { id = e.id, at = e.at, source = f.source, feedingMethod = f.feedingMethod, amountMl = f.amountMl, loggedBy = M.device_name() }
    end
    if today then t.feedCount = (t.feedCount or 0) + 1; t.milkMl = (t.milkMl or 0) + (f.amountMl or 0) end
  elseif e.kind == "diaper" then
    if newer(b.lastDiaper, e.at) then
      b.lastDiaper = { id = e.id, at = e.at, type = e.body.type, hasRash = e.body.hasRash, loggedBy = M.device_name() }
    end
    if today then t.diaperCount = (t.diaperCount or 0) + 1 end
  end
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local c = {}
  for k, x in pairs(v) do c[k] = copy(x) end
  return c
end

local function find(id)
  for _, b in ipairs(status and status.babies or {}) do if b.id == id then return b end end
end

function M.baby()                -- the chosen one, as it is now, or nil
  local babies = status and status.babies or {}
  local b = copy(find(store.get("baby")) or babies[1])
  if not b then return nil end
  local now = time.now()
  b.today = b.today or {}
  if now then
    if M.day(store.get("status_at", now)) ~= M.day(now) then b.today = {} end
    for _, e in ipairs(queue) do if e.baby == b.id then put(b, e, now) end end
    if b.activeSleep then b.today.sleepMinutes = (b.today.sleepMinutes or 0) + more_sleep(b.activeSleep, now, now) end
  end
  return b
end

function M.whose(id)     -- " for Ava", or nothing when there is only one baby
  local b = status and #status.babies > 1 and find(id)
  return b and  " for " .. M.cut(b.name, 20) or ""
end

-- Nursing sessions that are not saved yet, one for each baby
function M.nursing(id)
  local all = store.get("nursing", {})
  if all.baby then all = { [all.baby] = all } end            -- up to version 3 there was only one
  return all[id], all
end
function M.keep_nursing(id, n)
  local _, all = M.nursing(id)
  all[id] = n
  store.set("nursing", next(all) and all or nil)
end

function M.tile()
  if not M.signed_in() then return app.tile("Not connected") end
  local b = M.baby()
  if not b then return app.tile("") end
  local who = #status.babies > 1 and M.cut(b.name, 14) .. ": " or ""
  if b.activeSleep then app.tile(who .. (who == "" and "Asleep" or "asleep"), time.parse(b.activeSleep.startedAt))
  elseif b.lastFeed then app.tile(who .. (who == "" and "Last feed" or "last feed"), time.parse(b.lastFeed.at))
  else app.tile(who .. (who == "" and "Awake" or "awake")) end
end

local function update() M.tile(); M.changed() end

function M.fetch()
  if fetching or not M.signed_in() then return end
  fetching = true
  local g = generation
  M.request("GET", "/device/status", nil, function(r)
    fetching = false
    if r.ok and type(r.json) == "table" and type(r.json.babies) == "table" then
      if g ~= generation then return M.fetch() end          -- asked before the last entry was saved
      status = r.json
      status.babies = #status.babies > 0 and status.babies or {}
      store.set("status", status)
      store.set("status_at", time.now())
    end
    update()
  end)
end

-- Sending --------------------------------------------------------------------------------------------------------

local function send_path(e)
  if e.kind == "undo" then return "DELETE", "/device/entries/" .. e.type .. "/" .. e.id end
  local p = "/device/babies/" .. e.baby
  if e.kind == "start" then return "POST", p .. "/sleep/start" end
  if e.kind == "end" then return "POST", p .. "/sleep/" .. e.sleep .. "/end" end
  return "POST", p .. (e.kind == "feed" and "/feedings" or "/diapers")
end

local NAMES = { start = "The start of the sleep", ["end"] = "The end of the sleep", feed = "The feed", diaper = "The diaper change", undo = "Undo" }

local function drop(e)
  for i, x in ipairs(queue) do if x == e then table.remove(queue, i) break end end
end

local function accepted(e, answer)
  local b = e.baby and find(e.baby)
  local s = e.kind == "start" and type(answer) == "table" and answer.sleep
  if s then
    if s.id ~= e.id then
      for _, x in ipairs(queue) do if x.kind == "end" and x.sleep == e.id then x.sleep = s.id end end
    end
    if answer.merged then M.merged(e.id) end
    if s.endedAt then b = nil else e.id, e.at = s.id, s.startedAt end
  end
  if b and e.kind ~= "undo" then
    b.today = b.today or {}
    put(b, e, time.now())
    store.set("status", status)
  end
end

function M.pump()
  if sending or not M.signed_in() then return end
  local e, now = queue[1], time.now()
  if not e then return M.on_idle() end
  if not now or now < next_try then return end
  sending = true
  if not e.tried then e.tried = true; keep_queue() end
  local method, path = send_path(e)
  M.request(method, path, e.body, function(r)
    sending = false
    if temporary(r) then
      retries = math.min(retries + 1, #BACKOFF)
      next_try = time.now() + BACKOFF[retries]
      unreachable = r.status == 0
      M.changed()
      return M.on_idle()
    end
    retries, next_try, generation = 0, 0, generation + 1
    drop(e)
    if r.ok then accepted(e, r.json)
    else
      if e.kind == "start" then                               -- its end makes no sense either
        for i = #queue, 1, -1 do if queue[i].kind == "end" and queue[i].sleep == e.id then table.remove(queue, i) end end
      end
      M.refused(e.id)
      M.notice(e.kind == "undo" and "It is too late to undo that here. Use the phone app" or NAMES[e.kind] .. M.whose(e.baby) .. " was not accepted by BabyDaily")
    end
    keep_queue()
    update()
    if #queue > 0 then M.pump() else M.fetch(); M.on_idle() end
  end)
end

function M.add(kind, baby, at, body, sleep)
  local e = { kind = kind, baby = baby, at = time.iso(at), id = app.uuid(), body = body, sleep = sleep }
  if kind ~= "end" then body.id = e.id end
  queue[#queue + 1] = e
  keep_queue()
  update()
  M.pump()
  return e
end

function M.undo(e)
  for i, x in ipairs(queue) do
    if x.id == e.id and x.kind == e.kind then
      table.remove(queue, i)
      if not e.tried then keep_queue(); return update() end   -- the server never heard of it
      break
    end
  end
  queue[#queue + 1] = { kind = "undo", id = e.id, type = e.kind == "start" and "sleep" or e.kind == "feed" and "feeding" or "diaper" }
  keep_queue()
  -- Until the server's answer the old numbers would come back, so take it off the last status as well.
  local b = find(e.baby)
  if b then
    if b.activeSleep and b.activeSleep.id == e.id then b.activeSleep = nil end
    if b.lastFeed and b.lastFeed.id == e.id then b.lastFeed = nil end
    if b.lastDiaper and b.lastDiaper.id == e.id then b.lastDiaper = nil end
    store.set("status", status)
  end
  update()
  M.pump()
end

return M
