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

-- current PvP rank (0, 5..18), or the highest rank reached when only that is available
function A.PvPRank()
  if UnitPVPRank then
    local ok, r = pcall(UnitPVPRank, "player")
    if ok and r then return r end
  end
  if GetPVPLifetimeStats then
    local _, maxRank = GetPVPLifetimeStats()
    return tonumber(maxRank)
  end
end

-- rank name and number (1..14) for a rank value 5..18
function A.PvPRankInfo(rank)
  if GetPVPRankInfo then
    local ok, name, number = pcall(GetPVPRankInfo, rank, "player")
    if ok and name then return name, number end
  end
  local number = rank and rank >= 5 and rank - 4 or rank
  local faction = UnitFactionGroup and UnitFactionGroup("player") == "Horde" and 1 or 0
  local name = _G["PVP_RANK_" .. tostring(rank) .. "_" .. faction] or ("Rank " .. tostring(number))
  return name, number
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
