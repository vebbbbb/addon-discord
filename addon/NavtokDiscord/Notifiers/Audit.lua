-- Notifiers/Audit.lua: the loot audit (OPT-IN, both kinds are off until the player switches them on):
--   audit       every item YOU hand out as master looter: GiveMasterLoot(slot, candidate) is hooked, the item
--               and the player are read right then; LOOT_SLOT_CLEARED confirms that the item really left
--   audittrade  every item you trade away while you are in a group ("Trade complete.")
-- For each item a small window asks what it was for (main spec / off spec / disenchant). Without an answer
-- it is logged as not marked, so the log stays complete. The companion posts audit events ONLY to the audit
-- webhook, never to the normal feed, and without a picture.
local _, ns = ...
local N = ns.NewNotifier("audit")

N.CONFIRM = 5        -- seconds to wait for LOOT_SLOT_CLEARED after handing out an item
N.ANSWER = 120       -- seconds the question stays open
N.MARKS = { { "ms", "Main spec" }, { "os", "Off spec" }, { "de", "Disenchant" } }
N.TRADE_SLOTS = 6    -- the 7th slot is "will not be traded"

N.given = {}         -- loot slot -> entry waiting for its confirmation
N.queue = {}         -- entries waiting for a mark; the first one is on screen (outside combat)

local COLOR_QUALITY = { ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4,
  ["ff8000"] = 5, ["e6cc80"] = 6, ["00ccff"] = 7 }

-- name, quality, itemId of a link; quality nil when nothing tells it
local function describe(link)
  local name, _, quality = ns.API.ItemInfo(link)
  if not quality then
    local color = link:match("|c%x%x(%x%x%x%x%x%x)")
    quality = tonumber(link:match("|cnIQ(%d)")) or (color and COLOR_QUALITY[color:lower()])
  end
  return name or link:match("%[(.-)%]"), quality, tonumber(link:match("item:(%d+)"))
end

-- An item whose quality is unknown is logged: a line too many beats a missing one.
local function wanted(quality)
  return not quality or quality >= (tonumber((ns.settings or ns.DEFAULTS).auditMinQuality) or 3)
end

local function place()
  if IsInInstance and IsInInstance() and GetInstanceInfo then
    local name = ns.Plain((GetInstanceInfo()))
    if name and name ~= "" then return name end
  end
  return ns.Plain(GetRealZoneText and GetRealZoneText() or nil)
end

-------------------------------------------------------------------------------
-- The question
-------------------------------------------------------------------------------
-- NAVTOK's own frame, not a StaticPopup (that would taint Blizzard's popup code, see Dungeon.lua).
local function askFrame()
  if N.frame then return N.frame end
  local f = CreateFrame("Frame", "NavtokDiscordAudit", UIParent)
  f:SetSize(400, 104)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  f:SetFrameStrata("DIALOG")
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.85)
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.text:SetPoint("TOP", f, "TOP", 0, -14)
  f.text:SetWidth(370)
  f.buttons = {}
  for i, m in ipairs(N.MARKS) do
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(120, 24)
    b:SetPoint("BOTTOM", f, "BOTTOM", (i - 2) * 126, 14)
    b:SetText(m[2])
    b:SetScript("OnClick", function() N:Mark(m[1]) end)
    f.buttons[m[1]] = b
  end
  f:Hide()
  N.frame = f
  return f
end

-- Shows the first entry of the queue; never opens during combat (PLAYER_REGEN_ENABLED comes back here).
function N:ShowNext()
  local e = self.queue[1]
  if not e then
    if self.frame then self.frame:Hide() end
    return
  end
  if not e.shown then
    if InCombatLockdown and InCombatLockdown() then
      if self.frame then self.frame:Hide() end
      return
    end
    e.shown = true
    ns.After(self.ANSWER, function()
      if self.queue[1] == e then self:Mark(nil) end
    end)
  end
  local f = askFrame()
  local more = #self.queue > 1 and (" (" .. (#self.queue - 1) .. " more)") or ""
  f.text:SetText(("NAVTOK audit%s\n%s %s %s\nWhat was it for?"):format(more, e.link,
    e.data.sub == "trade" and "traded to" or "given to", e.data.to or "an unknown player"))
  f:Show()
end

local function log(e, mark, noShot)
  e.data.mark = mark
  ns.Emit("audit", e.data, { kind = e.data.sub == "trade" and "audittrade" or "audit", priority = true, noShot = noShot })
end

function N:Mark(mark)
  local e = table.remove(self.queue, 1)
  if e then log(e, mark) end
  self:ShowNext()
end

