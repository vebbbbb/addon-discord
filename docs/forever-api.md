# What an addon can see in WoW Forever

Researched against Blizzard's own UI source for the Forever client (Gethe/wow-ui-source,
`forever` branch, build 1.60.1.71139) and Forever's game tables (wago.tools DB2 exports).
Anything not confirmed in game is also listed in VERIFY.md.

## The key finding: Forever runs on the modern client

Forever is not the 1.12 or Classic Era client. It uses the current engine, so many classic
"global" functions are gone and only their modern `C_` replacements exist. NAVTOK used several
of the old ones, which is the likely reason Need wins, BoE equips and reputation never posted.
`Compat.lua` (`ns.API`) now uses the classic function when it exists and the modern one otherwise.

| Classic function | Forever replacement | Used for |
|---|---|---|
| `GetItemInfo`, `GetItemInfoInstant`, `IsEquippableItem` | `C_Item.*` | item quality, recipe check, class gear |
| `GetNumFactions`, `GetFactionInfo` | `C_Reputation.GetNumFactions`, `GetFactionDataByIndex` (table: `reaction` = standing) | reputation |
| `GetNumSkillLines`, `GetSkillLineInfo` | `C_SkillInfo.*` (table: `name`, `isHeader`, `rank`) | riding |
| `GetQuestTagInfo` | `C_QuestLog.GetQuestTagInfo` (table) | dungeon quests |
| `GetNumTalentGroups` | `GetNumSpecGroups` | dual spec |
| `GetContainerItemInfo` and friends | `C_Container.*` (table incl. `isBound`) | BoE in bags |
| `IsSpellKnown` | `IsPlayerSpell`, `C_SpellBook.IsSpellKnown` | profession specs |

Still present as before: `GetStatistic`, `GetAchievementInfo`, `GetAchievementCategory`,
`GetCategoryInfo`, battleground score functions, `GetQuestReward`, `RollOnLoot`, `IsInGroup`,
`GetInstanceInfo`, `UnitIsTapDenied`, `UnitPVPRank`, `GetPVPLifetimeStats`, `StaticPopup_Show`,
`GetCursorInfo`, `GetInventoryItemLink`, `GetPhysicalScreenSize`, `Screenshot`.

Loot history uses the modern API: `C_LootHistory.GetSortedDropsForEncounter(encounterID)` with
events `LOOT_HISTORY_UPDATE_DROP` / `LOOT_HISTORY_UPDATE_ENCOUNTER`. Each drop has
`lootListKey` (not `lootListID`, fixed), `itemHyperlink`, `playerRollState` and
`winner {playerName, isSelf, roll, ...}`.

## Data NAVTOK can gather

| Area | Source | Status |
|---|---|---|
| Loot, Need wins, BoE equipped, recipes | chat messages, loot history, bags | posted |
| Levels, skills, riding, dual spec | events, skill list, spec groups | posted |
| Profession specializations | spell IDs in `Data/ProfSpecs.lua` | **new** |
| Reputation | `C_Reputation` | posted |
| Deaths, lifetime death counts | `PLAYER_DEAD`, statistics 60 (total) and 1501 (by players) | posted |
| Dungeon / raid bosses | `ENCOUNTER_START/END` | posted |
| Battlegrounds, HKs, PvP rank | score API, statistic 588, `UnitPVPRank` | posted |
| Legacy challenges | achievements (`ACHIEVEMENT_EARNED`), `Data/Legacy.lua` | posted |
| Legacy level | renown of major faction 2802 (`MAJOR_FACTION_RENOWN_LEVEL_CHANGED`) | **new** |
| Legacy points | trait currency 4225; trees 1187 Professions, 1188 Adventure, 1189 Progression | possible later |
| Rares | unit classification + death | posted |
| Exact killer of a death | `COMBAT_LOG_EVENT_UNFILTERED`, if `C_CombatLog.IsCombatLogRestricted()` is false | to check in game |
| Experience preset (Classic / Enhanced) | `C_GameRules.GetForeverExperiencePreset()` | possible later |

## Not usable

* `C_Discord` (Blizzard's guild Discord link, `DISCORD_GUILD_ACHIEVEMENT`) is restricted to
  Blizzard's own UI.
* Network access, files other than SavedVariables, game memory: never available to addons.

## Profession specialization spell IDs

All checked in Forever's spell table; any one of a pair counts.

| Specialization | Spells |
|---|---|
| Weaponsmith / Armorsmith | 9787 / 9788 |
| Master Swordsmith / Hammersmith / Axesmith | 17039 or 364164 / 17040 or 364167 / 17041 or 364165 |
| Dragonscale / Elemental / Tribal Leatherworking | 10656 or 10657 / 10658 or 10659 / 10660 or 10661 |
| Gnomish / Goblin Engineer | 20219 or 20220 / 20222 or 20221 |
