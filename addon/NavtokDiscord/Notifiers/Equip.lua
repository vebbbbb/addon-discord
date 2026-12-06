-- Notifiers/Equip.lua: a Bind-on-Equip item is equipped (blue or better by default,
-- settings.equipMinQuality). Equipping a BoE item makes WoW ask "will bind to you"
-- (EQUIP_BIND_CONFIRM / AUTOEQUIP_BIND_CONFIRM); the next PLAYER_EQUIPMENT_CHANGED shortly after
-- is that item.
local _, ns = ...
local N = ns.NewNotifier("equip")

N.WINDOW = 15

local function itemIdOf(link) return link and tonumber(link:match("item:(%d+)")) end

function N:OnBindConfirm()
  local link
  if GetCursorInfo then
    local kind, _, cursorLink = GetCursorInfo()
    if kind == "item" then link = cursorLink end
  end
  self.pending = { at = GetTime(), id = itemIdOf(link) }
end

-------------------------------------------------------------------------------
-- Detection 2 (does not need the bind popup): remember UNBOUND equippable items in the bags;
-- when one of them shows up in an equipment slot, it was a BoE that just bound.
-------------------------------------------------------------------------------
N.unbound = {} -- itemID -> true (seen unbound in the bags)

local function bagSlots(bag) return ns.API.BagSlots(bag) end
local function slotInfo(bag, slot) return ns.API.BagItem(bag, slot) end

function N:ScanBags()
  local seen = {}
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    for slot = 1, bagSlots(bag) do
      -- the cheap item ID first; the full slot info (a table each) only for gear
      local cheap = ns.API.BagItemID(bag, slot)
      if cheap and ns.API.IsEquippable(cheap) then
        local id, isBound = slotInfo(bag, slot)
        if id and isBound == false then seen[id] = true end
      end
    end
  end
  self.unbound = seen
end

function N:Post(id, link, slot)
  -- already posted as loot (need win / epic loot) in the last 24 h: one post per item
  if ns.notifiers.loot and ns.notifiers.loot.WasPosted(id) then return end
  if self.lastPosted == id and GetTime() - (self.lastAt or 0) < 30 then return end
  local name, _, quality = ns.API.ItemInfo(link)
  if (quality or 0) < (tonumber((ns.settings or ns.DEFAULTS).equipMinQuality) or 3) then return end
  self.lastPosted, self.lastAt = id, GetTime()
  ns.Emit("equip", { itemId = id, quality = quality, slot = slot, gear = ns.API.GearText(link), stats = ns.API.StatsText(link),
    item = name or link:match("%[(.-)%]") or ("item " .. id) }, { delay = 0.3 })
end

function N:OnEquipmentChanged(slot)
  local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
  local id = itemIdOf(link)
  if not id then return end
  local p = self.pending
  -- a popup from the bag has no item on the cursor (p.id nil): then only an item known to be an unbound BoE counts,
  -- so declining the popup and equipping something else a moment later does not post
  local viaPopup = p and GetTime() - p.at <= self.WINDOW and ((p.id and p.id == id) or (not p.id and self.unbound[id]))
  local viaBags = self.unbound[id]
  if viaPopup then self.pending = nil end
  self.unbound[id] = nil
  if viaPopup or viaBags then self:Post(id, link, slot) end
end

function N:Init()
  for _, e in ipairs({ "EQUIP_BIND_CONFIRM", "AUTOEQUIP_BIND_CONFIRM", "EQUIP_BIND_TRADEABLE_CONFIRM" }) do
    ns.On(e, function() N:OnBindConfirm() end)
  end
  ns.On("PLAYER_EQUIPMENT_CHANGED", function(_, slot) N:OnEquipmentChanged(tonumber(slot)) end)
  -- bag scan after bag changes (the equipped item leaves the bags AFTER PLAYER_EQUIPMENT_CHANGED
  -- was handled, so the list still knew it)
  -- one scan shortly after a burst of bag changes (looting a pull fires it many times)
  ns.On("BAG_UPDATE_DELAYED", function()
    if N.scanQueued then return end
    N.scanQueued = true
    ns.After(1, function() N.scanQueued = false N:ScanBags() end)
  end)
  ns.On("PLAYER_ENTERING_WORLD", function() N:ScanBags() end)
  self:ScanBags()
end

function N:Test()
  return { itemId = 12640, quality = 4, slot = 1, item = "Lionheart Helm" }
end
