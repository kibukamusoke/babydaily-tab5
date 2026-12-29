local core = require("core")

local LABEL = {
  BREAST_MILK = "Breast milk", FORMULA = "Formula", MIXED = "Mixed", SOLIDS = "Solids", OTHER = "Other",
  BOTTLE = "Bottle", NURSING = "Nursing", BOTTLE_AND_NURSING = "Nursing and bottle",
  WET = "Wet", DIRTY = "Dirty", DRY = "Dry",
  CRIB = "Crib", BASSINET = "Bassinet", CONTACT = "Contact", STROLLER = "Stroller", CAR = "Car",
  GOOD = "Good", RESTLESS = "Restless", FUSSY = "Fussy",
  NONE = "None", TASTED = "Tasted", A_LITTLE = "A little", SOME = "Some", MOST_ALL = "Most or all",
  SMOOTH = "Smooth", MASHED = "Mashed", LUMPY = "Lumpy", FINGER_FOOD = "Finger food",
  ACCEPTED = "Liked it", UNSURE = "Unsure", REFUSED = "Refused",
}
local function label(v) return LABEL[v] or "Other" end

local screen = ui.screen
local tick = function() end      -- once a second, set by the open page
local home, pairing              -- pages

local function options(name) local s = core.status(); return s and s.options and s.options[name] or {} end
local function imperial() local s = core.status(); return s and s.options and s.options.unitSystem == "imperial" end
local function amount(ml)
  if imperial() then return string.format("%.1f oz", ml / 29.5735) end
  return math.floor(ml + 0.5) .. " ml"
