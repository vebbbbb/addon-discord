-- Core.lua: namespace, SavedVariables, event dispatch, event creation + ring buffer.
local ADDON, ns = ...

ns.ADDON = ADDON
ns.VERSION = "1.1.0"
ns.MAX_EVENTS = 300
ns.MAX_PROBE = 1000
ns.MAX_ERRORS = 50       -- NavtokDiscordDB.errors: last errors caught in handlers (/navtok errors)

ns.Data = ns.Data or {}
ns.notifiers = {}
ns.notifierOrder = {}
ns.unknownEvents = {}

local DEFAULTS = {
  position = "TOPRIGHT",   -- TOPLEFT | TOPRIGHT | BOTTOMLEFT | BOTTOMRIGHT
  hideChat = true,         -- hide chat frames for the screenshot frame
  hideFrames = {},         -- extra frame names to hide for screenshots (e.g. a chat addon's window)
  debug = false,
  blockSize = 6,           -- barcode module size in PHYSICAL pixels
  mode = "screenshot",     -- "screenshot" (plan A) | "band" (plan B: no Screenshot(), barcode held visible)
  bandHoldSeconds = 0.6,   -- plan B: how long the barcode stays visible
  holdFrames = 1,          -- frames to keep the barcode after Screenshot() before hiding it
  minInterval = 2,         -- seconds between two screenshot events (rate limit)
  -- post types players can switch off (/navtok settings). Deaths are always posted.
  enabled = { loot = true, need = true, skill = true, level = true, reputation = true, dungeon = true,
    bg = true, rare = true, legacy = true, equip = true, buy = true, weekly = true, recipe = true, quest = true, riding = true,
    dualspec = true, pvp = true, profspec = true },
  levelEvery = 1,          -- post every N levels (the max level is always posted)
  maxLevel = 60,
  equipMinQuality = 3,     -- BoE items equipped: 3 = blue (rare) or better
  recipeMinQuality = 3,    -- recipes learned from an item: 3 = blue or better ...
  recipeMinQualityBy = { [6] = 2, [8] = 2 }, -- ... except Alchemy (6) and Enchanting (8): green
  lootMinQuality = 4,      -- 4 = epic
  auditMinQuality = 3,     -- loot audit (kinds audit / audittrade, off by default): blue or better
  needMinQuality = 3,      -- items won on a Need roll: 3 = rare (blue) or better; recipes and
                           -- Data/NeedIgnore.lua NeedAllow items always, NeedIgnore items never
  skillMilestones = { 75, 150, 225, 300 },
  legacyZones = true,      -- also post single-zone "Explore <zone>" legacy steps
  legacyPatterns = { "[Ll]egacy.-[Cc]omplete", "[Cc]omplete.-[Ll]egacy" }, -- fallback only
  rareClassifications = { rare = true, rareelite = true },
}
ns.DEFAULTS = DEFAULTS

-------------------------------------------------------------------------------
-- Output helpers
-------------------------------------------------------------------------------
function ns.Print(msg)
  if DEFAULT_CHAT_FRAME then
    DEFAULT_CHAT_FRAME:AddMessage("|cff5865f2NAVTOK|r " .. tostring(msg))
  end
end

function ns.Debug(msg)
  if ns.settings and ns.settings.debug then ns.Print("|cff999999" .. tostring(msg) .. "|r") end
end

-- An error caught in a handler, timer or hook: kept in a small buffer (NavtokDiscordDB.errors,
-- /navtok errors) instead of a Lua error popup; one failing notifier never stops the others.
function ns.Error(where, err)
  local line = (date and date("%Y-%m-%d %H:%M:%S") or tostring(time())) .. " " .. tostring(where) .. ": " ..
    tostring(err):sub(1, 300)
  local buf = ns.db and ns.db.errors
  if buf then
    buf[#buf + 1] = line
    while #buf > ns.MAX_ERRORS do table.remove(buf, 1) end
  end
  ns.Debug("error " .. line)
end

-- Runs fn protected; errors go to ns.Error.
function ns.Safe(where, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then ns.Error(where, err) end
  return ok
end

-- hooksecurefunc with a protected callback (post-hooks never taint the hooked function).
function ns.Hook(a, b, c)
  if not hooksecurefunc then return end
  if type(a) == "table" then
    if type(a[b]) ~= "function" then return end
    hooksecurefunc(a, b, function(...) ns.Safe("hook " .. b, c, ...) end)
  else
    if type(_G[a]) ~= "function" then return end
    hooksecurefunc(a, function(...) ns.Safe("hook " .. a, b, ...) end)
  end
end

-------------------------------------------------------------------------------
-- Timers (C_Timer when present, OnUpdate fallback otherwise)
-------------------------------------------------------------------------------
-- The fallback timer frame is only shown (its OnUpdate only runs) while timers are pending.
local timerFrame = CreateFrame("Frame")
local pendingTimers = {}
timerFrame:Hide()
timerFrame:SetScript("OnUpdate", function(self)
  if #pendingTimers == 0 then self:Hide() return end
  local now = GetTime()
  local due = {}
  for i = #pendingTimers, 1, -1 do
    local t = pendingTimers[i]
    if now >= t.at then
      table.remove(pendingTimers, i)
      due[#due + 1] = t
    end
  end
  for i = #due, 1, -1 do ns.Safe("timer", due[i].fn) end
end)

function ns.After(delay, fn)
  local safe = function() ns.Safe("timer", fn) end
  if C_Timer and C_Timer.After then
    C_Timer.After(delay, safe)
  else
    pendingTimers[#pendingTimers + 1] = { at = GetTime() + delay, fn = fn }
    timerFrame:Show()
  end
end

-------------------------------------------------------------------------------
-- Event dispatch: several modules may listen to the same event.
-------------------------------------------------------------------------------
-- Secret values: in restricted situations the modern client hands addons values (unit names, GUIDs, chat
-- text) they may hold but not compare, index or use as a table key: each of those is a Lua error.
-- NAVTOK treats them as unknown (nil).
function ns.IsSecret(v)
  return issecretvalue ~= nil and issecretvalue(v)
end

function ns.Plain(v)
  if ns.IsSecret(v) then return nil end
  return v
end

-- The same for event arguments; allocates only when one of them really is secret.
function ns.PlainArgs(...)
  if not issecretvalue then return ... end
  local n = select("#", ...)
  for i = 1, n do
    if issecretvalue((select(i, ...))) then
      local out = { ... }
      for j = i, n do out[j] = ns.Plain(out[j]) end
      return unpack(out, 1, n)
    end
  end
  return ...
end

local eventFrame = CreateFrame("Frame")
ns.eventFrame = eventFrame
local handlers = {}

function ns.On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    local ok = pcall(eventFrame.RegisterEvent, eventFrame, event)
    if not ok then
      ns.unknownEvents[event] = true
      ns.Debug("event not available in this client: " .. event)
    end
  end
  table.insert(handlers[event], fn)
end

-- Keeps a session-long table from growing forever: above `max` entries the oldest half goes. The age of an
-- entry is its value when that is a GetTime() stamp, else stampOf(value).
function ns.Prune(t, max, stampOf)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  if n <= max then return end
  local list = {}
  for k, v in pairs(t) do
    list[#list + 1] = { k, stampOf and stampOf(v) or (type(v) == "number" and v) or 0 }
  end
  table.sort(list, function(a, b) return a[2] < b[2] end)
  for i = 1, n - math.floor(max / 2) do t[list[i][1]] = nil end
end

ns.eventCount = {} -- event -> how often it reached NAVTOK (/navtok perf)

function ns.Dispatch(event, ...)
  if ns.Probe and ns.Probe.enabled then ns.Probe.OnEvent(event, ...) end
  local list = handlers[event]
  if not list then return end
  ns.eventCount[event] = (ns.eventCount[event] or 0) + 1
  for _, fn in ipairs(list) do
    local ok, err = pcall(fn, event, ...)
    if not ok then ns.Error(event, err) end
  end
end

eventFrame:SetScript("OnEvent", function(_, event, ...) ns.Dispatch(event, ns.PlainArgs(...)) end)

-- A unit event for only the given units (RegisterUnitEvent): UNIT_HEALTH & co. registered the normal way
-- reach the addon for EVERY unit - nameplates, party, raid, pets - hundreds of times a second in a dungeon.
local unitFrame = CreateFrame("Frame")
local unitHandlers = {}
unitFrame:SetScript("OnEvent", function(_, event, ...)
  local list = unitHandlers[event]
  if not list then return end
  ns.eventCount[event] = (ns.eventCount[event] or 0) + 1
  for _, fn in ipairs(list) do
    local ok, err = pcall(fn, event, ns.PlainArgs(...))
    if not ok then ns.Error(event, err) end
  end
end)

function ns.OnUnit(event, fn, ...)
  if not unitFrame.RegisterUnitEvent then return ns.On(event, fn) end -- (all units; the handler filters)
  if not unitHandlers[event] then
    unitHandlers[event] = {}
    if not pcall(unitFrame.RegisterUnitEvent, unitFrame, event, ...) then
      ns.unknownEvents[event] = true
    end
  end
  table.insert(unitHandlers[event], fn)
end

-------------------------------------------------------------------------------
-- Notifier registry
-------------------------------------------------------------------------------
-- A notifier is a table with optional :Init() (called at PLAYER_LOGIN) and :Test() (returns
-- fake event data for `/navtok test <type>`, or nil to emit itself).
function ns.NewNotifier(etype)
  local n = { type = etype }
  ns.notifiers[etype] = n
  ns.notifierOrder[#ns.notifierOrder + 1] = etype
  return n
end

-------------------------------------------------------------------------------
-- Utilities
-------------------------------------------------------------------------------
function ns.CopyDefaults(dst, src)
  for k, v in pairs(src) do
    if dst[k] == nil then
      if type(v) == "table" then
        local c = {}
        for k2, v2 in pairs(v) do c[k2] = v2 end
        dst[k] = c
      else
        dst[k] = v
      end
    end
  end
  return dst
end

-- Removes WoW escape sequences (colours, links, textures) to get plain text.
function ns.StripCodes(s)
  if type(s) ~= "string" then return s end
  s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  s = s:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "")
  return s
end

-- Converts a GlobalStrings format ("You receive loot: %sx%d.") into an anchored Lua pattern.
function ns.FormatToPattern(fmt)
  local s = fmt
  s = s:gsub("%%%d+%$s", "\1S"):gsub("%%%d+%$d", "\1D")
  s = s:gsub("%%s", "\1S"):gsub("%%d", "\1D")
  s = s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
  s = s:gsub("\1S", "(.+)"):gsub("\1D", "(%%d+)")
  return "^" .. s .. "$"
end

-------------------------------------------------------------------------------
-- SavedVariables
-------------------------------------------------------------------------------
local function InitDB()
  NavtokDiscordDB = NavtokDiscordDB or {}
  local db = NavtokDiscordDB
  db.version = 1
  db.addonVersion = ns.VERSION
  db.settings = ns.CopyDefaults(db.settings or {}, DEFAULTS)
  -- settings migrations (db.settingsVersion): 2 = Need wins default to blue+ (was: everything)
  if (db.settingsVersion or 1) < 2 then
    if db.settings.needMinQuality == 0 then db.settings.needMinQuality = 3 end
    db.settingsVersion = 2
  end
  -- 3 = the barcode is wider (123 columns) and drawn with 6 px modules (was 77 columns, 8 px):
  -- the old default is moved, a size the player chose themselves is left alone
  if (db.settingsVersion or 1) < 3 then
    if db.settings.blockSize == 8 then db.settings.blockSize = 6 end
    db.settingsVersion = 3
  end
  db.chars = db.chars or {}
  db.probe = db.probe or {}
  db.errors = db.errors or {}
  ns.db = db
  ns.settings = db.settings
end

local function InitChar()
  local name = UnitName("player")
  local realm = GetRealmName and GetRealmName() or ""
  local _, classFile, classId = UnitClass("player")
  ns.playerName = name
  ns.realm = realm
  ns.classFile = classFile
  ns.classId = classId or (ns.Data.ClassIds and ns.Data.ClassIds[classFile or ""]) or 0
  local key = (name or "?") .. "-" .. (realm or "?")
  ns.charKey = key
  local c = ns.db.chars[key] or {}
  c.name, c.realm, c.class, c.classId = name, realm, classFile, ns.classId
  c.events = c.events or {}
  c.seq = c.seq or 0
  c.rep = c.rep or {}
  c.bg = c.bg or { posted = {} }
  c.bg.posted = c.bg.posted or {}
  ns.db.chars[key] = c
  ns.char = c
end

-------------------------------------------------------------------------------
-- Events -> ring buffer + screenshot queue
-------------------------------------------------------------------------------
-- Appends the JSON line for ev to the per-character ring buffer (last MAX_EVENTS events).
function ns.Log(ev)
  local events = ns.char.events
  events[#events + 1] = ns.Json.Encode(ev)
  while #events > ns.MAX_EVENTS do table.remove(events, 1) end
end

local function publicCopy(ev)
  local c = {}
  for k, v in pairs(ev) do
    if type(k) == "string" and k:sub(1, 1) ~= "_" then c[k] = v end
  end
  return c
end
ns.PublicEvent = publicCopy

-- Emit opts: delay (seconds before the screenshot), priority (never dropped), test (boolean),
--   candidate (screenshot is kept by the companion but not posted; see Notifiers/Dungeon.lua),
--   kind (settings name), noShot (log only).
-- Is a post type switched on? kind is the settings name (loot/need/skill/...); deaths always are.
-- Opt-in kinds are off until the player switches them on: sharing professions with the guild bot, the loot audit.
local OPT_IN = { profshare = true, audit = true, audittrade = true }
function ns.IsEnabled(kind)
  if kind == "death" then return true end
  local en = ns.settings and ns.settings.enabled
  if OPT_IN[kind] then return en ~= nil and en[kind] == true end
  return not en or en[kind] ~= false
end

-- Creates the event, logs it to SavedVariables and queues its screenshot (no merging).
local function emitNow(etype, data, opts)
  opts = opts or {}
  ns.char.seq = (ns.char.seq or 0) + 1
  local ts = time()
  local ev = {
    id = ts .. "." .. ns.char.seq,
    type = etype,
    ts = ts,
    seq = ns.char.seq,
    test = opts.test and true or false,
    candidate = opts.candidate or nil,
    char = ns.playerName,
    realm = ns.realm,
    class = ns.classFile,
    classId = ns.classId,
    level = (data and tonumber(data.level)) or UnitLevel("player"),
    data = data or {},
  }
  if ev.data.level then ev.data.level = nil end
  ns.Log(publicCopy(ev))
  ns.lastEvent = ev
  ns.Debug(("event %s %s"):format(etype, ev.id))
  if not opts.noShot then ns.Screenshot.Enqueue(ev, opts.delay or 0, opts.priority) end
  return ev
end
ns.EmitNow = emitNow

-------------------------------------------------------------------------------
-- Merging: events that fire together (one action, e.g. Enchanting 225 = skill-up + legacy
-- challenge + legacy level) become ONE post with ONE screenshot. Events wait MERGE.window
-- seconds; each new event extends the wait by MERGE.extend, up to MERGE.max. The highest
-- ranked event (Merge.lua) becomes the post; the others are dropped when implied or added as
-- a short extra line ("more"). Deaths, candidates and test events are never delayed.
-------------------------------------------------------------------------------
ns.MERGE = { window = 1.5, extend = 0.5, max = 2.5 }
ns.pending = nil

function ns.FlushMerge(noShot)
  local p = ns.pending
  if not p then return end
  ns.pending = nil
  local etype, data, opts = ns.Merge.Combine(p.items)
  if not etype then return end
  opts.noShot = noShot or nil
  opts.delay = math.max(0, (opts.delay or 0) - (GetTime() - p.first))
  return emitNow(etype, data, opts)
end

local function scheduleFlush(p)
  ns.After(math.max(0.05, p.deadline - GetTime()), function()
    if ns.pending ~= p then return end
    if GetTime() < p.deadline then return scheduleFlush(p) end
    ns.FlushMerge()
  end)
end

-- opts.kind: settings name when it differs from the event type (need wins are "loot" events).
-- Returns the event (immediate) or the pending item (merged later); nil when switched off.
function ns.Emit(etype, data, opts)
  opts = opts or {}
  if not ns.char then return nil end
  if not opts.test and not ns.IsEnabled(opts.kind or etype) then return nil end
  data = data or {}
  if opts.test or opts.candidate or etype == "death" or etype == "audit" or not ns.Merge then
    return emitNow(etype, data, opts)
  end
  local now = GetTime()
  local item = { type = etype, data = data, opts = opts, at = now }
  local p = ns.pending
  if not p then
    p = { items = {}, first = now, deadline = now + ns.MERGE.window }
    ns.pending = p
    scheduleFlush(p)
  else
    p.deadline = math.min(p.first + ns.MERGE.max, math.max(p.deadline, now + ns.MERGE.extend))
  end
  p.items[#p.items + 1] = item
  return item
end

-- Called by Screenshot when the picture was taken: records the shot time for late matching.
function ns.MarkShot(ev, shotTs)
  ev.shot = shotTs
  local events = ns.char.events
  local line = ns.Json.Encode(publicCopy(ev))
  local needle = '"id":"' .. ev.id .. '"'
  for i = #events, 1, -1 do
    if events[i]:find(needle, 1, true) then
      events[i] = line
      return
    end
  end
end

-------------------------------------------------------------------------------
-- Bootstrap
-------------------------------------------------------------------------------
ns.On("ADDON_LOADED", function(_, name)
  if name == ADDON then InitDB() end
end)

-- "NavtokDiscord has been blocked from an action only available to the Blizzard UI": the client
-- names the blocked function in these events; keep it so /navtok errors shows what to fix.
local function onBlocked(event, addon, func)
  if addon == ADDON then ns.Error(event, tostring(func)) end
end
ns.On("ADDON_ACTION_BLOCKED", onBlocked)
ns.On("ADDON_ACTION_FORBIDDEN", onBlocked)

ns.On("PLAYER_LOGIN", function()
  if not ns.db then InitDB() end
  InitChar()
  ns.loginTime = GetTime()
  for _, etype in ipairs(ns.notifierOrder) do
    local n = ns.notifiers[etype]
    if n.Init then
      local ok, err = pcall(n.Init, n)
      if not ok then ns.Error("init " .. etype, err) end
    end
  end
  if ns.Probe and ns.db.probeEnabled then ns.Probe.SetEnabled(true, true) end
  -- logging out while events wait for merging: log them (no screenshot possible any more)
  ns.On("PLAYER_LOGOUT", function() ns.FlushMerge(true) end)
  -- after an update: say once that the new version is loaded (so a missing /reload is visible)
  if ns.db.loadedVersion ~= ns.VERSION then
    if ns.db.loadedVersion then ns.Print("updated to v" .. ns.VERSION .. " - the new version is active") end
    ns.db.loadedVersion = ns.VERSION
  end
end)
