-- Notifiers/Reputation.lua: posts a standing increase to Friendly/Honored/Revered/Exalted when it
-- actually happens. standingID is cached per faction in the character DB.
-- Never posted: the first sighting of a faction, the scan at login, and any rise seen within
-- GRACE seconds after a loading screen unless the game also said "reputation increased"
-- (CHAT_MSG_COMBAT_FACTION_CHANGE) just before. At login the client may report the standings
-- late or low, and a cache from a session whose SavedVariables were never written (crash,
-- Alt+F4) is stale: both used to repost old standings. Factions under collapsed headers are
-- simply not visited.
local _, ns = ...
local N = ns.NewNotifier("reputation")

N.MIN_POST_STANDING = 5 -- 5 Friendly, 6 Honored, 7 Revered, 8 Exalted
N.GRACE = 30            -- seconds after login / a loading screen in which scans only seed
N.SCAN_DELAY = 2      -- seconds between faction list scans while UPDATE_FACTION keeps coming
N.CHALLENGE_WINDOW = 10 -- seconds after a reputation challenge's post in which Exalted is old news
N.MSG_WINDOW = 10       -- a "reputation increased" message this recent makes a rise real

function N:Real()
  local now = GetTime()
  if self.lastMsg and now - self.lastMsg <= self.MSG_WINDOW then return true end
  return not self.loadedAt or now - self.loadedAt > self.GRACE
end

-- The scan runs up to SCAN_DELAY after the gain, when the post of a reputation challenge ("Master of Alterac
-- Valley") may already be out: that post has said it, so its Exalted is not posted again.
function N:Told(standingID)
  return standingID == 8 and ns.lastRepChallengeAt ~= nil and GetTime() - ns.lastRepChallengeAt <= self.CHALLENGE_WINDOW
end

function N:Scan(silent)
  local cache = ns.char.rep
  local post = not silent and self:Real()
  local n = ns.API.NumFactions()
  for i = 1, n do
    local name, standingID, isHeader, hasRep, factionID = ns.API.Faction(i)
    if name and standingID and (not isHeader or hasRep) then
      local key = factionID and tostring(factionID) or name
      local old = cache[key]
      cache[key] = standingID
      if post and old and standingID > old and standingID >= self.MIN_POST_STANDING
        and not self:Told(standingID) then
        ns.Emit("reputation", { faction = name, standing = standingID })
      end
    end
  end
end

function N:Init()
  self.loadedAt = GetTime()
  self:Scan(true) -- the login scan only seeds the cache
  ns.On("PLAYER_ENTERING_WORLD", function() N.loadedAt = GetTime() end)
  ns.On("CHAT_MSG_COMBAT_FACTION_CHANGE", function() N.lastMsg = GetTime() end)
  -- UPDATE_FACTION fires for every kill that gives reputation (Argent Dawn in Scholomance / Stratholme: several
  -- times a second in a pull) and a scan walks the whole faction list, creating a table per faction: at most
  -- one scan every N.SCAN_DELAY seconds
  ns.On("UPDATE_FACTION", function()
    if N.scanQueued then return end
    N.scanQueued = true
    ns.After(N.SCAN_DELAY, function() N.scanQueued = false N:Scan() end)
  end)
end

function N:Test()
  return { faction = "Stormwind", standing = 8 }
end
