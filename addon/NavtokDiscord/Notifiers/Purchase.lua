-- Notifiers/Purchase.lua: gear bought from a vendor with a tracked currency - for now the
-- Tarnished Undermine Real (Pix Xizzix sells belts, cloaks, trinkets, rings and relics for it).
--
-- BuyMerchantItem(index, quantity) is hooked (Blizzard's merchant frame calls it after the
-- confirmation popup). The item, its gear type and the currency cost are read from the merchant
-- slot right then (GetMerchantItemLink / GetMerchantItemCostItem, whose link is a
-- "|Hcurrency:<id>|h" link for a currency cost). The post is made when the "You receive item: X"
-- message for that item arrives, so a purchase the server refused is never posted.
local _, ns = ...
local N = ns.NewNotifier("buy")

-- currency ID -> true. 3469 = Tarnished Undermine Real (CurrencyTypes, Forever build 1.60.1.71139).
N.CURRENCIES = { [3469] = true }
N.CONFIRM = 5 -- seconds between the purchase call and the "You receive item" message

local function itemIdOf(link) return link and tonumber(link:match("item:(%d+)")) end

-- currencyID, amount per unit of a merchant slot paid in a tracked currency, else nil
local function trackedCost(index)
  if not (GetMerchantItemCostInfo and GetMerchantItemCostItem) then return nil end
  local n = tonumber(GetMerchantItemCostInfo(index)) or 0
  for i = 1, math.max(n, 3) do
    local _, value, link = GetMerchantItemCostItem(index, i)
    local id = type(link) == "string" and tonumber(link:match("currency:(%d+)")) or nil
    if id and N.CURRENCIES[id] then return id, tonumber(value) or 0 end
  end
end

function N:OnBuy(index, quantity)
  if not GetMerchantItemLink then return end
  local link = GetMerchantItemLink(index)
  local id = itemIdOf(link)
  if not id then return end
  local currency, each = trackedCost(index)
  if not currency then return end
  local gear = ns.API.GearText(link)
  if not gear then return end -- reagents, crates, tokens: not gear
  self.pending = { id = id, link = link, currency = currency, cost = each * (tonumber(quantity) or 1), gear = gear,
    at = GetTime() }
end

local function patterns()
  local out = {}
  for _, g in ipairs({ "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF" }) do
    local fmt = _G[g]
    if fmt then out[#out + 1] = ns.FormatToPattern(fmt) end
  end
  return out
end

function N:OnMessage(msg)
  local p = self.pending
  if not p then return end
  if GetTime() - p.at > self.CONFIRM then self.pending = nil return end
  self.patterns = self.patterns or patterns()
  for _, pat in ipairs(self.patterns) do
    local link = msg:match(pat)
    if link and itemIdOf(link) == p.id then
      self.pending = nil
      local name, _, quality = ns.API.ItemInfo(p.link)
      ns.Emit("buy", {
        itemId = p.id, quality = quality or 1, item = name or p.link:match("%[(.-)%]") or ("item " .. p.id),
        cost = p.cost, currencyId = p.currency, gear = p.gear, stats = ns.API.StatsText(p.link),
      }, { kind = "buy" })
      return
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
  return { itemId = 228294, quality = 4, item = "Magician's Cord", cost = 100, currencyId = 3469, gear = "4.1.WAIST" }
end
