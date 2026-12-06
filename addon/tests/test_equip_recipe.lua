local function link(id, name, color) return "|cff" .. (color or "0070dd") .. "|Hitem:" .. id .. "::::::::60:::::|h[" .. name .. "]|h|r" end

H.test("equip: BoE equipped after the bind confirmation posts (blue+), other gear swaps do not", function()
  local ns = H.Boot()
  local helm = link(3000, "Blue Helm")
  local green = link(3001, "Green Belt", "1eff00")
  W.items[3000] = { name = "Blue Helm", quality = 3 }
  W.items[3001] = { name = "Green Belt", quality = 2 }
  W.equipped[1] = link(9, "Old Helm")
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 1, true) -- normal swap: no confirmation
  H.eq(#H.EventsOfType(ns, "equip"), 0)
  W.cursor = helm
  W.Fire("EQUIP_BIND_CONFIRM", 1)
  W.equipped[1] = helm
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 1, true)
  local ev = H.EventsOfType(ns, "equip")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"item":"Blue Helm"')
  H.contains(ev[1].raw, '"slot":1')
  W.cursor = nil
  W.Fire("AUTOEQUIP_BIND_CONFIRM", 6)
  W.equipped[6] = green
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 6, true)
  H.eq(#H.EventsOfType(ns, "equip"), 1, "green below the default minimum")
end)

