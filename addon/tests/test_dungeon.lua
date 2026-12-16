local function enter(name, itype, mapId)
  W.instance = name and { name = name, type = itype or "party", mapId = mapId } or nil
  W.Fire("PLAYER_ENTERING_WORLD", false, false)
end

H.test("dungeon: known final boss posts right away; no summary on leaving", function()
  local ns = H.Boot()
  enter("Deadmines", "party", 36)
  W.Fire("ENCOUNTER_END", 2741, "Rhahk'Zor", 0, 5, 1)
  W.Advance(60)
  W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 2, "candidate for Rhahk'Zor + final")
  H.contains(ev[1].raw, '"candidate":true')
  H.contains(ev[2].raw, '"instance":"Deadmines"')
  H.contains(ev[2].raw, '"bosses":2')
  H.ok(not ev[2].raw:find('"candidate"'), "final is a normal post")
  enter(nil)
  H.eq(#H.EventsOfType(ns, "dungeon"), 2, "no summary after a known final")
end)

local function kills(ids)
  for _, k in ipairs(ids) do W.Fire("ENCOUNTER_END", k[1], k[2], 0, 5, 1); W.Advance(60) end
end

H.test("dungeon: leave alive without final -> popup; Yes posts summary with last boss shot", function()
  local ns = H.Boot()
  enter("Blackmaw Hold", "party", 2974)
  kills({ { 3315, "Withermaw" }, { 3316, "Impaan the Imprisoner" } })
  W.Fire("ENCOUNTER_END", 3327, "Elder Shaman Bloodmane", 0, 5, 0) -- wipe on a boss: ignored
  local cands = H.EventsOfType(ns, "dungeon")
  H.eq(#cands, 2, "a candidate screenshot per boss kill")
  H.contains(cands[1].raw, '"candidate":true')
  local lastSeq = cands[2].raw:match('"seq":(%d+)')
  H.eq(#W.popups, 0)
  enter(nil) -- hearth out, alive
  H.eq(#W.popups, 1, "asked once")
  H.eq(W.popups[1].arg1, "Blackmaw Hold")
  H.eq(#H.EventsOfType(ns, "dungeon"), 2, "nothing posted before the answer")
  W.ClickPopup("accept")
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 3)
  local s = ev[3].raw
  H.ok(not s:find('"candidate"'))
  for _, k in ipairs({ '"shotSeq":' .. lastSeq, '"bosses":2', '"instance":"Blackmaw Hold"',
    '"encounter":"Impaan the Imprisoner"' }) do H.contains(s, k) end
  enter(nil)
  H.eq(#W.popups, 1, "not asked again")
end)

H.test("dungeon: answering No posts nothing", function()
  local ns = H.Boot()
  enter("Alcaz Prison", "party", 2994)
  kills({ { 3403, "Overseer Wrex" } })
  enter(nil)
  W.ClickPopup("cancel")
  H.eq(#H.EventsOfType(ns, "dungeon"), 1, "only the candidate")
end)

H.test("dungeon: dying and running back never asks; leaving alive later does", function()
  local ns = H.Boot()
  enter("The Drowned City", "party", 2970)
  kills({ { 3474, "Zul'Alai" } })
  W.player.dead = true -- wipe, release: ghost at the graveyard outside
  enter(nil)
  W.Fire("ZONE_CHANGED_NEW_AREA")
  H.eq(#W.popups, 0, "no popup for a death")
  enter("The Drowned City", "party", 2970) -- runback: resurrected inside
  W.player.dead = false
  H.ok(ns.char.run and ns.char.run.bosses == 1, "same run continues")
  kills({ { 3475, "Var'Taka" } })
  enter(nil)
  H.eq(#W.popups, 1)
  W.ClickPopup("accept")
  H.contains(H.EventsOfType(ns, "dungeon")[3].raw, '"bosses":2')
end)

H.test("dungeon: spirit healer outside never asks; /navtok done asks on demand", function()
  local ns = H.Boot()
  enter("Krol'dok Stronghold", "party", 3039)
  kills({ { 3450, "Slavecrusher Grox" } })
  W.player.dead = true
  enter(nil)
  W.player.dead = false -- resurrected at the spirit healer, walks away
  W.Fire("ZONE_CHANGED_NEW_AREA")
  H.eq(#W.popups, 0)
  SlashCmdList["NAVTOK"]("done")
  H.eq(#W.popups, 1)
  W.ClickPopup("accept")
  H.eq(#H.EventsOfType(ns, "dungeon"), 2)
end)

H.test("dungeon: final boss killed -> no popup; run survives /reload", function()
  local ns = H.Boot()
  enter("Deadmines", "party", 36)
  kills({ { 2741, "Rhahk'Zor" } })
  local ns2 = H.Boot({ db = NavtokDiscordDB, setup = function(w) w.instance = { name = "Deadmines", type = "party", mapId = 36 } end })
  H.ok(ns2.char.run and ns2.char.run.bosses == 1, "run kept across /reload")
  kills({ { 2747, "Edwin VanCleef" } })
  enter(nil)
  H.eq(#W.popups, 0)
  local ev = H.EventsOfType(ns2, "dungeon")
  H.contains(ev[#ev].raw, '"bosses":2')
end)

H.test("dungeon: raid left without final asks too; no kills -> no popup", function()
  H.Boot()
  enter("Alcaz Prison", "party", 2994)
  enter(nil)
  H.eq(#W.popups, 0)
  enter("Nightmare Grove", "raid", 2832)
  W.Fire("ENCOUNTER_END", 9001, "Some New Raid Boss", 0, 20, 1)
  enter(nil) -- back in the open world
  H.eq(#W.popups, 1)
end)

H.test("dungeon: unknown id but known final name still posts (fallback)", function()
  local ns = H.Boot()
  W.Fire("ENCOUNTER_END", 99999, "Edwin VanCleef", 1, 5, 1)
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"instance":"Deadmines"')
end)

H.test("dungeon: leaving in combat asks only when combat ends", function()
  local ns = H.Boot()
  enter("Blackmaw Hold", "party", 2974)
  kills({ { 3315, "Withermaw" } })
  W.inCombat = true
  enter(nil)
  H.eq(#W.popups, 0, "no dialog in combat")
  W.inCombat = false
  W.Fire("PLAYER_REGEN_ENABLED")
  H.eq(#W.popups, 1, "asked after combat")
end)

H.test("dungeon: an empty instance name right after zoning falls back to the zone name, and is filled in later", function()
  local ns = H.Boot()
  W.zone = "Blackrock Depths"
  enter("", "party", 230)
  W.Fire("ENCOUNTER_END", 9001, "Some Boss", 0, 5, 1)
  H.contains(H.EventsOfType(ns, "dungeon")[1].raw, '"instance":"Blackrock Depths"')
end)

H.test("dungeon: the same dungeon days later is a new run, not the old one continued", function()
  local ns = H.Boot()
  enter("Deadmines", "party", 36)
  W.Fire("ENCOUNTER_END", 2741, "Rhahk'Zor", 0, 5, 1)
  W.player.dead = true
  enter(nil) -- died and released: the run is kept as "away"
  H.eq(ns.char.run.bosses, 1)
  W.player.dead = false
  W.Advance(7 * 3600)
  enter("Deadmines", "party", 36)
  H.eq(ns.char.run.bosses, 0, "fresh run")
end)

-- Current-tier raids: every boss is one post with the progress, never a question on leaving.
H.test("raid progress: every Hyjal Summit boss posts N/13, no candidates, no popup", function()
  local ns = H.Boot()
  enter("Hyjal Summit", "raid", 2981)
  kills({ { 3337, "Bandalar, Summit Guardian" }, { 3338, "Old Gloomlurker" }, { 3339, "Time-Lost Battalion" } })
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 3)
  for i, e in ipairs(ev) do
    H.ok(not e.raw:find('"candidate"'), "a real post")
    H.contains(e.raw, '"bosses":' .. i)
    H.contains(e.raw, '"total":13')
    H.contains(e.raw, '"instance":"Hyjal Summit"')
  end
  H.contains(ev[3].raw, '"encounter":"Time-Lost Battalion"')
  enter(nil)
  H.eq(#W.popups, 0, "no 'did you complete' for a progress raid")
end)

H.test("raid progress: the lockout counts bosses killed before you joined", function()
  local ns = H.Boot()
  local bosses = {}
  for i = 1, 13 do bosses[i] = { "Boss" .. i, i <= 4 } end
  bosses[6][1] = "Priestess of the Eclipse"
  W.lock = { done = 4, bosses = bosses }
  enter("Hyjal Summit", "raid", 2981)
  -- the lockout has not caught up yet: the boss is not flagged killed -> 4 + 1
  W.Fire("ENCOUNTER_END", 3341, "Priestess of the Eclipse", 0, 25, 1)
  H.contains(H.EventsOfType(ns, "dungeon")[1].raw, '"bosses":5')
  W.Advance(60)
  -- the lockout already counts the boss that just died
  bosses[7] = { "The Restoration of Ala'ro", true }
  W.lock.done = 6
  bosses[6][2] = true
  W.Fire("ENCOUNTER_END", 3342, "The Restoration of Ala'ro", 0, 25, 1)
  local ev = H.EventsOfType(ns, "dungeon")
  H.contains(ev[2].raw, '"bosses":6')
  H.contains(ev[2].raw, '"total":13')
end)

H.test("raid progress: switched off with /navtok off raidboss; other raids unchanged", function()
  local ns = H.Boot()
  ns.settings.enabled.raidboss = false
  enter("Hyjal Summit", "raid", 2981)
  W.Fire("ENCOUNTER_END", 3337, "Bandalar, Summit Guardian", 0, 25, 1)
  H.eq(#H.EventsOfType(ns, "dungeon"), 0)
  ns.settings.enabled.raidboss = nil
  enter("Molten Core", "raid", 409)
  W.Fire("ENCOUNTER_END", 663, "Lucifron", 0, 40, 1)
  H.contains(H.EventsOfType(ns, "dungeon")[1].raw, '"candidate":true')
end)

H.test("raid progress: The Barrow Deeps counts to 8, optional Chillhowl posts but does not count", function()
  local ns = H.Boot()
  enter("The Barrow Deeps", "raid", 3052)
  W.Fire("ENCOUNTER_END", 3483, "Well of Sorrow", 0, 10, 1)
  W.Advance(60)
  W.Fire("ENCOUNTER_END", 3491, "Chillhowl", 0, 10, 1)
  W.Advance(60)
  W.Fire("ENCOUNTER_END", 3484, "Amethrax", 0, 10, 1)
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 3, "every kill is posted")
  H.contains(ev[1].raw, '"total":8')
  H.contains(ev[1].raw, '"bosses":1')
  H.contains(ev[2].raw, '"bosses":1') -- Chillhowl: still 1/8
  H.contains(ev[3].raw, '"bosses":2')
  W.Advance(60)
  -- Scarlet Enclave (Season of Discovery) is in the client data but not in Forever: a normal raid here
  enter("Scarlet Enclave", "raid", 2856)
  W.Fire("ENCOUNTER_END", 3185, "Balnazzar", 0, 25, 1)
  H.contains(H.EventsOfType(ns, "dungeon")[4].raw, '"candidate":true')
end)

H.test("final boss by name only inside its own instance", function()
  local ns = H.Boot()
  local F = ns.Data.FindFinalBoss
  H.eq(F(99999, "Balnazzar", "Scarlet Enclave"), nil)
  H.eq(F(99999, "Balnazzar", "Stratholme").instance, "Stratholme: Live")
  H.eq(F(99999, "Edwin VanCleef", "The Deadmines"), nil) -- different spelling: id decides
  H.eq(F(99999, "Edwin VanCleef", "Deadmines").instance, "Deadmines")
  H.eq(F(99999, "Edwin VanCleef").instance, "Deadmines") -- instance unknown: name alone
  H.eq(F(2747, "anything", "anywhere").instance, "Deadmines")
end)