function N:Ask(e)
  self.queue[#self.queue + 1] = e
  self:ShowNext()
end

-------------------------------------------------------------------------------
-- Master loot
-------------------------------------------------------------------------------
function N:Gave(slot, candidate)
  if not (slot and ns.IsEnabled("audit")) then return end
  local link = GetLootSlotLink and ns.Plain(GetLootSlotLink(slot)) or (self.links and self.links[slot])
  if type(link) ~= "string" then return end
  local name, quality, id = describe(link)
  if not wanted(quality) then return end
  local count
  if GetLootSlotInfo then count = ns.Plain((select(3, GetLootSlotInfo(slot)))) end
  local where = place()
  local e = { link = link, data = { sub = "loot", itemId = id, quality = quality, count = tonumber(count) or 1, item = name,
    to = GetMasterLootCandidate and ns.Plain((GetMasterLootCandidate(slot, candidate))) or nil, place = where,
    boss = self.boss and self.boss.place == where and self.boss.name or nil } }
  self.given[slot] = e -- a second try for the same slot (bags were full) replaces the first
  ns.After(self.CONFIRM, function()
    if self.given[slot] == e then self:Confirm(slot, false) end
  end)
end

function N:Confirm(slot, sure)
  local e = self.given[slot]
  if not e then return end
  self.given[slot] = nil
  if not sure then e.data.conf = "no" end
  self:Ask(e)
end

-- Links of the open loot window: the fallback when the slot is already empty in the hook.
function N:LootOpened()
  for slot in pairs(self.given) do self:Confirm(slot, false) end -- another corpse: slot numbers start again
  self.links = {}
  if not (ns.IsEnabled("audit") and GetNumLootItems and GetLootSlotLink) then return end
  for i = 1, GetNumLootItems() or 0 do self.links[i] = ns.Plain(GetLootSlotLink(i)) end
end

-------------------------------------------------------------------------------
-- Trades
-------------------------------------------------------------------------------
local function side(linkOf, infoOf)
  local out = {}
  for i = 1, N.TRADE_SLOTS do
    local link = linkOf and ns.Plain(linkOf(i))
    if type(link) == "string" then
      local count = infoOf and ns.Plain((select(3, infoOf(i))))
      local name, quality, id = describe(link)
      out[#out + 1] = { link = link, name = name, quality = quality, id = id, count = tonumber(count) or 1 }
    end
  end
  return out
end

-- The offers as they stand when somebody accepts. Changing an offer takes both acceptances back, so the
-- last copy is what is traded.
function N:TradeOffers()
  self.trade = self.trade or {}
  local t = self.trade
  t.to = t.to or ns.Plain((UnitName("NPC")))
  t.mine = side(GetTradePlayerItemLink, GetTradePlayerItemInfo)
  t.theirs = side(GetTradeTargetItemLink, GetTradeTargetItemInfo)
  t.money = GetPlayerTradeMoney and tonumber(ns.Plain(GetPlayerTradeMoney())) or 0
  t.gotMoney = GetTargetTradeMoney and tonumber(ns.Plain(GetTargetTradeMoney())) or 0
end

function N:TradeDone()
  local t = self.trade
  self.trade = nil
  if not (t and t.mine and ns.IsEnabled("audittrade") and IsInGroup and IsInGroup()) then return end
  local got = {}
  for _, it in ipairs(t.theirs) do
    got[#got + 1] = (it.name or "?") .. (it.count > 1 and (" x" .. it.count) or "")
  end
  local first = true
  for _, it in ipairs(t.mine) do
    if wanted(it.quality) then -- one entry per item: each has its own mark
      local d = { sub = "trade", itemId = it.id, quality = it.quality, count = it.count, item = it.name, to = t.to,
        place = place() }
      if first then -- what came back belongs to the whole trade: only on its first entry
        first = false
        if t.money > 0 then d.money = t.money end
        if t.gotMoney > 0 then d.gotMoney = t.gotMoney end
        if #got > 0 then d.got, d.gotCount = table.concat(got, "; "), #got end
      end
      self:Ask({ link = it.link, data = d })
    end
  end
end

-------------------------------------------------------------------------------
function N:Init()
  ns.Hook("GiveMasterLoot", function(slot, candidate) N:Gave(slot, candidate) end)
  ns.On("LOOT_OPENED", function() N:LootOpened() end)
  ns.On("LOOT_SLOT_CLEARED", function(_, slot) if slot then N:Confirm(slot, true) end end)
  ns.On("ENCOUNTER_END", function(_, _, name, _, _, success)
    if name and (success == 1 or success == true) then N.boss = { name = name, place = place() } end
  end)
  ns.On("TRADE_SHOW", function() N.trade = { to = ns.Plain((UnitName("NPC"))) } end)
  ns.On("TRADE_ACCEPT_UPDATE", function(_, player, target)
    local function yes(v) return v == true or (tonumber(v) or 0) ~= 0 end
    if ns.IsEnabled("audittrade") and (yes(player) or yes(target)) then N:TradeOffers() end
  end)
  ns.On("UI_INFO_MESSAGE", function(_, _, msg)
    if ERR_TRADE_COMPLETE and msg == ERR_TRADE_COMPLETE then N:TradeDone() end
  end)
  ns.On("PLAYER_REGEN_ENABLED", function() N:ShowNext() end)
  -- logout or /reload with open questions: log them unmarked (posted late, from SavedVariables)
  ns.On("PLAYER_LOGOUT", function()
    for _, e in pairs(N.given) do
      e.data.conf = "no"
      N.queue[#N.queue + 1] = e
    end
    N.given = {}
    for _, e in ipairs(N.queue) do log(e, nil, true) end
    N.queue = {}
  end)
end

function N:Test()
  return { sub = "loot", mark = "ms", itemId = 19019, quality = 5, count = 1,
    item = "Thunderfury, Blessed Blade of the Windseeker", to = "Navtok", place = "Molten Core", boss = "Ragnaros" }
end
