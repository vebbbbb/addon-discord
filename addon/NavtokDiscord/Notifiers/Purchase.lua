-- Notifiers/Purchase.lua: gear bought from a vendor with a tracked currency - the Tarnished Undermine
-- Real (Pix Xizzix: belts, cloaks, trinkets, rings, relics) and Honor Points (PvP gear) - or gear that
-- needs reputation ("Requires Stormpike Guard - Revered": the Alterac Valley, Warsong Gulch and Arathi
-- Basin vendors and every other reputation vendor). The gold part of the price is shown too.
--
-- BuyMerchantItem(index, quantity) is hooked (Blizzard's merchant frame calls it after the
-- confirmation popup). The item, its gear type and the currency cost are read from the merchant
-- slot right then (GetMerchantItemLink / GetMerchantItemCostItem, whose link is a
-- "|Hcurrency:<id>|h" link for a currency cost). A purchase counts when the "You receive item: X"
-- message for that item arrives, so one the server refused is never posted.
-- Buying several things in a row (a shopping spree) is ONE post: it is made BATCH seconds after the
-- last confirmed purchase, with every item and the total cost per currency.
local _, ns = ...
local N = ns.NewNotifier("buy")

-- currency ID -> true. CurrencyTypes of the Forever build 1.60.1.71139:
-- 3469 Tarnished Undermine Real, 1792 Honor Points (PvP gear).
N.CURRENCIES = { [3469] = true, [1792] = true }
N.CONFIRM = 5   -- seconds between the purchase call and the "You receive item" message
N.BATCH = 3     -- seconds after the last purchase before the post is made
N.BATCH_MAX = 20 -- a spree is posted at the latest this long after its first purchase

local function itemIdOf(link) return link and tonumber(link:match("item:(%d+)")) end

-- { [currencyID] = amount per unit } of a merchant slot's cost in tracked currencies, or nil
local function trackedCosts(index)
  if not (GetMerchantItemCostInfo and GetMerchantItemCostItem) then return nil end
  local n = tonumber(GetMerchantItemCostInfo(index)) or 0
  local out
  for i = 1, math.max(n, 4) do
    local _, value, link = GetMerchantItemCostItem(index, i)
    local id = type(link) == "string" and tonumber(link:match("currency:(%d+)")) or nil
    if id and N.CURRENCIES[id] then
      out = out or {}
      out[id] = (out[id] or 0) + (tonumber(value) or 0)
    end
  end
  return out
end

N.pending = {} -- bought, waiting for "You receive item"
N.batch = nil  -- { items = {...}, costs = {[id] = total}, first = GetTime(), last = GetTime() }

function N:OnBuy(index, quantity)
  if not GetMerchantItemLink then return end
  local link = GetMerchantItemLink(index)
  local id = itemIdOf(link)
  if not id then return end
  local costs = trackedCosts(index) or {}
  local faction, standing = ns.API.MerchantRep(index)
  if not next(costs) and not faction then return end
  local gear = ns.API.GearText(link)
  if not gear then return end -- reagents, crates, tokens: not gear
  local gold = ns.API.MerchantPrice(index)
  if gold > 0 then costs[0] = gold end -- currency id 0 = money, in copper
  local qty = math.max(1, tonumber(quantity) or 1)
  self.pending[#self.pending + 1] = { id = id, link = link, gear = gear, costs = costs, qty = qty, at = GetTime(),
    rep = faction and (faction .. "~" .. standing) or nil }
end

local function patterns()
  local out = {}
  for _, g in ipairs({ "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF" }) do
    local fmt = _G[g]
    if fmt then out[#out + 1] = ns.FormatToPattern(fmt) end
  end
  return out
end

function N:Confirm(p)
  local name, _, quality = ns.API.ItemInfo(p.link)
  local b = self.batch
  if not b then
    b = { items = {}, costs = {}, first = GetTime() }
    self.batch = b
  end
  b.last = GetTime()
  b.items[#b.items + 1] = {
    id = p.id, link = p.link, gear = p.gear, qty = p.qty, quality = quality or 1, rep = p.rep,
    name = name or p.link:match("%[(.-)%]") or ("item " .. p.id),
  }
  for cur, each in pairs(p.costs) do b.costs[cur] = (b.costs[cur] or 0) + each * p.qty end
  self:ScheduleFlush()
end

function N:ScheduleFlush()
  local b = self.batch
  local wait = math.min(self.BATCH, math.max(0.05, self.BATCH_MAX - (GetTime() - b.first)))
  ns.After(wait, function()
    local cur = N.batch
    if cur ~= b then return end
    if GetTime() - b.last < N.BATCH - 0.01 and GetTime() - b.first < N.BATCH_MAX then
      return N:ScheduleFlush()
    end
    N:Flush()
  end)
end

local function costText(costs)
  local ids = {}
  for id in pairs(costs) do ids[#ids + 1] = id end
  table.sort(ids)
  local out = {}
  for _, id in ipairs(ids) do out[#out + 1] = id .. ":" .. costs[id] end
  return table.concat(out, ",")
end

function N:Flush()
  local b = self.batch
  self.batch = nil
  if not b or #b.items == 0 then return end
  local first = b.items[1]
  local units = 0
  for _, it in ipairs(b.items) do units = units + it.qty end
  local more = {}
  for i = 2, #b.items do
    local it = b.items[i]
    more[#more + 1] = it.name .. "~" .. it.gear .. "~" .. it.quality
  end
  ns.Emit("buy", {
    itemId = first.id, quality = first.quality, item = first.name, gear = first.gear,
    stats = #b.items == 1 and ns.API.StatsText(first.link) or nil,
    rep = first.rep,
    count = units > 1 and units or nil, cost = costText(b.costs),
    items = #more > 0 and table.concat(more, "; ") or nil,
  }, { kind = "buy" })
end

function N:OnMessage(msg)
  if #self.pending == 0 then return end
  -- purchases that never arrived are dropped
  local now = GetTime()
  local keep = {}
  for _, p in ipairs(self.pending) do
    if now - p.at <= self.CONFIRM then keep[#keep + 1] = p end
  end
  self.pending = keep
  self.patterns = self.patterns or patterns()
  for _, pat in ipairs(self.patterns) do
    local link = msg:match(pat)
    local id = link and itemIdOf(link)
    if id then
      for i, p in ipairs(self.pending) do
        if p.id == id then
          table.remove(self.pending, i)
          self:Confirm(p)
          return
        end
      end
    end
  end
end

function N:Init()
  if BuyMerchantItem then
    ns.Hook("BuyMerchantItem", function(index, quantity) N:OnBuy(index, quantity) end)
  end
  ns.On("CHAT_MSG_LOOT", function(_, msg) N:OnMessage(msg or "") end)
end

function N:Test()
  return { itemId = 228294, quality = 4, item = "Magician's Cord", cost = "3469:100", gear = "4.1.WAIST" }
end
