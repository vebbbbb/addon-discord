-- Notifiers/Loot.lua: epic (or better) items looted by the player, and EVERYTHING the player
-- WINS ON A NEED ROLL (any item, any quality; settings.needMinQuality can raise the bar).
-- CHAT_MSG_LOOT is matched against patterns built from LOOT_ITEM_SELF(_MULTIPLE); items that are
-- not cached yet are resolved via GET_ITEM_INFO_RECEIVED (link colour as last resort).
-- Need: RollOnLoot(rollID, 1) is hooked (plus "You have selected Need for: X" as a fallback);
-- "You won: X" for such an item posts it with roll = "need" (and the roll value when the
-- "Need Roll - 87 for X by You" message was seen). Its "You receive loot" line is not posted again.
local _, ns = ...
local N = ns.NewNotifier("loot")

N.pending = {}      -- itemID -> { link, count, since }
N.RESOLVE_TIMEOUT = 5
N.needs = {}        -- itemID -> GetTime() when the player chose Need
N.rollValues = {}   -- itemID -> the player's need roll
N.wonByNeed = {}    -- itemID -> GetTime() of a posted need win (suppresses the receive message)
N.NEED_TTL = 600

-- link colour -> quality, used only when GetItemInfo never answers
local COLOR_QUALITY = {
  ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3,
  ["a335ee"] = 4, ["ff8000"] = 5, ["e6cc80"] = 6, ["00ccff"] = 7,
}

