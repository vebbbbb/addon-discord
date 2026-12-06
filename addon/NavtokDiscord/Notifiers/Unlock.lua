-- Notifiers/Unlock.lua: one-time character unlocks.
--   riding   - a riding skill reaches 75 (normal mount) or 150 (epic mount). Read from the skill
--              list (SKILL_LINES_CHANGED), so it works for the classic per-race skills ("Horse
--              Riding", "Ram Riding", "Mechanostrider Piloting", "Undead Horsemanship", ...) and a
--              plain "Riding" skill. The first scan after login only seeds the cache.
--   dualspec - the number of talent groups goes from 1 to 2 (GetNumTalentGroups), with a
--              system-message fallback. Posted once per character.
--   profspec - a profession specialization from Data/ProfSpecs.lua is learned (any of its spell
--              IDs becomes known; SPELLS_CHANGED / LEARNED_SPELL_IN_SKILL_LINE). Seeded at login.
--   legacy   - Legacy level up: renown of Forever's legacy major faction (2802) increases
--              (MAJOR_FACTION_RENOWN_LEVEL_CHANGED). Settings kind "legacy".
local _, ns = ...
local N = ns.NewNotifier("unlock")

N.RIDING_NAMES = { "Riding", "Horsemanship", "Piloting" }
N.TIERS = { { rank = 150, sub = "epicriding" }, { rank = 75, sub = "riding" } }

function N.IsRiding(name)
  if type(name) ~= "string" then return false end
  for _, n in ipairs(N.RIDING_NAMES) do
    if name:find(n, 1, true) then return true end
  end
  return false
end

function N:ScanRiding(silent)
  local cache = ns.char.riding
  local seeding = silent or not ns.char.ridingSeeded
  for i = 1, ns.API.NumSkillLines() do
    local name, isHeader, rank = ns.API.SkillLine(i)
    if name and not isHeader and N.IsRiding(name) and rank then
      local old = cache[name] or 0
      cache[name] = rank
      if not seeding and rank > old then
        for _, t in ipairs(N.TIERS) do
          if rank >= t.rank and old < t.rank then
            ns.Emit("unlock", { sub = t.sub, skill = name, rank = rank }, { kind = "riding", priority = true })
            break
          end
        end
      end
    end
  end
  ns.char.ridingSeeded = true
end

function N:ScanSpecs(silent)
  local known = ns.char.profspecs
  local seeding = silent or not ns.char.profspecsSeeded
  for _, spec in ipairs(ns.Data.ProfSpecs or {}) do
    if not known[spec.title] then
      for _, id in ipairs(spec.spells or {}) do
        if ns.API.SpellKnown(id) then
          known[spec.title] = true
          if not seeding then
            ns.Emit("unlock", { sub = "profspec", skill = spec.title, extra = spec.profession },
              { kind = "profspec", priority = true })
          end
          break
        end
      end
    end
  end
  ns.char.profspecsSeeded = true
end

N.LEGACY_FACTION = 2802
N.AFTER_CHALLENGE = 10 -- seconds: a level-up this soon after a challenge post is part of it
function N:OnRenown(factionID, newLevel, oldLevel)
  if tonumber(factionID) ~= self.LEGACY_FACTION then return end
  newLevel = tonumber(newLevel)
  if not newLevel then return end
  local best = ns.char.legacyLevel or tonumber(oldLevel) or 0
  if newLevel <= best then return end
  ns.char.legacyLevel = newLevel
  -- a challenge was just posted (it shows the current level): no separate level post
  if ns.lastLegacyPostAt and GetTime() - ns.lastLegacyPostAt < self.AFTER_CHALLENGE then return end
  ns.Emit("unlock", { sub = "legacy", rank = newLevel, from = best }, { kind = "legacy", priority = true })
end

function N:SeedRenown()
  if ns.char.legacyLevel or not (C_MajorFactions and C_MajorFactions.GetCurrentRenownLevel) then return end
  local ok, lvl = pcall(C_MajorFactions.GetCurrentRenownLevel, self.LEGACY_FACTION)
  if ok and tonumber(lvl) then ns.char.legacyLevel = tonumber(lvl) end
end

local function talentGroups() return ns.API.NumSpecGroups() end

function N:CheckDualSpec(fromMessage)
  if ns.char.dualspec then return end
  local n = talentGroups()
  if (n and n >= 2) or fromMessage then
    ns.char.dualspec = true
    if self.seededDual or fromMessage then
      ns.Emit("unlock", { sub = "dualspec" }, { kind = "dualspec", priority = true })
    end
  end
  self.seededDual = true
end

local DUAL_TEXT = { "Dual Talent Specialization", "Dual Specialization", "Dual Spec" }
function N:OnSystem(msg)
  if ns.char.dualspec or type(msg) ~= "string" then return end
  for _, t in ipairs(DUAL_TEXT) do
    if msg:find(t, 1, true) and (msg:find("learn", 1, true) or msg:find("unlock", 1, true) or msg:find("purchase", 1, true)) then
      self:CheckDualSpec(true)
      return
    end
  end
end

function N:Init()
  ns.char.riding = ns.char.riding or {}
  self:ScanRiding(true) -- login scans only record (learned in play = posted live)
  self:CheckDualSpec() -- seeds: a character that already has dual spec is never posted
  ns.char.profspecs = ns.char.profspecs or {}
  self:ScanSpecs(true)
  self:SeedRenown()
  for _, e in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "LEARNED_SPELL_IN_TAB" }) do
    ns.On(e, function() N:ScanSpecs() end)
  end
  ns.On("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", function(_, id, new, old) N:OnRenown(id, new, old) end)
  -- SKILL_LINES_CHANGED comes with every skill-up: one scan of the skill list per second at most
  ns.On("SKILL_LINES_CHANGED", function()
    if N.skillScanQueued then return end
    N.skillScanQueued = true
    ns.After(1, function() N.skillScanQueued = false N:ScanRiding() end)
  end)
  for _, e in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "SPELLS_CHANGED", "LEARNED_SPELL_IN_TAB" }) do
    ns.On(e, function() N:CheckDualSpec() end)
  end
  ns.On("CHAT_MSG_SYSTEM", function(_, msg) N:OnSystem(msg) end)
end

function N:Test()
  return { sub = "epicriding", skill = "Horse Riding", rank = 150 }
end
