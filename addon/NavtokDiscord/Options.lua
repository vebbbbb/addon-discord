-- Options.lua: per-player settings. `/navtok settings` opens a window with tabs; the same changes are
-- possible with `/navtok on|off <type>` and `/navtok set <name> <value>`.
local _, ns = ...

local O = {}
ns.Options = O

-- Switches: { kind, label, explanation }, by group, in display order (deaths are always on). The groups of
-- "posts" are the first tab; "guild" (all opt-in) is the third.
O.GROUPS = {
  { title = "Loot and gear", col = 1, {
    { "loot", "Epic loot", "Epic or better items you loot (the minimum rarity is on the Rules tab)." },
    { "need", "Need roll wins", "Items you win with a Need roll." },
    { "equip", "BoE equipped", "A bind-on-equip item becomes yours when you put it on." },
    { "buy", "Gear from vendors", "Gear bought with Reals or Honor, or that needs a reputation." },
    { "weekly", "Dire Maul weekly item", "The vendor item from the Undermine Satchel, with its sell price." },
    { "recipe", "Recipes learned", "Recipes you learn from an item, never from a trainer." },
    { "quest", "Quest rewards", "Attunements, epic rewards and dungeon quest gear." },
  } },
  { title = "PvP", col = 1, {
    { "bg", "Battlegrounds", "Results. Matches in a row are one post that is updated." },
    { "pvp", "World PvP and ranks", "World PvP fights, rank ups and honorable kill milestones." },
  } },
  { title = "Character", col = 2, {
    { "level", "Level ups", "How often is on the Rules tab. The highest level is always posted." },
    { "skill", "Profession milestones", "Which skill levels are posted is on the Rules tab." },
    { "profspec", "Profession specializations", "For example Dragonscale Leatherworker." },
    { "reputation", "Reputation", "Friendly, Honored, Revered and Exalted." },
    { "legacy", "Legacy challenges", "Completed legacy challenges and new legacy levels." },
    { "riding", "Riding skill", "Riding and epic riding." },
    { "dualspec", "Dual spec", "When you buy the second specialization." },
  } },
  { title = "Dungeons and world", col = 2, {
    { "dungeon", "Dungeon and raid clears", "Final bosses. Runs of one dungeon in a row are one post that is updated." },
    { "raidboss", "Raid bosses, current tier", "Every boss in Hyjal Summit and The Barrow Deeps, with the progress." },
    { "rare", "Rare kills", "Rare and rare elite mobs." },
  } },
  { title = "Guild bot", guild = true, {
    { "profshare", "Share my professions", "Skill levels and recipes of all your characters, for the guild's Discord bot." },
  } },
  { title = "Loot audit", guild = true, {
    { "audit", "Master loot I assign", "Logs who got each item, and asks you: main spec, off spec or disenchant." },
    { "audittrade", "Items I trade away", "Logs items you trade to someone while you are in a group." },
  } },
}
O.KINDS = {}
for _, g in ipairs(O.GROUPS) do
  for _, k in ipairs(g[1]) do O.KINDS[#O.KINDS + 1] = k end
end
O.CORNERS = { { "TOPLEFT", "Top left" }, { "TOPRIGHT", "Top right" }, { "BOTTOMLEFT", "Bottom left" },
  { "BOTTOMRIGHT", "Bottom right" } }
O.QUALITY = { [0] = "Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary" }
O.QUALITY_COLOR = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000" }
O.QUALITY_SETTINGS = {
  loot = "lootMinQuality", need = "needMinQuality", boe = "equipMinQuality", recipe = "recipeMinQuality",
  audit = "auditMinQuality",
}

local function s() return ns.settings end

function O.SetEnabled(kind, on)
  for _, k in ipairs(O.KINDS) do
    if k[1] == kind then
      s().enabled = s().enabled or {}
      s().enabled[kind] = on and true or false
      if kind == "profshare" and ns.Professions then ns.Professions.Save() end
      return true
    end
  end
  return false
end

local function parseQuality(v)
  local n = tonumber(v)
  if n then return (n >= 0 and n <= 5) and n or nil end
  v = (v or ""):lower()
  for i = 0, 5 do
    if O.QUALITY[i]:lower() == v or (v == "green" and i == 2) or (v == "blue" and i == 3)
      or (v == "purple" and i == 4) or (v == "orange" and i == 5) or (v == "white" and i == 1)
      or (v == "grey" and i == 0) or (v == "gray" and i == 0) or (v == "all" and i == 0) then
      return i
    end
  end
end

-- `/navtok set <name> <value>`; returns a message
function O.Set(name, value)
  name = (name or ""):lower()
  if O.QUALITY_SETTINGS[name] then
    local q = parseQuality(value)
    if not q then return "quality: poor|common|uncommon|rare|epic|legendary (or 0-5)" end
    s()[O.QUALITY_SETTINGS[name]] = q
    return name .. " minimum quality: " .. O.QUALITY[q]
  elseif name == "skills" then
    local list = {}
    for n in (value or ""):gmatch("%d+") do list[#list + 1] = tonumber(n) end
    if #list == 0 then return "usage: /navtok set skills 75,150,225,300" end
    table.sort(list)
    s().skillMilestones = list
    return "profession milestones: " .. table.concat(list, ", ")
  elseif name == "levels" then
    local n = tonumber(value)
    if not n or n < 1 then return "usage: /navtok set levels <N> (post every N levels)" end
    s().levelEvery = math.floor(n)
    return "level ups: every " .. s().levelEvery .. " levels (and level " .. (s().maxLevel or 60) .. ")"
  end
  return "settings: loot|need|boe|recipe|audit <quality>, skills <list>, levels <N>"
end

function O.Summary()
  local on, off = {}, {}
  for _, k in ipairs(O.KINDS) do
    if ns.IsEnabled(k[1]) then on[#on + 1] = k[1] else off[#off + 1] = k[1] end
  end
  local st = s()
  return {
    "posting: " .. table.concat(on, ", ") .. ", death (always)",
    "off: " .. (#off > 0 and table.concat(off, ", ") or "none"),
    ("min quality - loot %s, need %s, boe %s, recipe %s"):format(O.QUALITY[st.lootMinQuality] or "?",
      O.QUALITY[st.needMinQuality] or "?", O.QUALITY[st.equipMinQuality] or "?", O.QUALITY[st.recipeMinQuality] or "?"),
    "professions at " .. table.concat(st.skillMilestones or {}, ", ") .. "; levels every " .. (st.levelEvery or 1),
  }
end

-------------------------------------------------------------------------------
-- The window: a row of tabs, one page each, and a line at the bottom that explains what the mouse is over
-------------------------------------------------------------------------------
O.WIDTH, O.HEIGHT = 540, 450
O.TABS = { "Posts", "Rules", "Guild", "Screenshot" }
local MARGIN, TOP, ROW, COL = 18, -84, 24, 255
local frame

local function label(parent, text, x, y, font, width)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  fs:SetJustifyH("LEFT")
  if width then fs:SetWidth(width) end
  fs:SetText(text)
  return fs
end

local function button(parent, text, x, y, w, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function explain(widget, text)
  widget:SetScript("OnEnter", function() frame.hint:SetText(text) end)
  widget:SetScript("OnLeave", function() frame.hint:SetText("") end)
end

local function check(parent, text, hint, x, y, get, set)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  cb:SetHitRectInsets(0, -200, 0, 0) -- the text is clickable too
  label(cb, text, 28, -6)
  cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) O.Refresh() end)
  explain(cb, hint)
  frame.refresh[#frame.refresh + 1] = function() cb:SetChecked(get()) end
  return cb
end

-- "< value >": the buttons go down and up through the choices and stop at the ends
local function stepper(parent, text, hint, y, first, last, get, set, show)
  label(parent, text, MARGIN, y - 5)
  local st = { value = label(parent, "", 306, y - 5) }
  local function step(d)
    return function() set(math.max(first, math.min(last, get() + d))) O.Refresh() end
  end
  st.down = button(parent, "<", 270, y, 26, step(-1))
  st.up = button(parent, ">", 440, y, 26, step(1))
  explain(st.down, hint)
  explain(st.up, hint)
  frame.refresh[#frame.refresh + 1] = function()
    local v = get()
    st.value:SetText(show(v))
    st.down:SetEnabled(v > first)
    st.up:SetEnabled(v < last)
  end
  return st
end

local function qualityStepper(parent, name, text, hint, y)
  local key = O.QUALITY_SETTINGS[name]
  frame.quality[name] = stepper(parent, text, hint, y, 0, 5, function() return s()[key] or 0 end,
    function(v) s()[key] = v end, O.QualityText)
end

-- A text field: Enter or clicking elsewhere saves, Escape brings the old value back, a bad value is refused.
local function field(parent, name, text, hint, y, w, get)
  label(parent, text, MARGIN, y - 5)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(w, 20)
  e:SetPoint("TOPLEFT", parent, "TOPLEFT", 276, y)
  e:SetAutoFocus(false)
  local function save(self)
    if self:GetText() == get() then return end
    local msg = O.Set(name, self:GetText())
    self:SetText(get())
    frame.hint:SetText(msg)
  end
  e:SetScript("OnEditFocusLost", save)
  e:SetScript("OnEnterPressed", function(self) save(self) self:ClearFocus() end)
  e:SetScript("OnEscapePressed", function(self) self:SetText(get()) self:ClearFocus() end)
  explain(e, hint)
  frame.refresh[#frame.refresh + 1] = function() if not e:HasFocus() then e:SetText(get()) end end -- never while typing
  frame.fields[#frame.fields + 1] = e
  return e
end

function O.QualityText(q)
  if q == 0 then return "Everything" end
  return "|cff" .. (O.QUALITY_COLOR[q] or "ffffff") .. (O.QUALITY[q] or "?") .. "|r" .. (q < 5 and " or better" or "")
end

-- What the player still has to do before the guild bot knows their recipes.
local NO_RECIPES = { Herbalism = true, Skinning = true, Fishing = true }
function O.ProfessionText()
  if not ns.IsEnabled("profshare") then return "Off: your professions are not shared." end
  local ready, open = {}, {}
  for name, e in pairs(ns.char and ns.char.prof or {}) do
    local n = 0
    for _ in pairs(e.recipes or {}) do n = n + 1 end
    if n > 0 then ready[#ready + 1] = name .. " (" .. n .. ")"
    elseif not NO_RECIPES[name] then open[#open + 1] = name end
  end
  table.sort(ready)
  table.sort(open)
  local out = {}
  if #ready > 0 then out[#out + 1] = "Recipes read: " .. table.concat(ready, ", ") .. "." end
  if #open > 0 then out[#out + 1] = "|cffffd100Open these windows once:|r " .. table.concat(open, ", ") .. "." end
  out[#out + 1] = "Changes are sent after /reload or logout."
  return table.concat(out, "\n")
end

local function switch(parent, k, x, y)
  frame.checks[k[1]] = check(parent, k[2], k[3], x, y, function() return ns.IsEnabled(k[1]) end,
    function(on) O.SetEnabled(k[1], on) end)
end

local PAGES = {}

function PAGES.Posts(p)
  local y = { 0, 0 }
  for _, g in ipairs(O.GROUPS) do
    if not g.guild then
      local c = g.col
      local x = MARGIN + (c - 1) * COL
      label(p, g.title, x, y[c], "GameFontNormal")
      y[c] = y[c] - 18
      for _, k in ipairs(g[1]) do
        switch(p, k, x - 4, y[c])
        y[c] = y[c] - ROW
      end
      y[c] = y[c] - 10
    end
  end
  local function all(on)
    return function()
      for _, g in ipairs(O.GROUPS) do
        if not g.guild then for _, k in ipairs(g[1]) do O.SetEnabled(k[1], on) end end
      end
      O.Refresh()
    end
  end
  local bottom = math.min(y[1], y[2]) + 4
  frame.allOn = button(p, "All on", MARGIN, bottom, 80, all(true))
  frame.allOff = button(p, "All off", MARGIN + 86, bottom, 80, all(false))
  label(p, "Deaths are always posted.", MARGIN + COL, bottom - 5, "GameFontHighlightSmall")
end

function PAGES.Rules(p)
  label(p, "Minimum rarity", MARGIN, 0, "GameFontNormal")
  qualityStepper(p, "loot", "Loot", "Items you loot.", -20)
  qualityStepper(p, "need", "Need roll wins", "Recipes you win with Need are always posted.", -46)
  qualityStepper(p, "boe", "BoE equipped", "Bind-on-equip items you put on.", -72)
  qualityStepper(p, "recipe", "Recipes learned", "Alchemy and Enchanting recipes are posted from Uncommon.", -98)
  label(p, "Milestones", MARGIN, -138, "GameFontNormal")
  frame.levels = field(p, "levels", "Post every N levels", "1 = every level. The highest level is always posted.", -158, 50,
    function() return tostring(s().levelEvery or 1) end)
  frame.skills = field(p, "skills", "Professions post at", "Skill levels with commas between them, for example 75,150,225,300.",
    -186, 180, function() return table.concat(s().skillMilestones or {}, ",") end)
  frame.legacyZones = check(p, "Post every explored legacy zone",
    "Off: the single \"Explore <zone>\" steps are not posted, only the bigger legacy challenges.", MARGIN - 4, -218,
    function() return s().legacyZones end, function(on) s().legacyZones = on end)
end

function PAGES.Guild(p)
  local bot, audit
  for _, g in ipairs(O.GROUPS) do
    if g.guild then if bot then audit = g else bot = g end end
  end
  label(p, bot.title, MARGIN, 0, "GameFontNormal")
  switch(p, bot[1][1], MARGIN - 4, -18)
  local status = label(p, "", MARGIN + 24, -46, "GameFontHighlightSmall", O.WIDTH - 2 * MARGIN - 24)
  frame.refresh[#frame.refresh + 1] = function() status:SetText(O.ProfessionText()) end
  frame.profStatus = status
  label(p, "To connect: click Connect NAVTOK in Discord, then right-click the NAVTOK tray icon on your PC and choose "
    .. "Connect to guild bot.", MARGIN + 24, -100, "GameFontHighlightSmall", O.WIDTH - 2 * MARGIN - 24)
  label(p, audit.title, MARGIN, -144, "GameFontNormal")
  for i, k in ipairs(audit[1]) do switch(p, k, MARGIN - 4, -162 - (i - 1) * ROW) end
  qualityStepper(p, "audit", "Minimum rarity", "Items below this are not logged.", -214)
  label(p, "The audit has its own Discord channel: right-click the NAVTOK tray icon on your PC and choose Loot audit "
    .. "channel. Nothing is posted without it.", MARGIN + 24, -246, "GameFontHighlightSmall", O.WIDTH - 2 * MARGIN - 24)
end

function PAGES.Screenshot(p)
  label(p, "Screenshot", MARGIN, 0, "GameFontNormal")
  frame.hideChat = check(p, "Hide the chat", "The chat windows disappear for the moment the screenshot is taken.",
    MARGIN - 4, -18, function() return s().hideChat end, function(on) s().hideChat = on end)
  frame.corner = stepper(p, "Corner of the barcode", "The small code NAVTOK reads; it is removed from the posted picture.",
    -48, 1, #O.CORNERS, function()
      for i, c in ipairs(O.CORNERS) do if c[1] == s().position then return i end end
      return 2
    end, function(i) s().position = O.CORNERS[i][1] end, function(i) return O.CORNERS[i][2] end)
  label(p, "Try it", MARGIN, -90, "GameFontNormal")
  frame.test = button(p, "Send a test post", MARGIN, -110, 150, function()
    frame:Hide() -- not in the picture
    ns.Commands.Test("level")
  end)
  explain(frame.test, "Posts a level up marked [TEST] to your Discord channel.")
end

function O.ShowTab(name)
  for _, t in ipairs(O.TABS) do
    if t == name then frame.pages[t]:Show() else frame.pages[t]:Hide() end
    frame.tabs[t]:SetEnabled(t ~= name)
  end
  frame.hint:SetText("")
  frame.tab = name
end

local function build()
  local f = CreateFrame("Frame", "NavtokDiscordOptions", UIParent)
  frame = f
  f.checks, f.quality, f.refresh, f.fields, f.tabs, f.pages = {}, {}, {}, {}, {}, {}
  f:SetSize(O.WIDTH, O.HEIGHT)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:SetScript("OnMouseDown", function() for _, e in ipairs(f.fields) do e:ClearFocus() end end)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(f)
  bg:SetColorTexture(0.05, 0.05, 0.08, 0.95)
  label(f, "NAVTOK settings", MARGIN, -14, "GameFontNormalLarge")
  f.hint = label(f, "", MARGIN, 36 - O.HEIGHT, "GameFontHighlightSmall", O.WIDTH - 2 * MARGIN - 100)

  for i, name in ipairs(O.TABS) do
    f.tabs[name] = button(f, name, MARGIN + (i - 1) * 104, -44, 100, function() O.ShowTab(name) end)
    local p = CreateFrame("Frame", nil, f)
    p:SetPoint("TOPLEFT", f, "TOPLEFT", 0, TOP)
    p:SetSize(O.WIDTH, O.HEIGHT + TOP - 44)
    f.pages[name] = p
    PAGES[name](p)
  end
  button(f, CLOSE or "Close", O.WIDTH - MARGIN - 90, 36 - O.HEIGHT, 90, function() f:Hide() end)
  if UISpecialFrames then table.insert(UISpecialFrames, "NavtokDiscordOptions") end -- Escape closes it
  O.ShowTab(O.TABS[1])
  f:Hide()
end

function O.Refresh()
  if not frame then return end
  for _, fn in ipairs(frame.refresh) do fn() end
end

function O.Open()
  if not frame then build() end
  O.Refresh()
  frame:Show()
end
