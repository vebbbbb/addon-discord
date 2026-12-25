local function run(cmd) SlashCmdList["NAVTOK"](cmd) end

H.test("options: post types can be switched off; deaths cannot", function()
  local ns = H.Boot()
  run("off level")
  W.Fire("PLAYER_LEVEL_UP", 21)
  H.eq(#H.EventsOfType(ns, "level"), 0, "level off")
  run("off death")
  H.contains(W.chat[#W.chat], "always posted")
  W.Fire("PLAYER_DEAD")
  H.eq(#H.EventsOfType(ns, "death"), 1, "deaths always post")
  run("on level")
  W.Fire("PLAYER_LEVEL_UP", 22)
  H.eq(#H.EventsOfType(ns, "level"), 1)
  -- test events ignore the switches
  run("off rare")
  run("test rare")
  H.eq(#H.EventsOfType(ns, "rare"), 1)
  -- settings survive a reload
  local ns2 = H.Boot({ db = NavtokDiscordDB })
  H.ok(not ns2.IsEnabled("rare") and ns2.IsEnabled("loot") and ns2.IsEnabled("death"))
end)

H.test("options: need wins switch separately from loot", function()
  local ns = H.Boot()
  run("off need")
  local boots = "|cff1eff00|Hitem:2000::::::::60:::::|h[Green Boots]|h|r"
  W.items[2000] = { name = "Green Boots", quality = 2 }
  W.Fire("CHAT_MSG_LOOT", "You have selected Need for: " .. boots)
  W.Fire("CHAT_MSG_LOOT", "You won: " .. boots)
  H.eq(#H.EventsOfType(ns, "loot"), 0)
end)

H.test("options: set qualities, profession milestones and level interval", function()
  local ns = H.Boot()
  run("set loot rare")
  H.eq(ns.settings.lootMinQuality, 3)
  run("set need green")
  H.eq(ns.settings.needMinQuality, 2)
  run("set boe 4")
  H.eq(ns.settings.equipMinQuality, 4)
  run("set skills 50, 100,150 300")
  H.eq(table.concat(ns.settings.skillMilestones, ","), "50,100,150,300")
  W.Fire("CHAT_MSG_SKILL", "Your skill in Mining has increased to 100.")
  H.eq(#H.EventsOfType(ns, "skill"), 1)
  run("set levels 5")
  for lvl = 21, 30 do W.Fire("PLAYER_LEVEL_UP", lvl) H.Gap() end
  W.Fire("PLAYER_LEVEL_UP", 60)
  local lv = H.EventsOfType(ns, "level")
  H.eq(#lv, 3, "25, 30 and max level 60")
  run("set loot banana")
  H.contains(W.chat[#W.chat], "quality:")
end)

H.test("options: the settings window opens and reflects settings", function()
  local ns = H.Boot()
  run("off bg")
  run("settings")
  local f = _G.NavtokDiscordOptions
  H.ok(f and f:IsShown(), "window shown")
  run("")
  H.contains(table.concat(W.chat, "\n"), "off: bg")
end)

local function open(ns)
  run("settings")
  local f = _G.NavtokDiscordOptions
  local function click(b)
    H.ok(b.enabled ~= false, "the button is enabled")
    if b.ftype == "CheckButton" then b:SetChecked(not b:GetChecked()) end
    b.scripts.OnClick(b)
  end
  return f, click, ns
end

H.test("options window: every switch is on exactly one tab, shows its state and works", function()
  local ns = H.Boot()
  run("off bg")
  local f, click = open(ns)
  local n = 0
  for _, k in ipairs(ns.Options.KINDS) do
    n = n + 1
    local cb = f.checks[k[1]]
    H.ok(cb and k[2] and k[3], k[1] .. " has a switch, a label and an explanation")
    H.eq(cb:GetChecked(), ns.IsEnabled(k[1]), k[1])
    local before = ns.IsEnabled(k[1])
    click(cb)
    H.eq(ns.IsEnabled(k[1]), not before, k[1] .. " switched")
    click(cb)
    cb.scripts.OnEnter(cb)
    H.eq(f.hint.text, k[3])
    cb.scripts.OnLeave(cb)
    H.eq(f.hint.text, "")
  end
  H.eq(n, 22)
  for kind in pairs(ns.DEFAULTS.enabled) do H.ok(f.checks[kind], kind .. " can be switched") end
end)

H.test("options window: one tab at a time", function()
  local ns = H.Boot()
  local f, click = open(ns)
  for _, name in ipairs({ "Rules", "Guild", "Screenshot", "Posts" }) do
    click(f.tabs[name])
    for _, t in ipairs(ns.Options.TABS) do H.eq(f.pages[t]:IsShown(), t == name, t .. " while on " .. name) end
    H.eq(f.tabs[name].enabled, false)
  end
end)

H.test("options window: all on / all off never touches the opt-in guild switches", function()
  local ns = H.Boot()
  local f, click = open(ns)
  click(f.allOff)
  H.ok(not ns.IsEnabled("loot") and not ns.IsEnabled("rare") and ns.IsEnabled("death"))
  click(f.allOn)
  H.ok(ns.IsEnabled("loot") and ns.IsEnabled("rare") and f.checks.loot:GetChecked())
  for _, k in ipairs({ "profshare", "audit", "audittrade" }) do H.eq(ns.IsEnabled(k), false, k) end
  run("on audit")
  click(f.allOff)
  H.ok(ns.IsEnabled("audit"))
end)

H.test("options window: rarity goes both ways and stops at the ends", function()
  local ns = H.Boot()
  local f, click = open(ns)
  local q = f.quality.loot
  H.contains(q.value.text, "Epic|r or better")
  click(q.down)
  H.eq(ns.settings.lootMinQuality, 3)
  H.contains(q.value.text, "0070ddRare")
  for _ = 1, 3 do click(q.down) end
  H.eq(q.value.text, "Everything")
  H.eq(q.down.enabled, false)
  for _ = 1, 5 do click(q.up) end
  H.eq(ns.settings.lootMinQuality, 5)
  H.eq(q.up.enabled, false)
end)

H.test("options window: text fields save when left, refuse nonsense, and keep what is being typed", function()
  local ns = H.Boot()
  local f, click = open(ns)
  f.levels:SetText("5")
  f.levels.scripts.OnEditFocusLost(f.levels)
  H.eq(ns.settings.levelEvery, 5)
  H.contains(f.hint.text, "every 5 levels")
  f.skills:SetText("300, 100")
  f.skills.scripts.OnEnterPressed(f.skills)
  H.eq(f.skills:GetText(), "100,300")
  f.levels:SetText("banana")
  f.levels.scripts.OnEnterPressed(f.levels)
  H.eq(ns.settings.levelEvery, 5)
  H.eq(f.levels:GetText(), "5", "the old value is back")
  H.contains(f.hint.text, "usage")
  f.levels:SetText("7")
  f.levels.scripts.OnEscapePressed(f.levels)
  H.eq(f.levels:GetText(), "5")
  f.levels.HasFocus = function() return true end
  f.levels:SetText("9")
  click(f.legacyZones)
  H.eq(f.levels:GetText(), "9", "a refresh does not eat the text")
  H.eq(ns.settings.legacyZones, false)
end)

H.test("options window: guild tab tells which profession windows are still to be opened", function()
  local ns = H.Boot()
  ns.char.prof = { Alchemy = { recipes = { [1] = { n = "A" }, [2] = { n = "B" } } }, Cooking = { recipes = {} }, Fishing = { recipes = {} } }
  local f, click = open(ns)
  H.contains(f.profStatus.text, "Off:")
  click(f.checks.profshare)
  H.contains(f.profStatus.text, "Alchemy (2)")
  H.contains(f.profStatus.text, "Open these windows once:|r Cooking.")
end)

H.test("options window: barcode corner, chat hiding and the test post", function()
  local ns = H.Boot()
  local f, click = open(ns)
  H.eq(f.corner.value.text, "Top right")
  click(f.corner.up)
  H.eq(ns.settings.position, "BOTTOMLEFT")
  click(f.hideChat)
  H.eq(ns.settings.hideChat, false)
  click(f.test)
  H.ok(not f:IsShown(), "the window is not in the picture")
  local ev = H.EventsOfType(ns, "level")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"test":true')
end)
