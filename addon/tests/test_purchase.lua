local REAL = "|cffffffff|Hcurrency:3469:0|h[Tarnished Undermine Real]|h|r"
local OTHER = "|cffffffff|Hcurrency:515:0|h[Darkmoon Prize Ticket]|h|r"
local function link(id, name, color) return "|cffa335ee|Hitem:" .. id .. "::::::::60:::::|h[" .. name .. "]|h|r" end

local function vendor(id, name, quality, equipLoc, classID, subclassID, costs)
  local l = link(id, name)
  W.items[id] = { name = name, quality = quality, equipLoc = equipLoc, classID = classID, subclassID = subclassID }
  W.merchant[1] = { link = l, costs = costs }
  return l
end

H.test("buy: gear bought with Tarnished Undermine Reals posts once the item arrives", function()
  local ns = H.Boot()
  local l = vendor(228294, "Magician's Cord", 4, "INVTYPE_WAIST", 4, 1, { { value = 100, link = REAL } })
  BuyMerchantItem(1, 1)
  H.eq(#H.EventsOfType(ns, "buy"), 0, "nothing before the item is in the bags")
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  local ev = H.EventsOfType(ns, "buy")
  H.eq(#ev, 1)
  for _, k in ipairs({ '"itemId":228294', '"cost":100', '"currencyId":3469', '"gear":"4.1.WAIST"', '"quality":4',
    '"item":"Magician\'s Cord"' }) do H.contains(ev[1].raw, k) end
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  H.eq(#H.EventsOfType(ns, "buy"), 1, "once")
end)

H.test("buy: other currencies, gold, non-gear and refused purchases do not post", function()
  local ns = H.Boot()
  local l = vendor(1, "Ticket Cloak", 3, "INVTYPE_CLOAK", 4, 0, { { value = 5, link = OTHER } })
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  l = vendor(2, "Gold Cloak", 3, "INVTYPE_CLOAK", 4, 0, {})
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  l = vendor(3, "Crate of Reagents", 1, "", 7, 0, { { value = 5, link = REAL } }) -- not gear
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  l = vendor(4, "Refused Belt", 4, "INVTYPE_WAIST", 4, 2, { { value = 100, link = REAL } })
  BuyMerchantItem(1, 1) -- the server refuses: no "You receive item" line
  W.Advance(10)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".") -- arrives much later: not this purchase
  H.eq(#H.EventsOfType(ns, "buy"), 0)
end)

H.test("buy: can be switched off", function()
  local ns = H.Boot()
  ns.settings.enabled.buy = false
  local l = vendor(5, "Cord", 4, "INVTYPE_WAIST", 4, 1, { { value = 100, link = REAL } })
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  H.eq(#H.EventsOfType(ns, "buy"), 0)
end)
