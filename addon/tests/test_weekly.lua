local function item(id) return "|cffffffff|Hitem:" .. id .. "::::::::60:::::|h[Item " .. id .. "]|h|r" end
local SATCHEL = 271994

local function stock()
  W.items[SATCHEL] = { name = "Undermine Satchel", quality = 1 }
  W.items[272001] = { name = "Gold Ring", quality = 2, sellPrice = 1000000 }
  W.items[272016] = { name = "Gold Nugget", quality = 1 } -- price unknown to the client yet
  W.items[2842] = { name = "Thorium Bar", quality = 1 }
end

local function openSatchel()
  W.bags[0] = { [1] = item(SATCHEL) }
  UseContainerItem(0, 1)
end

H.test("weekly: opening the Undermine Satchel posts the vendor item and what it is worth", function()
  local ns = H.Boot()
  stock()
  openSatchel()
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. item(2842) .. "x4.")
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. item(272001) .. ".")
  H.eq(#H.EventsOfType(ns, "weekly"), 0, "waits a moment for the rest of the loot")
  W.Advance(1.6)
  local ev = H.EventsOfType(ns, "weekly")
  H.eq(#ev, 1)
  for _, k in ipairs({ '"itemId":272001', '"item":"Gold Ring"', '"value":1000000', "4x Item 2842" }) do
    H.contains(ev[1].raw, k)
  end
end)

H.test("weekly: a price the client does not know yet falls back to the known one", function()
  local ns = H.Boot()
  stock()
  openSatchel()
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. item(272016) .. ".")
  W.Advance(1.6)
  H.contains(H.EventsOfType(ns, "weekly")[1].raw, '"value":100000')
end)

H.test("weekly: the same items from elsewhere do not post; the window ends", function()
  local ns = H.Boot()
  stock()
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. item(272001) .. ".") -- no satchel opened
  W.Advance(2)
  H.eq(#H.EventsOfType(ns, "weekly"), 0)
  openSatchel()
  W.Advance(15) -- nothing came out of it in time
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. item(272001) .. ".")
  W.Advance(2)
  H.eq(#H.EventsOfType(ns, "weekly"), 0)
end)
