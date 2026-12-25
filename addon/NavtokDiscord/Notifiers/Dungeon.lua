-- Notifiers/Dungeon.lua: dungeon and raid clears.
--  * A boss on the final-boss list (Data/Dungeons.lua) dies -> post right away.
--  * Any other boss kill takes a "candidate" screenshot (flag C): the companion keeps it but does
--    not post it.
--  * Leaving the instance ALIVE after killing bosses but not the final one -> an in-game popup asks
--    whether the dungeon is complete. Yes posts a summary with the last boss screenshot (shotSeq).
--  * Current-tier raids (Data/Dungeons.lua ProgressRaids): every boss kill posts once for the group
--    with the raid's progress ("4/13"), from the raid lockout when the client has one; no question.
--  * Leaving dead or as a ghost (wipe, corpse run) never asks: the run stays open and continues when
--    you run back in. `/navtok done` asks for a run that was left that way.
-- The run lives in SavedVariables (survives /reload and relog).
local _, ns = ...
local N = ns.NewNotifier("dungeon")

N.DELAY = 0.5
N.RUN_STALE = 6 * 3600 -- a run with no boss for this long is over (a wipe days ago must not carry over)

local function where()
  if not GetInstanceInfo then return nil end
  local name, itype, _, _, _, _, _, mapId = GetInstanceInfo()
  if itype == "party" or itype == "raid" then
    -- right after zoning in the client can still return an empty name
    if type(name) ~= "string" or name == "" then
      name = GetRealZoneText and GetRealZoneText() or ""
    end
    return { map = tostring(mapId or name), mapId = tonumber(mapId), instance = name,
      kind = itype == "raid" and "raid" or "dungeon" }
  end
end

local function deadOrGhost()
  return UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") or false
end

function N:Run() return ns.char and ns.char.run end

-- Posts the summary of a run whose completion the player confirmed.
N.SUMMARY_TTL = 1800 -- a group member's summary covers our run of the same instance this long

local function summaryKey(run) return "S:" .. tostring(run.map) end

-- Someone in the group posted THIS run: an answer from before our first boss belongs to an earlier run of the
-- same instance (grinding), and must not swallow this one.
function N:Covered(run)
  local age = time() - (run.firstAt or run.start or 0)
  return ns.Group.IsDone(summaryKey(run), math.min(N.SUMMARY_TTL, age))
end

function N:PostSummary(run)
  if not run or run.posted then return end
  run.posted = true
  if self:Covered(run) then return end -- someone in the group posted it
  ns.Group.Done(summaryKey(run)) -- the others' popups close / are never shown
  ns.Emit("dungeon", {
    encounter = run.lastBoss, instance = run.instance, bosses = run.bosses,
    duration = math.max(0, (run.lastAt or time()) - run.start), shotSeq = run.lastSeq,
    group = ns.Group.MembersText(),
  }, { priority = true })
end

-- Asks "was <instance> complete?" for a run left without its final boss.
function N:Ask(run)
  if not run or run.progress or run.done or run.posted or (run.bosses or 0) == 0 or not run.lastSeq then return end
  if not ns.IsEnabled("dungeon") then return end
  if self:Covered(run) then return end -- a group member already posted
  if InCombatLockdown and InCombatLockdown() then
    -- never open a dialog during combat: ask as soon as combat ends
    N.askAfterCombat = run
    return
  end
  N.pending = run
  self:ShowAsk(run)
end

-- NAVTOK's own question frame. It is deliberately NOT a Blizzard StaticPopup: adding an entry to
-- StaticPopupDialogs and showing it from addon code taints Blizzard's popup code, which later
-- shows up as "NavtokDiscord has been blocked from an action only available to the Blizzard UI".
local function askFrame()
  if N.ask then return N.ask end
  local f = CreateFrame("Frame", "NavtokDiscordAsk", UIParent)
  f:SetSize(380, 110)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
  f:SetFrameStrata("DIALOG")
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.85)
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.text:SetPoint("TOP", f, "TOP", 0, -16)
  f.text:SetWidth(350)
  local function button(label, x, answer)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(120, 24)
    b:SetPoint("BOTTOM", f, "BOTTOM", x, 14)
    b:SetText(label)
    b:SetScript("OnClick", function() N:Answer(answer) end)
    return b
  end
  f.yes = button(YES or "Yes", -70, true)
  f.no = button(NO or "No", 70, false)
  f:Hide()
  N.ask = f
  return f
end

function N:ShowAsk(run)
  local f = askFrame()
  f.run = run
  f.text:SetText("NAVTOK: Did you complete " .. tostring(run.instance) .. "?\nPost it to Discord?")
  f:Show()
end

function N:HideAsk()
  if N.ask then N.ask:Hide() end
end

function N:Answer(yes)
  local f = N.ask
  local run = f and f.run
  if f then f:Hide() end
  if yes then self:PostSummary(run) end
  N.pending = nil
end

-- `/navtok done`: ask (again) for the last run that was left without a final boss.
function N:Done()
  local run = N.pending or self:Run()
  if run and run.away and not where() then
    ns.char.run = nil
  end
  if run and not run.done and not run.posted and (run.bosses or 0) > 0 then
    self:Ask(run)
  else
    ns.Print("no unfinished dungeon run to post")
  end
end

