local function run(cmd) SlashCmdList["NAVTOK"](cmd) end

H.test("commands: status, position, chat, debug, mode", function()
  local ns = H.Boot()
  H.eq(SLASH_NAVTOK1, "/navtok")
  run("")
  H.ok(#W.chat > 0)
  run("position bl")
  H.eq(ns.settings.position, "BOTTOMLEFT")
  run("position nowhere")
  H.eq(ns.settings.position, "BOTTOMLEFT")
  run("chat off"); H.eq(ns.settings.hideChat, false)
  run("chat on"); H.eq(ns.settings.hideChat, true)
  run("debug"); H.eq(ns.settings.debug, true)
  run("mode band"); H.eq(ns.settings.mode, "band")
  run("mode screenshot"); H.eq(ns.settings.mode, "screenshot")
end)

H.test("commands: test <type> works for every notifier and marks test", function()
  local ns = H.Boot()
  for _, t in ipairs(ns.notifierOrder) do run("test " .. t) end
  local ev = H.Events(ns)
  H.eq(#ev, #ns.notifierOrder)
  local seen = {}
  for _, e in ipairs(ev) do
    H.ok(e.test, e.type .. " is test")
    seen[e.type] = true
  end
  for _, t in ipairs(ns.notifierOrder) do H.ok(seen[t], "test " .. t) end
  -- every test event must encode into a barcode
  for _, line in ipairs(ns.char.events) do H.ok(#line > 0) end
  W.Advance(2.2 * #ns.notifierOrder + 2)
  H.eq(#W.screenshots, #ns.notifierOrder, "every test event screenshotted")
end)

H.test("commands: never assigns Blizzard's SlashCmdList global (that taints every chat command)", function()
  for _, file in ipairs({ "Commands.lua", "Options.lua" }) do
    local f = assert(io.open(H.addonDir .. "/" .. file, "r"))
    local src = f:read("*a")
    f:close()
    H.ok(not src:find("\nSlashCmdList%s*=[^=]"), file .. " assigns the SlashCmdList global")
    H.ok(not src:find("\nUISpecialFrames%s*=[^=]"), file .. " assigns the UISpecialFrames global")
  end
end)

H.test("commands: /navtok perf shows the profiler numbers and the busiest events", function()
  local ns = H.Boot({ setup = function(w) w.profiler = { [1] = 0.42, [4] = 9.5 } end })
  for _ = 1, 5 do W.Fire("PLAYER_TARGET_CHANGED") end
  W.chat = {}
  SlashCmdList["NAVTOK"]("perf")
  local out = table.concat(W.chat, "\n")
  H.contains(out, "recent 0.42 ms")
  H.contains(out, "peak 9.5 ms")
  H.contains(out, "PLAYER_TARGET_CHANGED")
end)

H.test("screenshot: the frame scan is kept for ten minutes", function()
  local ns = H.Boot()
  ns.EmitNow("loot", { itemId = 1 })
  W.Frame(); W.Frame(); W.Frame()
  local scans = ns.Screenshot.scans
  H.ok(scans >= 1, "scanned once")
  W.Advance(300)
  ns.EmitNow("loot", { itemId = 2 })
  W.Frame(); W.Frame(); W.Frame()
  H.eq(ns.Screenshot.scans, scans, "still the same scan after 5 minutes")
end)
