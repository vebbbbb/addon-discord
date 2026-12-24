-- Professions.lua: what this character can craft, for the guild Discord bot (/recipe, /professions).
-- Kept in the character's SavedVariables as one JSON string (char.profJson) that NAVTOK.exe reads
-- after /reload or logout and uploads to the bot when it changed. Nothing here posts anything.
--
-- Sources (Forever = modern client):
--   * skill levels: the skill list (ns.API.SkillLine), any time
--   * specialization: Notifiers/Unlock.lua (char.profspecs, Data/ProfSpecs.lua)
--   * recipes: the game only lists them while that profession window is open
--     (C_TradeSkillUI.IsTradeSkillReady + GetAllRecipeIDs / GetFilteredRecipeIDs + GetRecipeInfo
--     .learned). Opening each profession once is enough; NEW_RECIPE_LEARNED adds later ones.
--     Linked, guild and NPC crafting views are someone else's recipes and are skipped.
-- Settings: "Share my professions" (settings.enabled.profshare, for all characters of the account) is
-- OPT-IN. Until the player switches it on there is no profJson, so NAVTOK.exe uploads nothing, not even
-- a name. Switching it off again stores {"share":false} for every character that was shared, which
-- makes the bot forget them.
local _, ns = ...

local P = {}
ns.Professions = P

P.VERSION = 1
P.SCAN_DELAY = 0.5      -- seconds: TRADE_SKILL_LIST_UPDATE fires in bursts; scan once after them
P.MAX_RECIPES = 1500    -- per profession (Forever has a few hundred)

P.NAMES = {
  "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Herbalism", "Leatherworking", "Mining",
  "Skinning", "Tailoring", "Jewelcrafting", "Inscription", "Cooking", "First Aid", "Fishing",
}
local IS_PROF = {}
for _, n in ipairs(P.NAMES) do IS_PROF[n] = true end

local function TS() return C_TradeSkillUI end

local function data()
  ns.char.prof = ns.char.prof or {}
  return ns.char.prof
end

local function entry(name)
  local d = data()
  d[name] = d[name] or { recipes = {} }
  d[name].recipes = d[name].recipes or {}
  return d[name]
end

-- skill levels from the skill list (also shows professions whose window was never opened)
function P.ScanSkills()
  local seen = {}
  for i = 1, ns.API.NumSkillLines() do
    local name, isHeader, rank = ns.API.SkillLine(i)
    if name and not isHeader and IS_PROF[name] and rank then
      entry(name).rank = rank
      seen[name] = true
    end
  end
  -- a profession that was unlearned disappears from the skill list
  if next(seen) then
    for name in pairs(data()) do
      if not seen[name] then data()[name] = nil end
    end
  end
end

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a = pcall(fn, ...)
  if ok then return a end
end

-- Is the open window this character's own profession?
function P.OwnWindow()
  local ts = TS()
  if not ts or not call(ts.IsTradeSkillReady) then return false end
  for _, f in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting", "IsTradeSkillGuildMember" }) do
    if call(ts[f]) then return false end
  end
  return true
end

function P.WindowProfession()
  local ts = TS()
  local info = call(ts.GetBaseProfessionInfo) or call(ts.GetChildProfessionInfo)
  local name = info and (info.parentProfessionName or info.professionName)
  if name and IS_PROF[name] then return name, info end
  -- child lines are named like "Classic Alchemy"; match on the profession name inside
  if name then
    for _, n in ipairs(P.NAMES) do
      if name:find(n, 1, true) then return n, info end
    end
  end
end

local function itemOf(recipeID)
  local out = call(TS().GetRecipeOutputItemData, recipeID)
  if type(out) ~= "table" then return nil, nil end
  local link = out.hyperlink
  local name = type(link) == "string" and link:match("%[(.-)%]") or nil
  return name, tonumber(out.itemID)
end

-- one learned recipe -> stored record (nil for dummies, recrafts, gathering, salvage)
function P.Recipe(recipeID)
  local info = call(TS().GetRecipeInfo, recipeID)
  if type(info) ~= "table" or not info.learned then return nil end
  if info.isDummyRecipe or info.isRecraft or info.isGatheringRecipe or info.isSalvageRecipe then return nil end
  local item, itemID = itemOf(recipeID)
  return { n = info.name, i = item, d = itemID }
end

function P.ScanWindow()
  if not P.OwnWindow() then return false end
  local prof, info = P.WindowProfession()
  if not prof then return false end
  local ts = TS()
  local ids = call(ts.GetAllRecipeIDs) or call(ts.GetFilteredRecipeIDs) or {}
  local e = entry(prof)
  -- Recipes are added, never removed: the window's list may be filtered (search box) or still
  -- loading, and a learned recipe stays learned (dropping the whole profession is handled by
  -- ScanSkills).
  local count = 0
  for _ in pairs(e.recipes) do count = count + 1 end
  for _, id in ipairs(ids) do
    if count >= P.MAX_RECIPES then break end
    local r = P.Recipe(id)
    if r then
      if not e.recipes[id] then count = count + 1 end
      e.recipes[id] = r
    end
  end
  if info and tonumber(info.skillLevel) and info.skillLevel > 0 then
    e.rank, e.max = info.skillLevel, tonumber(info.maxSkillLevel)
  end
  e.at = time()
  P.Save()
  return true
