-- Compat.lua: one place for game API differences. WoW Forever runs on the modern client, where
-- several classic globals do not exist any more (verified against Blizzard's Forever API
-- documentation, build 1.60.1.71139 - see docs/forever-api.md). Every call that differs goes
-- through ns.API: the classic global when it exists, otherwise the modern C_ API.
local _, ns = ...

local A = {}
ns.API = A

-- name, link, quality, itemLevel, minLevel, type, subType, stackCount, equipLoc
function A.ItemInfo(item)
  if not item then return nil end
  if GetItemInfo then return GetItemInfo(item) end
  if C_Item and C_Item.GetItemInfo then return C_Item.GetItemInfo(item) end
end

-- itemID, type, subType, equipLoc, icon, classID, subClassID
function A.ItemInfoInstant(item)
  if not item then return nil end
  if GetItemInfoInstant then return GetItemInfoInstant(item) end
  if C_Item and C_Item.GetItemInfoInstant then return C_Item.GetItemInfoInstant(item) end
end

-- Gear type for a post, locale independent: "<classID>.<subclassID>.<SLOT>", e.g. "2.4.WEAPON"
-- (one-handed mace) or "4.4.CHEST" (plate chest). The companion turns it into words.
function A.GearText(link)
  local _, _, _, equipLoc, _, classID, subID = A.ItemInfoInstant(link)
  classID = tonumber(classID)
  if (classID ~= 2 and classID ~= 4) or type(equipLoc) ~= "string" or equipLoc == "" then return nil end
  local slot = equipLoc:gsub("^INVTYPE_", "")
  return classID .. "." .. (tonumber(subID) or 0) .. "." .. slot
end

-- { ITEM_MOD_*_SHORT / RESISTANCE0_NAME = value } of an item link, nil when the client has no API
function A.ItemStats(link)
  if not link then return nil end
  local ok, t
  if GetItemStats then
    ok, t = pcall(GetItemStats, link)
  elseif C_Item and C_Item.GetItemStats then
    ok, t = pcall(C_Item.GetItemStats, link)
  end
  if ok and type(t) == "table" then return t end
end

-- Classic wording of "Equip:" effects -> compact codes. English client only: lines that do not
-- match are skipped (the post just has fewer effects). The companion knows the codes.
local EFFECTS = {
  { "chance to dodge an attack by (%d+)%%", "DODGE", "%" },
  { "chance to parry an attack by (%d+)%%", "PARRY", "%" },
  { "chance to block attacks with your shield by (%d+)%%", "BLOCK", "%" },
  { "chance to get a critical strike with spells by (%d+)%%", "SCRIT", "%" },
  { "chance to get a critical strike by (%d+)%%", "CRIT", "%" },
  { "chance to hit with spells by (%d+)%%", "SHIT", "%" },
  { "chance to hit by (%d+)%%", "HIT", "%" },
  { "damage and healing done by magical spells and effects by up to (%d+)", "SP", "" },
  { "healing done by spells and effects by up to (%d+)", "HEAL", "" },
  { "[Aa]ttack [Pp]ower by (%d+)", "AP", "" },
  { "[Rr]estores (%d+) mana per 5 sec", "MP5", "" },
  { "[Ii]ncreased [Dd]efense %+?(%d+)", "DEF", "" },
}
A.EFFECTS = EFFECTS

local function plain(text)
  return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- The "Equip: ..." lines of the tooltip, as compact codes ("DODGE1%", "SP25").