H.test("recipe: green Alchemy/Enchanting posts; other professions need blue", function()
  local ns = H.Boot()
  local alch = link(4100, "Recipe: Greater Healing Potion", "1eff00")
  local tail = link(4101, "Pattern: Green Robe", "1eff00")
  local bluePattern = link(4102, "Pattern: Blue Robe", "0070dd")
  W.items[4100] = { name = "Recipe: Greater Healing Potion", quality = 2, classID = 9, subclassID = 6 }
  W.items[4101] = { name = "Pattern: Green Robe", quality = 2, classID = 9, subclassID = 2 }
  W.items[4102] = { name = "Pattern: Blue Robe", quality = 3, classID = 9, subclassID = 2 }
  W.bags[0] = { [1] = alch, [2] = tail, [3] = bluePattern }
  for slot = 1, 3 do
    UseContainerItem(0, slot)
    W.Fire("CHAT_MSG_SYSTEM", "You have learned how to create a new item: Thing" .. slot .. ".")
    H.Gap()
  end
  local ev = H.EventsOfType(ns, "recipe")
  H.eq(#ev, 2)
  H.contains(ev[1].raw, '"item":"Recipe: Greater Healing Potion"')
  H.contains(ev[2].raw, '"item":"Pattern: Blue Robe"')
end)

H.test("recipe: learned from a recipe item posts; trainer recipes do not", function()
  local ns = H.Boot()
  local r = link(4000, "Recipe: Elixir of Giants", "1eff00")
  W.items[4000] = { name = "Recipe: Elixir of Giants", quality = 2, classID = 9, subclassID = 6 }
  W.bags[0] = { [3] = r, [4] = link(4001, "Linen Cloth", "ffffff") }
  W.items[4001] = { name = "Linen Cloth", quality = 1, classID = 7 }
  -- trainer: no item used
  W.Fire("CHAT_MSG_SYSTEM", "You have learned how to create a new item: Minor Healing Potion.")
  H.eq(#H.EventsOfType(ns, "recipe"), 0)
  -- using a non-recipe item does not count
  UseContainerItem(0, 4)
  W.Fire("CHAT_MSG_SYSTEM", "You have learned how to create a new item: Something.")
  H.eq(#H.EventsOfType(ns, "recipe"), 0)
  UseContainerItem(0, 3)
  W.Fire("CHAT_MSG_SYSTEM", "You have learned how to create a new item: |cffffffff|Hitem:9206|h[Elixir of Giants]|h|r.")
  local ev = H.EventsOfType(ns, "recipe")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"item":"Recipe: Elixir of Giants"')
  H.contains(ev[1].raw, '"learned":"Elixir of Giants"')
  H.contains(ev[1].raw, '"quality":2')
end)

H.test("death: killed by a player is marked pvp", function()
  local ns = H.Boot()
  W.target = { name = "Gankster", hostile = true, player = true }
  W.Fire("PLAYER_DEAD")
  H.contains(H.EventsOfType(ns, "death")[1].raw, '"pvp":1')
  W.Advance(30)
  W.target = { name = "Hogger", hostile = true }
  W.Fire("PLAYER_DEAD")
  H.ok(not H.EventsOfType(ns, "death")[2].raw:find('"pvp"'), "mob kill is not pvp")
end)

H.test("equip: a BoE won on Need and then equipped gives one post (also after /reload)", function()
  local ns = H.Boot()
  local helm = link(3100, "Blue BoE Helm")
  W.items[3100] = { name = "Blue BoE Helm", quality = 3 }
  W.Fire("CHAT_MSG_LOOT", "[Loot]: You have selected Need for: " .. helm)
  W.Fire("CHAT_MSG_LOOT", "[Loot]: You won: " .. helm)
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. helm .. ".")
  local ns2 = H.Boot({ db = NavtokDiscordDB }) -- /reload before equipping
  W.items[3100] = { name = "Blue BoE Helm", quality = 3 }
  W.cursor = helm
  W.Fire("EQUIP_BIND_CONFIRM", 1)
  W.equipped[1] = helm
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 1, true)
  H.eq(#H.EventsOfType(ns2, "equip"), 0, "no Equipped post")
  H.eq(#H.EventsOfType(ns2, "loot"), 1, "just the need win")
  -- a different BoE (not won/looted as a post) still posts when equipped
  local other = link(3101, "Other BoE")
  W.items[3101] = { name = "Other BoE", quality = 3 }
  W.cursor = other
  W.Fire("EQUIP_BIND_CONFIRM", 1)
  W.equipped[1] = other
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 1, true)
  H.eq(#H.EventsOfType(ns2, "equip"), 1)
end)

H.test("equip: an epic BoE looted (posted) and equipped gives one post", function()
  local ns = H.Boot()
  local sword = link(3200, "Epic BoE Sword", "a335ee")
  W.items[3200] = { name = "Epic BoE Sword", quality = 4 }
  W.Fire("CHAT_MSG_LOOT", "You receive loot: " .. sword .. ".")
  W.cursor = sword
  W.Fire("EQUIP_BIND_CONFIRM", 16)
  W.equipped[16] = sword
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 16, true)
  H.eq(#H.EventsOfType(ns, "loot"), 1)
  H.eq(#H.EventsOfType(ns, "equip"), 0)
end)

H.test("equip: BoE detected without the bind popup (unbound in bags -> equipped)", function()
  local ns = H.Boot()
  local cord = link(13951, "Cord of Elements")
  local bound = link(13952, "Bound Belt")
  W.items[13951] = { name = "Cord of Elements", quality = 3 }
  W.items[13952] = { name = "Bound Belt", quality = 3 }
  W.bags[0] = { [1] = cord, [2] = bound }
  W.bound[13952] = true
  W.Fire("BAG_UPDATE_DELAYED")
  W.Advance(1.1) -- the bag scan waits a second for a burst of changes to end
  -- equip the soulbound belt: no post
  W.equipped[6] = bound
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 6, true)
  H.eq(#H.EventsOfType(ns, "equip"), 0)
  -- equip the unbound BoE (no EQUIP_BIND_CONFIRM in this client): post
  W.equipped[6] = cord
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 6, true)
  W.bags[0][1] = bound -- swap: the old belt goes to the bags
  W.Fire("BAG_UPDATE_DELAYED")
  W.Advance(1.1) -- the bag scan waits a second for a burst of changes to end
  local ev = H.EventsOfType(ns, "equip")
  H.eq(#ev, 1)
  H.contains(ev[1].raw, '"item":"Cord of Elements"')
  -- swapping the now-bound Cord out and back in again does not post
  W.bound[13951] = true
  W.bags[0][1] = cord
  W.Fire("BAG_UPDATE_DELAYED")
  W.Advance(1.1) -- the bag scan waits a second for a burst of changes to end
  W.equipped[6] = cord
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 6, true)
  H.eq(#H.EventsOfType(ns, "equip"), 1)
end)

H.test("equip: the BoE post carries the gear type", function()
  local ns = H.Boot()
  local helm = link(3000, "Blue Helm")
  W.items[3000] = { name = "Blue Helm", quality = 3, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 4 }
  W.equipped[1] = link(9, "Old Helm")
  W.cursor = helm
  W.Fire("EQUIP_BIND_CONFIRM", 1)
  W.equipped[1] = helm
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 1, true)
  H.contains(H.EventsOfType(ns, "equip")[1].raw, '"gear":"4.4.HEAD"')
end)

H.test("equip: a burst of bag updates is one bag scan", function()
  local ns = H.Boot()
  local N = ns.notifiers.equip
  local scans = 0
  local scan = N.ScanBags
  N.ScanBags = function(self) scans = scans + 1 scan(self) end
  for _ = 1, 30 do W.Fire("BAG_UPDATE_DELAYED") end
  H.eq(scans, 0, "not scanned while the burst goes on")
  W.Advance(1.1)
  H.eq(scans, 1, "one scan after it")
end)

H.test("equip: declining the bind popup from a bag and equipping something else does not post", function()
  local ns = H.Boot()
  W.items[3500] = { name = "Blue BoP Helm", quality = 3, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 4 }
  W.cursor = nil -- the popup came from a right-click in a bag: nothing on the cursor
  W.Fire("AUTOEQUIP_BIND_CONFIRM", 1)
  W.equipped[1] = link(3500, "Blue BoP Helm")
  W.Advance(2)
  W.Fire("PLAYER_EQUIPMENT_CHANGED", 1, true)
  H.eq(#H.EventsOfType(ns, "equip"), 0)
end)
