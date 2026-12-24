-- Notifiers/Death.lua: PLAYER_DEAD with zone/subzone and a best-effort killer.
-- Forever has no combat log for addons; the killer is the hostile target at time of death, or
-- the last hostile unit that was targeted while in combat (VERIFY.md: death recap API).
local _, ns = ...
local N = ns.NewNotifier("death")

N.LOGIN_GRACE = 3
N.REPEAT_GRACE = 10 -- Forever fires PLAYER_DEAD twice for one death (seen in the wild)
N.MILESTONE = 50    -- every 50th death gets a "Death #50!" line
N.STAT_TOTAL_DEATHS = 60  -- Statistics: "Total deaths" (Forever's achievement data)
N.STAT_PVP_DEATHS = 1501  -- Statistics: "Total deaths from other players"

local function stat(id)
  if not GetStatistic then return nil end
  local ok, v = pcall(GetStatistic, id)
  return ok and tonumber(v) or nil -- "--" when 0
end

-- Reads the lifetime counters at login, so the first death afterwards is numbered correctly
-- whether or not the statistic already includes it when PLAYER_DEAD fires.
function N:SeedCounters()
  local c = ns.char
  c.deathTotal = stat(N.STAT_TOTAL_DEATHS) or c.deathTotal or 0
  c.pvpDeathTotal = stat(N.STAT_PVP_DEATHS) or c.pvpDeathTotal or 0
end

-- Next value of a lifetime counter: the statistic, but at least the previous value + 1.
local function nextCount(field, statId)
  local c = ns.char
  local n = math.max(stat(statId) or 0, (c[field] or 0) + 1)
  c[field] = n
  return n
end

-- Hostile unit: { name, player, class (token), level }. Class and level only for players.
local function hostileInfo(unit)
  if UnitExists and UnitExists(unit) and UnitCanAttack and ns.Plain(UnitCanAttack("player", unit)) then
    local isPlayer = (UnitIsPlayer and ns.Plain(UnitIsPlayer(unit))) and true or false
    -- the name can be a secret value (ns.Plain): the death is then posted without it
    local info = { name = ns.Plain((UnitName(unit))), player = isPlayer }
    if isPlayer then
      if UnitClass then
        local _, token = UnitClass(unit)
        info.class = ns.Plain(token)
      end
      local lvl = UnitLevel and tonumber(ns.Plain(UnitLevel(unit)))
      if lvl and lvl > 0 then info.level = lvl end
    end
    return info
  end
end

-- name, isPlayer, class token, level of whatever killed us
function N:Killer()
  local last = hostileInfo("target") or self.lastHostile
  if C_DeathRecap and C_DeathRecap.GetRecapEvents then
    local ok, events = pcall(C_DeathRecap.GetRecapEvents)
    local e = ok and type(events) == "table" and events[1]
    local source = e and ns.Plain(e.sourceName)
    if source then
      -- the recap only names the source: a player GUID or the unit we were fighting says more
      local guid = ns.Plain(e.sourceGUID)
      if type(guid) ~= "string" then guid = nil end
      local byPlayer = guid and guid:find("^Player%-") and true or nil
      if last and last.name == source then
        return source, byPlayer or last.player, last.class, last.level
      end
      return source, byPlayer
    end
  end
  if last then return last.name, last.player, last.class, last.level end
end

local function inBattleground() return ns.API.InBattleground() end
local function inPvPInstance() return ns.API.InBattleground(true) end

-------------------------------------------------------------------------------
-- Session deaths + flavour lines (Data/DeathLines.lua)
-------------------------------------------------------------------------------
N.SESSION_GAP = 1800   -- offline longer than this before a login = new session

local function newSession() return { deaths = 0, decks = {} } end

function N:Session()
  ns.char.session = ns.char.session or newSession()
  return ns.char.session
end

-- PLAYER_ENTERING_WORLD: a real login after more than SESSION_GAP offline starts a new session;
-- /reload, a disconnect or a quick relog keep the count.
function N:OnEnteringWorld(isInitialLogin, isReloadingUi)
  if isInitialLogin and not isReloadingUi then
    local last = ns.char.lastSeen or 0
    if time() - last > N.SESSION_GAP then ns.char.session = newSession() end
  end
  ns.char.lastSeen = time()
end


-- Pool for a session death count: exact 3/5/7, then the highest "from" tier <= n.
function N.PoolFor(n)
  local lines = NavtokDeathLines
  if type(lines) ~= "table" then return nil end
  local exact = lines.exact and lines.exact[tostring(n)]
  if exact then return tostring(n), exact end
  local bestKey, best
  for k, pool in pairs(lines.from or {}) do
    local from = tonumber(k)
    if from and n >= from and (not bestKey or from > tonumber(bestKey)) then bestKey, best = k, pool end
  end
  return bestKey, best
end

local function shuffled(count)
  local t = {}
  for i = 1, count do t[i] = i end
  for i = count, 2, -1 do
    local j = math.random(i)
    t[i], t[j] = t[j], t[i]
  end
  return t
end

-- Picks the next line of a pool: each pool is a shuffled deck stepped through, so lines do not
-- repeat within a session, and never the same line twice in a row. Returns "key:index".
function N:PickLine(n)
  local key, pool = N.PoolFor(n)
  if not key or type(pool) ~= "table" or #pool == 0 then return nil end
  local s = self:Session()
  local deck = s.decks[key]
  if not deck or deck.size ~= #pool then
    deck = { order = shuffled(#pool), pos = 0, size = #pool }
    s.decks[key] = deck
  end
  for _ = 1, 2 do
    if deck.pos >= #deck.order then
      deck.order, deck.pos = shuffled(#pool), 0
    end
    deck.pos = deck.pos + 1
    local id = key .. ":" .. deck.order[deck.pos]
    if id ~= s.lastLine or #pool == 1 then
      s.lastLine = id
      return id
    end
  end
end

function N:Handle()
  -- battleground deaths are never posted (and do not count towards the session total)
  if inBattleground() then return end
  if ns.loginTime and GetTime() - ns.loginTime < self.LOGIN_GRACE then return end
  if self.lastDeath and GetTime() - self.lastDeath < self.REPEAT_GRACE then return end
  self.lastDeath = GetTime()
  local killer, byPlayer, kClass, kLevel = self:Killer()
  local total = nextCount("deathTotal", N.STAT_TOTAL_DEATHS)
  local pvpTotal = byPlayer and nextCount("pvpDeathTotal", N.STAT_PVP_DEATHS) or nil
  local session = self:Session()
  session.deaths = session.deaths + 1
  local n = session.deaths
  local line
  -- 3, 5, 7 exactly, then every death from 10; never during a boss fight (raid wipes)
  if not self.inEncounter and (n == 3 or n == 5 or n == 7 or n >= 10) then line = self:PickLine(n) end
  ns.Emit("death", {
    session = n,
    line = line,
    deathNo = (total % N.MILESTONE == 0) and total or nil,
    pvpDeathNo = (pvpTotal and pvpTotal % N.MILESTONE == 0) and pvpTotal or nil,
    zone = GetRealZoneText and GetRealZoneText() or "",
    subzone = GetSubZoneText and GetSubZoneText() or "",
    killer = killer,
    killerClass = byPlayer and kClass or nil,
    killerLevel = byPlayer and kLevel or nil,
    pvp = (byPlayer or inPvPInstance()) and 1 or nil,
  })
  self.lastHostile = nil
end

function N:Init()
  self:SeedCounters()
  self:Session()
  ns.On("PLAYER_ENTERING_WORLD", function(_, isInitialLogin, isReloadingUi) N:OnEnteringWorld(isInitialLogin, isReloadingUi) end)
  ns.On("PLAYER_LOGOUT", function() ns.char.lastSeen = time() end)
  ns.On("ENCOUNTER_START", function() N.inEncounter = true end)
  ns.On("ENCOUNTER_END", function() N.inEncounter = false end)
  -- no heartbeat: SavedVariables are only written at logout / reload / exit, and PLAYER_LOGOUT
  -- (above) stamps lastSeen right before that; a crash writes nothing at all
  ns.On("PLAYER_DEAD", function() N:Handle() end)
  ns.On("PLAYER_TARGET_CHANGED", function()
    local info = hostileInfo("target")
    if info then N.lastHostile = info end
  end)
  ns.On("PLAYER_REGEN_ENABLED", function() N.lastHostile = nil end)
end

function N:Test()
  return { zone = "Stranglethorn Vale", subzone = "Booty Bay", killer = "Bloodsail Swashbuckler" }
end
