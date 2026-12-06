-- Screenshot.lua: queue + rate limit + the "barcode, wait a frame, Screenshot(), hide" sequence.
--
-- Sequence per event (plan A, mode "screenshot"):
--   frame N   : hide chat (alpha 0), draw barcode
--   frame N+1 : Screenshot()
--   frame N+1+holdFrames : hide barcode, restore chat
-- Plan B (mode "band"): no Screenshot(); barcode stays visible bandHoldSeconds so the companion
-- can read it from the live window.
local _, ns = ...

local S = {}
ns.Screenshot = S

S.MAX_QUEUE = 25
S.queue = {}
S.state = "idle"     -- idle | drawn | shot | band
S.lastShot = nil     -- GetTime() of the last capture
S.shots = 0
S.dropped = 0
S.failed = 0          -- SCREENSHOT_FAILED events
S.retried = 0         -- captures queued again after a failure or a stuck capture
S.MAX_RETRIES = 3
S.RETRY_DELAY = 3     -- seconds, times the attempt number

local chatSaved = {}
S.SCAN_EVERY = 600 -- seconds a frame scan is kept: walking every frame of a big UI is a visible hitch
S.scans = 0
S.lastScanMs = nil

local CHAT_EXTRA = {
  "GeneralDockManager", "ChatFrameMenuButton", "ChatFrameChannelButton",
  "ChatFrameToggleVoiceDeafenButton", "ChatFrameToggleVoiceMuteButton", "QuickJoinToastButton",
}

-- Chat addons (Chattynator, ElvUI, Glass, ...) draw their own windows. Besides the standard
-- ChatFrameN frames we hide every ScrollingMessageFrame and every frame whose name contains
-- "chat", plus names listed in settings.hideFrames. The frame scan is cached for a minute.
local scanned, scannedAt = {}, -1000

-- Forbidden frames (nameplates in instances, some secure Blizzard frames) raise an error on any
-- method call from addon code, except IsForbidden itself, and the client then shows "NavtokDiscord
-- has been blocked from an action only available to the Blizzard UI". Never touch them.
local function forbidden(f)
  if not f.IsForbidden then return false end
  local ok, res = pcall(f.IsForbidden, f)
  return not ok or res and true or false
end

-- EllesmereUI chat draws the text in its own message frames over a panel (EllesmereUI._chatCFD(chatFrame).bg);
-- its tab strip, panel border and sidebar are further unnamed frames anchored to that panel.
local function ellesmerePanels()
  local out = {}
  local E = _G.EllesmereUI
  local cfd = type(E) == "table" and E._chatCFD
  if type(cfd) ~= "function" then return out end
  for i = 1, NUM_CHAT_WINDOWS or 10 do
    local cf = _G["ChatFrame" .. i]
    if cf then
      local ok, d = pcall(cfd, cf)
      if ok and type(d) == "table" then
        for _, key in ipairs({ "bg", "sidebar" }) do
          local p = d[key]
          if type(p) == "table" and p.SetAlpha and p ~= UIParent and p ~= WorldFrame and not forbidden(p) then
            out[p] = true
          end
        end
      end
    end
  end
  return out
end

