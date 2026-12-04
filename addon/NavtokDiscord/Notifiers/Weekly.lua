-- Notifiers/Weekly.lua: the vendor item of the weekly quest (Pix Xizzix in Booty Bay, level 60, the
-- Dire Maul weekly). It rewards an Undermine Satchel; opening it gives one item that sells for 10, 20,
-- 40 or 100 gold (Gold Nugget, Huge Quartz Gem, Silver Necklace, Gold Ring) plus some materials. The post
-- says which one you got and what a vendor pays for it.
--
-- Item IDs and sell prices are from the Forever build 1.60.1.71139 (ItemSparse).
-- Detection: UseContainerItem on the satchel, then the "You receive loot" lines of the next seconds.
local _, ns = ...
local N = ns.NewNotifier("weekly")

N.SATCHEL = 271994 -- Undermine Satchel
-- vendor item -> sell price in copper (used when the client has no price for the item yet)
N.VENDOR = { [272016] = 100000, [272015] = 200000, [272014] = 400000, [272001] = 1000000 }
N.WINDOW = 10   -- seconds after opening the satchel in which its loot is collected
N.SETTLE = 1.5  -- seconds after the vendor item arrived (the materials come in the same moment)

local function itemIdOf(link) return link and tonumber(link:match("item:(%d+)")) end

function N:OnUse(bag, slot)
  local id = itemIdOf(ns.API.BagLink(bag, slot))
  if id ~= self.SATCHEL then return end
  self.opened = GetTime()
  self.found, self.others = nil, {}
end

local function patterns()
  local out = {}
  for _, g in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_SELF" }) do
    local fmt = _G[g]
    if fmt then out[#out + 1] = { pattern = ns.FormatToPattern(fmt), multiple = g:find("MULTIPLE", 1, true) ~= nil } end
  end
  return out
end

function N:OnLoot(msg)
  if not self.opened or GetTime() - self.opened > self.WINDOW then return end
  self.patterns = self.patterns or patterns()
  for _, p in ipairs(self.patterns) do
    local link, count = msg:match(p.pattern)
    local id = itemIdOf(link)
    if id then
      count = p.multiple and tonumber(count) or 1
      local name = link:match("%[(.-)%]") or ("item " .. id)
      if self.VENDOR[id] and not self.found then
        self.found = { id = id, link = link, name = name }
        local opened = self.opened
        ns.After(self.SETTLE, function()
          if N.opened == opened then N:Flush() end
        end)
      elseif id ~= self.SATCHEL then
        self.others[#self.others + 1] = (count > 1 and (count .. "x ") or "") .. name
      end
      return
    end
  end
end

function N:Flush()
  local f = self.found
  local others = self.others or {}
  self.opened, self.found, self.others = nil, nil, {}
  if not f then return end
  local name, _, quality, _, _, _, _, _, _, _, sell = ns.API.ItemInfo(f.link)
  ns.Emit("weekly", {
    itemId = f.id, quality = quality or 1, item = name or f.name,
    value = tonumber(sell) and tonumber(sell) > 0 and tonumber(sell) or self.VENDOR[f.id],
    more = #others > 0 and table.concat(others, "; ") or nil,
  }, { kind = "weekly" })
end

function N:Init()
  ns.Hook("UseContainerItem", function(bag, slot) N:OnUse(bag, slot) end)
  if C_Container then ns.Hook(C_Container, "UseContainerItem", function(bag, slot) N:OnUse(bag, slot) end) end
  ns.On("CHAT_MSG_LOOT", function(_, msg) N:OnLoot(msg or "") end)
end

function N:Test()
  return { itemId = 272001, quality = 2, item = "Gold Ring", value = 1000000, more = "4x Thorium Bar; 2x Black Lotus" }
end
