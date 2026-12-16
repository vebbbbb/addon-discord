-- Data/Dungeons.lua: final bosses that trigger a "dungeon" post on ENCOUNTER_END (success == 1).
-- MAINTAINED BY HAND. Started from WoW Forever build 1.60.1.71139 (DungeonEncounter + Map DB2).
-- To add a final boss: add a line below (the id is printed by `/navtok probe` on ENCOUNTER_END,
-- or listed by `python3 scripts/gen_data.py --encounters`), tag a release, and players get it
-- through "Check for updates" in the NAVTOK tray menu.
--
-- Encounter ids are the game's own. Only well-known final bosses (or a wing's final boss) are
-- listed; for every other instance the addon asks "dungeon complete?" when you leave alive.
local _, ns = ...
ns.Data = ns.Data or {}

local list = {
  { id = 2755, boss = "Archmage Arugal", instance = "Shadowfang Keep", kind = "dungeon" },
  { id = 2760, boss = "Bazil Thredd", instance = "Stormwind Stockade", kind = "dungeon" },
  { id = 2747, boss = "Edwin VanCleef", instance = "Deadmines", kind = "dungeon" },
  { id = 592, boss = "Mutanus the Devourer", instance = "Wailing Caverns", kind = "dungeon" },
  { id = 2778, boss = "Charlga Razorflank", instance = "Razorfen Kraul", kind = "dungeon" },
  { id = 2767, boss = "Aku'mai", instance = "Blackfathom Deeps", kind = "dungeon" },
  { id = 2891, boss = "Aku'mai", instance = "Blackfathom Deeps", kind = "dungeon" },
  { id = 2910, boss = "Aku'mai", instance = "Blackfathom Deeps", kind = "dungeon" },
  { id = 554, boss = "Archaedas", instance = "Uldaman", kind = "dungeon" },
  { id = 2772, boss = "Mekgineer Thermaplugg", instance = "Gnomeregan", kind = "dungeon" },
  { id = 2940, boss = "Mekgineer Thermaplugg", instance = "Gnomeregan", kind = "dungeon" },
  { id = 493, boss = "Shade of Eranikus", instance = "Sunken Temple", kind = "dungeon" },
  { id = 2959, boss = "Shade of Eranikus", instance = "Sunken Temple", kind = "dungeon" },
  { id = 3584, boss = "Shade of Eranikus", instance = "Sunken Temple", kind = "dungeon" },
  { id = 2785, boss = "Amnennar the Coldbringer", instance = "Razorfen Downs", kind = "dungeon" },
  { id = 2779, boss = "Bloodmage Thalnos", instance = "Scarlet Monastery: Graveyard", kind = "dungeon" },
  { id = 447, boss = "Arcanist Doan", instance = "Scarlet Monastery: Library", kind = "dungeon" },
  { id = 448, boss = "Herod", instance = "Scarlet Monastery: Armory", kind = "dungeon" },
  { id = 450, boss = "High Inquisitor Whitemane", instance = "Scarlet Monastery: Cathedral", kind = "dungeon" },
  { id = 600, boss = "Chief Ukorz Sandscalp", instance = "Zul'Farrak", kind = "dungeon" },
  { id = 275, boss = "Overlord Wyrmthalak", instance = "Lower Blackrock Spire", kind = "dungeon" },
  { id = 3069, boss = "General Drakkisath", instance = "Upper Blackrock Spire", kind = "dungeon" },
  { id = 2790, boss = "Emperor Dagran Thaurissan", instance = "Blackrock Depths", kind = "dungeon" },
  { id = 1084, boss = "Onyxia", instance = "Onyxia's Lair", kind = "raid" },
  { id = 2801, boss = "Darkmaster Gandling", instance = "Scholomance", kind = "dungeon" },
  { id = 793, boss = "Hakkar", instance = "Zul'Gurub", kind = "raid" },
  { id = 478, boss = "Balnazzar", instance = "Stratholme: Live", kind = "dungeon" },
  { id = 484, boss = "Baron Rivendare", instance = "Stratholme: Undead", kind = "dungeon" },
  { id = 429, boss = "Princess Theradras", instance = "Maraudon", kind = "dungeon" },
  { id = 2735, boss = "Bazzalan", instance = "Ragefire Chasm", kind = "dungeon" },
  { id = 672, boss = "Ragnaros", instance = "Molten Core", kind = "raid" },
  { id = 346, boss = "Alzzin the Wildshaper", instance = "Dire Maul: East", kind = "dungeon" },
  { id = 361, boss = "Prince Tortheldrin", instance = "Dire Maul: West", kind = "dungeon" },
  { id = 368, boss = "King Gordok", instance = "Dire Maul: North", kind = "dungeon" },
  { id = 617, boss = "Nefarian", instance = "Blackwing Lair", kind = "raid" },
  { id = 723, boss = "Ossirian the Unscarred", instance = "Ruins of Ahn'Qiraj", kind = "raid" },
  { id = 717, boss = "C'thun", instance = "Ahn'Qiraj Temple", kind = "raid" },
  { id = 1114, boss = "Kel'Thuzad", instance = "Naxxramas", kind = "raid" },
  { id = 3111, boss = "Emeriss", instance = "Nightmare Grove", kind = "raid" },
  { id = 3112, boss = "Lethon", instance = "Nightmare Grove", kind = "raid" },
  { id = 3113, boss = "Taerar", instance = "Nightmare Grove", kind = "raid" },
  { id = 3114, boss = "Ysondre", instance = "Nightmare Grove", kind = "raid" },
}

