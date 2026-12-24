-- test_audit.lua: the opt-in loot audit (master loot handed out, items traded away)
local function run(cmd) SlashCmdList["NAVTOK"](cmd) end
local HELM = "|cffa335ee|Hitem:5001::::::::60:::::|h[Epic Helm]|h|r"
local BOOTS = "|cff0070dd|Hitem:5002::::::::60:::::|h[Blue Boots]|h|r"
local CLOTH = "|cff1eff00|Hitem:5003::::::::60:::::|h[Green Cloth]|h|r"

local function boot(on)
  local ns = H.Boot()
  W.items[5001] = { name = "Epic Helm", quality = 4 }
  W.items[5002] = { name = "Blue Boots", quality = 3 }
  W.items[5003] = { name = "Green Cloth", quality = 2 }
  W.instance = { name = "Molten Core", type = "raid", mapId = 409 }
  W.raidSize = 25
  W.candidates = { "Thrall", "Jaina" }
  for _, k in ipairs(on or {}) do run("on " .. k) end
  return ns
end
local function audits(ns) return H.EventsOfType(ns, "audit") end
local function click(ns, mark)
  local f = ns.notifiers.audit.frame
  H.ok(f and f:IsShown(), "the question is on screen")
  f.buttons[mark].scripts.OnClick(f.buttons[mark])
end
local function give(slot, who)
  GiveMasterLoot(slot, who)
  W.Fire("LOOT_SLOT_CLEARED", slot)
end
local function trade(offer, complete)
  W.units.NPC = { name = "Jaina" }
  W.offer = offer
  W.Fire("TRADE_SHOW")
  W.Fire("TRADE_ACCEPT_UPDATE", 1, 0)
  W.Fire("TRADE_ACCEPT_UPDATE", 1, 1)
  W.offer = nil
  W.Fire("TRADE_ACCEPT_UPDATE", 0, 0)
  W.Fire("TRADE_CLOSED")
  if complete then W.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE) end
end

