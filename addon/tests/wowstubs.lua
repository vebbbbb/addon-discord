-- wowstubs.lua: minimal WoW API emulation for offline tests (luajit).
-- Everything lives in the global `W` (the fake world) so tests can drive it.
local W = {}
_G.W = W

local function noop() end

-- Secret values (modern client): addon code may hold one, but comparing it, indexing it or using it
-- as a table key is an error. The stand-in fails on index / concat / call / compare; Lua 5.1 cannot
-- make `t[secret]` or `secret == "x"` fail, so tests also check that nothing was stored or posted.
local secrets = setmetatable({}, { __mode = "k" })
function W.Secret()
  local s = newproxy(true)
  local mt = getmetatable(s)
  local function refuse() error("attempt to use a secret value", 2) end
  mt.__index, mt.__concat, mt.__call, mt.__lt, mt.__le, mt.__len = refuse, refuse, refuse, refuse, refuse, refuse
  secrets[s] = true
  return s
end
function issecretvalue(v) return v ~= nil and secrets[v] == true end

function W.Reset()
  W.trade = nil
  W.loot, W.candidates, W.offer = {}, {}, nil
  if W.RestoreClassic then W.RestoreClassic() end
  W.spells, W.renown = {}, {}
  W.now = 1000.0                  -- GetTime()
  W.epoch = 1764160000            -- time() at GetTime() == 1000
  W.frames = {}
  W.timers = {}
  W.chat = {}
  W.screenshots = {}              -- { at, time, barcodeShown, chatAlpha }
  W.player = { name = "Testchar", realm = "Testrealm", class = "Warrior", classFile = "WARRIOR", classId = 1,
    level = 20, faction = "Alliance" }
  W.zone, W.subzone = "Elwynn Forest", "Goldshire"
  W.target = nil                  -- { name, hostile, guid, classification, level, dead, tapDenied }
  W.units = {}                    -- other unit tokens (mouseover, nameplate1...) -> same shape
  W.achievements = {}             -- id -> localized name
  W.achievementCategory = {}      -- id -> category id
  W.categories = {}               -- category id -> { title, parent }
  W.lock = nil                    -- raid lockout: { done = n, bosses = { { name, killed } } }
  W.instance = nil                -- { name, type ("party"/"raid"), mapId }
  W.popups = {}                   -- question frame shown: { which, arg1 }
  W.quest = nil                   -- { id, title, rewards = {links}, choices = {links}, spell, tagID, tagName }
  W.skills = {}                   -- list of { name, rank, header }
  W.talentGroups = 1
  W.party = {}                    -- names of party1..4
  W.raidSize = 0
  W.sent = {}
  W.lockdown = false              -- C_ChatInfo.InChatMessagingLockdown(): sends return 11
  W.inCombat = false                     -- addon messages sent: { prefix, msg, channel }
  W.stats = {}                    -- GetStatistic(id) values
  W.pvpRank = 0
  W.hiddenPopups = {}
  W.bags = {}
  W.bound = {}
  W.items = {}                    -- link or id -> { name, quality } ; missing = uncached
  W.factions = {}                 -- list of { name, standingID, isHeader, hasRep, factionID }
  W.bg = { winner = nil, status = {}, scores = {}, runtime = 0, instance = { false, "none" } }
  W.screenSize = { 1920, 1080 }
  W.unknownEvents = { NOT_A_REAL_EVENT = true, LEGACY_POINTS_UPDATED = true, LEGACY_CHALLENGE_COMPLETED = true,
    CHALLENGE_COMPLETED = true, CRITERIA_EARNED = true }
  W.screenshotError = nil

  NavtokDiscordDB = nil
  SlashCmdList = {}
  SLASH_NAVTOK1 = nil

  -- chat frames
  NUM_CHAT_WINDOWS = 3
  for i = 1, 3 do
    _G["ChatFrame" .. i] = W.NewFrame("Frame", "ChatFrame" .. i)
    _G["ChatFrame" .. i .. "Tab"] = W.NewFrame("Frame", "ChatFrame" .. i .. "Tab")
    _G["ChatFrame" .. i .. "EditBox"] = W.NewFrame("Frame", "ChatFrame" .. i .. "EditBox")
  end
  GeneralDockManager = W.NewFrame("Frame", "GeneralDockManager")
  DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) W.chat[#W.chat + 1] = msg end }
  UIParent = W.NewFrame("Frame", "UIParent")
  WorldFrame = W.NewFrame("Frame", "WorldFrame")
end

-------------------------------------------------------------------------------
-- Frames and textures
-------------------------------------------------------------------------------
local FrameMT = {}
-- unknown widget methods (UI templates: SetText, SetChecked, EnableMouse, ...) are no-ops
FrameMT.__index = function(_, k)
  local v = rawget(FrameMT, k)
  if v ~= nil then return v end
  -- only method-like names (SetText, EnableMouse...); fields such as parent/text stay nil
  if type(k) == "string" and k:match("^[A-Z][a-z]+[A-Z]") then return function() end end
end

function W.NewFrame(ftype, name, parent)
  local f = setmetatable({ ftype = ftype, name = name, parent = parent, shown = true, alpha = 1, scale = 1,
    scripts = {}, events = {}, points = {}, textures = {} }, FrameMT)
  W.frames[#W.frames + 1] = f
  if name then _G[name] = f end
  return f
end

function FrameMT:SetScript(k, fn) self.scripts[k] = fn end
function FrameMT:GetScript(k) return self.scripts[k] end
function FrameMT:RegisterEvent(e)
  if W.unknownEvents[e] then error("Attempt to register unknown event \"" .. e .. "\"") end
  self.events[e] = true
end
function FrameMT:UnregisterEvent(e) self.events[e] = nil end
-- unit events: only the given units reach the handler (like the real RegisterUnitEvent)
function FrameMT:RegisterUnitEvent(e, ...)
  if W.unknownEvents[e] then error("Attempt to register unknown event \"" .. e .. "\"") end
  self.events[e] = true
  self.unitFilter = self.unitFilter or {}
  self.unitFilter[e] = {}
  for _, u in ipairs({ ... }) do self.unitFilter[e][u] = true end
end
function FrameMT:Show() self.shown = true end
function FrameMT:Hide() self.shown = false end
function FrameMT:IsShown() return self.shown end
function FrameMT:IsProtected() return self.protected or false end
function FrameMT:SetAlpha(a) self.alpha = a end
function FrameMT:GetAlpha() return self.alpha end
function FrameMT:SetScale(s) self.scale = s end
function FrameMT:GetScale() return self.scale end
function FrameMT:GetEffectiveScale() return self.scale end
function FrameMT:SetSize(w, h) self.w, self.h = w, h end
function FrameMT:SetPoint(...) self.points[#self.points + 1] = { ... } end
function FrameMT:ClearAllPoints() self.points = {} end
function FrameMT:GetPoint(i)
  local p = self.points[i or 1]
  if p then return p[1], p[2], p[3], p[4], p[5] end
end
function FrameMT:GetParent() return self.parent end
function FrameMT:GetChildren()
  local out = {}
  for _, f in ipairs(W.frames) do
    if f.parent == self and f.ftype ~= "Texture" and f.ftype ~= "FontString" then out[#out + 1] = f end
  end
  return unpack(out)
end
function FrameMT:SetAllPoints() end
function FrameMT:SetText(t) self.label = t end
function FrameMT:GetText() return self.label end
function FrameMT:SetChecked(v) self.checked = v and true or false end
function FrameMT:GetChecked() return self.checked end
function FrameMT:SetEnabled(v) self.enabled = v and true or false end
function FrameMT:SetWidth(w) self.w = w end
function FrameMT:SetFrameStrata(s) self.strata = s end
function FrameMT:SetFrameLevel(l) self.level = l end
function FrameMT:SetClampedToScreen() end
function FrameMT:CreateFontString(_, _, font)
  local fs = W.NewFrame("FontString", nil, self)
  fs.font = font
  fs.SetText = function(self, t) self.text = t end
  return fs
end
function FrameMT:CreateTexture()
  local t = W.NewFrame("Texture")
  t.SetColorTexture = function(tex, r, g, b, a) tex.color = { r, g, b, a } end
  self.textures[#self.textures + 1] = t
  return t
end

function CreateFrame(ftype, name, parent) return W.NewFrame(ftype, name, parent) end
function FrameMT:GetName() return self.name end
function FrameMT:GetObjectType() return self.ftype end
function EnumerateFrames(after)
  local idx = 0
  if after then
    for i, f in ipairs(W.frames) do if f == after then idx = i break end end
  end
  for i = idx + 1, #W.frames do
    if W.frames[i].ftype ~= "Texture" then return W.frames[i] end
  end
end

-------------------------------------------------------------------------------
-- Clock, timers, events
-------------------------------------------------------------------------------
function GetTime() return W.now end
function time() return W.epoch + math.floor(W.now - 1000) end
function date(fmt, t) return os.date(fmt, t or time()) end

C_Timer = {
  After = function(delay, fn) W.timers[#W.timers + 1] = { at = W.now + delay, fn = fn } end,
}

-- Runs one rendered frame: timers that are due, then every OnUpdate script.
function W.Frame(dt)
  dt = dt or (1 / 60)
  W.now = W.now + dt
  local due = {}
  for i = #W.timers, 1, -1 do
    if W.now >= W.timers[i].at then
      due[#due + 1] = table.remove(W.timers, i)
    end
  end
  for i = #due, 1, -1 do due[i].fn() end
  for _, f in ipairs(W.frames) do
    local s = f.scripts.OnUpdate
    if s and f.shown ~= false then s(f, dt) end -- like WoW: hidden frames get no OnUpdate
  end
end

function W.Advance(seconds)
  local frames = math.max(1, math.floor(seconds * 60 + 0.5))
  for _ = 1, frames do W.Frame(1 / 60) end
end

function W.Fire(event, ...)
  for _, f in ipairs(W.frames) do
    local only = f.unitFilter and f.unitFilter[event]
    if f.events[event] and f.scripts.OnEvent and (not only or only[(...)]) then f.scripts.OnEvent(f, event, ...) end
  end
end

-------------------------------------------------------------------------------
-- Game API
-------------------------------------------------------------------------------
local function U(unit)
  if unit == "target" then return W.target end
  return W.units[unit]
end
function UnitName(unit)
  if unit == "player" then return W.player.name, nil end
  local p = unit:match("^party(%d)$")
  if p then return W.party[tonumber(p)] end
  local u = U(unit)
  return u and u.name
end
function UnitExists(unit)
  local p = unit:match("^party(%d)$")
  if p then return W.party[tonumber(p)] ~= nil end
  return unit == "player" or U(unit) ~= nil
end
function UnitCanAttack(_, unit) local u = U(unit) return u and u.hostile or false end
function UnitIsPlayer(unit) local u = U(unit) return unit == "player" or (u and u.player) or false end
function UnitGUID(unit) local u = U(unit) return u and u.guid end
function UnitClassification(unit) local u = U(unit) return u and (u.classification or "normal") end
function UnitIsDead(unit) local u = U(unit) return u and u.dead or false end
function UnitIsTapDenied(unit) local u = U(unit) return u and u.tapDenied or false end
function GetAchievementInfo(id)
  local n = W.achievements[id]
  if not n then return nil end
  return id, n, 0, true
end
function UnitClass(unit)
  local u = unit and unit ~= "player" and U(unit)
  if u and u.classFile then return u.classFile, u.classFile, 0 end
  return W.player.class, W.player.classFile, W.player.classId
end
function UnitLevel(unit)
  if unit == nil or unit == "player" then return W.player.level end
  local u = U(unit)
  return u and u.level or 0
end
function UnitFactionGroup() return W.player.faction, W.player.faction end
function GetRealmName() return W.player.realm end
function GetRealZoneText() return W.zone end
function GetZoneText() return W.zone end
function GetSubZoneText() return W.subzone end
function GetBuildInfo() return "1.60.1", "99999", "Nov 1 2026", 16001 end
function GetPhysicalScreenSize() return W.screenSize[1], W.screenSize[2] end
function GetScreenWidth() return 1024 end
function GetScreenHeight() return 768 end
function GetCVar() return nil end
function IsInInstance()
  if W.instance then return true, W.instance.type end
  return W.bg.instance[1], W.bg.instance[2]
end
function GetInstanceInfo()
  local i = W.instance
  if not i then return GetRealZoneText(), "none", 0, "", 0, 0, false, 0 end
  return i.name, i.type, 1, "Normal", 5, 0, false, i.mapId
end
function GetInstanceLockTimeRemaining()
  local l = W.lock
  if not l then return 0, false, 0, 0 end
  return 3600, false, #l.bosses, l.done
end
function GetInstanceLockTimeRemainingEncounter(i)
  local b = W.lock and W.lock.bosses[i]
  if b then return b[1], "", b[2] and true or false, false end
end
function UnitIsDeadOrGhost(unit) return unit == "player" and W.player.dead or false end
-- NAVTOK's own question frame (NavtokDiscordAsk): showing it is recorded in W.popups, hiding a
-- frame that holds a run in W.hiddenPopups
local plainShow, plainHide = FrameMT.Show, FrameMT.Hide
function FrameMT:Show()
  if self.name == "NavtokDiscordAsk" and self.run then
    W.popups[#W.popups + 1] = { which = "NAVTOK_DUNGEON_DONE", arg1 = self.run.instance, run = self.run }
  end
  plainShow(self)
end
function FrameMT:Hide()
  if self.name == "NavtokDiscordAsk" and self.run and self.shown then
    W.hiddenPopups[#W.hiddenPopups + 1] = "NAVTOK_DUNGEON_DONE"
  end
  plainHide(self)
end
-- clicks a button of the question frame: "accept" (Yes) or "cancel" (No)
function W.ClickPopup(button)
  local f = _G.NavtokDiscordAsk
  local b = button == "accept" and f.yes or f.no
  b.scripts.OnClick(b)
end
function GetQuestID() return W.quest and W.quest.id end
function GetTitleText() return W.quest and W.quest.title end
function GetNumQuestRewards() return W.quest and #(W.quest.rewards or {}) or 0 end
function GetNumQuestChoices() return W.quest and #(W.quest.choices or {}) or 0 end
function GetQuestItemLink(kind, i)
  local q = W.quest
  if not q then return nil end
  return (kind == "reward" and q.rewards or q.choices or {})[i]
end
function GetRewardSpell() if W.quest and W.quest.spell then return "Interface\\Icons\\x", W.quest.spell end end
function GetQuestTagInfo() if W.quest then return W.quest.tagID, W.quest.tagName end end
function GetQuestReward(choice) if W.hooks.GetQuestReward then W.hooks.GetQuestReward(choice) end end
function GetNumSkillLines() return #W.skills end
function GetSkillLineInfo(i) local s = W.skills[i] return s.name, s.header or false, true, s.rank end
function GetNumTalentGroups() return W.talentGroups end
function IsInGroup() return #W.party > 0 or W.raidSize > 0 end
function IsInRaid() return W.raidSize > 0 end
function GetNumGroupMembers() return W.raidSize > 0 and W.raidSize or (#W.party > 0 and #W.party + 1 or 0) end
function Ambiguate(name) return (name:gsub("%-.*$", "")) end
C_ChatInfo = {
  RegisterAddonMessagePrefix = function() return true end,
  SendAddonMessage = function(prefix, msg, channel)
    if W.lockdown then return 11 end -- Enum.SendAddonMessageResult.AddOnMessageLockdown
    W.sent[#W.sent + 1] = { prefix, msg, channel }
    return 0
  end,
  InChatMessagingLockdown = function() return W.lockdown end,
}
-- a message from another group member's NAVTOK
function W.AddonMsg(sender, msg) W.Fire("CHAT_MSG_ADDON", "NAVTOK", msg, "PARTY", sender .. "-Testrealm") end
function GetStatistic(id) return W.stats[id] or "--" end
-- modern client / Forever: C_PvP match API (PVPMatchResults in Blizzard's camelot UI)
C_PvP = {
  GetScoreInfoByPlayerGuid = function() return W.bg.modernScore end,
  GetActiveMatchDuration = function() return W.bg.modernDuration or 0 end,
}
function GetBattlefieldArenaFaction() return W.bg.myFaction end
function UnitPVPRank() return W.pvpRank end
-- Blizzard's GetText(key, gender): the localized global string, here "<key>/<gender>"
function GetText(key, gender) return key .. "/" .. tostring(gender) end
function UnitSex() return 2 end
Enum = Enum or {}
Enum.PvPRanks = { Rank_1 = 5 }
function GetPVPRankInfo(rank) return "Rank" .. rank .. "Name", rank - 4 end
function GetAchievementCategory(id) return W.achievementCategory[id] or -1 end
function GetCategoryInfo(cat) local c = W.categories[cat] if c then return c.title, c.parent end end

function Screenshot()
  if W.screenshotError then error(W.screenshotError) end
  local bc = _G.NavtokDiscordBarcode
  W.screenshots[#W.screenshots + 1] = {
    at = W.now, time = time(), barcodeShown = bc and bc:IsShown() or false,
    chatAlpha = ChatFrame1:GetAlpha(),
  }
end

function GetItemInfo(link)
  local id = tonumber(tostring(link):match("item:(%d+)")) or tonumber(link)
  local it = W.items[id]
  if not it then return nil end
  return it.name, link, it.quality, 60, 60, "Armor", "Plate", 1, it.equipLoc or "INVTYPE_CHEST", nil, it.sellPrice
end
function GetItemStats(link)
  local id = tonumber(tostring(link):match("item:(%d+)")) or tonumber(link)
  local it = W.items[id]
  return it and it.stats or nil
end
-- modern tooltip API: lines from W.items[id].tooltip (list of strings); "Equip:" lines get the
-- ItemSpellTriggerOnEquip type
ITEM_SPELL_TRIGGER_ONEQUIP = "Equip:"
-- real value from Blizzard's TooltipInfoSharedDocumentation (forever branch); TooltipUtil.SurfaceArgs is
-- optional in the addon (not found in the forever branch sources), so the stub has none
Enum = Enum or {}
Enum.TooltipDataLineType = { ItemSpellTriggerOnEquip = 45 }
C_TooltipInfo = { GetHyperlink = function(link)
  local id = tonumber(tostring(link):match("item:(%d+)")) or tonumber(link)
  local it = W.items[id]
  if not (it and it.tooltip) then return nil end
  local lines = {}
  for i, t in ipairs(it.tooltip) do
    lines[i] = { leftText = t, type = t:find("^Equip:") and 45 or 0 }
  end
  return { lines = lines }
end }
function IsEquippableItem(link)
  local id = tonumber(tostring(link):match("item:(%d+)")) or tonumber(link)
  local it = W.items[id]
  if not it then return nil end
  return (it.equipLoc or "INVTYPE_CHEST") ~= ""
end
W.hooks = {}
-- like the real one, several hooks on the same function all run (in the order they were added)
local function addHook(name, fn)
  local prev = W.hooks[name]
  W.hooks[name] = prev and function(...) prev(...) fn(...) end or fn
end
function hooksecurefunc(a, b, c)
  if type(a) == "table" then addHook("C_Container." .. b, c) else addHook(a, b) end
end
W.bags = {}          -- [bag][slot] = link
W.equipped = {}      -- [slot] = link
W.cursor = nil       -- link on the cursor
-- vendor: W.merchant[index] = { link, costs = { { value, link } ... } }
W.merchant = {}
function BuyMerchantItem(index, qty) if W.hooks.BuyMerchantItem then W.hooks.BuyMerchantItem(index, qty) end end
-- merchant tooltip: W.merchant[index].tooltip = list of lines; price in copper
function debugprofilestop() return W.now * 1000 end
C_AddOnProfiler = { GetAddOnMetric = function(_, metric) return W.profiler and W.profiler[metric] or 0 end }
Enum = Enum or {}
Enum.AddOnProfilerMetric = { SessionAverageTime = 0, RecentAverageTime = 1, PeakTime = 4, CountTimeOver1Ms = 5,
  CountTimeOver5Ms = 6, CountTimeOver10Ms = 7 }
-- group loot method: W.lootMethod = 2 is Master Looter (Enum.LootMethod.Masterlooter)
W.lootMethod = 0
Enum = Enum or {}
Enum.LootMethod = { Freeforall = 0, Masterlooter = 2 }
C_PartyInfo = { GetLootMethod = function() return W.lootMethod end }
-- master looter: W.loot = { link, ... }, W.candidates = { name, ... }
W.loot, W.candidates = {}, {}
function GetNumLootItems() return #W.loot end
function GetLootSlotLink(i) return W.loot[i] end
function GetLootSlotInfo(i) if W.loot[i] then return 1, "x", 1, nil, 3 end end
function GetMasterLootCandidate(_, i) return W.candidates[i], "Mage", "MAGE" end
function GiveMasterLoot(slot, i) if W.hooks.GiveMasterLoot then W.hooks.GiveMasterLoot(slot, i) end end
-- trade window: W.offer = { mine = { {link, count} }, theirs = {...}, money = copper, gotMoney = copper }
ERR_TRADE_COMPLETE = "Trade complete."
W.offer = nil
local function offered(which, i) return W.offer and W.offer[which] and W.offer[which][i] end
function GetTradePlayerItemLink(i) local o = offered("mine", i) return o and o[1] end
function GetTradePlayerItemInfo(i) local o = offered("mine", i) if o then return "x", 1, o[2] or 1 end end
function GetTradeTargetItemLink(i) local o = offered("theirs", i) return o and o[1] end
function GetTradeTargetItemInfo(i) local o = offered("theirs", i) if o then return "x", 1, o[2] or 1 end end
function GetPlayerTradeMoney() return W.offer and W.offer.money or 0 end
function GetTargetTradeMoney() return W.offer and W.offer.gotMoney or 0 end
C_MerchantFrame = { GetItemInfo = function(index)
  local m = W.merchant[index]
  return m and { name = "x", price = m.price or 0, hasExtendedCost = m.costs and #m.costs > 0 or false } or nil
end }
ITEM_REQ_REPUTATION = "Requires %s - %s"
C_TooltipInfo = C_TooltipInfo or {}
C_TooltipInfo.GetMerchantItem = function(index)
  local m = W.merchant[index]
  if not (m and m.tooltip) then return nil end
  local lines = {}
  for i, t in ipairs(m.tooltip) do lines[i] = { leftText = t, type = 0 } end
  return { lines = lines }
end
function GetMerchantItemLink(index) return W.merchant[index] and W.merchant[index].link end
function GetMerchantItemCostInfo(index) return W.merchant[index] and #(W.merchant[index].costs or {}) or 0 end
function GetMerchantItemCostItem(index, i)
  local c = W.merchant[index] and W.merchant[index].costs and W.merchant[index].costs[i]
  if c then return "Interface\\Icons\\x", c.value, c.link end
end
function UseContainerItem(bag, slot) if W.hooks.UseContainerItem then W.hooks.UseContainerItem(bag, slot) end end
function GetContainerItemLink(bag, slot) return W.bags[bag] and W.bags[bag][slot] end
W.bound = {}         -- [itemID] = true when the bag copy is soulbound
function GetContainerNumSlots(bag) return W.bags[bag] and 16 or 0 end
function GetContainerItemInfo(bag, slot)
  local link = W.bags[bag] and W.bags[bag][slot]
  if not link then return nil end
  local id = tonumber(link:match("item:(%d+)"))
  return nil, 1, false, 3, false, false, link, false, false, id, W.bound[id] and true or false
end
function GetInventoryItemLink(_, slot) return W.equipped[slot] end
function GetCursorInfo() if W.cursor then return "item", tonumber(W.cursor:match("item:(%d+)")), W.cursor end end
function GetItemInfoInstant(link)
  local id = tonumber(tostring(link):match("item:(%d+)")) or tonumber(link)
  local it = W.items[id]
  return id, nil, nil, it and it.equipLoc or "INVTYPE_CHEST", nil, it and it.classID or 4, it and it.subclassID or 1
end
W.rollItems = {}
function RollOnLoot(rollID, rollType) if W.hooks.RollOnLoot then W.hooks.RollOnLoot(rollID, rollType) end end
function GetLootRollItemLink(rollID) return W.rollItems[rollID] end

function GetNumFactions() return #W.factions end
function GetFactionInfo(i)
  local f = W.factions[i]
  if not f then return nil end
  return f.name, "", f.standingID, 0, 0, 0, false, false, f.isHeader or false, false, f.hasRep or false,
    false, false, f.factionID
end

MAX_BATTLEFIELD_QUEUES = 3
function GetBattlefieldStatus(i)
  local s = W.bg.status[i]
  if not s then return "none", nil, 0 end
  return s.status, s.map, s.instanceID
end
function GetBattlefieldWinner() return W.bg.winner end
function GetNumBattlefieldScores() return #W.bg.scores end
function GetBattlefieldScore(i)
  local s = W.bg.scores[i]
  return s.name, s.kb, s.hk, s.deaths, s.honor, s.faction
end
function GetBattlefieldInstanceRunTime() return W.bg.runtime end
function RequestBattlefieldScoreData() W.bg.requested = (W.bg.requested or 0) + 1 end

-- GlobalStrings
LOOT_ITEM_SELF = "You receive loot: %s."
LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
SKILL_RANK_UP = "Your skill in %s has increased to %d."
LOOT_ROLL_YOU_WON = "You won: %s"
COMBATLOG_HONORGAIN = "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)"
LOOT_ITEM_PUSHED_SELF = "You receive item: %s."
LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %sx%d."
ITEM_CLASSES_ALLOWED = "Classes: %s"
ERR_LEARN_RECIPE_S = "You have learned how to create a new item: %s."
ERR_LEARN_SPELL_S = "You have learned a new spell: %s."
LOOT_ROLL_NEED_SELF = "You have selected Need for: %s"
LOOT_ROLL_ROLLED_NEED = "Need Roll - %d for %s by %s"
YOU = "You"
COMBATLOG_XPGAIN_FIRSTPERSON = "%s dies, you gain %d experience."
COMBATLOG_XPGAIN_FIRSTPERSON_GROUP = "%s dies, you gain %d experience. (+%d group bonus)"
COMBATLOG_XPGAIN_EXHAUSTION1 = "%s dies, you gain %d experience. (%s exp %s bonus)"
for i, l in ipairs({ "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }) do
  _G["FACTION_STANDING_LABEL" .. i] = l
end

-- WoW globals the addon may touch
unpack = unpack or table.unpack
noop()


-- Spells and Forever's legacy renown
W.spells = {}                    -- [spellID] = true when known
function IsPlayerSpell(id) return W.spells[id] == true end
C_MajorFactions = { GetCurrentRenownLevel = function(id) return W.renown and W.renown[id] or 0 end }

-- Forever mode: the modern client has no classic globals for these, only C_ APIs.
local CLASSIC = { "GetItemInfo", "GetItemInfoInstant", "IsEquippableItem", "GetNumFactions", "GetFactionInfo",
  "GetNumSkillLines", "GetSkillLineInfo", "GetQuestTagInfo", "GetNumTalentGroups", "GetContainerNumSlots",
  "GetContainerItemLink", "GetContainerItemInfo", "IsPlayerSpell", "GetItemStats" }
local saved = {}
for _, n in ipairs(CLASSIC) do saved[n] = _G[n] end
function W.RestoreClassic()
  for _, n in ipairs(CLASSIC) do _G[n] = saved[n] end
  C_Item, C_Reputation, C_SkillInfo, C_QuestLog, C_SpellBook, C_Container, GetNumSpecGroups = nil, nil, nil, nil, nil, nil, nil
end
function W.ForeverMode()
  local s = saved
  C_Item = { GetItemInfo = s.GetItemInfo, GetItemInfoInstant = s.GetItemInfoInstant,
    IsEquippableItem = s.IsEquippableItem, GetItemStats = s.GetItemStats }
  C_Reputation = {
    GetNumFactions = s.GetNumFactions,
    GetFactionDataByIndex = function(i)
      local f = W.factions[i]
      if not f then return nil end
      return { name = f.name, reaction = f.standingID, isHeader = f.isHeader or false,
        isHeaderWithRep = f.hasRep or false, factionID = f.factionID }
    end,
  }
  C_SkillInfo = {
    GetNumSkillLines = s.GetNumSkillLines,
    GetSkillLineInfo = function(i)
      local sk = W.skills[i]
      return sk and { name = sk.name, isHeader = sk.header or false, rank = sk.rank }
    end,
  }
  C_QuestLog = { GetQuestTagInfo = function()
    if W.quest and W.quest.tagID then return { tagID = W.quest.tagID, tagName = W.quest.tagName } end
  end }
  C_SpellBook = { IsSpellKnown = function(id) return W.spells[id] == true end }
  C_Container = { GetContainerNumSlots = s.GetContainerNumSlots, GetContainerItemLink = s.GetContainerItemLink,
    GetContainerItemInfo = function(bag, slot)
      local link = W.bags[bag] and W.bags[bag][slot]
      if not link then return nil end
      local id = tonumber(link:match("item:(%d+)"))
      return { itemID = id, hyperlink = link, isBound = W.bound[id] and true or false }
    end }
  GetNumSpecGroups = s.GetNumTalentGroups
  for _, n in ipairs(CLASSIC) do _G[n] = nil end
end

-- Professions window (C_TradeSkillUI): W.trade = { ready, prof = {professionName, skillLevel,
-- maxSkillLevel}, recipes = { [id] = {name, learned, item, itemID, dummy} }, linked, guild, npc }
W.trade = nil
C_TradeSkillUI = {
  IsTradeSkillReady = function() return W.trade and W.trade.ready or false end,
  IsTradeSkillLinked = function() return W.trade and W.trade.linked or false end,
  IsTradeSkillGuild = function() return W.trade and W.trade.guild or false end,
  IsNPCCrafting = function() return W.trade and W.trade.npc or false end,
  GetBaseProfessionInfo = function() return W.trade and W.trade.prof end,
  GetFilteredRecipeIDs = function()
    local ids = {}
    for id in pairs(W.trade and W.trade.recipes or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
  end,
  GetRecipeInfo = function(id)
    local r = W.trade and W.trade.recipes[id]
    if not r then return nil end
    return { recipeID = id, name = r.name, learned = r.learned ~= false, isDummyRecipe = r.dummy or false }
  end,
  GetRecipeOutputItemData = function(id)
    local r = W.trade and W.trade.recipes[id]
    if not (r and r.item) then return nil end
    return { itemID = r.itemID, hyperlink = "|cffffffff|Hitem:" .. tostring(r.itemID) .. "|h[" .. r.item .. "]|h|r" }
  end,
  GetProfessionInfoByRecipeID = function() return W.trade and W.trade.prof end,
}

function InCombatLockdown() return W.inCombat end

return W