local byId, byName = {}, {}
for _, e in ipairs(list) do
  byId[e.id] = e
  byName[e.boss:lower()] = byName[e.boss:lower()] or e
end

ns.Data.Dungeons = { list = list, byId = byId, byName = byName, build = "1.60.1.71139" }

-- Returns the table entry for a finished encounter, or nil if it is not a final boss.
-- Matching is by id; the (English) name is only a fallback for ids missing from this table, and
-- only inside the same instance: the client data also has a "Balnazzar" in Scarlet Enclave (Season of
-- Discovery, not in Forever), which must never count as Stratholme's.
function ns.Data.FindFinalBoss(encounterID, encounterName, instanceName)
  if encounterID and byId[encounterID] then return byId[encounterID] end
  if type(encounterName) ~= "string" then return nil end
  local e = byName[encounterName:lower()]
  if not e then return nil end
  if type(instanceName) == "string" and instanceName ~= "" then
    -- "Stratholme" matches "Stratholme: Live", "Dire Maul" matches "Dire Maul: East"
    local base = e.instance:lower():match("^([^:]+)") or ""
    local here = instanceName:lower()
    if here:sub(1, #base) ~= base and base:sub(1, #here) ~= here then return nil end
  end
  return e
end

-- Current-tier raids (MAINTAINED BY HAND): EVERY boss kill posts once for the group, with the raid's
-- progress ("4/13 bosses in Hyjal Summit"), and no "did you complete" question when you leave.
-- map = instance id (8th value of GetInstanceInfo), bosses = encounter ids (gen_data.py --encounters,
-- build 1.60.2.71347), optional = encounters that are posted but do not count towards the total.
-- Forever's first raid tier (live 2026-12-09): Hyjal Summit (20 players, 13 bosses), The Barrow Deeps
-- (10 players, 8 bosses in the guides; the client also has Chillhowl, listed before the first boss, so it is
-- treated as optional) and Onyxia's Lair (one boss: posted as a final boss above).
-- The raid lockout's own count wins whenever the client reports one (Notifiers/Dungeon.lua N:Progress).
local progress = {
  { map = 2981, instance = "Hyjal Summit", bosses = { 3337, 3338, 3339, 3340, 3341, 3342, 3343, 3344, 3345, 3346,
    3347, 3348, 3349 } },
  { map = 3052, instance = "The Barrow Deeps", bosses = { 3491, 3483, 3484, 3489, 3486, 3485, 3487, 3490, 3488 },
    optional = { [3491] = true } }, -- Chillhowl
}
local progressByMap, progressByBoss = {}, {}
for _, r in ipairs(progress) do
  r.optional = r.optional or {}
  r.total = 0
  for _, id in ipairs(r.bosses) do
    if not r.optional[id] then r.total = r.total + 1 end
  end
  progressByMap[r.map] = r
  for _, id in ipairs(r.bosses) do progressByBoss[id] = r end
end
ns.Data.ProgressRaids = { list = progress, byMap = progressByMap, byBoss = progressByBoss }

-- The current-tier raid of an instance id or of a boss encounter id, or nil.
function ns.Data.FindProgressRaid(mapId, encounterID)
  return progressByMap[tonumber(mapId) or -1] or progressByBoss[tonumber(encounterID) or -1]
end