function A.EquipEffects(link)
  local out = {}
  if not (link and C_TooltipInfo and C_TooltipInfo.GetHyperlink) then return out end
  local ok, data = pcall(C_TooltipInfo.GetHyperlink, link)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return out end
  local surface = TooltipUtil and TooltipUtil.SurfaceArgs
  if surface then pcall(surface, data) end
  local trigger = ITEM_SPELL_TRIGGER_ONEQUIP or "Equip:"
  local onEquip = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.ItemSpellTriggerOnEquip
  for _, line in ipairs(data.lines) do
    if surface then pcall(surface, line) end
    local text = type(line) == "table" and line.leftText
    if type(text) == "string" then
      text = plain(text)
      if (onEquip and line.type == onEquip) or text:sub(1, #trigger) == trigger then
        for _, e in ipairs(EFFECTS) do
          local v = text:match(e[1])
          if v then out[#out + 1] = e[2] .. v .. e[3] break end
        end
      end
    end
  end
  return out
end

-- Stat order for the post: the first entries survive when the barcode runs out of room.
local STAT_ORDER = {
  { "ITEM_MOD_DAMAGE_PER_SECOND_SHORT", "DPS" }, { "ITEM_MOD_STRENGTH_SHORT", "STR" },
  { "ITEM_MOD_AGILITY_SHORT", "AGI" }, { "ITEM_MOD_INTELLECT_SHORT", "INT" },
  { "ITEM_MOD_SPIRIT_SHORT", "SPI" }, { "ITEM_MOD_STAMINA_SHORT", "STA" },
  { "RESISTANCE0_NAME", "ARM" },
}

-- "STR12,STA20,ARM180,DODGE1%,CRIT1%": base stats from GetItemStats, then the Equip effects.
-- nil when the client gives neither.
function A.StatsText(link)
  local out = {}
  local stats = A.ItemStats(link)
  if stats then
    for _, s in ipairs(STAT_ORDER) do
      local v = tonumber(stats[s[1]])
      if v and v > 0 then
        out[#out + 1] = s[2] .. (s[2] == "DPS" and string.format("%.1f", v) or string.format("%d", math.floor(v + 0.5)))
      end
    end
  end
  for _, e in ipairs(A.EquipEffects(link)) do out[#out + 1] = e end
  if #out == 0 then return nil end
  return table.concat(out, ",")
end

-- gold price (copper) of a merchant slot, 0 when it is paid in currencies only
function A.MerchantPrice(index)
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local ok, info = pcall(C_MerchantFrame.GetItemInfo, index)
    if ok and type(info) == "table" then return tonumber(info.price) or 0 end
  end
  if GetMerchantItemInfo then
    local ok, _, _, price = pcall(GetMerchantItemInfo, index)
    if ok then return tonumber(price) or 0 end
  end
  return 0
end

-- faction, standing of the reputation a merchant item requires (the tooltip line "Requires <faction> -
-- <standing>", built from the client's own ITEM_REQ_REPUTATION string), nil when it needs none
function A.MerchantRep(index)
  if not (C_TooltipInfo and C_TooltipInfo.GetMerchantItem) then return nil end
  local ok, data = pcall(C_TooltipInfo.GetMerchantItem, index)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
  local surface = TooltipUtil and TooltipUtil.SurfaceArgs
  local pattern = ns.FormatToPattern(ITEM_REQ_REPUTATION or "Requires %s - %s")
  for _, line in ipairs(data.lines) do
    if surface then pcall(surface, line) end
    local text = type(line) == "table" and line.leftText
    if type(text) == "string" then
      local faction, standing = plain(text):match(pattern)
      if faction and standing then return faction, standing end
    end
  end
end

-- true while the group's loot method is Master Looter (Blizzard's loot history code compares
-- C_PartyInfo.GetLootMethod() with Enum.LootMethod.Masterlooter the same way)
function A.IsMasterLoot()
  if C_PartyInfo and C_PartyInfo.GetLootMethod then
    local ok, m = pcall(C_PartyInfo.GetLootMethod)
    local master = Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter
    return ok and master ~= nil and m == master
  end
  if GetLootMethod then
    local ok, m = pcall(GetLootMethod)
    return ok and m == "master"
  end
  return false
end

function A.IsEquippable(item)
  if IsEquippableItem then return IsEquippableItem(item) end
  if C_Item and C_Item.IsEquippableItem then return C_Item.IsEquippableItem(item) end
end

-- Reputation: number of rows, and per row: name, standingID, isHeader, hasRep, factionID
function A.NumFactions()
  if GetNumFactions then return GetNumFactions() or 0 end
  if C_Reputation and C_Reputation.GetNumFactions then return C_Reputation.GetNumFactions() or 0 end
  return 0
end

function A.Faction(i)
  if GetFactionInfo then
    local name, _, standingID, _, _, _, _, _, isHeader, _, hasRep, _, _, factionID = GetFactionInfo(i)
    return name, standingID, isHeader, hasRep, factionID
  end
  if C_Reputation and C_Reputation.GetFactionDataByIndex then
    local d = C_Reputation.GetFactionDataByIndex(i)
    if d then return d.name, d.reaction, d.isHeader, d.isHeaderWithRep, d.factionID end
  end
end

-- One faction by id (also when its header is collapsed): name, standingID, points into the standing,
-- points the standing takes (both nil when there is no next one, i.e. Exalted)
function A.FactionByID(id)
  if not (C_Reputation and C_Reputation.GetFactionDataByID) then return nil end
  local ok, d = pcall(C_Reputation.GetFactionDataByID, id)
  if not ok or type(d) ~= "table" then return nil end
  local name, standing = ns.Plain(d.name), ns.Plain(d.reaction)
  if not name or name == "" or not standing then return nil end
  local low, high, at = ns.Plain(d.currentReactionThreshold), ns.Plain(d.nextReactionThreshold), ns.Plain(d.currentStanding)
  if standing < 8 and low and high and at and high > low then return name, standing, at - low, high - low end
  return name, standing
end

-- Skills: number of rows, and per row: name, isHeader, rank
function A.NumSkillLines()
  if GetNumSkillLines then return GetNumSkillLines() or 0 end
  if C_SkillInfo and C_SkillInfo.GetNumSkillLines then return C_SkillInfo.GetNumSkillLines() or 0 end
  return 0
end

function A.SkillLine(i)
  if GetSkillLineInfo then
    local name, isHeader, _, rank = GetSkillLineInfo(i)
    return name, isHeader, rank
  end
  if C_SkillInfo and C_SkillInfo.GetSkillLineInfo then
    local s = C_SkillInfo.GetSkillLineInfo(i)
    if s then return s.name, s.isHeader, s.rank end
  end
end

-- tagID, tagName of a quest
function A.QuestTag(questID)
  if not questID then return nil end
  local fn = GetQuestTagInfo or (C_QuestLog and C_QuestLog.GetQuestTagInfo)
  if not fn then return nil end
  local ok, a, b = pcall(fn, questID)
  if not ok then return nil end
  if type(a) == "table" then return a.tagID, a.tagName end
  return a, b
end

-- number of talent/spec groups (2 = dual spec)
function A.NumSpecGroups()
  local fn = GetNumSpecGroups or GetNumTalentGroups
  if not fn then return nil end
  local ok, n = pcall(fn)
  return ok and tonumber(n) or nil
end

-- Forever's PvP rank is the renown level of the major faction 2800 (Blizzard's own PVPRankFrame in
-- the "camelot" UI reads C_MajorFactions.GetMajorFactionProgressionInfo(2800).renownLevel).
A.PVP_RANK_FACTION = 2800
-- Enum.PvPRanks.Rank_1 (= 5): rank level 1 is rank value 5, so level and the classic scale agree
local RANK_1 = (Enum and Enum.PvPRanks and Enum.PvPRanks.Rank_1) or 5

-- current PvP rank on the classic scale (0, 5..18): the renown level of faction 2800 when there is
-- one, else UnitPVPRank, else the highest rank reached (lifetime stats)
function A.PvPRank()
  if C_MajorFactions and C_MajorFactions.GetCurrentRenownLevel then
    local ok, lvl = pcall(C_MajorFactions.GetCurrentRenownLevel, A.PVP_RANK_FACTION)
    lvl = ok and tonumber(lvl) or nil
    if lvl and lvl > 0 then return RANK_1 + lvl - 1 end
  end
  if UnitPVPRank then
    local ok, r = pcall(UnitPVPRank, "player")
    if ok and r then return r end
  end
  if GetPVPLifetimeStats then
    local _, _, maxRank = GetPVPLifetimeStats() -- honorable kills, dishonorable kills, highest rank
    return tonumber(maxRank)
  end
end

-- rank title and number (1..14) for a rank value 5..18. The key is built exactly like Blizzard's
-- PVPRankFrame does: PVP_RANK_<value>_<1 for Alliance, 0 for Horde>, gendered through GetText.
function A.PvPRankInfo(rank)
  local number = rank and rank >= RANK_1 and rank - RANK_1 + 1 or rank
  local faction01 = (UnitFactionGroup and UnitFactionGroup("player") == "Alliance") and 1 or 0
  local key = "PVP_RANK_" .. tostring(rank) .. "_" .. faction01
  local name
  if GetText then
    local ok, t = pcall(GetText, key, UnitSex and UnitSex("player") or nil)
    if ok and type(t) == "string" and t ~= "" and t ~= key then name = t end
  end
  name = name or _G[key]
  if not name and GetPVPRankInfo then
    local ok, n = pcall(GetPVPRankInfo, rank, "player")
    if ok and n then name = n end
  end
  return name or ("Rank " .. tostring(number)), number
end

function A.SpellKnown(spellID)
  if IsPlayerSpell then
    local ok, known = pcall(IsPlayerSpell, spellID)
    if ok and known then return true end
  end
  if IsSpellKnown then
    local ok, known = pcall(IsSpellKnown, spellID)
    if ok and known then return true end
  end
  if C_SpellBook and C_SpellBook.IsSpellKnown then
    local ok, known = pcall(C_SpellBook.IsSpellKnown, spellID, 0)
    if ok and known then return true end
  end
  return false
end

-- Bags
function A.BagSlots(bag)
  if C_Container and C_Container.GetContainerNumSlots then return C_Container.GetContainerNumSlots(bag) or 0 end
  if GetContainerNumSlots then return GetContainerNumSlots(bag) or 0 end
  return 0
end

function A.BagLink(bag, slot)
  if C_Container and C_Container.GetContainerItemLink then return C_Container.GetContainerItemLink(bag, slot) end
  if GetContainerItemLink then return GetContainerItemLink(bag, slot) end
end

-- item ID only (no table per slot: the full container info allocates ~15 fields each)
function A.BagItemID(bag, slot)
  if C_Container and C_Container.GetContainerItemID then return C_Container.GetContainerItemID(bag, slot) end
  if GetContainerItemID then return GetContainerItemID(bag, slot) end
  local link = A.BagLink(bag, slot)
  return link and tonumber(link:match("item:(%d+)"))
end

-- itemID, isBound (nil when unknown)
function A.BagItem(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then return info.itemID, info.isBound end
    return nil
  end
  if GetContainerItemInfo then
    local _, _, _, _, _, _, link, _, _, itemID, isBound = GetContainerItemInfo(bag, slot)
    return itemID or (link and tonumber(link:match("item:(%d+)"))), isBound
  end
end

-- Battleground maps (instance ids from GetInstanceInfo, checked in Forever's Map table, build
-- 1.60.2.71347): Alterac Valley, Warsong Gulch, Arathi Basin. A fallback only: the other checks
-- normally answer first.
A.BG_MAPS = { [30] = true, [489] = true, [529] = true }

-- true inside a battleground (arena too with withArena). Several signals, because one alone was
-- not reliable: a death in Alterac Valley was posted although IsInInstance() is checked.
function A.InBattleground(withArena)
  if IsInInstance then
    local _, itype = IsInInstance()
    if itype == "pvp" or (withArena and itype == "arena") then return true end
  end
  if C_PvP then
    if C_PvP.IsBattleground then
      local ok, yes = pcall(C_PvP.IsBattleground)
      if ok and yes then return true end
    end
    if withArena and C_PvP.IsArena then
      local ok, yes = pcall(C_PvP.IsArena)
      if ok and yes then return true end
    end
  end
  if UnitInBattleground and UnitInBattleground("player") then return true end
  if GetInstanceInfo then
    local _, itype, _, _, _, _, _, mapId = GetInstanceInfo()
    if itype == "pvp" or (withArena and itype == "arena") or A.BG_MAPS[tonumber(mapId) or 0] then return true end
  end
  if GetBattlefieldStatus then
    local max = (GetMaxBattlefieldID and GetMaxBattlefieldID()) or 3
    for i = 1, max do
      if GetBattlefieldStatus(i) == "active" then return true end
    end
  end
  return false
end
