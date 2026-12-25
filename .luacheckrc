-- luacheck config for the addon (CI: luacheck addon/NavtokDiscord).
-- read_globals is the exact list of WoW API names NAVTOK uses: a typo in a global name fails CI.
std = "lua51"
max_line_length = 130
globals = {
  "NavtokDeathLines", "NavtokDiscordDB", "SLASH_NAVTOK1",
  -- Blizzard table: we may add our own KEY, never assign the global itself (that taints it)
  SlashCmdList = { read_only = true, fields = { NAVTOK = { read_only = false } } },
}
read_globals = {
  -- Blizzard tables: add keys to them, never assign the global itself (taints Blizzard code)
  "UISpecialFrames",
  "ERR_TRADE_COMPLETE", "GetLootSlotInfo", "GetLootSlotLink", "GetMasterLootCandidate", "GetNumLootItems",
  "GetPlayerTradeMoney", "GetTargetTradeMoney", "GetTradePlayerItemInfo", "GetTradePlayerItemLink",
  "GetTradeTargetItemInfo", "GetTradeTargetItemLink",
  "Ambiguate", "CLOSE", "COMBATLOG_HONORGAIN", "C_AddOnProfiler", "C_ChatInfo", "C_Container", "C_DeathRecap",
  "C_Item", "C_LootHistory", "C_MajorFactions", "C_MerchantFrame", "C_PartyInfo", "C_QuestLog", "C_PvP", "C_Reputation", "C_SkillInfo",
  "C_Spell", "C_SpellBook", "C_Timer", "C_TradeSkillUI", "C_TooltipInfo", "ITEM_REQ_REPUTATION", "ITEM_SPELL_TRIGGER_ONEQUIP", "TooltipUtil", "CreateFrame", "DEFAULT_CHAT_FRAME", "DUNGEON", "Enum",
  "EnumerateFrames", "GetAchievementCategory", "GetAchievementInfo",
  "BuyMerchantItem", "debugprofilestop", "GetBattlefieldArenaFaction", "GetLootMethod", "GetMerchantItemCostInfo", "GetMerchantItemInfo", "GetMerchantItemCostItem", "GetMerchantItemLink", "GetBattlefieldInstanceRunTime", "GetBattlefieldScore", "GetBattlefieldStatus", "UnitInBattleground", "GetInstanceLockTimeRemaining", "GetInstanceLockTimeRemainingEncounter",
  "GetBattlefieldWinner", "GetBuildInfo", "GetCVar", "GetCategoryInfo", "GetContainerItemID", "GetContainerItemInfo",
  "GetContainerItemLink", "GetContainerNumSlots", "GetCursorInfo", "GetFactionInfo",
  "GetInstanceInfo", "GetText", "UnitSex", "GetInventoryItemLink", "GetItemInfo", "GetItemInfoInstant", "GetItemStats",
  "GetLootRollItemLink", "GetMaxBattlefieldID", "GetNumBattlefieldScores", "GetNumFactions",
  "GetNumGroupMembers", "GetNumQuestChoices", "GetNumQuestRewards", "GetNumSkillLines",
  "GetNumSpecGroups", "GetNumTalentGroups", "GetPVPLifetimeStats", "GetPVPRankInfo",
  "GetPhysicalScreenSize", "GetQuestID", "GetQuestItemLink", "GetQuestReward", "GetQuestTagInfo",
  "GetRealZoneText", "GetRealmName", "GetScreenHeight", "GetScreenWidth", "GetSkillLineInfo",
  "GetStatistic", "GetSubZoneText", "GetTime", "GetTitleText", "InCombatLockdown",
  "IsEquippableItem", "IsInGroup", "IsInInstance", "IsInRaid", "IsPlayerSpell", "IsSpellKnown",
  "LOOT_ITEM_PUSHED_SELF", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ROLL_TYPE_NEED", "LOOT_ITEM_SELF_MULTIPLE", "MAX_BATTLEFIELD_QUEUES", "NO", "NUM_BAG_SLOTS",
  "NUM_CHAT_WINDOWS", "RAID", "RegisterAddonMessagePrefix", "RequestBattlefieldScoreData",
  "RollOnLoot", "SKILL_RANK_UP", "Screenshot", "SendAddonMessage",
  "UIParent", "UnitCanAttack", "UnitClass", "UnitClassification", "UnitExists",
  "UnitFactionGroup", "UnitGUID", "UnitIsDead", "UnitIsDeadOrGhost", "UnitIsPlayer",
  "UnitIsTapDenied", "UnitLevel", "UnitName", "UnitPVPRank", "WorldFrame", "YES", "YOU", "bit",
  "date", "hooksecurefunc", "issecretvalue", "time",
}
files["addon/NavtokDiscord/Data/*.lua"] = { max_line_length = false }
self = false -- notifier methods (N:Init, N:Test) need not use self
