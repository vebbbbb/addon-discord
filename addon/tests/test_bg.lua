local function enterBG(w, instanceID)
  w.bg.instance = { true, "pvp" }
  w.bg.status = { { status = "active", map = "Warsong Gulch", instanceID = instanceID } }
  w.bg.scores = {
    { name = "Enemy", kb = 9, hk = 9, deaths = 9, honor = 9, faction = 0 },
    { name = "Testchar", kb = 7, hk = 31, deaths = 2, honor = 412, faction = 1 },
  }
  w.bg.runtime = 1234567
end

H.test("bg: win posted once, after ~1 s, with own score row", function()
  local ns = H.Boot({ setup = function(w) enterBG(w, 17) end })
  W.Fire("UPDATE_BATTLEFIELD_SCORE")
  H.eq(#H.EventsOfType(ns, "bg"), 0, "no winner yet")
  W.bg.winner = 1 -- Alliance
  W.Fire("UPDATE_BATTLEFIELD_STATUS")
  W.Fire("UPDATE_BATTLEFIELD_SCORE")
  H.eq(W.bg.requested, 1, "score data requested once")
  H.eq(#H.EventsOfType(ns, "bg"), 0, "waits for scoreboard")
  W.Advance(1.05)
  local ev = H.EventsOfType(ns, "bg")
  H.eq(#ev, 1)
  for _, k in ipairs({ '"result":"win"', '"bg":"Warsong Gulch"', '"kb":7', '"hk":31', '"deaths":2', '"honor":412',
    '"duration":1234' }) do H.contains(ev[1].raw, k) end
  for _ = 1, 5 do W.Fire("UPDATE_BATTLEFIELD_SCORE"); W.Advance(1.1) end
  H.eq(#H.EventsOfType(ns, "bg"), 1, "once per instance")
  W.Advance(2)
  H.ok(#W.screenshots >= 1)
end)

H.test("bg: loss for the other faction; realm-suffixed names match", function()
  local ns = H.Boot({ setup = function(w)
    enterBG(w, 18)
    w.bg.scores[2].name = "Testchar-Otherrealm"
  end })
  W.bg.winner = 0 -- Horde
  W.Fire("UPDATE_BATTLEFIELD_SCORE")
  W.Advance(1.1)
  local raw = H.EventsOfType(ns, "bg")[1].raw
  H.contains(raw, '"result":"loss"')
  H.contains(raw, '"kb":7')
end)

H.test("bg: /reload on the scoreboard does not post again", function()
  local ns = H.Boot({ setup = function(w) enterBG(w, 19) end })
  W.bg.winner = 1
  W.Fire("UPDATE_BATTLEFIELD_SCORE")
  W.Advance(1.1)
  H.eq(#H.EventsOfType(ns, "bg"), 1)
  local db = NavtokDiscordDB
  local ns2 = H.Boot({ db = db, setup = function(w) enterBG(w, 19); w.bg.winner = 1 end })
  W.Fire("UPDATE_BATTLEFIELD_SCORE")
  W.Advance(1.1)
  H.eq(#H.EventsOfType(ns2, "bg"), 1, "still one")
end)

H.test("bg: instanceID 0 -> start-time key, next instance posts again", function()
  local ns = H.Boot({ setup = function(w) enterBG(w, 0) end })
  W.bg.winner = 1
  W.Fire("UPDATE_BATTLEFIELD_SCORE"); W.Advance(1.1)
  -- reload 20 s later (runtime grew by the same amount => same start bucket)
  W.bg.runtime = W.bg.runtime + 20000
  W.Fire("UPDATE_BATTLEFIELD_SCORE"); W.Advance(1.1)
  H.eq(#H.EventsOfType(ns, "bg"), 1)
  -- a new game started 30 min later
  W.Advance(1800)
  W.bg.runtime = 600000
  W.Fire("UPDATE_BATTLEFIELD_SCORE"); W.Advance(1.1)
  H.eq(#H.EventsOfType(ns, "bg"), 2)
end)

H.test("bg: winner outside a battleground is ignored", function()
  local ns = H.Boot()
  W.bg.winner = 1
  W.Fire("UPDATE_BATTLEFIELD_SCORE"); W.Advance(1.1)
  H.eq(#H.EventsOfType(ns, "bg"), 0)
end)

local function modern(w, faction)
  w.bg.instance = { true, "pvp" }
  w.bg.status, w.bg.scores = {}, {}
  w.bg.myFaction = faction
  w.bg.modernScore = { killingBlows = 5, honorableKills = 21, deaths = 3, honorGained = 250 }
end

H.test("bg: Forever / modern client: PVP_MATCH_COMPLETE with C_PvP score, win when the winner is our faction", function()
  local ns = H.Boot({ setup = function(w) modern(w, 0) end })
  W.Fire("PVP_MATCH_COMPLETE", 0, 754)
  H.eq(#H.EventsOfType(ns, "bg"), 0, "waits for the scoreboard")
  W.Advance(1.05)
  local ev = H.EventsOfType(ns, "bg")
  H.eq(#ev, 1)
  for _, k in ipairs({ '"result":"win"', '"kb":5', '"hk":21', '"deaths":3', '"honor":250', '"duration":754' }) do
    H.contains(ev[1].raw, k)
  end
  W.Fire("PVP_MATCH_COMPLETE", 0, 754) -- fired again: same instance, posted once
  W.Advance(2)
  H.eq(#H.EventsOfType(ns, "bg"), 1)
end)

H.test("bg: modern client loss and draw", function()
  local ns = H.Boot({ setup = function(w) modern(w, 1) end })
  W.Fire("PVP_MATCH_COMPLETE", 0, 600) -- Horde won, we are Alliance
  W.Advance(1.05)
  H.contains(H.EventsOfType(ns, "bg")[1].raw, '"result":"loss"')
  local ns2 = H.Boot({ setup = function(w) modern(w, 1) end })
  W.Fire("PVP_MATCH_COMPLETE", 255, 600)
  W.Advance(1.05)
  H.contains(H.EventsOfType(ns2, "bg")[1].raw, '"result":"draw"')
end)

-- one finished battleground; reps: faction id -> what C_Reputation.GetFactionDataByID returns
local function finish(mapId, faction, reps)
  local ns = H.Boot({ setup = function(w)
    modern(w, 0)
    w.player.faction = faction
    w.instance = { name = "BG", type = "pvp", mapId = mapId }
    C_Reputation = C_Reputation or {} -- W.Reset removes it again
    C_Reputation.GetFactionDataByID = function(id) return reps[id] end
  end })
  W.Fire("PVP_MATCH_COMPLETE", 0, 600)
  W.Advance(1.05)
  return H.EventsOfType(ns, "bg")[1].raw
end

H.test("bg: carries the standing with the battleground's own faction", function()
  local function rep(name, reaction, low, high, at)
    return { name = name, reaction = reaction, currentReactionThreshold = low, nextReactionThreshold = high, currentStanding = at }
  end
  local reps = {
    [889] = rep("Warsong Outriders", 6, 9000, 21000, 13200),
    [890] = rep("Silverwing Sentinels", 5, 3000, 9000, 3000),
    [510] = rep("The Defilers", 8, 42000, 42000, 42000),
  }
  H.contains(finish(489, "Horde", reps), '"rep":"Warsong Outriders~6~4200~12000"')
  H.contains(finish(489, "Alliance", reps), '"rep":"Silverwing Sentinels~5~0~6000"')
  H.contains(finish(529, "Horde", reps), '"rep":"The Defilers~8"')
  H.ok(not finish(30, "Horde", reps):find('"rep"', 1, true), "unknown faction: the post simply has no standing")
  H.ok(not finish(1, "Horde", reps):find('"rep"', 1, true), "unknown battleground")
end)
