local EPIC = "|cffa335ee|Hitem:19019::::::::60:::::|h[Thunderfury]|h|r"
local RARE = "|cff0070dd|Hitem:1234::::::::60:::::|h[Blue Thing]|h|r"

H.test("loot: epic item posts, rare does not", function()
  local ns = H.Boot()
  W.items[19019] = { name = "Thunderfury", quality = 5 }
  W.items[1234] = { name = "Blue Thing", quality = 3 }
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. RARE .. ".")
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. ".")
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"itemId":19019')
  H.contains(ev[1].raw, '"quality":5')
  H.contains(ev[1].raw, '"count":1')
end)

H.test("loot: multiple count", function()
  local ns = H.Boot()
  W.items[19019] = { name = "Thunderfury", quality = 4 }
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. "x3.")
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"count":3')
end)

H.test("loot: other players' loot ignored", function()
  local ns = H.Boot()
  W.items[19019] = { name = "Thunderfury", quality = 5 }
  W.Fire("CHAT_MSG_LOOT", "Bob receives loot: " .. EPIC .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 0)
end)

H.test("loot: uncached item resolved via GET_ITEM_INFO_RECEIVED", function()
  local ns = H.Boot()
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 0, "waits for item info")
  W.items[19019] = { name = "Thunderfury", quality = 5 }
  W.Fire("GET_ITEM_INFO_RECEIVED", 19019, true)
  H.eq(#H.EventsOfType(ns, "loot"), 1)
  W.Advance(6) -- timeout must not post a second time
  H.eq(#H.EventsOfType(ns, "loot"), 1)
end)

H.test("loot: never cached -> link colour fallback after timeout", function()
  local ns = H.Boot()
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. ".")
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. RARE .. ".")
  W.Advance(6)
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"quality":4')
  H.contains(ev[1].raw, '"item":"Thunderfury"')
end)

H.test("loot: quality threshold is configurable", function()
  local ns = H.Boot()
  ns.settings.lootMinQuality = 3
  W.items[1234] = { name = "Blue Thing", quality = 3 }
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. RARE .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 1)
end)

local function link(id, name, color)
  return "|cff" .. (color or "1eff00") .. "|Hitem:" .. id .. "::::::::60:::::|h[" .. name .. "]|h|r"
end

H.test("loot: anything won on Need posts once, with the roll; greed wins follow the normal rule", function()
  local ns = H.Boot()
  local boots = link(2000, "Green Boots")
  local recipe = link(2001, "Recipe: Thing", "ffffff")
  local epic = link(2002, "Epic Sword", "a335ee")
  local greed = link(2003, "Blue Ring", "0070dd")
  W.items[2000] = { name = "Green Boots", quality = 3 }
  W.items[2001] = { name = "Recipe: Thing", quality = 1, equipLoc = "" }
  W.items[2002] = { name = "Epic Sword", quality = 4, equipLoc = "INVTYPE_WEAPON" }
  W.items[2003] = { name = "Blue Ring", quality = 3, equipLoc = "INVTYPE_FINGER" }
  -- need via the roll button (hook) and via the chat message
  W.rollItems[1] = boots
  RollOnLoot(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You have selected Need for: " .. recipe)
  W.Fire("CHAT_MSG_LOOT", "You have selected Need for: " .. epic)
  W.rollItems[4] = greed
  RollOnLoot(4, 2) -- greed
  W.Fire("CHAT_MSG_LOOT", "Need Roll - 87 for " .. boots .. " by Testchar")
  W.Fire("CHAT_MSG_LOOT", "Need Roll - 12 for " .. boots .. " by Someoneelse")
  W.Fire("CHAT_MSG_LOOT", "You won: " .. boots)
  H.Gap()
  W.Fire("CHAT_MSG_LOOT", "You won: " .. recipe)
  H.Gap()
  W.Fire("CHAT_MSG_LOOT", "You won: " .. epic)
  W.Fire("CHAT_MSG_LOOT", "You won: " .. greed)
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. epic .. ".") -- must not post a 2nd time
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. greed .. ".") -- blue, not need: no post
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 3)
  H.contains(ev[1].raw, '"roll":"need"')
  H.contains(ev[1].raw, '"rollValue":87')
  H.contains(ev[1].raw, '"item":"Green Boots"')
  H.contains(ev[2].raw, '"item":"Recipe: Thing"')
  H.contains(ev[3].raw, '"item":"Epic Sword"')
  -- a later normal epic loot of the same item id posts normally again
  W.Advance(130)
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. epic .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 4)
end)

