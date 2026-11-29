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
