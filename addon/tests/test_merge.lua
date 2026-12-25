-- Merging: one action = one post (Core.lua ns.Emit + Merge.lua). These tests never call
-- H.Events before the window has passed, so the real timer-driven flush is used.
local function logged(ns) return ns.char.events end
local function last(ns) local e = logged(ns) return e[#e] end

local function enchanting(ns)
  W.Fire("CHAT_MSG_SKILL", "Your skill in Enchanting has increased to 225.")
  W.Fire("ACHIEVEMENT_EARNED", 62019) -- Expert Enchanter (Tradeskills: Enchanting)
  W.Advance(0.4)
  W.Fire("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2802, 7, 6)
end

H.test("merge: skill 225 + legacy challenge + legacy level-up = exactly one post, one screenshot", function()
  local ns = H.Boot({ setup = function(w) w.renown[2802] = 6 end })
  local shots = #W.screenshots
  enchanting(ns)
  H.eq(#logged(ns), 0, "waits for the merge window")
  W.Advance(3)
  H.eq(#logged(ns), 1)
  local raw = last(ns)
  H.contains(raw, '"type":"legacy"')
  H.contains(raw, '"text":"Expert Enchanter"')
  H.contains(raw, '"llvl":7')
  H.contains(raw, '"lup":1')
  H.ok(not raw:find('"more"'), "the skill-up is implied by the tradeskill challenge")
  H.eq(#W.screenshots - shots, 1, "one screenshot")
  W.Advance(10)
  H.eq(#logged(ns), 1, "nothing else follows")
end)

H.test("merge: the level-up may arrive first; a late level-up after the post is not posted alone", function()
  local ns = H.Boot({ setup = function(w) w.renown[2802] = 3 end })
  W.Fire("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2802, 5, 3)
  W.Fire("ACHIEVEMENT_EARNED", 62019)
  W.Advance(3)
  H.eq(#logged(ns), 1)
  H.contains(last(ns), '"lup":2')
  H.contains(last(ns), '"llvl":5')
  W.Fire("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2802, 6, 5) -- 3 s later, from the same challenge
  W.Advance(3)
  H.eq(#logged(ns), 1)
end)

H.test("merge: a legacy level-up alone is one standalone post; every challenge shows the level", function()
  local ns = H.Boot({ setup = function(w) w.renown[2802] = 4 end })
  W.Fire("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2802, 5, 4)
  W.Advance(3)
  H.eq(#logged(ns), 1)
  H.contains(last(ns), '"sub":"legacy"')
  H.contains(last(ns), '"rank":5')
  W.Advance(20)
  W.Fire("ACHIEVEMENT_EARNED", 62382) -- Explorer, no level-up
  W.Advance(3)
  H.eq(#logged(ns), 2)
  H.contains(last(ns), '"llvl":5')
  H.ok(not last(ns):find('"lup"'))
end)

H.test("merge: unrelated events 3 s apart are two posts; together the lower one is an extra line", function()
  local ns = H.Boot()
  W.Fire("CHAT_MSG_SKILL", "Your skill in Mining has increased to 150.")
  W.Advance(3)
  W.Fire("PLAYER_LEVEL_UP", 21)
  W.Advance(3)
  H.eq(#logged(ns), 2)
  W.Fire("CHAT_MSG_SKILL", "Your skill in Mining has increased to 225.")
  W.Fire("PLAYER_LEVEL_UP", 22)
  W.Advance(3)
  H.eq(#logged(ns), 3)
  H.contains(last(ns), '"type":"level"')
  H.contains(last(ns), '"more":"Mining 225"')
end)

H.test("merge: deaths are never delayed or merged; logout logs waiting events", function()
  local ns = H.Boot()
  W.Fire("CHAT_MSG_SKILL", "Your skill in Mining has increased to 150.")
  W.Fire("PLAYER_DEAD")
  H.eq(#logged(ns), 1)
  H.contains(last(ns), '"type":"death"')
  W.Fire("PLAYER_LOGOUT")
  H.eq(#logged(ns), 2, "the skill-up is logged at logout (posted late)")
  H.contains(last(ns), '"type":"skill"')
end)

H.test("merge: the barcode keeps whole extra lines when space runs out", function()
  local ns = H.Boot()
  local ev = { type = "loot", ts = 1764160000, seq = 1, char = "Testchar", classId = 1, level = 60,
    data = { itemId = 19019, quality = 5, count = 1, item = "Thunderfury, Blessed Blade of the Windseeker",
      more = "Mining 225; Reached level 60; Exalted with Timbermaw Hold; Reached level 61; Mining 300; "
        .. "Exalted with Argent Dawn; Reached level 62; Exalted with Cenarion Circle" } }
  local p = ns.Barcode.EncodePayload(ev)
  H.ok(#p <= ns.Barcode.MAX_PAYLOAD)
  H.ok(not p:find("Cenarion", 1, true), "last line dropped whole")
  H.ok(not p:find("; $"), "no dangling separator")
end)

H.test("merge: the winner keeps the lines it already carries (weekly satchel loot + a loot line)", function()
  local ns = H.Boot()
  local etype, data = ns.Merge.Combine({
    { type = "weekly", data = { item = "Gold Ring", more = "4x Thorium Bar" }, opts = {}, at = 0 },
    { type = "loot", data = { item = "Thunderfury" }, opts = {}, at = 0 },
  })
  H.eq(etype, "weekly")
  H.contains(data.more, "4x Thorium Bar")
  H.contains(data.more, "Looted [Thunderfury]")
end)

-- Cake: "Master of Alterac Valley" and, right after it, "Now Exalted with Stormpike Guard". The faction list
-- is scanned 2 s after UPDATE_FACTION, when the challenge's merge window has already closed.
H.test("merge: a reputation challenge is one post, the standing noticed after it is not posted again", function()
  local ns = H.Boot({ setup = function(w)
    w.factions = { { name = "Stormpike Guard", standingID = 7, factionID = 730 },
      { name = "Stormwind", standingID = 5, factionID = 72 } }
  end })
  W.factions[1].standingID = 8
  W.Fire("CHAT_MSG_COMBAT_FACTION_CHANGE", "Reputation with Stormpike Guard increased by 100.")
  W.Fire("UPDATE_FACTION")
  W.Fire("ACHIEVEMENT_EARNED", 62046) -- Master of Alterac Valley
  W.Advance(8)
  H.eq(#logged(ns), 1)
  H.contains(last(ns), '"type":"legacy"')
  W.factions[2].standingID = 6 -- another faction, not what the challenge says
  W.Fire("CHAT_MSG_COMBAT_FACTION_CHANGE", "Reputation with Stormwind increased by 100.")
  W.Fire("UPDATE_FACTION"); W.Advance(5)
  H.eq(#logged(ns), 2)
  H.contains(last(ns), '"faction":"Stormwind"')
  W.Advance(20)
  W.factions[2].standingID = 8 -- Exalted later on, without a challenge
  W.Fire("UPDATE_FACTION"); W.Advance(5)
  H.eq(#logged(ns), 3)
end)
