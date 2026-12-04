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
  W.Advance(3.2) -- a purchase is posted a few seconds after the last one (several together are one post)
  local ev = H.EventsOfType(ns, "buy")
  H.eq(#ev, 1)
  for _, k in ipairs({ '"itemId":228294', '"cost":"3469:100"', '"gear":"4.1.WAIST"', '"quality":4',
    '"item":"Magician\'s Cord"' }) do H.contains(ev[1].raw, k) end
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  W.Advance(5)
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
  W.Advance(5)
  H.eq(#H.EventsOfType(ns, "buy"), 0)
end)

H.test("buy: can be switched off", function()
  local ns = H.Boot()
  ns.settings.enabled.buy = false
  local l = vendor(5, "Cord", 4, "INVTYPE_WAIST", 4, 1, { { value = 100, link = REAL } })
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  W.Advance(5)
  H.eq(#H.EventsOfType(ns, "buy"), 0)
end)

local HONOR = "|cffffffff|Hcurrency:1792:0|h[Honor Points]|h|r"

H.test("buy: PvP gear paid in Honor Points posts", function()
  local ns = H.Boot()
  local l = vendor(7, "Knight-Lieutenant's Helm", 3, "INVTYPE_HEAD", 4, 4, { { value = 12500, link = HONOR } })
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  W.Advance(3.2)
  local ev = H.EventsOfType(ns, "buy")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"cost":"1792:12500"')
  H.contains(ev[1].raw, '"gear":"4.4.HEAD"')
end)

H.test("buy: several purchases in a row are ONE post with every item and the total cost", function()
  local ns = H.Boot()
  local items = {
    { 11, "Magician's Cord", INVT = "INVTYPE_WAIST", sub = 1, costs = { { value = 100, link = REAL } } },
    { 12, "Cloak of the Reals", INVT = "INVTYPE_CLOAK", sub = 0, costs = { { value = 75, link = REAL } } },
    { 13, "Knight's Plate Helm", INVT = "INVTYPE_HEAD", sub = 4, costs = { { value = 12500, link = HONOR } } },
  }
  for _, it in ipairs(items) do
    local l = vendor(it[1], it[2], 4, it.INVT, 4, it.sub, it.costs)
    BuyMerchantItem(1, 1)
    W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
    W.Advance(1) -- the next purchase comes before the 3 s are over
  end
  H.eq(#H.EventsOfType(ns, "buy"), 0, "still collecting")
  W.Advance(3.2)
  local ev = H.EventsOfType(ns, "buy")
  H.eq(#ev, 1, "one post")
  local raw = ev[1].raw
  H.contains(raw, '"item":"Magician\'s Cord"')
  H.contains(raw, '"count":3')
  H.contains(raw, '"cost":"1792:12500,3469:175"')
  H.contains(raw, "Cloak of the Reals~4.0.CLOAK~4; Knight's Plate Helm~4.4.HEAD~4")
end)

H.test("buy: a spree longer than the limit is still posted", function()
  local ns = H.Boot()
  for i = 1, 12 do
    local l = vendor(100 + i, "Piece " .. i, 4, "INVTYPE_FINGER", 4, 0, { { value = 50, link = REAL } })
    BuyMerchantItem(1, 1)
    W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
    W.Advance(2.5)
  end
  W.Advance(4)
  H.ok(#H.EventsOfType(ns, "buy") >= 1, "posted")
end)

H.test("buy: many items are trimmed from the end to fit the barcode", function()
  local B = H.Boot().Barcode
  local names = {}
  for i = 1, 10 do names[i] = "Long Item Name Number " .. i .. "~4.0.FINGER~4" end
  local ev = { type = "buy", ts = 1764160000, seq = 1, char = "Lynøkså", classId = 7, level = 60,
    data = { itemId = 1, quality = 4, item = "First Item", count = 11, cost = "1792:50000,3469:500", gear = "4.1.WAIST",
      items = table.concat(names, "; ") } }
  local payload = B.EncodePayload(ev)
  H.ok(#payload <= B.MAX_PAYLOAD, "fits: " .. #payload)
  H.contains(payload, "First Item")
  H.contains(payload, "\03111\031", "the unit count (11) travels")
  H.contains(payload, "1792:50000,3469:500")
  H.ok(not payload:find("Number 10", 1, true), "the last items were dropped whole")
end)

H.test("buy: reputation vendors (Alterac Valley etc.) post, with the faction and the gold price", function()
  local ns = H.Boot()
  local l = vendor(21, "Stormpike Insignia", 4, "INVTYPE_NECK", 4, 0, {})
  W.merchant[1].price = 123450
  W.merchant[1].tooltip = { "Stormpike Insignia", "Requires Stormpike Guard - Revered" }
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l .. ".")
  W.Advance(3.2)
  local ev = H.EventsOfType(ns, "buy")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"cost":"0:123450"')
  H.contains(ev[1].raw, '"rep":"Stormpike Guard~Revered"')
  -- gold only, no reputation: not a tracked purchase
  local l2 = vendor(22, "Plain Cloak", 3, "INVTYPE_CLOAK", 4, 0, {})
  W.merchant[1].price = 5000
  BuyMerchantItem(1, 1)
  W.Fire("CHAT_MSG_LOOT", "You receive item: " .. l2 .. ".")
  W.Advance(5)
  H.eq(#H.EventsOfType(ns, "buy"), 1, "gold-only gear without reputation does not post")
end)