end

function P.OnLearned(recipeID)
  recipeID = tonumber(recipeID)
  if not recipeID or not TS() then return end
  local pinfo = call(TS().GetProfessionInfoByRecipeID, recipeID)
  local prof = pinfo and (pinfo.parentProfessionName or pinfo.professionName)
  if not prof then return end
  for _, n in ipairs(P.NAMES) do
    if prof:find(n, 1, true) then prof = n break end
  end
  if not IS_PROF[prof] then return end
  local r = P.Recipe(recipeID)
  if not r then
    local name = C_Spell and call(C_Spell.GetSpellName, recipeID)
    if not name then return end
    r = { n = name }
  end
  entry(prof).recipes[recipeID] = r
  entry(prof).at = time()
  P.Save()
end

-- the specialization learned for a profession (Data/ProfSpecs.lua titles known by Unlock.lua)
local function specOf(prof)
  for _, s in ipairs(ns.Data.ProfSpecs or {}) do
    if s.profession == prof and ns.char.profspecs and ns.char.profspecs[s.title] then return s.title end
  end
end

-- The JSON the companion uploads. Deterministic (sorted), so an unchanged character is not
-- uploaded again.
function P.Snapshot()
  local list = {}
  local names = {}
  for name in pairs(data()) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local e = data()[name]
    local ids = {}
    for id in pairs(e.recipes or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    local recipes = {}
    for _, id in ipairs(ids) do
      local r = e.recipes[id]
      recipes[#recipes + 1] = { id = id, n = r.n, i = r.i, d = r.d }
    end
    list[#list + 1] = { name = name, rank = e.rank, max = e.max, spec = specOf(name), at = e.at,
      recipes = recipes }
  end
  return { v = P.VERSION, share = true, profs = list }
end

function P.Save()
  if not ns.char then return end
  if ns.IsEnabled("profshare") then
    ns.char.profJson = ns.Json.Encode(P.Snapshot())
    return
  end
  -- off: characters that were shared are withdrawn (also the ones not logged in now), others stay unknown
  for _, c in pairs(ns.db.chars) do
    if c.profJson then c.profJson = ns.Json.Encode({ v = P.VERSION, share = false }) end
  end
end

local pendingScan = false
local function scanSoon()
  if pendingScan then return end
  pendingScan = true
  ns.After(P.SCAN_DELAY, function()
    pendingScan = false
    P.ScanWindow()
  end)
end

function P.Init()
  if not ns.char then return end
  P.ScanSkills()
  P.Save()
  ns.On("SKILL_LINES_CHANGED", function() P.ScanSkills() P.Save() end)
  for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED" }) do
    ns.On(e, scanSoon)
  end
  ns.On("NEW_RECIPE_LEARNED", function(_, recipeID) P.OnLearned(recipeID) end)
  ns.On("PLAYER_LOGOUT", function() P.Save() end)
end

ns.On("PLAYER_LOGIN", function() P.Init() end) -- after Core's login handler (Unlock has seeded specs)

-- `/navtok probe prof`: what this client's profession API returns (for VERIFY.md item 13)
function P.Probe()
  local log = ns.Probe and ns.Probe.Log or ns.Print
  local ts = TS()
  log("C_TradeSkillUI -> " .. type(ts))
  if not ts then return end
  for _, f in ipairs({ "IsTradeSkillReady", "GetAllRecipeIDs", "GetFilteredRecipeIDs", "GetProfessionSpells",
    "GetBaseProfessionInfo", "GetRecipeInfo", "GetRecipeOutputItemData", "IsTradeSkillLinked" }) do
    log(("  %s -> %s"):format(f, type(ts[f])))
  end
  log("  window ready=" .. tostring(call(ts.IsTradeSkillReady)) .. " own=" .. tostring(P.OwnWindow()) ..
    " profession=" .. tostring(P.WindowProfession()))
  local all, filtered = call(ts.GetAllRecipeIDs), call(ts.GetFilteredRecipeIDs)
  log(("  recipe ids: all=%s filtered=%s"):format(all and #all or "n/a", filtered and #filtered or "n/a"))
  for name, e in pairs(data()) do
    local n = 0
    for _ in pairs(e.recipes or {}) do n = n + 1 end
    log(("  stored %s: rank %s, %d recipes, spec %s"):format(name, tostring(e.rank), n, tostring((specOf(name)))))
  end
  log("  shared with the bot: " .. tostring(ns.IsEnabled("profshare")))
end