function N:BuildPatterns()
  self.patterns = {}
  if LOOT_ITEM_SELF_MULTIPLE then
    self.patterns[#self.patterns + 1] = { pattern = ns.FormatToPattern(LOOT_ITEM_SELF_MULTIPLE), multiple = true }
  end
  if LOOT_ITEM_SELF then
    self.patterns[#self.patterns + 1] = { pattern = ns.FormatToPattern(LOOT_ITEM_SELF), multiple = false }
  end
  -- "You receive item: X" (trades, quest rewards, mail, vendors): only used right after a trade
  self.pushed = {}
  if LOOT_ITEM_PUSHED_SELF_MULTIPLE then
    self.pushed[#self.pushed + 1] = { pattern = ns.FormatToPattern(LOOT_ITEM_PUSHED_SELF_MULTIPLE), multiple = true }
  end
  if LOOT_ITEM_PUSHED_SELF then
    self.pushed[#self.pushed + 1] = { pattern = ns.FormatToPattern(LOOT_ITEM_PUSHED_SELF), multiple = false }
  end
end

N.TRADE_WINDOW = 8 -- seconds after both sides accepted a trade in which "You receive item" is a trade

-- Returns link, count for a "You receive item" message that arrives right after a completed trade.
function N:ParseTraded(msg)
  if not (self.tradeAt and GetTime() - self.tradeAt <= self.TRADE_WINDOW) then return end
  if not self.pushed then self:BuildPatterns() end
  for _, p in ipairs(self.pushed) do
    local link, count = msg:match(p.pattern)
    if link then return link, p.multiple and tonumber(count) or 1 end
  end
end

-- Returns link, count for a loot message about the player, or nil.
function N:Parse(msg)
  if not self.patterns then self:BuildPatterns() end
  for _, p in ipairs(self.patterns) do
    local link, count = msg:match(p.pattern)
    if link then
      return link, p.multiple and tonumber(count) or 1
    end
  end
end

local function itemIdOf(link)
  return tonumber(link:match("item:(%d+)"))
end

N.REMEMBER = 24 * 3600 -- seconds a posted loot item is remembered (no "Equipped" post for it)

-- Remembers items posted as loot (per character, survives /reload), so equipping one of them
-- does not post a second time (Notifiers/Equip.lua).
function N.Remember(itemId)
  if not (itemId and ns.char) then return end
  local t = ns.char.lootPosted or {}
  ns.char.lootPosted = t
  local now = time()
  t[itemId] = now
  for id, at in pairs(t) do
    if now - at > N.REMEMBER then t[id] = nil end
  end
end

function N.WasPosted(itemId)
  local t = ns.char and ns.char.lootPosted
  local at = t and itemId and t[itemId]
  return at ~= nil and time() - at <= N.REMEMBER
end

-- Roll patterns are not anchored at the start: Forever's chat shows them as "[Loot]: You won: X".
local function pattern(global)
  local fmt = _G[global]
  if type(fmt) == "string" then return (ns.FormatToPattern(fmt):gsub("^%^", "")) end
end

-- "Veb" and "Veb Ragnvaldjord" (Forever shows surnames in roll messages) are the same player.
local function isMe(who)
  if type(who) ~= "string" then return false end
  local me = ns.playerName or ""
  return who == me or who:sub(1, #me + 1) == me .. " " or who:sub(1, #me + 1) == me .. "-"
    or who == (YOU or "You") or who == "you"
end

function N:RollPatterns()
  if self.rollPats then return self.rollPats end
  local p = { won = {}, needSelf = {}, rolled = {} }
  -- "You won: X" (and the newer "You won: X (Need - 87)" variants with the roll included)
  for _, g in ipairs({ "LOOT_ROLL_YOU_WON_NO_SPAM_NEED", "LOOT_ROLL_YOU_WON" }) do
    local pat = pattern(g)
    if pat then p.won[#p.won + 1] = { pattern = pat, need = g:find("NEED") ~= nil } end
  end
  p.needSelf[#p.needSelf + 1] = pattern("LOOT_ROLL_NEED_SELF")
  p.rolled[#p.rolled + 1] = pattern("LOOT_ROLL_ROLLED_NEED")
  self.rollPats = p
  return p
end

function N:MarkNeed(link)
  local id = link and itemIdOf(link)
  if id then self.needs[id] = GetTime() end
end

-- Handles roll related loot messages; returns true when the message was one of them.
function N:HandleRoll(msg)
  local p = self:RollPatterns()
  for _, pat in ipairs(p.needSelf) do
    local link = msg:match(pat)
    if link then self:MarkNeed(link) return true end
  end
  for _, pat in ipairs(p.rolled) do
    -- "Need Roll - %d for %s by %s"
    local roll, link, who = msg:match(pat)
    if roll and link then
      local id = itemIdOf(link)
      if id and isMe(who) then
        self.rollValues[id] = tonumber(roll)
      end
      return true
    end
  end
  for _, w in ipairs(p.won) do
    local link, roll = msg:match(w.pattern)
    if link then
      if w.need then self:MarkNeed(link) end
      local id = itemIdOf(link)
      if roll and id then self.rollValues[id] = tonumber(roll) end
      self:Won(link)
      return true
    end
  end
  return false
end

local function needMinQuality()
  return tonumber((ns.settings or ns.DEFAULTS).needMinQuality) or 3
end

local function listed(list, id, name)
  if not list then return false end
  if id and list.ids and list.ids[id] then return true end
  if name then
    local lower = name:lower()
    for _, n in ipairs(list.names or {}) do
      if n:lower() == lower then return true end
    end
    for _, p in ipairs(list.patterns or {}) do
      if lower:find(p:lower(), 1, true) then return true end
    end
  end
  return false
end

function N.IsRecipe(link, name)
  local _, _, _, _, _, classID = ns.API.ItemInfoInstant(link)
  if classID == 9 then return true end
  for _, p in ipairs(ns.Data.RecipePrefixes or {}) do
    if name and name:sub(1, #p) == p then return true end
  end
  return false
end

-- Should a Need win be posted? Returns post (boolean), reason (for /navtok probe loot).
function N.NeedDecision(link, id, name, quality)
  if listed(ns.Data.NeedIgnore, id, name) then return false, "ignored (Data/NeedIgnore.lua)" end
  if N.IsRecipe(link, name) then return true, "recipe" end
  if listed(ns.Data.NeedAllow, id, name) then return true, "allowlist" end
  if (quality or 0) >= needMinQuality() then return true, "quality" end
  return false, "below needMinQuality " .. needMinQuality()
end

-- byHistory = true: the loot history already says it was a Need win (no chat marks needed).
function N:Won(link, rollValue, byHistory)
  local id = itemIdOf(link)
  if not id then return end
  if self.wonByNeed[id] and GetTime() - self.wonByNeed[id] < 30 then return end -- already posted
  local at = self.needs[id]
  if not byHistory and (not at or GetTime() - at > self.NEED_TTL) then return end -- not won by need
  self.needs[id] = nil
  if rollValue then self.rollValues[id] = rollValue end
  local name, _, quality = ns.API.ItemInfo(link)
  if quality == nil then
    local color = link:match("|c%x%x(%x%x%x%x%x%x)")
    quality = color and ({ ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4,
      ["ff8000"] = 5, ["e6cc80"] = 6, ["00ccff"] = 7 })[color:lower()]
  end
  local itemName = name or link:match("%[(.-)%]")
  local post, why = N.NeedDecision(link, id, itemName, quality)
  self:ProbeItem("won", link, id, itemName, quality, why)
  self.wonByNeed[id] = GetTime() -- also when not posted: the "You receive loot" line is not posted either
  if not post then return end
  if ns.Emit("loot", {
    itemId = id, quality = quality or 1, count = 1,
    item = name or link:match("%[(.-)%]") or ("item " .. id),
    roll = "need", rollValue = self.rollValues[id], gear = N.GearText(link), stats = ns.API.StatsText(link),
  }, { kind = "need" }) then
    N.Remember(id)
  end
  self.rollValues[id] = nil
end

N.GearText = ns.API.GearText

local function minQuality()
  return tonumber((ns.settings or ns.DEFAULTS).lootMinQuality) or 4
end

-- Should a "You receive loot" item be posted? Epic and better always. While the group uses Master Loot,
-- an item the master looter hands out counts like a won roll: blue and better, minus what
-- Data/NeedIgnore.lua lists (runes, gems, lockboxes ...), recipes always. Returns post, roll ("master"
-- for an item that came through Master Loot).
function N:Decide(link, quality, name)
  local master = ns.API.IsMasterLoot()
  if (quality or 0) >= minQuality() then return true, master and "master" or nil end
  if master and (quality or 0) >= 1 then
    local post = N.NeedDecision(link, itemIdOf(link), name or link:match("%[(.-)%]"), quality)
    if post then return true, "master" end
  end
  return false
end

function N:Post(link, count, quality, name, roll)
  local itemId = itemIdOf(link)
  -- an item handed out by the master looter follows "Need roll wins" when it is below epic, "Epic loot" otherwise
  local kind = (roll == "master" and (quality or 0) < minQuality()) and "need" or nil
  name = name or link:match("%[(.-)%]") or ("item " .. tostring(itemId))
  if ns.Emit("loot", { itemId = itemId, quality = quality, count = count, item = name, roll = roll,
    gear = N.GearText(link), stats = ns.API.StatsText(link) }, { kind = kind }) then
    N.Remember(itemId)
  end
end

function N:Handle(link, count)
  local itemId = itemIdOf(link)
  if not itemId then return end
  if self.wonByNeed[itemId] and GetTime() - self.wonByNeed[itemId] < 120 then
    self.wonByNeed[itemId] = nil
    return -- already posted as a need win
  end
  local name, _, quality = ns.API.ItemInfo(link)
  if quality == nil then
    local waiting = self.pending[itemId]
    self.pending[itemId] = { link = link, count = (waiting and waiting.count or 0) + (count or 1), since = GetTime() }
    ns.After(self.RESOLVE_TIMEOUT, function() self:Timeout(itemId) end)
    return
  end
  local post, roll = self:Decide(link, quality, name)
  if post then self:Post(link, count, quality, name, roll) end
end

function N:OnItemInfo(itemId, success)
  local p = self.pending[itemId]
  if not p then return end
  local name, _, quality = ns.API.ItemInfo(p.link)
  if quality == nil and success ~= false then return end -- still not there, wait for timeout
  self.pending[itemId] = nil
  if quality then
    local post, roll = self:Decide(p.link, quality, name)
    if post then self:Post(p.link, p.count, quality, name, roll) end
  end
  if quality == nil then self:Fallback(itemId, p) end
end

function N:Fallback(_itemId, p)
  local color = p.link:match("|c%x%x(%x%x%x%x%x%x)")
  local quality = color and COLOR_QUALITY[color:lower()]
  if quality then
    local post, roll = self:Decide(p.link, quality)
    if post then self:Post(p.link, p.count, quality, nil, roll) end
  end
end

function N:Timeout(itemId)
  local p = self.pending[itemId]
  if not p then return end
  self.pending[itemId] = nil
  local name, _, quality = ns.API.ItemInfo(p.link)
  if quality then
    local post, roll = self:Decide(p.link, quality, name)
    if post then self:Post(p.link, p.count, quality, name, roll) end
  else
    self:Fallback(itemId, p)
  end
end

-------------------------------------------------------------------------------
-- Loot history (Wrath-style "[Loot]" roll system): the most reliable source when it exists.
-- C_LootHistory.GetItem(i) -> rollID, itemLink, numPlayers, isDone, winnerIdx
-- C_LootHistory.GetPlayerInfo(i, p) -> name, class, rollType (1 = need), roll, isWinner
-------------------------------------------------------------------------------
N.historyDone = {} -- rollID -> true

local function shortName(n) return n and (n:gsub("%-.*$", "")) end

function N:ScanHistory()
  local H = C_LootHistory
  if not (H and H.GetNumItems and H.GetItem and H.GetPlayerInfo) then return end
  local me = ns.playerName
  for i = 1, (H.GetNumItems() or 0) do
    local ok, rollID, link, _, isDone, winnerIdx = pcall(H.GetItem, i)
    if ok and isDone and winnerIdx and link and rollID and not self.historyDone[rollID] then
      local ok2, name, _, rollType, roll = pcall(H.GetPlayerInfo, i, winnerIdx)
      if ok2 then
        self.historyDone[rollID] = GetTime()
        ns.Prune(self.historyDone, 300)
        local who = shortName(name)
        if rollType == 1 and (who == me or (who and me and who:sub(1, #me + 1) == me .. " ")) then
          self:Won(link, tonumber(roll), true)
        end
      end
    end
  end
end

-- Modern loot history (retail-style roll history: "[Loot]" lines, possibly printed by the UI
-- without a chat event). C_LootHistory.GetSortedDropsForEncounter(encounterID) returns drops
-- { lootListID, itemHyperlink, winner = { playerName, roll, state, isSelf } }; state 0/1 = Need
-- (Enum.EncounterLootDropRollState.NeedMainSpec / NeedOffSpec).
local function isNeedState(state)
  local E = Enum and Enum.EncounterLootDropRollState
  if E and E.NeedMainSpec then return state == E.NeedMainSpec or state == E.NeedOffSpec end
  return state == 0 or state == 1
end

function N:ModernDrops(encounterID)
  local H = C_LootHistory
  if not (H and H.GetSortedDropsForEncounter) then return {} end
  local encounters = {}
  if encounterID then
    encounters[1] = encounterID
  elseif H.GetAllEncounterInfos then
    local ok, infos = pcall(H.GetAllEncounterInfos)
    for _, e in ipairs(ok and infos or {}) do encounters[#encounters + 1] = e.encounterID end
  end
  local out = {}
  for _, enc in ipairs(encounters) do
    local ok, drops = pcall(H.GetSortedDropsForEncounter, enc)
    for _, d in ipairs(ok and type(drops) == "table" and drops or {}) do
      out[#out + 1] = { enc = enc, drop = d }
    end
  end
  return out
end

function N:ScanModern(encounterID)
  for _, x in ipairs(self:ModernDrops(encounterID)) do
    local d, w = x.drop, x.drop.winner
    local key = "m" .. tostring(x.enc) .. ":" .. tostring(d.lootListKey or d.lootListID)
    if w and d.itemHyperlink and not self.historyDone[key] then
      self.historyDone[key] = GetTime()
      ns.Prune(self.historyDone, 300)
      if w.isSelf and isNeedState(w.state) then self:Won(d.itemHyperlink, tonumber(w.roll), true) end
    end
  end
end

function N:ProbeModern(encounterID)
  if not (ns.db and ns.db.probeLoot) then return end
  local log = ns.Probe and ns.Probe.Log or ns.Print
  for _, x in ipairs(self:ModernDrops(encounterID)) do
    local d, w = x.drop, x.drop.winner or {}
    log(("history enc=%s drop=%s %s winner=%s state=%s roll=%s self=%s"):format(tostring(x.enc),
      tostring(d.lootListKey or d.lootListID), tostring(d.itemHyperlink):gsub("|", "||"), tostring(w.playerName),
      tostring(w.state), tostring(w.roll), tostring(w.isSelf)))
  end
end

-- `/navtok probe loot`: one line per item rolled on / won, with its ID, ready for Data/NeedIgnore.lua
function N:ProbeItem(what, link, id, name, quality, why)
  if not (ns.db and ns.db.probeLoot) then return end
  local log = ns.Probe and ns.Probe.Log or ns.Print
  if not why and link then
    local post, reason = N.NeedDecision(link, id, name, quality)
    why = (post and "a Need win would post: " or "a Need win would NOT post: ") .. reason
  end
  log(("%s [%s] = true, -- %s (quality %s) -> %s"):format(what, tostring(id), tostring(name), tostring(quality),
    tostring(why)))
end

function N:OnStartRoll(rollID)
  if not (ns.db and ns.db.probeLoot) or not GetLootRollItemLink then return end
  local ok, link = pcall(GetLootRollItemLink, rollID)
  if not ok or not link then return end
  local name, _, quality = ns.API.ItemInfo(link)
  self:ProbeItem("roll", link, itemIdOf(link), name or link:match("%[(.-)%]"), quality)
end

-- `/navtok probe loot`: raw text and event of every loot/roll message (formats differ per client)
function N:ProbeRaw(event, msg)
  if not (ns.db and ns.db.probeLoot) then return end
  local log = ns.Probe and ns.Probe.Log or ns.Print
  log(event .. ": " .. tostring(msg):gsub("|", "||"))
end

function N:Init()
  self:BuildPatterns()
  ns.On("CHAT_MSG_LOOT", function(_, msg)
    msg = msg or ""
    N:ProbeRaw("CHAT_MSG_LOOT", msg)
    if N:HandleRoll(msg) then return end
    local link, count = N:Parse(msg)
    if not link then link, count = N:ParseTraded(msg) end -- an epic received by trade
    if link then N:Handle(link, count) end
  end)
  -- both sides accepted: items received in the next seconds came from the trade
  ns.On("TRADE_ACCEPT_UPDATE", function(_, player, target)
    local function yes(v) return v == true or (tonumber(v) or 0) ~= 0 end
    if yes(player) and yes(target) then N.tradeAt = GetTime() end
  end)
  -- roll messages may arrive on another chat type in Forever
  ns.On("CHAT_MSG_SYSTEM", function(_, msg)
    msg = msg or ""
    if msg:find("Need", 1, true) or msg:find("won", 1, true) or msg:find("Roll", 1, true) then
      N:ProbeRaw("CHAT_MSG_SYSTEM", msg)
    end
    N:HandleRoll(msg)
  end)
  for _, e in ipairs({ "LOOT_HISTORY_ROLL_COMPLETE", "LOOT_HISTORY_FULL_UPDATE", "LOOT_HISTORY_ROLL_CHANGED",
    "LOOT_ROLLS_COMPLETE" }) do
    ns.On(e, function(ev) N:ProbeRaw(ev, "") ns.After(0.2, function() N:ScanHistory() end) end)
  end
  for _, e in ipairs({ "LOOT_HISTORY_UPDATE_DROP", "LOOT_HISTORY_UPDATE_ENCOUNTER" }) do
    ns.On(e, function(ev, encounterID, lootListID)
      N:ProbeRaw(ev, tostring(encounterID) .. " " .. tostring(lootListID))
      ns.After(0.2, function()
        N:ProbeModern(encounterID)
        N:ScanModern(encounterID)
      end)
    end)
  end
  if RollOnLoot then
    ns.Hook("RollOnLoot", function(rollID, rollType)
      if rollType == 1 and GetLootRollItemLink then
        local ok, link = pcall(GetLootRollItemLink, rollID)
        if ok then N:MarkNeed(link) end
      end
    end)
  end
  ns.On("GET_ITEM_INFO_RECEIVED", function(_, itemId, success) N:OnItemInfo(itemId, success) end)
  ns.On("START_LOOT_ROLL", function(_, rollID) N:OnStartRoll(rollID) end)
  -- Forever / modern client: a structured "you won this roll" event, the one Blizzard's own loot
  -- toast uses: LOOT_ITEM_ROLL_WON(itemLink, quantity, rollType, roll, isUpgraded)
  ns.On("LOOT_ITEM_ROLL_WON", function(_, link, _, rollType, roll)
    if tonumber(rollType) == (LOOT_ROLL_TYPE_NEED or 1) and type(link) == "string" then
      N:Won(link, tonumber(roll), true)
    end
  end)
end

function N:Test()
  return { itemId = 19019, quality = 5, count = 1, item = "Thunderfury, Blessed Blade of the Windseeker" }
end