end
local function minutes(m) return m >= 60 and string.format("%d h %02d", m // 60, m % 60) or m .. " min" end
local function count(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end
local function length(s) return string.format("%d:%02d:%02d", s // 3600, s // 60 % 60, s % 60) end

local shown = 0                  -- goes up with every page, so that a late answer finds out it is too late

local function page(draw)
  shown = shown + 1
  screen:clear()
  tick = draw or function() end
  core.changed = tick
end

local function clock_ready()
  if time.now() then return true end
  ui.toast("Waiting for the time. Connect the Tab5 to Wi-Fi")
end

-- What was just logged, with Undo for 10 seconds
local last
local function logged(text, entry, can_undo) last = { text = text .. core.whose(entry.baby), entry = entry, can_undo = can_undo, at = time.now() } end
core.merged = function(id) if last and last.entry.id == id then last.can_undo = false; last.text = "Already logged on another device" end end
core.refused = function(id) if last and last.entry.id == id then last = nil end end
core.notice = function(text) ui.toast(text) end

-- Choices as a row of buttons. Returns a function that gives the choice.
local function choices(parent, title, values, chosen, optional, on_change)
  parent:label{ text = title, color = "dim", size = "small" }
  local row, buttons = parent:row{ gap = 10 }, {}
  local function show()
    for v, b in pairs(buttons) do b:set{ color = v == chosen and "a" or "track" } end
  end
  for _, v in ipairs(values) do
    if LABEL[v] then
      buttons[v] = row:button{ text = label(v), grow = 1, height = 68, on_tap = function()
        chosen = (optional and chosen == v) and nil or v
        show()
        if on_change then on_change(chosen) end
      end }
    end
  end
  show()
  return function() return chosen end
end

-- A number between two buttons. show(value) gives its text.
local function stepper(parent, title, value, step, low, high, show)
  local col = parent:column{ grow = 1, gap = 8 }
  col:label{ text = title, color = "dim", size = "small" }
  local row = col:row{ gap = 10 }
  local text
  local function set(v) value = math.max(low, math.min(high, v)); text:set{ text = show(value) } end
  row:button{ icon = "minus", width = 100, height = 76, on_tap = function() set(value - step) end }
  text = row:label{ size = "big", align = "center", grow = 1 }
  row:button{ icon = "plus", width = 100, height = 76, on_tap = function() set(value + step) end }
  set(value)
  return function() return value end, set
end

local function when(parent)
  return stepper(parent, "When", 0, 5, 0, 720, function(m)
    if m == 0 then return "Now" end
    local now = time.now()
    return minutes(m) .. " ago" .. (now and ", " .. core.clock(now - m * 60) or "")
  end)
end

local function heading(text, back)
  local row = screen:row{ gap = 20, height = 64 }
  row:button{ icon = "left", width = 90, height = 64, on_tap = back or function() home() end }
  row:label{ text = text, size = "big", grow = 1 }
  return row
end

-- Feeds ----------------------------------------------------------------------------------------------------------

local function save_feed(baby, at, body, text)
  body.startedAt = time.iso(at)
  logged(text, core.add("feed", baby.id, at, body), true)
  home()
end

local function bottle(baby)
  page()
  heading("Bottle for " .. baby.name)
  local before = store.get("bottle", {})
  local sources = {}
  for _, v in ipairs(options("feedingSources")) do if v ~= "SOLIDS" then sources[#sources + 1] = v end end
  local card = screen:card{ grow = 1 }
  local source = choices(card, "What", sources, before.source or sources[1])
  local row = card:row{ gap = 40 }
  local step = imperial() and 29.5735 / 2 or 10
  local ml, set = stepper(row, "Amount", before.ml or step * 9, step, 0, 2000, amount)
  local ago = when(row)
  local quick = card:row{ gap = 10 }
  for _, n in ipairs(imperial() and { 2, 3, 4, 5, 6, 8 } or { 60, 90, 120, 150, 180, 240 }) do
    local v = imperial() and n * 29.5735 or n
    quick:button{ text = imperial() and n .. " oz" or n .. " ml", grow = 1, height = 68, on_tap = function() set(v) end }
  end
  screen:button{ text = "Save", color = "a", width = "fill", height = 96, size = "big", on_tap = function()
    if not clock_ready() then return end
    if not source() then return ui.toast("Choose what was in the bottle") end
    if ml() == 0 then return ui.toast("Set the amount") end
    store.set("bottle", { source = source(), ml = ml() })
    local v = math.floor(ml() + 0.5)
    save_feed(baby, time.now() - ago() * 60, { source = source(), feedingMethod = "BOTTLE", amountMl = v }, "Bottle, " .. amount(v))
  end }
end

local function nursing(baby)
  local n = core.nursing(baby.id) or { left = 0, right = 0 }
  local function seconds(side) return n[side] + (n.running == side and time.now() - n.since or 0) end
  local shown = {}
  local function draw()
    if not time.now() then return end
    for side, w in pairs(shown) do
      local on = n.running == side
      w.time:set{ text = length(seconds(side)):gsub("^0:", "") }
      w.button:set{ text = on and "Pause" or n[side] > 0 and "Continue" or "Start", color = on and "bad" or "a" }
    end
  end
  local function keep() core.keep_nursing(baby.id, n) draw() end
  local function pause()
    if n.running then n[n.running] = seconds(n.running); n.running, n.since = nil, nil end
  end
  page(draw)
  heading("Nursing " .. baby.name)
  local row = screen:row{ grow = 1 }
  for _, side in ipairs{ "left", "right" } do
    local card = row:card{ grow = 1, height = "fill", place = "between", align = "center" }
    card:label{ text = side == "left" and "Left" or "Right", size = "big", color = "dim" }
    local w = { time = card:label{ size = "huge" } }
    w.button = card:button{ width = "fill", height = 110, size = "big", on_tap = function()
      if not clock_ready() then return end
      local was = n.running
      pause()
      if was ~= side then
        n.running, n.since = side, time.now()
        n.started = n.started or n.since
      end
      keep()
    end }
    local fix = card:row{ gap = 10 }
    fix:button{ text = "- 1 min", grow = 1, height = 68, on_tap = function()
      local r = n.running == side
      if r then pause() end
      n[side] = math.max(0, n[side] - 60)
      if r then n.running, n.since = side, time.now() end
      keep()
    end }
    fix:button{ text = "+ 1 min", grow = 1, height = 68, on_tap = function()
      if not clock_ready() then return end
      n.started = n.started or time.now() - 60
      n[side] = n[side] + 60
      keep()
    end }
    shown[side] = w
  end
  local bottom = screen:row()
  bottom:button{ text = "Discard", width = 240, height = 96, on_tap = function()
    if n.left + n.right == 0 and not n.running then core.keep_nursing(baby.id, nil) return home() end
    ui.confirm("Discard this nursing session?", "Discard", function() core.keep_nursing(baby.id, nil) home() end)
  end }
  bottom:button{ text = "Save", color = "a", grow = 1, height = 96, size = "big", on_tap = function()
    if not clock_ready() then return end
    pause()
    local function whole(s) return s > 0 and math.max(1, math.min(120, (s + 30) // 60)) or nil end
    local l, r = whole(n.left), whole(n.right)
    if not l and not r then keep() return ui.toast("Start a side first") end
    core.keep_nursing(baby.id, nil)
    save_feed(baby, n.started, { source = "BREAST_MILK", feedingMethod = "NURSING", leftBreastMinutes = l, rightBreastMinutes = r },
      "Nursing, " .. minutes((l or 0) + (r or 0)))
  end }
  draw()
end

local function solids(baby)
  page()
  heading("Solids for " .. baby.name)
  local foods = options("recentFoods")
  local list = screen:list{ gap = 12 }
  list:label{ text = "Which foods", color = "dim", size = "small" }
  local picked = {}
  local shown_foods = math.min(#foods, 18)
  for i = 1, shown_foods, 3 do              -- names can be long: they wrap, and the row gets as high as it has to be
    local longest = 0
    for k = i, math.min(i + 2, shown_foods) do longest = math.max(longest, utf8.len(foods[k]) or #foods[k]) end
    local row = list:row{ gap = 10, height = 40 + 36 * math.max(1, math.ceil(longest / 21)) }
    for k = i, i + 2 do
      local name = foods[k]
      if k > shown_foods then row:column{ grow = 1 }
      else
        local b
        b = row:card{ grow = 1, height = "fill", pad = 14, place = "center", color = "track", on_tap = function()
          picked[name] = not picked[name] or nil
          b:set{ color = picked[name] and "a" or "track" }
        end }
        b:label{ text = name, width = "fill", align = "center" }
      end
    end
  end
  local intake = choices(list, "How much was eaten", { "NONE", "TASTED", "A_LITTLE", "SOME", "MOST_ALL" }, "SOME")
  local texture = choices(list, "Texture, if you like", { "SMOOTH", "MASHED", "LUMPY", "FINGER_FOOD" }, nil, true)
  local liked = choices(list, "How it went, if you like", { "ACCEPTED", "UNSURE", "REFUSED" }, nil, true)
  local ago = when(list:row())
  screen:button{ text = "Save", color = "a", width = "fill", height = 96, size = "big", on_tap = function()
    if not clock_ready() then return end
    local items = {}
    for _, name in ipairs(foods) do
      if picked[name] and #items < 20 then items[#items + 1] = { name = name, intake = intake(), texture = texture(), acceptance = liked() } end
    end
    if #items == 0 then return ui.toast("Choose a food") end
    save_feed(baby, time.now() - ago() * 60, { source = "SOLIDS", solidFoods = items }, #items == 1 and core.cut(items[1].name, 50) or #items .. " foods")
  end }
end

-- History ----------------------------------------------------------------------------------------------------------

local function describe(e)
  if e.type == "sleep" then
    local s = e.sleep or {}
    local a, b = time.parse(e.at), s.endedAt and time.parse(s.endedAt)
    local t = b and minutes(math.max(0, b - a) // 60) or "Still asleep"
    if s.location then t = t .. ", " .. label(s.location):lower() end
    if s.quality then t = t .. ", " .. label(s.quality):lower() end
    return "Sleep", t
  elseif e.type == "diaper" then
    local d = e.diaper or {}
    return "Diaper", label(d.type) .. (d.hasRash and ", rash" or "")
  elseif e.type == "feeding" then
    local f, t = e.feeding or {}, {}
    if f.source == "SOLIDS" then
      for _, x in ipairs(f.foods or {}) do t[#t + 1] = type(x) == "table" and x.name or tostring(x) end
      return "Solids", table.concat(t, ", ")
    end
    if f.amountMl then t[1] = label(f.source) .. " " .. amount(f.amountMl) end
    if f.leftBreastMinutes then t[#t + 1] = "left " .. f.leftBreastMinutes .. " min" end
    if f.rightBreastMinutes then t[#t + 1] = "right " .. f.rightBreastMinutes .. " min" end
    return label(f.feedingMethod), #t > 0 and table.concat(t, ", ") or label(f.source)
  end
  return "Other", ""
end

local function history(baby, cursors)
  cursors = cursors or {}
  page()
  local top = heading("History of " .. baby.name)
  local list = screen:list{ gap = 6 }
  local note = list:label{ text = "Loading", color = "dim" }
  local cursor = cursors[#cursors]
  local mine = shown
  local function go(c) history(baby, c) end
  if #cursors > 0 then
    top:button{ text = "Newer", width = 160, height = 64, on_tap = function() table.remove(cursors) go(cursors) end }
  end
  core.request("GET", "/device/babies/" .. baby.id .. "/history?limit=30" .. (cursor and "&cursor=" .. cursor:gsub("[^%w%-_%.~]", function(c)
    return string.format("%%%02X", c:byte()) end) or ""), nil, function(r)
    if shown ~= mine then return end
    local items = r.ok and type(r.json) == "table" and r.json.items
    if not items then return note:set{ text = "No connection. Go back and try again." } end
    if #items == 0 then return note:set{ text = "Nothing logged yet." } end
    note:remove()
    local day
    for _, e in ipairs(items) do
      local at = time.parse(e.at)
      if at then
        local off = e.utcOffsetMinutes or core.offset(at)
        if core.day(at, off) ~= day then
          day = core.day(at, off)
          local now = time.now()
          local d = now and core.day(now) - day
          list:label{ text = d == 0 and "Today" or d == 1 and "Yesterday" or time.format("%A %d %B", at, off), size = "big", color = "dim" }
        end
        local row = list:row{ gap = 20, pad = 12 }
        local kind, text = describe(e)
        row:label{ text = core.clock(at, off), width = 90, color = "dim" }
        row:label{ text = kind, width = 200 }
        row:label{ text = core.cut(text, 200), grow = 1, color = "dim" }
        if e.loggedBy then row:label{ text = core.cut(e.loggedBy, 40), size = "small", color = "dim", width = 220, align = "end" } end
      end
    end
    if r.json.nextCursor then
      list:button{ text = "Older", width = "fill", height = 72, on_tap = function() cursors[#cursors + 1] = r.json.nextCursor go(cursors) end }
    end
  end)
end

-- Set-up -------------------------------------------------------------------------------------------------------------

local function setup()
  page()
  heading("Set-up")
  local card = screen:card{ grow = 1 }
  card:label{ text = "This device is called " .. core.device_name(), size = "big" }
  card:label{ text = "Entries made here are logged under that name. Change it in the BabyDaily phone app.", color = "dim", width = "fill" }
  card:label{ text = "Erasing removes the connection and everything this app stored here. Entries that were not sent yet are lost. "
    .. "To free the seat as well, remove the device in the phone app.", color = "dim", width = "fill" }
  card:button{ text = "Erase and disconnect", color = "bad", width = 420, on_tap = function()
    local n = #core.queue()
    ui.confirm(n > 0 and n .. " not sent yet will be lost. Erase everything?" or "Erase everything from this Tab5?", "Erase", function()
      core.erase()
      pairing()
    end)
  end }
end

local function babies()          -- to choose one when they do not fit on the home screen
  page()
  heading("Which baby")
  local all = core.status() and core.status().babies or {}
  local now = core.baby()
  local list = screen:list{ gap = 12 }
  for i = 1, #all, 3 do
    local row = list:row{ gap = 12 }
    for k = i, i + 2 do
      local x = all[k]
      if x then
        row:button{ text = core.cut(x.name, 20), grow = 1, height = 110, color = now and x.id == now.id and "a" or "track", on_tap = function()
          store.set("baby", x.id)
          core.tile()
          home()
        end }
      else row:column{ grow = 1 } end
    end
  end
end

-- Home ---------------------------------------------------------------------------------------------------------------

local function next_of(values, now)       -- nil, first, second, ..., nil
  if not now then return values[1] end
  for i, v in ipairs(values) do if v == now then return values[i + 1] end end
end

home = function()
  local w, rash, quality = {}, false, nil
  local shown_baby

  local function draw()
    local s, b, now = core.status(), core.baby(), time.now()
    if (b and b.id) ~= shown_baby or (s and #s.babies or 0) ~= w.count then return home() end
    local waiting = #core.queue()
    w.state:set{ text = waiting > 0 and waiting .. " waiting to send" or core.offline and "No connection" or "", color = waiting > 0 and "b" or "dim" }
    if not b or not now then return end

    local a = b.activeSleep
    w.sleep:set{ text = a and "Asleep" or "Awake" }
    w.timer:set{ text = a and length(math.max(0, now - time.parse(a.startedAt))) or "", hidden = not a }
    w.since:set{ text = a and "since " .. core.clock(time.parse(a.startedAt)) .. (a.loggedBy and ", " .. a.loggedBy or "") or "" }
    w.toggle:set{ text = a and "End sleep" or "Start sleep", color = a and "bad" or "a" }
    local place = store.get("location")
    w.extra:set{ text = a and "How was it: " .. (quality and label(quality) or "not set") or "Where: " .. (place and label(place) or "not set") }

    local f, d, t = b.lastFeed, b.lastDiaper, b.today
    w.feed:set{ text = f and core.ago(time.parse(f.at), now) or "Nothing yet" }
    w.feed_more:set{ text = f and (f.source == "SOLIDS" and "Solids" or f.feedingMethod == "NURSING" and "Nursing" or label(f.source))
      .. (f.amountMl and " " .. amount(f.amountMl) or "") or "" }
    local n = core.nursing(b.id)
    w.nursing:set{ text = n and "Nursing..." or "Nursing", color = n and "b" or "track" }
    w.solids:set{ hidden = #options("recentFoods") == 0 }   -- new foods are added on the phone
    w.diaper:set{ text = d and core.ago(time.parse(d.at), now) or "Nothing yet" }
    w.diaper_more:set{ text = d and label(d.type) .. (d.hasRash and ", rash" or "") or "" }
    w.rash:set{ color = rash and "b" or "track" }

    local undo = last and now - last.at < 10 and last
    if not undo then last = nil end
    w.line:set{ text = undo and undo.text or string.format("Today: %s, %s milk, %s sleep, %s", count(t.feedCount or 0, "feed"),
      amount(t.milkMl or 0), minutes(t.sleepMinutes or 0), count(t.diaperCount or 0, "diaper")), color = undo and "text" or "dim" }
    w.undo:set{ hidden = not (undo and undo.can_undo) }
  end

  shown = shown + 1
  screen:clear()
  local s, b = core.status(), core.baby()
  shown_baby, w.count = b and b.id, s and #s.babies or 0

  local top = screen:row{ gap = 12, height = 64 }
  if w.count > 4 then
    top:button{ text = core.cut(b.name, 20), width = 400, height = 64, color = "a", on_tap = babies }
    top:button{ text = "All babies", width = 190, height = 64, on_tap = babies }
  elseif w.count > 1 then
    for _, x in ipairs(s.babies) do
      top:button{ text = core.cut(x.name, 10), width = 180, height = 64, color = x.id == b.id and "a" or "track", on_tap = function()
        store.set("baby", x.id)
        core.tile()
        home()
      end }
    end
  elseif b then top:label{ text = b.name, size = "big" } end
  w.state = top:label{ grow = 1, align = "end", size = "small" }
  if b then top:button{ text = "History", width = 170, height = 64, on_tap = function() history(core.baby()) end } end
  top:button{ icon = "settings", width = 90, height = 64, on_tap = setup }

  tick, core.changed = draw, draw
  if not b then
    local c = screen:card{ grow = 1, place = "center", align = "center" }
    c:label{ text = s and "No baby yet" or "Loading", size = "big" }
    if s then c:label{ text = "Add your baby in the BabyDaily phone app.", color = "dim" } end
    return draw()
  end

  local main = screen:row{ grow = 1 }
  local left = main:card{ grow = 3, height = "fill", gap = 8 }
  w.sleep = left:label{ size = "big", color = "dim" }
  w.timer = left:label{ size = "huge" }
  w.since = left:label{ size = "small", color = "dim" }
  left:column{ grow = 1 }
  w.extra = left:button{ width = "fill", height = 68, on_tap = function()
    if core.baby().activeSleep then quality = next_of({ "GOOD", "RESTLESS", "FUSSY" }, quality)
    else store.set("location", next_of(options("sleepLocations"), store.get("location"))) end
    draw()
  end }
  w.toggle = left:button{ width = "fill", height = 130, size = "big", on_tap = function()
    if not clock_ready() then return end
    local now, a = time.now(), core.baby().activeSleep
    if a then
      logged("Slept " .. minutes(math.max(0, now - time.parse(a.startedAt)) // 60), core.add("end", b.id, now, { endedAt = time.iso(now), quality = quality }, a.id), false)
      if w.count > 1 then last.text = core.cut(b.name, 20) .. " slept " .. minutes(math.max(0, now - time.parse(a.startedAt)) // 60) end
      quality = nil
    else
      logged("Sleep started", core.add("start", b.id, now, { startedAt = time.iso(now), location = store.get("location") }), true)
    end
    draw()
  end }

  local right = main:column{ grow = 4, height = "fill" }
  local function card(title)
    local c = right:card{ grow = 1, gap = 6, pad = 20 }
    local r = c:row{ place = "between" }
    r:label{ text = title, color = "dim" }
    local more = r:label{ color = "dim" }
    local big = c:label{ size = "big" }
    c:column{ grow = 1 }
    return big, more, c:row{ gap = 10 }
  end
  local row
  w.feed, w.feed_more, row = card("Last feed")
  row:button{ text = "Bottle", grow = 1, height = 80, on_tap = function() bottle(core.baby()) end }
  w.nursing = row:button{ text = "Nursing", grow = 1, height = 80, on_tap = function() nursing(core.baby()) end }
  w.solids = row:button{ text = "Solids", grow = 1, height = 80, on_tap = function() solids(core.baby()) end }
  w.diaper, w.diaper_more, row = card("Last diaper")
  for _, v in ipairs(options("diaperTypes")) do
    if LABEL[v] then
      row:button{ text = label(v), grow = 1, height = 80, on_tap = function()
        if not clock_ready() then return end
        local now = time.now()
        logged(label(v) .. " diaper" .. (rash and " with rash" or ""), core.add("diaper", b.id, now, { changedAt = time.iso(now), type = v, hasRash = rash }), true)
        rash = false
        draw()
      end }
    end
  end
  w.rash = row:button{ text = "Rash", grow = 1, height = 80, on_tap = function() rash = not rash draw() end }

  local bottom = screen:row{ height = 60 }
  w.line = bottom:label{ grow = 1 }
  w.undo = bottom:button{ text = "Undo", width = 200, height = 60, color = "b", hidden = true, on_tap = function()
    local l = last
    last = nil
    if l and l.can_undo then core.undo(l.entry) ui.toast("Undone") end
    draw()
  end }
  draw()
end

-- Pairing ------------------------------------------------------------------------------------------------------------

pairing = function()
  page()
  last = nil
  core.changed = function() end
  local card = screen:card{ grow = 1, place = "center", align = "center", gap = 18 }
  card:label{ text = "Connect to BabyDaily", size = "big" }
  local code = card:label{ text = "...", size = "huge", color = "a" }
  card:label{ text = "In the BabyDaily app, open Settings, then Caregivers, then Add a shared device, and enter this code.", width = 760, align = "center" }
  local state = card:label{ text = "Getting a code", color = "dim" }
  card:label{ text = "Adding a Tab5 needs BabyDaily Premium.", color = "dim", size = "small" }

  local pair, asking, next_ask, fails = nil, false, 0, 0
  local function later() fails = math.min(fails + 1, 4) return ({ 5, 15, 60, 300 })[fails] end
  local up = 0                          -- seconds on this page; does not need the clock

  local function confirm()              -- the first signed request finishes the pairing
    state:set{ text = "Approved. Finishing" }
    core.request("GET", "/device/me", nil, function(r)
      if r.ok then core.fetch() return home() end
      asking, next_ask = false, up + 3
    end)
  end

  tick = function()
    up = up + 1
    if pair and not core.signed_in() then
      local left_s = pair.until_up - up
      if left_s <= 0 then pair = nil else state:set{ text = string.format("Waiting for your phone. New code in %d:%02d", left_s // 60, left_s % 60) } end
    end
    if asking or up < next_ask then return end
    asking = true
    if core.signed_in() then return confirm() end
    if not pair then
      return core.request("POST", "/device/pairing", { model = "Tab5" }, function(r)
        asking = false
        local j = r.json
        if not r.ok or type(j) ~= "table" or not j.deviceCode then
          next_ask = up + later()
          state:set{ text = "No connection to BabyDaily. Trying again" }
          return
        end
        fails = 0
        pair = { device = j.deviceCode, every = math.max(1, j.interval or 5), until_up = up + (j.expiresIn or 600) }
        next_ask = up + pair.every
        code:set{ text = j.userCode }
      end)
    end
    local p = pair
    core.request("POST", "/device/pairing/token", { deviceCode = p.device }, function(r)
      asking = false
      local j = type(r.json) == "table" and r.json or {}
      next_ask = up + (r.ok and p.every or later())
      if r.ok then fails = 0 end
      if j.status == "APPROVED" and j.token then
        secret.set("token", j.token)
        next_ask = up
      elseif j.status == "EXPIRED" then
        pair, next_ask = nil, up
      end
    end)
  end
  tick()
end

core.signed_out = function()
  ui.toast("This Tab5 was removed from BabyDaily")
  pairing()
end

local seconds = 0
time.every(1, function()
  seconds = seconds + 1
  tick()
  if not core.signed_in() then return end
  core.pump()
  if seconds % 60 == 0 then core.fetch() end
end)

if core.signed_in() then
  home()
  core.fetch()
  core.pump()
else
  core.tile()
  pairing()
end
