-- Group.lua: lets the NAVTOK addons of a group agree on who posts, so a boss/rare/battleground/
-- world-PvP fight shared by 5 guild members gives ONE Discord post, not five.
--
-- Hidden addon messages (prefix "NAVTOK", PARTY/RAID/BATTLEGROUND channel):
--   C <key>         "I saw <key> and would post it" - a claim. After CLAIM_WINDOW seconds every
--                   claimant picks the alphabetically first claimant name; only that one posts.
--   D <key>         "<key> was posted" - e.g. a dungeon summary answered with Yes.
--   H <victim>      world PvP: I got an honorable kill on <victim>.
--   V               "I run NAVTOK" (sent when the group changes; answered once by members who did not
--                   know us yet). Used only when messages stay blocked (see below).
-- Outside a group everything posts immediately. Deaths and personal events never go through here.
--
-- Messaging lockdown: the modern client refuses addon messages in instances while it is "in chat
-- messaging lockdown" (C_ChatInfo.InChatMessagingLockdown(); SendAddonMessage returns
-- Enum.SendAddonMessageResult.AddOnMessageLockdown = 11), e.g. right at ENCOUNTER_END in combat.
-- A claim that was not sent is not a claim: Share waits until messages go through again (checking
-- every second), takes the screenshot right away (snapshot) and posts later with it. If messages stay
-- blocked for LOCK_WAIT seconds, the alphabetically first of us and the group members known to run
-- NAVTOK posts (5 posts for one boss kill came from not checking this).
local _, ns = ...

local G = {}
ns.Group = G

G.PREFIX = "NAVTOK"
G.CLAIM_WINDOW = 1.5
G.pending = {}   -- key -> { fn, claimants = {name=true} }
G.early = {}     -- key -> { name -> GetTime() } claims heard before we saw the event ourselves
G.done = {}      -- key -> GetTime() keys someone already posted
G.DONE_TTL = 600 -- a posted key blocks repeats this long (a second clear later still posts)
G.LOCK_WAIT = 90 -- seconds to wait for messages to go through before deciding without them
G.LATE_WINDOW = 3 -- claim window once a delayed claim is finally sent (the others send theirs about then too)
G.peers = {}     -- name -> GetTime(): group members whose NAVTOK we heard

function G.IsDone(key, ttl)
  local at = G.done[key]
  return at ~= nil and GetTime() - at < (ttl or G.DONE_TTL)
end

-- Drops a posted key that is older than `age` seconds (it belongs to an earlier dungeon run).
function G.Forget(key, age)
  if G.done[key] and not G.IsDone(key, age) then G.done[key] = nil end
end

G.listeners = {} -- message kind -> list of fn(sender, payload)

local function short(name)
  if not name then return nil end
  if Ambiguate then
    local ok, n = pcall(Ambiguate, name, "none")
    if ok and n then name = n end
  end
  return (name:gsub("%-.*$", ""))
end

local function me() return short(ns.playerName or UnitName("player")) end

function G.InGroup()
  if IsInGroup then return IsInGroup() and true or false end
  return (GetNumGroupMembers and GetNumGroupMembers() or 0) > 1
end

local function channel()
  if ns.API.InBattleground(true) then return "BATTLEGROUND" end
  if IsInRaid and IsInRaid() then return "RAID" end
  return "PARTY"
end

-- false while the client refuses addon messages (instance chat lockdown)
function G.CanSend()
  if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
    local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
    if ok and locked then return false end
  end
  return true
end

-- SendAddonMessage's result: nil (old clients), true or 0 (Success) mean sent
local function sent(ok, result)
  return ok and (result == nil or result == true or result == 0)
end

-- Sends a message to the group; true when the client accepted it.
function G.Send(kind, payload)
  if not G.InGroup() then return false end
  if not G.CanSend() then return false end
  local msg = kind .. "\t" .. (payload or "")
  local send = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
  if not send then return false end
  local ch = channel()
  if sent(pcall(send, G.PREFIX, msg, ch)) then return true end
  if ch == "BATTLEGROUND" or ch == "RAID" or ch == "PARTY" then
    -- groups made by the dungeon/raid finder only reach each other over INSTANCE_CHAT
    return sent(pcall(send, G.PREFIX, msg, "INSTANCE_CHAT"))
  end
  return false
end

-- Sends now, or retries every second for up to LOCK_WAIT seconds (lockdown, throttling).
function G.SendSoon(kind, payload, since)
  since = since or GetTime()
  if G.Send(kind, payload) or not G.InGroup() then return end
  if GetTime() - since < G.LOCK_WAIT then
    ns.After(1, function() G.SendSoon(kind, payload, since) end)
  end
end

-- "I run NAVTOK", throttled.
function G.Hello()
  if not G.InGroup() or (G.lastHello and GetTime() - G.lastHello < 10) then return end
  if G.Send("V", "") then G.lastHello = GetTime() end
end

local function inGroupNamed(name)
  for i = 1, 4 do
    if UnitExists and UnitExists("party" .. i) and short(UnitName("party" .. i)) == name then return true end
  end
  if IsInRaid and IsInRaid() then
    for i = 1, 40 do
      if UnitExists and UnitExists("raid" .. i) and short(UnitName("raid" .. i)) == name then return true end
    end
  end
  return false
end

