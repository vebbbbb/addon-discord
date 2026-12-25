-- Notifiers/Battleground.lua: one post per battleground instance when the winner is known.
-- Screenshot ~1 s after the winner is known so the final scoreboard is on screen.
-- Instance key = map name + instanceID (or a start-time bucket when the id is 0/nil); posted keys
-- are persisted, so a /reload on the scoreboard does not post again.
local _, ns = ...
local N = ns.NewNotifier("bg")

N.SCORE_DELAY = 1
N.BUCKET = 30
N.MAX_POSTED = 50

-- map id -> the reputation it gives { Alliance, Horde }
N.FACTIONS = {
  [30] = { 730, 729 },  -- Alterac Valley: Stormpike Guard, Frostwolf Clan
  [489] = { 890, 889 }, -- Warsong Gulch: Silverwing Sentinels, Warsong Outriders
  [529] = { 509, 510 }, -- Arathi Basin: The League of Arathor, The Defilers
}

-- the player's standing with this battleground's faction: "name~standingID~points~of", nil when unknown
function N:Rep()
  local mapId = GetInstanceInfo and tonumber((select(8, GetInstanceInfo())))
  local ids = mapId and self.FACTIONS[mapId]
  if not ids then return nil end
  local name, standing, points, of = ns.API.FactionByID(UnitFactionGroup("player") == "Horde" and ids[2] or ids[1])
  if not name then return nil end
  if not points then return name .. "~" .. standing end
  return name .. "~" .. standing .. "~" .. points .. "~" .. of
end

local function activeBattlefield()
  if not GetBattlefieldStatus then return nil end -- not in Forever's UI (it uses C_PvP.*)
  local max = (GetMaxBattlefieldID and GetMaxBattlefieldID()) or MAX_BATTLEFIELD_QUEUES or 3
  for i = 1, max do
    local status, mapName, instanceID = GetBattlefieldStatus(i)
    if status == "active" then return mapName, tonumber(instanceID) end
  end
end

local function inBattleground() return ns.API.InBattleground() end

function N:InstanceKeys(runMsOverride)
  local mapName, instanceID = activeBattlefield()
  mapName = mapName or (GetRealZoneText and GetRealZoneText()) or "?"
  if instanceID and instanceID > 0 then
    return { mapName .. "#" .. instanceID }, mapName
  end
  local runMs = runMsOverride or (GetBattlefieldInstanceRunTime and GetBattlefieldInstanceRunTime()) or 0
  local start = time() - math.floor((runMs or 0) / 1000)
  local b = math.floor(start / self.BUCKET) * self.BUCKET
  -- neighbours too, so jitter across a bucket border still counts as the same instance
  return { mapName .. "@" .. b, mapName .. "@" .. (b - self.BUCKET), mapName .. "@" .. (b + self.BUCKET) }, mapName
end

function N:IsPosted(keys)
  local posted = ns.char.bg.posted
  for _, k in ipairs(keys) do
    for _, p in ipairs(posted) do
      if p == k then return true end
    end
  end
  return false
end

function N:MarkPosted(key)
  local posted = ns.char.bg.posted
  posted[#posted + 1] = key
  while #posted > self.MAX_POSTED do table.remove(posted, 1) end
end

function N:OwnRow()
  -- Forever / modern client: C_PvP.GetScoreInfoByPlayerGuid (PVPScoreInfo)
  if C_PvP and C_PvP.GetScoreInfoByPlayerGuid and UnitGUID then
    local ok, info = pcall(C_PvP.GetScoreInfoByPlayerGuid, UnitGUID("player"))
    if ok and type(info) == "table" then
      return { kb = info.killingBlows, hk = info.honorableKills, deaths = info.deaths, honor = info.honorGained }
    end
  end
  local n = GetNumBattlefieldScores and GetNumBattlefieldScores() or 0
  local me = ns.playerName or UnitName("player")
  for i = 1, n do
    local name, kb, hk, deaths, honor = GetBattlefieldScore(i)
    if name and (name == me or name:sub(1, #me + 1) == me .. "-") then
      return { kb = kb, hk = hk, deaths = deaths, honor = honor }
    end
  end
  return {}
end

function N:Result(winner)
  -- Blizzard's own PVPMatchResults: the player's team won when the winner equals the player's
  -- faction index (GetBattlefieldArenaFaction); anything but 0/1 is a draw
  if GetBattlefieldArenaFaction and (winner == 0 or winner == 1) then
    local ok, mine = pcall(GetBattlefieldArenaFaction)
    if ok and (mine == 0 or mine == 1) then return winner == mine and "win" or "loss" end
  end
  local faction = UnitFactionGroup("player")
  if winner == 0 then return faction == "Horde" and "win" or "loss" end
  if winner == 1 then return faction == "Alliance" and "win" or "loss" end
  return "draw"
end

-- Posts the result once per battleground instance. winner: 0 Horde / 1 Alliance (anything else:
-- draw); runMs: how long the match ran.
function N:Finish(winner, runMs)
  if self.waiting or not inBattleground() then return end
  local keys, mapName = self:InstanceKeys(runMs)
  if self:IsPosted(keys) then return end
  self:MarkPosted(keys[1])
  self.waiting = true
  if RequestBattlefieldScoreData then RequestBattlefieldScoreData() end
  ns.After(self.SCORE_DELAY, function()
    self.waiting = false
    local row = self:OwnRow()
    local data = {
      bg = mapName,
      result = self:Result(winner),
      duration = math.floor((runMs or 0) / 1000),
      kb = row.kb, hk = row.hk, deaths = row.deaths, honor = row.honor,
      rep = self:Rep(),
    }
    -- one post per group (guild members in the same battleground)
    ns.Group.Share("B:" .. keys[1], function()
      local names = ns.Group.InGroup() and ns.Group.PartyText() or nil
      data.group = names
      ns.Emit("bg", data, { priority = true })
    end, "bg")
  end)
end

-- classic: the winner is polled on every scoreboard / status update
function N:Check()
  if self.waiting or not inBattleground() then return end
  local winner = GetBattlefieldWinner and GetBattlefieldWinner()
  if winner == nil then return end
  self:Finish(winner, GetBattlefieldInstanceRunTime and GetBattlefieldInstanceRunTime() or 0)
end

-- Forever / modern client: PVP_MATCH_COMPLETE(winner, duration in seconds)
function N:OnMatchComplete(winner, duration)
  winner = tonumber(winner)
  if winner == nil then return end
  local secs = tonumber(duration)
  if (not secs or secs <= 0) and C_PvP and C_PvP.GetActiveMatchDuration then
    local ok, d = pcall(C_PvP.GetActiveMatchDuration)
    secs = ok and tonumber(d) or 0
  end
  self:Finish(winner, (secs or 0) * 1000)
end

function N:Init()
  ns.On("PVP_MATCH_COMPLETE", function(_, winner, duration) N:OnMatchComplete(winner, duration) end)
  ns.On("UPDATE_BATTLEFIELD_STATUS", function() N:Check() end)
  ns.On("UPDATE_BATTLEFIELD_SCORE", function() N:Check() end)
end

function N:Test()
  return { bg = "Warsong Gulch", result = "win", duration = 1234, kb = 7, hk = 31, deaths = 2, honor = 412,
    rep = "Silverwing Sentinels~6~4200~12000" }
end