function N:Zone()
  local here = where()
  local run = self:Run()
  if run and here and here.map == run.map and time() - (run.lastAt or run.start or 0) > N.RUN_STALE then
    ns.char.run = nil -- the same dungeon again, but long after the last boss: a new run, not a continuation
    run = nil
  end
  if run and here and here.map == run.map then
    if (run.instance or "") == "" then run.instance = here.instance end -- name was not known yet
    run.away = nil -- back inside (runback after a death, or /reload)
    return
  end
  if run and not here then
    if deadOrGhost() or run.away then
      run.away = true -- died and released: wait for the runback, never ask
      return
    end
    ns.char.run = nil
    self:Ask(run) -- left alive
    return
  end
  if run and here then
    ns.char.run = nil -- a different instance: the old run is dropped silently
  end
  if here then
    ns.char.run = { map = here.map, mapId = here.mapId, instance = here.instance, kind = here.kind, start = time(),
      bosses = 0 }
  end
end

-- Raid progress after a kill: killed, total. The raid lockout knows the whole lockout (also bosses
-- killed before you joined); the run's own kills are the fallback when the client has no lockout.
-- The lockout may not count the boss that just died yet: its isKilled flag tells.
function N:Progress(raid, run, encounterName)
  local own = 0
  for k in pairs(run and run.killed or {}) do
    if not raid.optional[tonumber(k) or -1] then own = own + 1 end
  end
  local total, killed = raid.total, own
  if GetInstanceLockTimeRemaining then
    local ok, _, _, lockTotal, lockDone = pcall(GetInstanceLockTimeRemaining)
    lockTotal, lockDone = ok and tonumber(lockTotal) or 0, ok and tonumber(lockDone) or 0
    if lockTotal > 0 then
      total = lockTotal
      local found, counted = false, false
      if GetInstanceLockTimeRemainingEncounter and encounterName then
        for i = 1, lockTotal do
          local ok2, name, _, isKilled = pcall(GetInstanceLockTimeRemainingEncounter, i)
          if ok2 and name == encounterName then found, counted = true, isKilled and true or false break end
        end
      end
      if found and not counted then lockDone = lockDone + 1 end
      killed = math.max(lockDone, own)
    end
  end
  return math.min(math.max(killed, 1), total), total
end

-- The boss-kill screenshot, taken right away when the group decision has to wait (messaging
-- lockdown): a candidate the companion keeps; the post made later points to it with shotSeq.
local function snapshot(id, encounterName, instance)
  return function()
    local ev = ns.Emit("dungeon", { encounterId = id, encounter = encounterName, instance = instance },
      { delay = N.DELAY, priority = true, candidate = true })
    return ev and ev.seq
  end
end

function N:RaidKill(raid, run, id, encounterName)
  if run then
    run.progress = true -- every kill is posted: never ask "did you complete" for this run
    run.killed = run.killed or {}
    run.killed[tostring(id or encounterName)] = true
  end
  local start = run and run.start
  ns.Group.Share("K:" .. tostring(id or encounterName), function(shotSeq)
    -- counted when the post is made (in a group 1.5 s later): the lockout has caught up by then
    local killed, total = N:Progress(raid, run, encounterName)
    if run and killed >= total then run.done = true end
    ns.Emit("dungeon", {
      encounterId = id, encounter = encounterName, instance = raid.instance, bosses = killed, total = total,
      duration = start and (time() - start) or nil, group = ns.Group.MembersText(), shotSeq = shotSeq,
    }, { delay = N.DELAY, priority = true, kind = "raidboss" })
  end, "raidboss", snapshot(id, encounterName, raid.instance))
end

function N:Handle(encounterID, encounterName, _difficultyID, _groupSize, success)
  if tonumber(success) ~= 1 and success ~= true then return end
  self:Zone()
  local run = self:Run()
  local id = tonumber(encounterID)
  local entry = ns.Data.FindFinalBoss(id, encounterName, run and run.instance)
  if run then
    run.bosses = run.bosses + 1
    run.lastAt = time()
    run.firstAt = run.firstAt or run.lastAt
  end
  local raid = ns.Data.FindProgressRaid(run and run.mapId, id)
  if raid then return self:RaidKill(raid, run, id, encounterName) end
  if entry then
    if run then run.done = true end
    local data = {
      encounterId = id, encounter = encounterName or entry.boss, instance = entry.instance,
      bosses = run and run.bosses or nil, duration = run and (time() - run.start) or nil,
    }
    -- the same boss in an earlier run (grinding) does not block this one
    if run then ns.Group.Forget("K:" .. tostring(id or encounterName), time() - run.start) end
    -- one post per group: the group's NAVTOK addons agree who posts
    ns.Group.Share("K:" .. tostring(id or encounterName), function(shotSeq)
      data.group = ns.Group.MembersText()
      data.shotSeq = shotSeq -- the kill screenshot when the post had to wait for the group
      ns.Emit("dungeon", data, { delay = self.DELAY, priority = true })
    end, "dungeon", snapshot(id, data.encounter, entry.instance))
  elseif run and not run.done then
    local ev = ns.Emit("dungeon", { encounterId = id, encounter = encounterName, instance = run.instance },
      { delay = self.DELAY, priority = true, candidate = true })
    if ev then
      run.lastSeq, run.lastBoss = ev.seq, encounterName
    end
  end
end

function N:Init()
  -- a group member posted the summary of the instance we are in / just left: close our popup
  ns.Group.On("D", function(_, key)
    if N.pending and summaryKey(N.pending) == key then
      N.pending.posted = true
      N:HideAsk()
    end
  end)
  ns.On("ENCOUNTER_END", function(_, ...) N:Handle(...) end)
  ns.On("PLAYER_REGEN_ENABLED", function()
    local run = N.askAfterCombat
    N.askAfterCombat = nil
    if run then N:Ask(run) end
  end)
  ns.On("PLAYER_ENTERING_WORLD", function() N:Zone() end)
  ns.On("ZONE_CHANGED_NEW_AREA", function() N:Zone() end)
  self:Zone()
end

function N:Test()
  return { encounterId = 2747, encounter = "Edwin VanCleef", instance = "Deadmines", bosses = 8, duration = 2040 }
end