-- Names of the group (party members, or "raid of N" for big groups), the player first.
function G.Members()
  local names = { me() }
  local n = GetNumGroupMembers and GetNumGroupMembers() or 0
  if n > 5 then return names, n end
  for i = 1, 4 do
    local nm = UnitExists and UnitExists("party" .. i) and UnitName("party" .. i)
    if nm then names[#names + 1] = short(nm) end
  end
  return names, n
end

-- Own party only ("Veb, Kjell") - used in battlegrounds, where the raid is the whole team.
function G.PartyText()
  local names = { me() }
  for i = 1, 4 do
    local nm = UnitExists and UnitExists("party" .. i) and UnitName("party" .. i)
    if nm then names[#names + 1] = short(nm) end
  end
  if #names < 2 then return nil end
  return table.concat(names, ", ")
end

-- "Veb, Kjell, Rune" (party) or "raid of 20"
function G.MembersText()
  if not G.InGroup() then return nil end
  local names, n = G.Members()
  if n > 5 then return "raid of " .. n end
  return table.concat(names, ", ")
end

-- Runs fn(shotSeq) on exactly one of the group's NAVTOK addons that saw `key` (alphabetically
-- first name). Solo: right away. snapshot (optional) is called at once when the decision has to
-- wait for a messaging lockdown; it takes the screenshot and returns its event seq, which fn gets.
function G.Share(key, fn, kind, snapshot)
  -- a member who switched this kind off must not take part: the alphabetically first claimant posts, and a
  -- claimant that cannot post would silence the whole group
  if kind and ns.IsEnabled and not ns.IsEnabled(kind) then return end
  if G.IsDone(key) then return end
  if not G.InGroup() then
    fn()
    return
  end
  if G.pending[key] then return end
  local p = { fn = fn, claimants = { [me()] = true }, since = GetTime() }
  for name, at in pairs(G.early[key] or {}) do
    if GetTime() - at <= G.CLAIM_WINDOW * 2 then p.claimants[name] = true end
  end
  G.early[key] = nil
  G.pending[key] = p
  if not G.CanSend() and snapshot then
    local ok, seq = pcall(snapshot)
    if ok then p.shotSeq = seq end
  end
  G.Claim(key)
end

-- Sends our claim for a pending key; decides CLAIM_WINDOW seconds after it went out.
function G.Claim(key)
  local p = G.pending[key]
  if not p then return end
  if G.IsDone(key) or not G.InGroup() then return G.Resolve(key) end
  if G.Send("C", key) then
    p.claimed = true
    local window = (GetTime() - p.since > 0.5) and G.LATE_WINDOW or G.CLAIM_WINDOW
    ns.After(window, function() G.Resolve(key) end)
  elseif GetTime() - p.since < G.LOCK_WAIT then
    ns.After(1, function() G.Claim(key) end)
  else
    G.Resolve(key, true)
  end
end

-- blind: our claim never went out - count every group member known to run NAVTOK as a claimant
function G.Resolve(key, blind)
  local p = G.pending[key]
  G.pending[key] = nil
  if not p or G.IsDone(key) then return end
  if blind then
    for name in pairs(G.peers) do
      if inGroupNamed(name) then p.claimants[name] = true end
    end
  end
  local first
  for name in pairs(p.claimants) do
    if not first or name < first then first = name end
  end
  if first == me() or not G.InGroup() then
    G.done[key] = GetTime()
    ns.Prune(G.done, 200)
    G.SendSoon("D", key) -- members whose claim went out later than ours skip it
    p.fn(p.shotSeq)
  end
end

-- Tells the group that `key` was posted (they skip it from now on).
function G.Done(key)
  G.done[key] = GetTime()
  ns.Prune(G.done, 200)
  G.SendSoon("D", key)
end

function G.On(kind, fn)
  G.listeners[kind] = G.listeners[kind] or {}
  table.insert(G.listeners[kind], fn)
end

function G.OnMessage(prefix, msg, _, sender)
  if prefix ~= G.PREFIX or type(msg) ~= "string" then return end
  sender = short(sender)
  if not sender or sender == me() then return end
  local kind, payload = msg:match("^(%a)\t(.*)$")
  if not kind then return end
  local known = G.peers[sender]
  G.peers[sender] = GetTime()
  ns.Prune(G.peers, 80)
  if kind == "V" then
    if not known then G.lastHello = nil G.Hello() end -- answer once, so the newcomer knows us too
  elseif kind == "C" then
    local p = G.pending[payload]
    if p then
      p.claimants[sender] = true
    else
      G.early[payload] = G.early[payload] or {}
      G.early[payload][sender] = GetTime()
      ns.Prune(G.early, 100, function(v)
        local newest = 0
        for _, at in pairs(v) do newest = math.max(newest, at) end
        return newest
      end)
    end
  elseif kind == "D" then
    G.done[payload] = GetTime()
    G.pending[payload] = nil
  end
  for _, fn in ipairs(G.listeners[kind] or {}) do pcall(fn, sender, payload) end
end

function G.Init()
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, G.PREFIX)
  elseif RegisterAddonMessagePrefix then
    pcall(RegisterAddonMessagePrefix, G.PREFIX)
  end
  ns.On("CHAT_MSG_ADDON", function(_, ...) G.OnMessage(...) end)
  -- who in the group runs NAVTOK (needed only when messages are blocked when it matters)
  ns.On("GROUP_ROSTER_UPDATE", function()
    if G.helloQueued then return end
    G.helloQueued = true
    ns.After(3, function() G.helloQueued = nil G.Hello() end)
  end)
  ns.On("PLAYER_ENTERING_WORLD", function() ns.After(5, function() G.Hello() end) end)
end

ns.On("PLAYER_LOGIN", function() G.Init() end)