H.test("loot: someone else winning the item you needed is not posted", function()
  local ns = H.Boot()
  local boots = link(2000, "Green Boots")
  W.items[2000] = { name = "Green Boots", quality = 2 }
  W.Fire("CHAT_MSG_LOOT", "You have selected Need for: " .. boots)
  W.Fire("CHAT_MSG_LOOT", "Bob won: " .. boots)
  H.eq(#H.EventsOfType(ns, "loot"), 0)
end)

H.test("loot: need win with Forever chat format ([Loot]: prefix, full name with surname)", function()
  local ns = H.Boot()
  local legs = "|cff0070dd|Hitem:2100::::::::60:::::|h[Leggings of Frenzied Magic]|h|r"
  W.items[2100] = { name = "Leggings of Frenzied Magic", quality = 3, equipLoc = "INVTYPE_LEGS" }
  W.Fire("CHAT_MSG_LOOT", "[Loot]: Jopindo Moonblade has selected Greed for: " .. legs)
  W.Fire("CHAT_MSG_LOOT", "[Loot]: You have selected Need for: " .. legs)
  W.Fire("CHAT_MSG_LOOT", "[Loot]: Need Roll - 84 for " .. legs .. " by Testchar Ragnvaldjord")
  W.Fire("CHAT_MSG_LOOT", "[Loot]: You won: " .. legs)
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. legs .. ".")
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"roll":"need"')
  H.contains(ev[1].raw, '"rollValue":84')
  H.contains(ev[1].raw, '"item":"Leggings of Frenzied Magic"')
end)

H.test("loot: need win from the loot history (no chat lines at all)", function()
  local ns = H.Boot()
  local ruby = "|cff1eff00|Hitem:18001::::::::60:::::|h[Blue Bracers]|h|r"
  W.items[18001] = { name = "Blue Bracers", quality = 3 }
  local players = { { "Arve Benito", "WARRIOR", 2, 12 }, { "Testchar", "WARRIOR", 1, 55 } }
  C_LootHistory = {
    GetNumItems = function() return 1 end,
    GetItem = function() return 77, ruby, 2, true, 2 end,
    GetPlayerInfo = function(_, p) local x = players[p] return x[1], x[2], x[3], x[4], p == 2 end,
  }
  W.Fire("LOOT_HISTORY_ROLL_COMPLETE")
  W.Advance(0.3)
  W.Fire("LOOT_HISTORY_FULL_UPDATE")
  W.Advance(0.3)
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. ruby)
  C_LootHistory = nil
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"roll":"need"')
  H.contains(ev[1].raw, '"rollValue":55')
end)

