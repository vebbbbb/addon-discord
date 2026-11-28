-- Data/ProfSpecs.lua: profession specializations (MAINTAINED BY HAND).
-- Each entry: the title posted ("Veb became a Goblin Engineer!"), the profession, and the spell
-- IDs that mean the player has it (any one counts). IDs checked against Forever's SpellName table.
local _, ns = ...
ns.Data = ns.Data or {}

ns.Data.ProfSpecs = {
  { title = "Weaponsmith",       profession = "Blacksmithing",  spells = { 9787 } },
  { title = "Armorsmith",        profession = "Blacksmithing",  spells = { 9788 } },
  { title = "Master Swordsmith", profession = "Blacksmithing",  spells = { 17039, 364164 } },
  { title = "Master Hammersmith", profession = "Blacksmithing", spells = { 17040, 364167 } },
  { title = "Master Axesmith",   profession = "Blacksmithing",  spells = { 17041, 364165 } },
  { title = "Dragonscale Leatherworker", profession = "Leatherworking", spells = { 10656, 10657 } },
  { title = "Elemental Leatherworker",   profession = "Leatherworking", spells = { 10658, 10659 } },
  { title = "Tribal Leatherworker",      profession = "Leatherworking", spells = { 10660, 10661 } },
  { title = "Gnomish Engineer",  profession = "Engineering",    spells = { 20219, 20220 } },
  { title = "Goblin Engineer",   profession = "Engineering",    spells = { 20222, 20221 } },
}
