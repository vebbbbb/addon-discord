-- Professions.lua: what the guild bot gets (char.profJson).
local function json(ns) return ns.char.profJson or "" end

local function alchemyWindow()
  W.trade = { ready = true, prof = { professionName = "Alchemy", skillLevel = 285, maxSkillLevel = 300 },
    recipes = {
      [17636] = { name = "Flask of Distilled Wisdom", item = "Flask of Distilled Wisdom", itemID = 13511 },
      [17635] = { name = "Flask of the Titans", item = "Flask of the Titans", itemID = 13510 },
      [17637] = { name = "Flask of Supreme Power", learned = false },
      [99999] = { name = "Dummy", dummy = true },
    } }
  W.Fire("TRADE_SKILL_SHOW")
  W.Fire("TRADE_SKILL_LIST_UPDATE")
  W.Advance(1)
end

H.test("professions: skill levels at login, learned recipes when the window is opened", function()
  local ns = H.Boot({ setup = function(w)
    w.skills = { { name = "Alchemy", rank = 280 }, { name = "Herbalism", rank = 300 }, { name = "Swords", rank = 300 } }
  end })
  SlashCmdList["NAVTOK"]("on profshare")
  local j = json(ns)
  H.contains(j, '"name":"Alchemy"')
  H.contains(j, '"rank":280')
  H.contains(j, '"name":"Herbalism"')
  H.ok(not j:find("Swords"), "weapon skills are not professions")
  H.ok(not j:find("Flask"), "no recipes before the window was opened")
  alchemyWindow()
  j = json(ns)
  H.contains(j, '"n":"Flask of the Titans"')
  H.contains(j, '"d":13510')
  H.contains(j, '"rank":285')
  H.contains(j, '"max":300')
  H.ok(not j:find("Supreme Power"), "unlearned recipes are not listed")
  H.ok(not j:find("Dummy"), "dummy recipes are not listed")
end)

H.test("professions: someone else's window (linked, guild, NPC) is never stored", function()
  local ns = H.Boot({ setup = function(w) w.skills = { { name = "Alchemy", rank = 280 } } end })
  SlashCmdList["NAVTOK"]("on profshare")
  for _, k in ipairs({ "linked", "guild", "npc" }) do
    W.trade = { ready = true, [k] = true, prof = { professionName = "Tailoring", skillLevel = 300 },
      recipes = { [1] = { name = "Robe of the Archmage" } } }
    W.Fire("TRADE_SKILL_SHOW")
    W.Advance(1)
    H.ok(not json(ns):find("Archmage"), k .. " view stored")
  end
end)

H.test("professions: new recipes are added, a loading window never wipes, specs and sharing switch", function()
  local ns = H.Boot({ setup = function(w)
    w.skills = { { name = "Alchemy", rank = 280 }, { name = "Engineering", rank = 300 } }
    w.spells[20222] = true -- Goblin Engineer
  end })
  SlashCmdList["NAVTOK"]("on profshare")
  alchemyWindow()
  W.trade.recipes[17637].learned = true -- learned from a recipe item
  W.trade.ready = false                  -- (window closed)
  W.Fire("NEW_RECIPE_LEARNED", 17637)
  H.contains(json(ns), "Flask of Supreme Power")
  -- the window reports an empty list while it loads, or a filtered one (search box): what we
  -- know stays
  W.trade = { ready = true, prof = { professionName = "Alchemy", skillLevel = 285 }, recipes = {} }
  W.Fire("TRADE_SKILL_LIST_UPDATE")
  W.Advance(1)
  W.trade.recipes = { [17636] = { name = "Flask of Distilled Wisdom" } }
  W.Fire("TRADE_SKILL_LIST_UPDATE")
  W.Advance(1)
  H.contains(json(ns), "Flask of the Titans")
  H.contains(json(ns), "Flask of Supreme Power")
  H.contains(json(ns), '"spec":"Goblin Engineer"')
  -- unlearned Alchemy disappears
  W.skills = { { name = "Engineering", rank = 300 } }
  W.Fire("SKILL_LINES_CHANGED")
  H.ok(not json(ns):find("Alchemy"))
  -- sharing off: the bot is told to forget this character
  SlashCmdList["NAVTOK"]("off profshare")
  W.Fire("PLAYER_LOGOUT")
  H.eq(json(ns), '{"share":false,"v":1}')
end)

H.test("professions: sharing is opt-in; until then nothing is stored for the companion", function()
  local ns = H.Boot({ setup = function(w) w.skills = { { name = "Alchemy", rank = 280 } } end })
  H.ok(not ns.IsEnabled("profshare"), "off by default")
  H.ok(ns.IsEnabled("loot"), "posts are not affected")
  alchemyWindow()
  W.Fire("PLAYER_LOGOUT")
  H.eq(ns.char.profJson, nil)
  -- switching off what was never on says nothing about the character either
  SlashCmdList["NAVTOK"]("off profshare")
  W.Fire("PLAYER_LOGOUT")
  H.eq(ns.char.profJson, nil)
  -- opting in shares at once, including the recipes seen before
  SlashCmdList["NAVTOK"]("on profshare")
  H.contains(json(ns), '"share":true')
  H.contains(json(ns), '"n":"Flask of the Titans"')
end)

H.test("professions: switching sharing off withdraws every shared character of the account", function()
  local ns = H.Boot({ setup = function(w) w.skills = { { name = "Alchemy", rank = 280 } } end })
  SlashCmdList["NAVTOK"]("on profshare")
  ns.db.chars["Alt-Forever"] = { profJson = '{"profs":[],"share":true,"v":1}' }
  ns.db.chars["Never-Forever"] = {}
  SlashCmdList["NAVTOK"]("off profshare")
  H.eq(json(ns), '{"share":false,"v":1}')
  H.eq(ns.db.chars["Alt-Forever"].profJson, '{"share":false,"v":1}')
  H.eq(ns.db.chars["Never-Forever"].profJson, nil)
end)

H.test("professions: probe prints what the API returns", function()
  local ns = H.Boot({ setup = function(w) w.skills = { { name = "Alchemy", rank = 280 } } end })
  alchemyWindow()
  SlashCmdList["NAVTOK"]("probe prof")
  local out = table.concat(NavtokDiscordDB.probe, "\n")
  H.contains(out, "GetFilteredRecipeIDs -> function")
  H.contains(out, "stored Alchemy: rank 285, 2 recipes")
  H.ok(ns.Professions ~= nil, table.concat(NavtokDiscordDB.errors, " / "))
end)