H.test("loot: greed win in the loot history does not post; roll lines on CHAT_MSG_SYSTEM work", function()
  local ns = H.Boot()
  local ruby = "|cff1eff00|Hitem:18001::::::::60:::::|h[Blue Bracers]|h|r"
  W.items[18001] = { name = "Blue Bracers", quality = 3 }
  C_LootHistory = {
    GetNumItems = function() return 1 end,
    GetItem = function() return 78, ruby, 1, true, 1 end,
    GetPlayerInfo = function() return "Testchar", "WARRIOR", 2, 90, true end,
  }
  W.Fire("LOOT_HISTORY_ROLL_COMPLETE")
  W.Advance(0.3)
  C_LootHistory = nil
  H.eq(#H.EventsOfType(ns, "loot"), 0)
  W.Fire("CHAT_MSG_SYSTEM", "|HlootHistory:9|h[Loot]|h: You have selected Need for: " .. ruby)
  W.Fire("CHAT_MSG_SYSTEM", "|HlootHistory:9|h[Loot]|h: You won: " .. ruby)
  H.eq(#H.EventsOfType(ns, "loot"), 1)
  SlashCmdList["NAVTOK"]("probe loot")
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. ruby)
  H.contains(NavtokDiscordDB.probe[#NavtokDiscordDB.probe], "CHAT_MSG_LOOT: You receive loot: ||cff1eff00")
end)

H.test("loot: need win from the modern loot history (winner isSelf, state Need)", function()
  local ns = H.Boot()
  local rune = "|cff1eff00|Hitem:18002::::::::60:::::|h[Blue Belt]|h|r"
  W.items[18002] = { name = "Blue Belt", quality = 3 }
  local drops = {
    { lootListID = 1, itemHyperlink = rune, winner = { playerName = "Arve Benito", roll = 66, state = 0, isSelf = false } },
    { lootListID = 2, itemHyperlink = rune, winner = { playerName = "Testchar", roll = 91, state = 0, isSelf = true } },
    { lootListID = 3, itemHyperlink = rune, winner = { playerName = "Testchar", roll = 80, state = 3, isSelf = true } }, -- greed
  }
  C_LootHistory = { GetSortedDropsForEncounter = function() return drops end }
  W.Fire("LOOT_HISTORY_UPDATE_DROP", 99, 2)
  W.Advance(0.3)
  W.Fire("LOOT_HISTORY_UPDATE_ENCOUNTER", 99)
  W.Advance(0.3)
  C_LootHistory = nil
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"rollValue":91')
  H.contains(ev[1].raw, '"item":"Blue Belt"')
end)

H.test("core: after an update the new version announces itself once", function()
  local ns = H.Boot({ db = { loadedVersion = "0.0.1" } })
  H.contains(table.concat(W.chat, "\n"), "updated to v" .. ns.VERSION)
  local n = #W.chat
  H.Boot({ db = NavtokDiscordDB })
  H.ok(not table.concat(W.chat, "\n"):find("updated to"), "not again")
end)

H.test("loot: need filter - ignore list, blue+ by default, recipes and allowlist always", function()
  local ns = H.Boot()
  local function win(id, name, q, color, classID)
    W.items[id] = { name = name, quality = q, classID = classID }
    local l = link(id, name, color)
    W.Fire("CHAT_MSG_LOOT", "You have selected Need for: " .. l)
    W.Fire("CHAT_MSG_LOOT", "You won: " .. l)
    H.Gap()
  end
  win(12662, "Demonic Rune", 2, "1eff00")                -- ignored by ID
  win(99001, "Heavy Junkbox", 2, "1eff00")               -- ignored by name part
  win(99002, "Star Ruby", 3, "0070dd")                   -- ignored by name (unknown ID)
  win(99003, "Green Gloves", 2, "1eff00")                -- below blue
  win(99004, "Plans: Green Thing", 2, "1eff00", 9)       -- recipe: always
  win(99005, "Formula: Odd Name", 1, "ffffff")           -- recipe by name prefix
  ns.Data.NeedAllow.ids[99006] = true
  win(99006, "Allowed Green", 2, "1eff00")               -- allowlist
  win(99007, "Blue Gloves", 3, "0070dd")                 -- blue: posts
  local names = {}
  for _, e in ipairs(H.EventsOfType(ns, "loot")) do names[#names + 1] = e.raw:match('"item":"(.-)"') end
  H.eq(table.concat(names, ","), "Plans: Green Thing,Formula: Odd Name,Allowed Green,Blue Gloves")
end)

H.test("loot: old settings with needMinQuality 0 are moved to blue once", function()
  local ns = H.Boot({ db = { settings = { needMinQuality = 0 } } })
  H.eq(ns.settings.needMinQuality, 3)
  ns.settings.needMinQuality = 0 -- chosen again by the player: kept
  local ns2 = H.Boot({ db = NavtokDiscordDB })
  H.eq(ns2.settings.needMinQuality, 0)
end)

H.test("loot: probe loot prints the ID and decision of every item rolled on", function()
  local ns = H.Boot()
  SlashCmdList["NAVTOK"]("probe loot")
  W.items[12662] = { name = "Demonic Rune", quality = 2 }
  W.rollItems[7] = link(12662, "Demonic Rune", "1eff00")
  W.Fire("START_LOOT_ROLL", 7)
  H.contains(table.concat(NavtokDiscordDB.probe, "\n"), "roll [12662] = true, -- Demonic Rune (quality 2) -> a Need win would NOT post: ignored")
end)

H.test("loot: gear type travels as classID.subclassID.SLOT for weapons and armor only", function()
  local ns = H.Boot()
  W.items[19019] = { name = "Thunderfury", quality = 5, equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 4 }
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. ".")
  H.contains(H.EventsOfType(ns, "loot")[1].raw, '"gear":"2.4.WEAPON"')
  H.Gap()
  W.items[19019].classID, W.items[19019].equipLoc = 15, ""
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. ".")
  H.ok(not H.EventsOfType(ns, "loot")[2].raw:find('"gear"'), "no gear for other item classes")
end)

H.test("loot: a typical need win with gear type fits the barcode without cutting the item name", function()
  local B = H.Boot().Barcode
  local ev = { type = "loot", ts = 1764160000, seq = 12345, char = "Lynøkså", classId = 7, level = 49,
    data = { itemId = 19019, quality = 3, count = 1, item = "Alcaz Willcrusher", roll = "need",
      rollValue = 52, gear = "2.4.WEAPON" } }
  local payload = B.EncodePayload(ev)
  H.ok(#payload <= B.MAX_PAYLOAD, "fits: " .. #payload)
  H.contains(payload, "Alcaz Willcrusher")
  H.contains(payload, "2.4.WEAPON")
end)

H.test("loot: base stats and Equip effects travel as a compact list, nothing when unknown", function()
  local ns = H.Boot()
  W.items[19019] = { name = "Thunderfury", quality = 5, stats = {
    ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 45.24, ITEM_MOD_STAMINA_SHORT = 20, ITEM_MOD_STRENGTH_SHORT = 12.2,
    RESISTANCE0_NAME = 0 },
    tooltip = { "Thunderfury", "Equip: Increases your chance to dodge an attack by 1%.",
      "Equip: Improves your chance to get a critical strike by 1%.", "Equip: Does something unknown." } }
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. ".")
  H.contains(H.EventsOfType(ns, "loot")[1].raw, '"stats":"DPS45.2,STR12,STA20,DODGE1%,CRIT1%"')
  H.Gap()
  W.items[19019].stats, W.items[19019].tooltip = nil, nil
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. EPIC .. ".")
  H.ok(not H.EventsOfType(ns, "loot")[2].raw:find('"stats"'), "no stats when the client has no data")
end)

H.test("loot: stats are dropped entry by entry before the item name is cut", function()
  local B = H.Boot().Barcode
  local ev = { type = "loot", ts = 1764160000, seq = 12345, char = "Lynøkså", classId = 7, level = 49,
    data = { itemId = 19019, quality = 4, count = 1, item = "Dal'Rend's Sacred Charge of the Bear", roll = "need",
      rollValue = 52, gear = "2.7.WEAPONMAINHAND",
      stats = "DPS45.2,STR12,AGI10,STA20,ARM180,DODGE1%,CRIT1%,SP25,HEAL40,MP54,DEF9" } }
  local payload = B.EncodePayload(ev)
  H.ok(#payload <= B.MAX_PAYLOAD, "fits: " .. #payload)
  H.contains(payload, "Dal'Rend's Sacred Charge of the Bear")
  H.contains(payload, "2.7.WEAPONMAINHAND")
  H.contains(payload, "DPS45.2,STR12")
  H.ok(not payload:find("DEF9", 1, true), "last stat dropped first")
end)

H.test("loot: a typical need win with gear, stats and effects fits without trimming", function()
  local B = H.Boot().Barcode
  local ev = { type = "loot", ts = 1764160000, seq = 12345, char = "Lynøkså", classId = 7, level = 49,
    data = { itemId = 12640, quality = 4, count = 1, item = "Lionheart Helm", roll = "need", rollValue = 87,
      gear = "4.4.HEAD", stats = "STR20,STA30,ARM600,DODGE1%,CRIT1%" } }
  local payload = B.EncodePayload(ev)
  H.ok(#payload <= B.MAX_PAYLOAD, "fits: " .. #payload)
  H.contains(payload, "DODGE1%,CRIT1%")
end)

H.test("loot: LOOT_ITEM_ROLL_WON (modern client) with rollType Need posts once with the roll; greed does not", function()
  local ns = H.Boot()
  local legs = "|cffa335ee|Hitem:3100::::::::60:::::|h[Epic Legs]|h|r"
  W.items[3100] = { name = "Epic Legs", quality = 4, equipLoc = "INVTYPE_LEGS" }
  W.Fire("LOOT_ITEM_ROLL_WON", legs, 1, 2, 44, false) -- Greed
  H.eq(#H.EventsOfType(ns, "loot"), 0, "greed win is not a need win")
  W.Fire("LOOT_ITEM_ROLL_WON", legs, 1, 1, 87, false) -- Need
  W.Fire("LOOT_ITEM_ROLL_WON", legs, 1, 1, 87, false) -- fired twice: once
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"roll":"need"')
  H.contains(ev[1].raw, '"rollValue":87')
end)

H.test("loot: an epic received by trade posts, but only right after a completed trade", function()
  local ns = H.Boot()
  W.items[19019] = { name = "Thunderfury", quality = 5 }
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. EPIC .. ".") -- a vendor / quest / mail item
  H.eq(#H.EventsOfType(ns, "loot"), 0, "not a trade")
  W.Fire("TRADE_ACCEPT_UPDATE", 1, 0) -- only we accepted so far
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. EPIC .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 0, "trade not completed")
  W.Fire("TRADE_ACCEPT_UPDATE", 1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. EPIC .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 1, "received by trade")
  H.Gap()
  W.Advance(20)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. EPIC .. ".") -- long after the trade
  H.eq(#H.EventsOfType(ns, "loot"), 1, "trade window over")
end)

H.test("loot: items handed out by the Master Looter post from blue up; epics always; ignored items never", function()
  local ns = H.Boot()
  local boots = "|cff0070dd|Hitem:4100::::::::60:::::|h[Faith Healer's Boots]|h|r"
  local rune = "|cff0070dd|Hitem:4101::::::::60:::::|h[Demonic Rune]|h|r"
  local green = "|cff1eff00|Hitem:4102::::::::60:::::|h[Green Belt]|h|r"
  W.items[4100] = { name = "Faith Healer's Boots", quality = 3, equipLoc = "INVTYPE_FEET" }
  W.items[4101] = { name = "Demonic Rune", quality = 3 }
  W.items[4102] = { name = "Green Belt", quality = 2 }
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. boots .. ".") -- group loot / free for all: blue is not posted
  H.eq(#H.EventsOfType(ns, "loot"), 0, "blue without master loot")
  W.lootMethod = 2 -- Master Looter
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. boots .. ".")
  local ev = H.EventsOfType(ns, "loot")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"roll":"master"')
  H.contains(ev[1].raw, '"item":"Faith Healer\'s Boots"')
  H.Gap()
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. rune .. ".") -- on Data/NeedIgnore.lua
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. green .. ".") -- green: below blue
  H.eq(#H.EventsOfType(ns, "loot"), 1, "runes and greens are not posted")
end)

H.test("loot: items from the Master Looter follow 'Need roll wins' below epic and 'Epic loot' for epics", function()
  local ns = H.Boot()
  local blue = "|cff0070dd|Hitem:4200::::::::60:::::|h[Blue Boots]|h|r"
  local epic = "|cffa335ee|Hitem:4201::::::::60:::::|h[Epic Helm]|h|r"
  W.items[4200] = { name = "Blue Boots", quality = 3, equipLoc = "INVTYPE_FEET" }
  W.items[4201] = { name = "Epic Helm", quality = 4, equipLoc = "INVTYPE_HEAD" }
  W.lootMethod = 2
  ns.settings.enabled.need = false
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. blue .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 0, "blue master loot is off with need rolls off")
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. epic .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 1, "epic master loot still follows epic loot")
  H.Gap()
  ns.settings.enabled.need, ns.settings.enabled.loot = true, false
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. blue .. ".")
  H.eq(#H.EventsOfType(ns, "loot"), 2, "blue master loot follows need rolls, not epic loot")
end)

H.test("core: Prune drops the oldest half above the limit", function()
  local ns = H.Boot()
  local t = {}
  for i = 1, 10 do t["k" .. i] = i end
  ns.Prune(t, 10)
  H.eq(t.k1, 1, "at the limit nothing goes")
  t.k11 = 11
  ns.Prune(t, 10)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  H.eq(n, 5)
  H.ok(t.k11 and t.k10 and not t.k1, "the newest stay")
end)