H.test("audit: off until switched on", function()
  local ns = boot()
  W.loot = { HELM }
  W.Fire("LOOT_OPENED")
  give(1, 1)
  trade({ mine = { { HELM } } }, true)
  W.Advance(130)
  H.eq(#audits(ns), 0)
  H.ok(not ns.notifiers.audit.frame, "no question")
end)

H.test("audit: an item handed out is logged with player, mark, raid and last boss", function()
  local ns = boot({ "audit" })
  W.Fire("ENCOUNTER_END", 672, "Ragnaros", 9, 25, 1)
  H.Gap()
  W.loot = { BOOTS, HELM }
  W.Fire("LOOT_OPENED")
  give(2, 1)
  H.eq(#audits(ns), 0, "waits for the mark")
  click(ns, "os")
  local ev = audits(ns)
  H.eq(#ev, 1)
  for _, s in ipairs({ '"sub":"loot"', '"mark":"os"', '"item":"Epic Helm"', '"itemId":5001', '"quality":4', '"to":"Thrall"',
    '"place":"Molten Core"', '"boss":"Ragnaros"' }) do H.contains(ev[1].raw, s) end
  H.ok(not ev[1].raw:find('"conf"', 1, true), "confirmed by the game")
  H.ok(not ns.notifiers.audit.frame:IsShown(), "question closed")
end)

H.test("audit: several items queue up; no answer logs them as not marked", function()
  local ns = boot({ "audit" })
  W.loot = { BOOTS, HELM }
  W.Fire("LOOT_OPENED")
  give(1, 1)
  give(2, 2)
  click(ns, "de")
  W.Advance(125)
  local ev = audits(ns)
  H.eq(#ev, 2)
  H.contains(ev[1].raw, '"mark":"de"')
  H.contains(ev[1].raw, '"to":"Thrall"')
  H.ok(not ev[2].raw:find('"mark"', 1, true))
  H.contains(ev[2].raw, '"to":"Jaina"')
end)

H.test("audit: a hand-out the game never confirms is logged as such; a retry replaces it", function()
  local ns = boot({ "audit" })
  W.loot = { HELM }
  W.Fire("LOOT_OPENED")
  GiveMasterLoot(1, 1) -- bags full ...
  W.Advance(1)
  give(1, 2)           -- ... so somebody else gets it
  click(ns, "ms")
  W.Advance(6)
  H.eq(#audits(ns), 1)
  H.contains(audits(ns)[1].raw, '"to":"Jaina"')
  GiveMasterLoot(1, 1)
  W.Advance(6)
  click(ns, "ms")
  H.contains(audits(ns)[2].raw, '"conf":"no"')
end)

H.test("audit: minimum quality, and the question waits for the end of combat", function()
  local ns = boot({ "audit" })
  W.loot = { CLOTH, HELM }
  W.Fire("LOOT_OPENED")
  give(1, 1)
  H.ok(not ns.notifiers.audit.frame, "green is below the minimum")
  W.inCombat = true
  give(2, 1)
  H.ok(not (ns.notifiers.audit.frame and ns.notifiers.audit.frame:IsShown()), "not during combat")
  W.inCombat = false
  W.Fire("PLAYER_REGEN_ENABLED")
  click(ns, "ms")
  H.eq(#audits(ns), 1)
  run("set audit green")
  give(1, 1)
  click(ns, "de")
  H.eq(#audits(ns), 2)
end)

H.test("audit: open questions are logged at logout", function()
  local ns = boot({ "audit" })
  W.loot = { HELM, BOOTS }
  W.Fire("LOOT_OPENED")
  give(1, 1)
  GiveMasterLoot(2, 2)
  W.Fire("PLAYER_LOGOUT")
  H.eq(#audits(ns), 2)
end)

H.test("audit: a completed trade logs each item given away, money and what came back", function()
  local ns = boot({ "audittrade" })
  trade({ mine = { { HELM }, { CLOTH, 5 }, { BOOTS } }, theirs = { { CLOTH, 20 } }, gotMoney = 500000 }, true)
  click(ns, "ms")
  click(ns, "de")
  local ev = audits(ns)
  H.eq(#ev, 2, "the green item is below the minimum")
  for _, s in ipairs({ '"sub":"trade"', '"item":"Epic Helm"', '"to":"Jaina"', '"gotMoney":500000', '"got":"Green Cloth x20"' }) do
    H.contains(ev[1].raw, s)
  end
  H.contains(ev[2].raw, '"item":"Blue Boots"')
  H.ok(not ev[2].raw:find("gotMoney", 1, true), "money is counted once")
end)

H.test("audit: cancelled trades and trades outside a group are not logged", function()
  local ns = boot({ "audittrade" })
  trade({ mine = { { HELM } } }, false)
  W.Advance(130)
  H.eq(#audits(ns), 0, "cancelled")
  W.raidSize = 0
  trade({ mine = { { HELM } } }, true)
  W.Advance(130)
  H.eq(#audits(ns), 0, "not in a group")
end)

H.test("audit: hidden names never raise an error", function()
  local ns = boot({ "audit", "audittrade" })
  W.loot, W.candidates = { HELM }, { W.Secret() }
  W.Fire("LOOT_OPENED")
  give(1, 1)
  click(ns, "ms")
  W.units.NPC = { name = W.Secret() }
  H.eq(#audits(ns), 1)
  H.ok(not audits(ns)[1].raw:find('"to"', 1, true))
  H.eq(#ns.db.errors, 0)
end)

H.test("audit: is never merged with another post, and fits the barcode", function()
  local ns = boot({ "audit" })
  W.loot = { HELM }
  W.Fire("LOOT_OPENED")
  give(1, 1)
  W.Fire("PLAYER_LEVEL_UP", 21)
  click(ns, "ms")
  H.eq(#audits(ns), 1)
  H.eq(#H.EventsOfType(ns, "level"), 1)
  local p = ns.Barcode.EncodePayload({ type = "audit", ts = 1764160000, seq = 123, char = "Averylongname", classId = 1, level = 60,
    data = { sub = "trade", mark = "os", itemId = 19019, quality = 5, count = 1, to = "Anotherlongname", place = "Blackrock Spire",
      item = "Thunderfury, Blessed Blade of the Windseeker", gotCount = 3, got = ("Some Long Item Name; "):rep(3) .. "End" } })
  H.ok(#p <= ns.Barcode.MAX_PAYLOAD)
  H.contains(p, "Thunderfury, Blessed Blade of the Windseeker")
end)
