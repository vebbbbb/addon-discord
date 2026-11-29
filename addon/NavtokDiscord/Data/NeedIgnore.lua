-- Data/NeedIgnore.lua: Need-roll wins that are NOT posted (MAINTAINED BY HAND).
-- Items everyone needs anyway. Matched by item ID first, then by English name, then by a
-- plain-text name part ("Lockbox" matches "Ornate Bronze Lockbox"). IDs checked against
-- Forever's item table (build 1.60.1.71139). `/navtok probe loot` prints the ID of every item
-- rolled on, ready to paste here.
local _, ns = ...
ns.Data = ns.Data or {}

ns.Data.NeedIgnore = {
  ids = {
    [12662] = true, -- Demonic Rune
    [20520] = true, -- Dark Rune
    [12811] = true, -- Righteous Orb
    [7078] = true,  -- Essence of Fire
    [7076] = true,  -- Essence of Earth
    [7080] = true,  -- Essence of Water
    [7082] = true,  -- Essence of Air
    [12808] = true, -- Essence of Undeath
    [12803] = true, -- Living Essence
    [7910] = true,  -- Star Ruby
    [12364] = true, -- Huge Emerald
    [12799] = true, -- Large Opal
    [12361] = true, -- Blue Sapphire
    [12800] = true, -- Azerothian Diamond
    [12363] = true, -- Arcane Crystal
    [7971] = true,  -- Black Pearl
    [13926] = true, -- Golden Pearl
  },
  names = {
    "Demonic Rune", "Dark Rune", "Righteous Orb",
    "Essence of Fire", "Essence of Earth", "Essence of Water", "Essence of Air", "Essence of Undeath",
    "Living Essence",
    "Star Ruby", "Huge Emerald", "Large Opal", "Blue Sapphire", "Azerothian Diamond", "Arcane Crystal",
    "Black Pearl", "Golden Pearl",
  },
  patterns = { "Lockbox", "Junkbox" },
}

-- Need wins below settings.needMinQuality (default: rare/blue) that are posted anyway.
ns.Data.NeedAllow = {
  ids = {
    -- [12345] = true, -- Some Green Item
  },
  names = {},
}

-- Recipes / patterns / plans / schematics / formulas are posted whatever their quality.
ns.Data.RecipePrefixes = { "Recipe:", "Pattern:", "Plans:", "Schematic:", "Formula:", "Manual:" }