-- Everything of EllesmereUI's chat for the picture: the panel, its sidebar, their children (the message
-- frames), and the frames anchored to them (tab strip, panel border, tab area). Works from the panel
-- and the direct children of UIParent only, so it never depends on walking every frame of the UI.
local function ellesmereFrames()
  local panels = ellesmerePanels()
  if not next(panels) then return {} end
  local function skip(fr)
    return fr == UIParent or fr == WorldFrame or not fr.SetAlpha or forbidden(fr)
      or (fr.GetName and fr:GetName() == "NavtokDiscordBarcode")
  end
  for p in pairs(panels) do
    if p.GetChildren then
      for _, ch in ipairs({ select(2, pcall(p.GetChildren, p)) }) do
        if type(ch) == "table" and not skip(ch) then panels[ch] = true end
      end
    end
  end
  local anchored = {}
  if UIParent and UIParent.GetChildren then
    for _, fr in ipairs({ select(2, pcall(UIParent.GetChildren, UIParent)) }) do
      if type(fr) == "table" and not skip(fr) then
        local ok, _, rel = pcall(fr.GetPoint, fr, 1)
        if ok and type(rel) == "table" then anchored[fr] = rel end
      end
    end
  end
  for _ = 1, 4 do
    local grew = false
    for fr, rel in pairs(anchored) do
      if panels[rel] and not panels[fr] then panels[fr], grew = true, true end
    end
    if not grew then break end
  end
  local out = {}
  for fr in pairs(panels) do out[#out + 1] = fr end
  return out
end

local function scanChatLike()
  if not EnumerateFrames then return {} end
  if GetTime() - scannedAt < S.SCAN_EVERY or (InCombatLockdown and InCombatLockdown() and scannedAt > -1000) then
    return scanned
  end
  local t0 = debugprofilestop and debugprofilestop()
  scanned, scannedAt = {}, GetTime()
  local f = EnumerateFrames()
  local guard = 0
  while f and guard < 300000 do -- a big UI can have far more than 50000 frames; late ones matter most
    guard = guard + 1
    if not forbidden(f) then

      local ok, otype = pcall(f.GetObjectType, f)
      local okName, name = pcall(f.GetName, f) -- no closure per frame: tens of thousands of frames
      if not okName then name = nil end
      local chatName = type(name) == "string" and name:lower():find("chat", 1, true)
      if (ok and otype == "ScrollingMessageFrame") or chatName then
        if name ~= "NavtokDiscordBarcode" then scanned[#scanned + 1] = f end
      end
    end
    f = EnumerateFrames(f)
  end
  if t0 then S.lastScanMs = debugprofilestop() - t0 end
  S.scans = S.scans + 1
  return scanned
end

local function chatFrames()
  local list = {}
  for _, f in ipairs(scanChatLike()) do list[#list + 1] = f end
  for _, f in ipairs(ellesmereFrames()) do list[#list + 1] = f end
  for _, name in ipairs((ns.settings or ns.DEFAULTS).hideFrames or {}) do
    if _G[name] then list[#list + 1] = _G[name] end
  end
  local n = NUM_CHAT_WINDOWS or 10
  for i = 1, n do
    for _, suffix in ipairs({ "", "Tab", "EditBox", "ButtonFrame" }) do
      local f = _G["ChatFrame" .. i .. suffix]
      if f then list[#list + 1] = f end
    end
  end
  for _, name in ipairs(CHAT_EXTRA) do
    if _G[name] then list[#list + 1] = _G[name] end
  end
  return list
end

-- SetAlpha is not a restricted call, so this also works in combat (VERIFY.md item 9). Even so,
-- protected frames are left alone during combat (no taint, no "action blocked"), and the frame
-- scan is not refreshed in combat (it walks every frame of the UI).
local function inCombat() return InCombatLockdown and InCombatLockdown() end

function S.HideChat()
  local combat = inCombat()
  for _, f in ipairs(chatFrames()) do
    local protected = combat and f.IsProtected and f:IsProtected()
    if f.GetAlpha and f.SetAlpha and chatSaved[f] == nil and not protected and not forbidden(f) then
      local ok, a = pcall(f.GetAlpha, f)
      if ok and pcall(f.SetAlpha, f, 0) then chatSaved[f] = a end
    end
  end
end

function S.RestoreChat()
  for f, a in pairs(chatSaved) do
    pcall(f.SetAlpha, f, a)
  end
  chatSaved = {}
end

local function settings() return ns.settings or ns.DEFAULTS end

function S.Enqueue(ev, delay, priority, retries)
  if #S.queue >= S.MAX_QUEUE and not priority then
    -- queue full: drop the oldest non-priority entry; priority events are never dropped
    local dropped = false
    for i, item in ipairs(S.queue) do
      if not item.priority then
        table.remove(S.queue, i)
        dropped = true
        break
      end
    end
    if not dropped then
      S.dropped = S.dropped + 1
      ns.Debug("screenshot queue full, dropping " .. ev.type)
      return false
    end
    S.dropped = S.dropped + 1
  end
  S.queue[#S.queue + 1] = { ev = ev, notBefore = GetTime() + (delay or 0), priority = priority and true or false,
    retries = retries or 0 }
  if S.driver then S.driver:Show() end
  return true
end

function S.QueueLength() return #S.queue end

local current, frameCount, holdUntil

-- A picture that did not come out (SCREENSHOT_FAILED, an error from Screenshot(), or a capture that
-- got stuck, e.g. while the game window was not rendering) is tried again a few times; without
-- a picture the post only happens at the next /reload (as a "late" post).
local function retry(item, why)
  if not item or not item.ev then return end
  ns.Error("screenshot", why .. " (" .. tostring(item.ev.type) .. ", attempt " .. tostring((item.retries or 0) + 1) .. ")")
  if (item.retries or 0) >= S.MAX_RETRIES then return end
  S.retried = S.retried + 1
  S.Enqueue(item.ev, S.RETRY_DELAY * ((item.retries or 0) + 1), item.priority, (item.retries or 0) + 1)
end

function S.OnFailed()
  S.failed = S.failed + 1
  local item = S.last
  S.last = nil
  retry(item, "SCREENSHOT_FAILED")
end

S.STUCK_AFTER = 3   -- seconds: a capture that has not finished by then is ended (watchdog)
local stateSince = 0

local function finish()
  pcall(ns.Barcode.Hide)
  S.RestoreChat()
  S.state = "idle"
  current = nil
end
S.Finish = finish

local function startCapture(item)
  current = item
  local ev = item.ev
  -- hiding the chat is cosmetic: if it fails the picture is still taken (a post with chat
  -- visible beats a post that is lost)
  if settings().hideChat then
    local okHide, errHide = pcall(S.HideChat)
    if not okHide then ns.Error("hidechat", errHide) end
  end
  local ok, err = pcall(function()
    ns.Barcode.Show(ns.Barcode.GridForEvent(ev))
  end)
  if not ok then
    ns.Debug("barcode failed: " .. tostring(err))
    finish()
    return
  end
  S.lastShot = GetTime()
  stateSince = GetTime()
  frameCount = 0
  if settings().mode == "band" then
    S.state = "band"
    holdUntil = GetTime() + (tonumber(settings().bandHoldSeconds) or 0.6)
    ns.MarkShot(ev, time())
  else
    S.state = "drawn"
  end
end

local function pickReady(now)
  for i, item in ipairs(S.queue) do
    if now >= item.notBefore then
      table.remove(S.queue, i)
      return item
    end
  end
end

function S.OnUpdate()
  local now = GetTime()
  if S.state ~= "idle" and now - stateSince > S.STUCK_AFTER then
    -- never leave the barcode on screen or the chat hidden, whatever went wrong
    ns.Error("screenshot", "capture stuck in state " .. S.state .. ", reset")
    local lost = (S.state == "drawn") and current or nil -- the picture was never taken
    finish()
    if lost then retry(lost, "capture stuck before Screenshot()") end
  end
  if S.state == "drawn" then
    -- one frame later the barcode has been rendered: take the screenshot
    S.last = current -- set first: SCREENSHOT_FAILED can fire synchronously inside Screenshot()
    local ok, err = pcall(Screenshot)
    if not ok then
      ns.Debug("Screenshot() failed: " .. tostring(err))
      S.OnFailed()
    end
    S.shots = S.shots + 1
    -- a picture that was not taken must not stamp the event (the late matcher would attach whatever
    -- screenshot lies within 3 s of that time)
    if ok and current then ns.MarkShot(current.ev, time()) end
    S.state = "shot"
    frameCount = 0
    return
  elseif S.state == "shot" then
    frameCount = frameCount + 1
    if frameCount >= (tonumber(settings().holdFrames) or 1) then finish() end
    return
  elseif S.state == "band" then
    if now >= holdUntil then finish() end
    return
  end
  if #S.queue == 0 then
    if S.state == "idle" and S.driver then S.driver:Hide() end -- no per-frame work while idle
    return
  end
  local minInterval = tonumber(settings().minInterval) or 2
  if S.lastShot and now - S.lastShot < minInterval then return end
  local item = pickReady(now)
  if item then startCapture(item) end
end

-- The driver frame is shown only while there is something to do (queue or capture in progress):
-- a hidden frame's OnUpdate does not run, so NAVTOK costs nothing per frame while idle.
local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function()
  local ok, err = pcall(S.OnUpdate)
  if not ok then
    ns.Error("screenshot", err)
    finish()
  end
end)
driver:Hide()
S.driver = driver

-- The client tells whether the file was written. SCREENSHOT_FAILED retries the picture.
ns.On("SCREENSHOT_FAILED", function() S.OnFailed() end)
ns.On("SCREENSHOT_SUCCEEDED", function() S.last = nil end)

-- The first frame scan walks every frame of the UI: do it once, a few seconds after the loading screen and
-- out of combat, not inside the first capture (a boss kill).
ns.On("PLAYER_ENTERING_WORLD", function()
  ns.After(8, function()
    if not (InCombatLockdown and InCombatLockdown()) then pcall(chatFrames) end
  end)
end)
