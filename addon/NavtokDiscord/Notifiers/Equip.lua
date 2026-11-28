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

local function bagSlots(bag)
  if C_Container and C_Container.GetContainerNumSlots then return C_Container.GetContainerNumSlots(bag) or 0 end
  if GetContainerNumSlots then return GetContainerNumSlots(bag) or 0 end
  return 0
end

-- itemID, isBound (nil when the client cannot tell) of a bag slot
local function slotInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then return info.itemID, info.isBound end
    return nil
  end
  if GetContainerItemInfo then
    local _, _, _, _, _, _, link, _, _, itemID, isBound = GetContainerItemInfo(bag, slot)
    return itemID or itemIdOf(link), isBound
  end
end

function N:ScanBags()
  local seen = {}
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    for slot = 1, bagSlots(bag) do
      local id, isBound = slotInfo(bag, slot)
      if id and isBound == false then seen[id] = true end
    end
  end
  self.unbound = seen
end

function N:Post(id, link, slot)
  -- already posted as loot (need win / epic loot) in the last 24 h: one post per item
  if ns.notifiers.loot and ns.notifiers.loot.WasPosted(id) then return end
  if self.lastPosted == id and GetTime() - (self.lastAt or 0) < 30 then return end
  local name, _, quality = GetItemInfo(link)
  if (quality or 0) < (tonumber((ns.settings or ns.DEFAULTS).equipMinQuality) or 3) then return end
  self.lastPosted, self.lastAt = id, GetTime()
  ns.Emit("equip", { itemId = id, quality = quality, slot = slot,
    item = name or link:match("%[(.-)%]") or ("item " .. id) }, { delay = 0.3 })
end

function N:OnEquipmentChanged(slot)
  local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
  local id = itemIdOf(link)
  if not id then return end
  local p = self.pending
  local viaPopup = p and GetTime() - p.at <= self.WINDOW and (not p.id or p.id == id)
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
  ns.On("BAG_UPDATE_DELAYED", function() N:ScanBags() end)
  ns.On("PLAYER_ENTERING_WORLD", function() N:ScanBags() end)
  self:ScanBags()
end

function N:Test()
  return { itemId = 12640, quality = 4, slot = 1, item = "Lionheart Helm" }
end
