-- Merge.lua: turns the events of one merge window (Core.lua ns.Emit) into ONE post.
-- Rank (highest wins): legacy challenge > attunement > tier 0.5 > dungeon boss > battleground >
-- world PvP / rare > quest > unlocks (profession spec, riding, dual spec) > loot > equip / recipe >
-- level > skill > reputation > legacy level. The others are dropped when the winner implies them
-- (a tradeskill challenge implies the skill-up, a class challenge the level, a reputation
-- challenge the standing; legacy level-ups fold into the challenge as "Legacy level N (+k)"), or
-- become one short line each in the "more" field.
local _, ns = ...

local M = {}
ns.Merge = M

M.MAX_LINES = 3
M.SEP = "; "      -- between the extra lines (the barcode turns control characters into spaces)
M.LEGACY_FACTION = 2802

function M.Rank(t, d)
  d = d or {}
  if t == "legacy" then return 100 end
  if t == "quest" and d.sub == "attunement" then return 90 end
  if t == "quest" and d.sub == "tier05" then return 85 end
  if t == "dungeon" then return 80 end
  if t == "bg" then return 75 end
  if t == "pvp" then return 72 end
  if t == "rare" then return 70 end
  if t == "quest" then return 60 end
  if t == "unlock" and d.sub == "legacy" then return 5 end
  if t == "unlock" then return 55 end
  if t == "loot" then return 50 end
  if t == "weekly" then return 62 end
  if t == "buy" then return 49 end
  if t == "equip" then return 48 end
  if t == "recipe" then return 46 end
  if t == "level" then return 40 end
  if t == "skill" then return 30 end
  if t == "reputation" then return 20 end
  return 10
end

local function startsWith(s, p) return type(s) == "string" and s:sub(1, #p) == p end

-- Does the winning event already say what `other` says?
function M.Implied(win, other)
  if win.type ~= "legacy" then return false end
  local g = win.data.group or ""
  if other.type == "skill" then return startsWith(g, "Tradeskills") end
  if other.type == "level" then return startsWith(g, "Classes") end
  if other.type == "reputation" then return g:find("Reputation", 1, true) ~= nil end
  return false
end

local function standing(n)
  return _G["FACTION_STANDING_LABEL" .. tostring(n)] or ("standing " .. tostring(n))
end

-- One short line for an event that rides along in another post.
function M.Line(it)
  local t, d = it.type, it.data
  if t == "skill" then return ("%s %s"):format(d.skill or "?", d.rank or "?") end
  if t == "level" then return "Reached level " .. tostring(it.level or d.level or UnitLevel("player")) end
  if t == "reputation" then return ("%s with %s"):format(standing(d.standing), d.faction or "?") end
  if t == "loot" then
    return (d.roll == "need" and "Won [%s] (Need)" or "Looted [%s]"):format(d.item or "?")
  end
  if t == "weekly" then return ("Weekly: %s"):format(d.item or "?") end
  if t == "buy" then
    return (tonumber(d.count) or 1) > 1 and ("Bought %s items"):format(d.count) or ("Bought [%s]"):format(d.item or "?")
  end
  if t == "equip" then return ("Equipped [%s]"):format(d.item or "?") end
  if t == "recipe" then return ("Learned [%s]"):format(d.item or "?") end
  if t == "dungeon" then return "Defeated " .. tostring(d.encounter or d.instance or "a boss") end
  if t == "bg" then return ("%s: %s"):format(d.bg or "Battleground", d.result or "?") end
  if t == "rare" then return "Killed rare " .. tostring(d.npc or "?") end
  if t == "quest" then return "Quest: " .. tostring(d.quest or d.item or "?") end
  if t == "legacy" then return "Legacy challenge: " .. tostring(d.text or "?") end
  if t == "pvp" then
    if d.sub == "hk" then return tostring(d.count) .. " honorable kills" end
    if d.sub == "rank" then return ("PvP rank %s %s"):format(tostring(d.rank), d.extra or "") end
    return "World PvP"
  end
  if t == "unlock" then
    if d.sub == "legacy" then return "Legacy level " .. tostring(d.rank) end
    if d.sub == "profspec" then return "Became " .. tostring(d.skill) end
    if d.sub == "dualspec" then return "Unlocked Dual Specialization" end
    if d.sub == "epicriding" then return "Learned epic riding" end
    return "Learned riding"
  end
  return t
end

function M.LegacyLevel()
  local lvl = ns.char and ns.char.legacyLevel or nil
  if C_MajorFactions and C_MajorFactions.GetCurrentRenownLevel then
    local ok, live = pcall(C_MajorFactions.GetCurrentRenownLevel, M.LEGACY_FACTION)
    live = ok and tonumber(live) or nil
    if live and live > 0 and (not lvl or live > lvl) then lvl = live end
  end
  return lvl
end

-- items: { type, data, opts, at } in arrival order. Returns etype, data, opts of the post.
function M.Combine(items)
  if #items == 0 then return nil end
  local win = items[1]
  for _, it in ipairs(items) do
    local a, b = M.Rank(it.type, it.data), M.Rank(win.type, win.data)
    -- same rank (e.g. two Need wins): the better item wins
    if a > b or (a == b and (tonumber(it.data.quality) or 0) > (tonumber(win.data.quality) or 0)) then win = it end
  end
  local data, opts = {}, {}
  for k, v in pairs(win.data) do data[k] = v end
  for k, v in pairs(win.opts) do opts[k] = v end
  local lines, levelUp = {}, 0
  for _, it in ipairs(items) do
    if it ~= win then
      opts.priority = opts.priority or it.opts.priority
      local d = it.data
      if it.type == "unlock" and d.sub == "legacy" and win.type == "legacy" then
        levelUp = levelUp + math.max(1, (tonumber(d.rank) or 0) - (tonumber(d.from) or ((tonumber(d.rank) or 1) - 1)))
      elseif not M.Implied(win, it) then
        local line = M.Line(it)
        local dup = false
        for _, l in ipairs(lines) do if l == line then dup = true end end
        if not dup and #lines < M.MAX_LINES then lines[#lines + 1] = line end
      end
    end
  end
  if win.type == "legacy" then
    data.llvl = M.LegacyLevel()
    if levelUp > 0 then data.lup = levelUp end
    ns.lastLegacyPostAt = GetTime()
    if M.Implied(win, { type = "reputation" }) then ns.lastRepChallengeAt = GetTime() end
  end
  if #lines > 0 then
    -- keep what the winning event already carries (the weekly post's satchel loot)
    data.more = (data.more and data.more ~= "" and (data.more .. M.SEP) or "") .. table.concat(lines, M.SEP)
  end
  if #items > 1 then
    ns.Debug(("merged %d events into one %s post"):format(#items, win.type))
  end
  return win.type, data, opts
end
