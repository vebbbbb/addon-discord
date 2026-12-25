local function enter(name, itype, mapId)
  W.instance = name and { name = name, type = itype or "party", mapId = mapId } or nil
  W.Fire("PLAYER_ENTERING_WORLD", false, false)
end

H.test("group: final boss - the alphabetically first claimant posts, with the group names", function()
  -- we are "Testchar"; Kjell (before us) also runs NAVTOK -> Kjell posts, we do not
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell", "Zed" } end })
  enter("Deadmines", "party", 36)
  W.AddonMsg("Kjell", "C\tK:2747") -- Kjell's claim arrives first
  W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
  H.eq(W.sent[#W.sent][2], "C\tK:2747", "we claim too")
  W.Advance(2)
  H.eq(#H.EventsOfType(ns, "dungeon"), 0, "Kjell posts it")
  H.ok(ns.char.run == nil or ns.char.run.done, "our run counts as done (no popup later)")

  -- now only Zed (after us) claims -> we post
  local ns2 = H.Boot({ setup = function(w) w.party = { "Kjell", "Zed" } end })
  enter("Deadmines", "party", 36)
  W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
  W.AddonMsg("Zed", "C\tK:2747")
  W.Advance(2)
  local ev = H.EventsOfType(ns2, "dungeon")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"group":"Testchar, Kjell, Zed"')
end)

H.test("group: solo posts immediately, without a group field", function()
  local ns = H.Boot()
  W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 1)
  H.ok(not ev[1].raw:find('"group"'))
end)

H.test("group: a member's dungeon summary closes our popup and stops ours", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell" } end })
  enter("Blackmaw Hold", "party", 2974)
  W.Fire("ENCOUNTER_END", 3315, "Withermaw", 0, 5, 1)
  W.Advance(2)
  enter(nil)
  H.eq(#W.popups, 1)
  W.AddonMsg("Kjell", "D\tS:2974") -- Kjell answered Yes first
  H.eq(W.hiddenPopups[1], "NAVTOK_DUNGEON_DONE")
  -- even if we click Yes afterwards, nothing is posted twice
  W.ClickPopup("accept")
  local posts = 0
  for _, e in ipairs(H.Events(ns)) do if e.type == "dungeon" and not e.raw:find('"candidate"') then posts = posts + 1 end end
  H.eq(posts, 0)
end)

H.test("group: our Yes posts the summary and tells the group", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell" } end })
  enter("Blackmaw Hold", "party", 2974)
  W.Fire("ENCOUNTER_END", 3315, "Withermaw", 0, 5, 1)
  W.Advance(2)
  enter(nil)
  W.ClickPopup("accept")
  H.eq(W.sent[#W.sent][2], "D\tS:2974")
  local ev = H.EventsOfType(ns, "dungeon")
  H.contains(ev[#ev].raw, '"group":"Testchar, Kjell"')
end)

H.test("group: rare killed together posts once; deaths are never shared", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Abe" } end })
  W.AddonMsg("Abe", "C\tE:Creature-0-1-0-1-522-1")
  W.target = { name = "Mor'Ladim", guid = "Creature-0-1-0-1-522-1", classification = "rareelite", hostile = true, dead = true }
  W.Fire("PLAYER_TARGET_CHANGED")
  W.Advance(2)
  H.eq(#H.EventsOfType(ns, "rare"), 0, "Abe posts it")
  W.Fire("PLAYER_DEAD")
  H.eq(#H.EventsOfType(ns, "death"), 1, "own death always posts")
end)

H.test("group: the same final boss again 15 minutes later posts again", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Zed" } end })
  W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
  W.Advance(2)
  W.Advance(900)
  W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
  W.Advance(2)
  H.eq(#H.EventsOfType(ns, "dungeon"), 2)
end)

H.test("group: a member who switched the kind off does not claim (the others would be silenced)", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell" } end })
  ns.settings.enabled.dungeon = false
  enter("Deadmines", "party", 36)
  W.sent = {}
  W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
  W.Advance(2)
  local claims = 0
  for _, m in ipairs(W.sent) do if m[2]:find("^C\t") then claims = claims + 1 end end
  H.eq(claims, 0, "no claim message sent")
  H.eq(#H.EventsOfType(ns, "dungeon"), 0)
end)

H.test("group: a pvp kill is not shared or collected while the pvp kind is off", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell" } end })
  ns.settings.enabled.pvp = false
  W.sent = {}
  ns.notifiers.pvp:OwnKill("Gankster")
  H.eq(#W.sent, 0, "no H message")
  H.ok(ns.notifiers.pvp.fight == nil or next(ns.notifiers.pvp.fight.victims) == nil, "no fight recorded")
end)

-- Five members each posted the same Overlord Wyrmthalak kill: the claims were sent at ENCOUNTER_END while
-- the client refused addon messages (chat messaging lockdown) and nobody checked the result.
H.test("group: during a messaging lockdown the claim waits, the kill screenshot is taken at once", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell", "Zed" } end })
  enter("Lower Blackrock Spire", "party", 229)
  W.lockdown = true
  W.sent = {}
  W.Fire("ENCOUNTER_END", 275, "Overlord Wyrmthalak", 0, 5, 1)
  W.Advance(5)
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 1, "only the kill screenshot so far")
  H.contains(ev[1].raw, '"candidate":true')
  H.eq(#W.sent, 0, "nothing could be sent")
  W.lockdown = false
  W.AddonMsg("Kjell", "C\tK:275") -- Kjell's claim, once messages work again
  W.Advance(1.1)
  local claimed = false
  for _, m in ipairs(W.sent) do if m[2] == "C\tK:275" then claimed = true end end
  H.ok(claimed, "our claim went out after the lockdown")
  W.Advance(5)
  H.eq(#H.EventsOfType(ns, "dungeon"), 1, "Kjell posts, we do not")
end)

H.test("group: after a lockdown the winner posts with the kill screenshot and tells the group", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Zed" } end })
  enter("Lower Blackrock Spire", "party", 229)
  W.lockdown = true
  W.Fire("ENCOUNTER_END", 275, "Overlord Wyrmthalak", 0, 5, 1)
  W.Advance(3)
  W.lockdown = false
  W.AddonMsg("Zed", "C\tK:275")
  W.Advance(6)
  local ev = H.EventsOfType(ns, "dungeon")
  H.eq(#ev, 2)
  local candSeq = ev[1].raw:match('"seq":(%d+)')
  H.ok(not ev[2].raw:find('"candidate"'))
  H.contains(ev[2].raw, '"shotSeq":' .. candSeq)
  H.contains(ev[2].raw, '"encounterId":275')
  local done = false
  for _, m in ipairs(W.sent) do if m[2] == "D\tK:275" then done = true end end
  H.ok(done, "the group is told it was posted")
end)

H.test("group: a member whose claim was late skips the post when told it was posted", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Zed" } end })
  enter("Lower Blackrock Spire", "party", 229)
  W.lockdown = true
  W.Fire("ENCOUNTER_END", 275, "Overlord Wyrmthalak", 0, 5, 1)
  W.Advance(3)
  W.AddonMsg("Zed", "D\tK:275") -- Zed (after us alphabetically, but his messages got through first) posted
  W.lockdown = false
  W.Advance(10)
  H.eq(#H.EventsOfType(ns, "dungeon"), 1, "only our kept screenshot, no second post")
end)

H.test("group: messages blocked for good - known NAVTOK members decide without them", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell", "Zed" } end })
  W.AddonMsg("Kjell", "V\t") -- Kjell runs NAVTOK (heard when the group formed)
  enter("Lower Blackrock Spire", "party", 229)
  W.lockdown = true
  W.Fire("ENCOUNTER_END", 275, "Overlord Wyrmthalak", 0, 5, 1)
  for _ = 1, 100 do W.Advance(1) end
  H.eq(#H.EventsOfType(ns, "dungeon"), 1, "Kjell is first: we keep only the screenshot")

  local ns2 = H.Boot({ setup = function(w) w.party = { "Zed" } end })
  W.AddonMsg("Zed", "V\t")
  enter("Lower Blackrock Spire", "party", 229)
  W.lockdown = true
  W.Fire("ENCOUNTER_END", 275, "Overlord Wyrmthalak", 0, 5, 1)
  for _ = 1, 100 do W.Advance(1) end
  local ev = H.EventsOfType(ns2, "dungeon")
  H.eq(#ev, 2, "we are first among the known NAVTOK members: we post")
  H.contains(ev[2].raw, '"shotSeq"')
end)

local function posts(ns)
  local n = 0
  for _, e in ipairs(H.EventsOfType(ns, "dungeon")) do if not e.raw:find('"candidate"') then n = n + 1 end end
  return n
end

H.test("group: grinding - a known final boss again within 10 minutes is a new run and posts again", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Zed" } end })
  for i = 1, 3 do
    enter("Deadmines", "party", 36)
    W.Advance(400)
    W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1)
    W.Advance(5)
    H.eq(posts(ns), i)
    W.Fire("ENCOUNTER_END", 2747, "Edwin VanCleef", 0, 5, 1) -- the event twice in one run: still one post
    W.Advance(5)
    H.eq(posts(ns), i, "once per run")
    enter(nil)
    W.Advance(30)
  end
end)

H.test("group: grinding - a dungeon without a known final asks and posts after every run", function()
  for _, party in ipairs({ {}, { "Kjell" } }) do
    local ns = H.Boot({ setup = function(w) w.party = party end })
    for i = 1, 3 do
      enter("Blackmaw Hold", "party", 2974)
      W.Advance(300)
      W.Fire("ENCOUNTER_END", 3315, "Withermaw", 0, 5, 1)
      W.Advance(60)
      enter(nil)
      H.eq(#W.popups, i, "asked after run " .. i)
      W.ClickPopup("accept")
      H.eq(posts(ns), i)
      W.Advance(30)
    end
  end
end)

H.test("group: a late Yes for the last run does not cover the run that has begun since", function()
  local ns = H.Boot({ setup = function(w) w.party = { "Kjell" } end })
  enter("Blackmaw Hold", "party", 2974)
  W.Advance(20)
  W.AddonMsg("Kjell", "D\tS:2974") -- Kjell answers for the run before this one
  W.Advance(300)
  W.Fire("ENCOUNTER_END", 3315, "Withermaw", 0, 5, 1)
  W.Advance(60)
  enter(nil)
  H.eq(#W.popups, 1)
  W.ClickPopup("accept")
  H.eq(posts(ns), 1)
end)
