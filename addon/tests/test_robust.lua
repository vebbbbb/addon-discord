-- Robustness: errors are contained, nothing runs while idle, combat-safe chat hiding, no stuck capture.

H.test("robust: a failing handler or timer never stops the others; errors are kept and listed", function()
  local ns = H.Boot()
  ns.On("PLAYER_LEVEL_UP", function() error("boom") end) -- a broken listener on a busy event
  W.Fire("PLAYER_LEVEL_UP", 21)
  H.eq(#H.EventsOfType(ns, "level"), 1, "the level notifier still posted")
  ns.After(0.1, function() error("timer boom") end)
  W.Advance(1)
  H.eq(#NavtokDiscordDB.errors, 2)
  H.contains(NavtokDiscordDB.errors[1], "PLAYER_LEVEL_UP")
  H.contains(NavtokDiscordDB.errors[2], "timer boom")
  SlashCmdList["NAVTOK"]("errors")
  H.contains(W.chat[#W.chat], "2 error(s)")
  for i = 1, 80 do ns.Error("x", i) end
  H.eq(#NavtokDiscordDB.errors, ns.MAX_ERRORS, "capped")
end)

H.test("robust: hooks are protected", function()
  local ns = H.Boot()
  ns.Hook("RollOnLoot", function() error("hook boom") end)
  RollOnLoot(1, 1) -- the stub only keeps the last hook for a name: this is ours
  H.contains(NavtokDiscordDB.errors[#NavtokDiscordDB.errors], "hook boom")
end)

H.test("robust: idle = no per-frame work and no timers", function()
  local ns = H.Boot()
  W.Advance(5)
  H.ok(not ns.Screenshot.driver:IsShown(), "screenshot driver hidden while idle")
  H.eq(#W.timers, 0, "no heartbeat or other timer while nothing happens")
  W.Fire("PLAYER_LEVEL_UP", 21)
  W.Advance(3)
  H.eq(#H.EventsOfType(ns, "level"), 1)
  H.ok(#W.screenshots >= 1, "screenshot taken")
  W.Advance(1)
  H.ok(not ns.Screenshot.driver:IsShown(), "hidden again after the capture")
  H.ok(not _G.NavtokDiscordBarcode:IsShown(), "barcode hidden")
end)

H.test("robust: in combat, protected frames are not touched; others are hidden and restored", function()
  local ns = H.Boot()
  ChatFrame1.protected = true
  W.inCombat = true
  ns.EmitNow("loot", { itemId = 1, item = "X" })
  W.Frame()
  H.eq(ChatFrame1:GetAlpha(), 1, "protected chat frame untouched in combat")
  H.eq(ChatFrame2:GetAlpha(), 0, "normal chat frame hidden")
  W.Frame(); W.Frame()
  H.eq(ChatFrame2:GetAlpha(), 1, "restored")
  ChatFrame1.protected = nil
end)

H.test("robust: a capture that never finishes is reset by the watchdog", function()
  local ns = H.Boot()
  ns.settings.holdFrames = 100000 -- the capture would never end on its own
  ns.EmitNow("loot", { itemId = 1, item = "X" })
  W.Frame(); W.Frame()
  H.ok(_G.NavtokDiscordBarcode:IsShown())
  W.Advance(4)
  H.eq(ns.Screenshot.state, "idle")
  H.ok(not _G.NavtokDiscordBarcode:IsShown(), "barcode hidden by the watchdog")
  H.eq(ChatFrame1:GetAlpha(), 1, "chat restored")
  H.contains(NavtokDiscordDB.errors[#NavtokDiscordDB.errors], "stuck")
end)

-- Seen live on 2026-12-22 (Forever 1.60): unit names, GUIDs and chat text arrive as secret values.
local function noErrors() H.eq(#NavtokDiscordDB.errors, 0, "errors: " .. table.concat(NavtokDiscordDB.errors, " | ")) end

H.test("secret: a rare whose GUID or name is secret is skipped without an error", function()
  local ns = H.Boot()
  for _, field in ipairs({ "guid", "name", "classification" }) do
    W.target = { name = "Mor'Ladim", guid = "Creature-0-4372-0-17-522-00002A3F1C", classification = "rare",
      level = 35, hostile = true, dead = true }
    W.target[field] = W.Secret()
    W.Fire("PLAYER_TARGET_CHANGED")
    W.Fire("UNIT_HEALTH", "target")
    H.eq(next(ns.notifiers.rare.seen), nil, field .. " is never stored")
  end
  H.eq(#H.EventsOfType(ns, "rare"), 0)
  noErrors()
end)

H.test("secret: a rare with a secret tap state is not claimed, the XP message still posts it", function()
  local ns = H.Boot()
  W.target = { name = "Mor'Ladim", guid = "Creature-0-4372-0-17-522-00002A3F1C", classification = "rare",
    level = W.Secret(), hostile = true, dead = true, tapDenied = W.Secret() }
  W.Fire("PLAYER_TARGET_CHANGED")
  H.eq(#H.EventsOfType(ns, "rare"), 0, "maybe someone else's kill")
  W.Fire("CHAT_MSG_COMBAT_XP_GAIN", "Mor'Ladim dies, you gain 1450 experience.")
  H.eq(#H.EventsOfType(ns, "rare"), 1)
  noErrors()
end)

H.test("secret: a death is posted without the killer when the target's name is secret", function()
  local ns = H.Boot()
  W.target = { name = W.Secret(), hostile = true }
  W.Fire("PLAYER_TARGET_CHANGED")
  W.Fire("PLAYER_DEAD")
  local ev = H.EventsOfType(ns, "death")
  H.eq(#ev, 1)
  H.eq(ev[1].raw:find('"killer"', 1, true), nil)
  noErrors()
end)

H.test("secret: the death recap still names the killer; a secret recap name is left out", function()
  local source
  local old = C_DeathRecap
  C_DeathRecap = { GetRecapEvents = function() return { { sourceName = source, sourceGUID = W.Secret() } } end }
  local ok, err = pcall(function()
    for _, c in ipairs({ { "Hogger", true }, { W.Secret(), false } }) do
      local ns = H.Boot()
      source = c[1]
      W.target = { name = W.Secret(), hostile = true }
      W.Fire("PLAYER_DEAD")
      local ev = H.EventsOfType(ns, "death")
      H.eq(#ev, 1)
      H.eq(ev[1].raw:find('"killer":"Hogger"', 1, true) ~= nil, c[2])
      noErrors()
    end
  end)
  C_DeathRecap = old
  if not ok then error(err, 0) end
end)

H.test("secret: secret chat messages are ignored, readable ones after them still post", function()
  local ns = H.Boot()
  for _, e in ipairs({ "CHAT_MSG_SKILL", "CHAT_MSG_LOOT", "CHAT_MSG_SYSTEM", "CHAT_MSG_COMBAT_XP_GAIN",
    "CHAT_MSG_COMBAT_HONOR_GAIN", "CHAT_MSG_ADDON" }) do W.Fire(e, W.Secret(), W.Secret()) end
  W.Advance(3)
  noErrors()
  W.Fire("CHAT_MSG_SKILL", "Your skill in Mining has increased to 75.")
  H.eq(#H.EventsOfType(ns, "skill"), 1)
end)

H.test("secret: only the secret arguments become nil, positions and trailing nils are kept", function()
  local ns = H.Boot()
  local n, a, b, c, d = (function(...) return select("#", ...), ... end)(ns.PlainArgs(1, W.Secret(), false, nil))
  H.eq(n, 4) H.eq(a, 1) H.eq(b, nil) H.eq(c, false) H.eq(d, nil)
end)
