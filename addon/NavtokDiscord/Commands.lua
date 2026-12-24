-- Commands.lua: /navtok slash commands.
local _, ns = ...

local C = {}
ns.Commands = C

local CORNERS = {
  tl = "TOPLEFT", tr = "TOPRIGHT", bl = "BOTTOMLEFT", br = "BOTTOMRIGHT",
  topleft = "TOPLEFT", topright = "TOPRIGHT", bottomleft = "BOTTOMLEFT", bottomright = "BOTTOMRIGHT",
}

-- events that must never be dropped and their screenshot delay (also used for tests)
local TEST_OPTS = {
  level = { delay = 0.5, priority = true },
  dungeon = { delay = 0.5, priority = true },
  bg = { delay = 1, priority = true },
}

local function onoff(v) return v and "|cff00ff00on|r" or "|cffff0000off|r" end

function C.Status()
  local s = ns.settings
  ns.Print(("v%s - mode %s, corner %s, hide chat %s, debug %s"):format(
    ns.VERSION, s.mode, s.position, onoff(s.hideChat), onoff(s.debug)))
  local events = ns.char and #ns.char.events or 0
  local sc = ns.Screenshot
  ns.Print(("%d events logged for %s, queue %d, screenshots this session %d (failed %d, retried %d, dropped %d), "
    .. "probe %s"):format(events, ns.charKey or "?", sc.QueueLength(), sc.shots, sc.failed, sc.retried, sc.dropped,
    onoff(ns.Probe.enabled)))
  if ns.lastEvent then
    ns.Print(("last event: %s at %s"):format(ns.lastEvent.type, date and date("%H:%M:%S", ns.lastEvent.ts) or ns.lastEvent.ts))
  end
  for _, line in ipairs(ns.Options.Summary()) do ns.Print(line) end
  ns.Print("commands: settings | on|off <type> | set <name> <value> | test <type> | position <tl|tr|bl|br> | "
    .. "chat on|off | mode screenshot|band | done | debug | probe | errors | perf")
end

-- /navtok perf: what NAVTOK costs (the client's own add-on profiler) and which events reach it most
function C.Perf()
  local P = C_AddOnProfiler
  local M = Enum and Enum.AddOnProfilerMetric
  if P and P.GetAddOnMetric and M then
    local function m(metric) local ok, v = pcall(P.GetAddOnMetric, "NavtokDiscord", metric) return ok and tonumber(v) or 0 end
    ns.Print(("CPU per frame: recent %.2f ms, session %.2f ms, peak %.1f ms; frames over 1/5/10 ms: %d / %d / %d"):format(
      m(M.RecentAverageTime), m(M.SessionAverageTime), m(M.PeakTime), m(M.CountTimeOver1Ms), m(M.CountTimeOver5Ms),
      m(M.CountTimeOver10Ms)))
  else
    ns.Print("the client has no add-on profiler")
  end
  local list = {}
  for ev, n in pairs(ns.eventCount) do list[#list + 1] = { ev, n } end
  table.sort(list, function(a, b) return a[2] > b[2] end)
  local mins = math.max(1, (GetTime() - (ns.loginTime or 0)) / 60)
  for i = 1, math.min(6, #list) do
    ns.Print(("  %-32s %8d  (%.1f per second)"):format(list[i][1], list[i][2], list[i][2] / (mins * 60)))
  end
  local sc = ns.Screenshot
  ns.Print(("screenshots %d (failed %d, retried %d, dropped %d), frame scans %d%s"):format(sc.shots, sc.failed,
    sc.retried, sc.dropped, sc.scans, sc.lastScanMs and (", last " .. ("%.0f ms"):format(sc.lastScanMs)) or ""))
end

function C.Test(etype)
  local n = ns.notifiers[etype or ""]
  if not n then
    ns.Print("test types: " .. table.concat(ns.notifierOrder, ", "))
    return
  end
  local data = n.Test and n:Test()
  if data then
    local o = TEST_OPTS[etype] or {}
    ns.Emit(etype, data, { delay = o.delay, priority = o.priority, test = true })
  end
  ns.Print("test " .. etype .. " event queued")
end

local function boolArg(arg, current)
  if arg == "on" then return true elseif arg == "off" then return false end
  return not current
end

function C.Handle(msg)
  msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  local cmd, rest = msg:match("^(%S*)%s*(.-)$")
  local s = ns.settings
  if cmd == "" or cmd == "status" then
    C.Status()
  elseif cmd == "test" then
    C.Test(rest)
  elseif cmd == "position" or cmd == "pos" then
    local corner = CORNERS[rest]
    if not corner then ns.Print("usage: /navtok position tl|tr|bl|br") return end
    s.position = corner
    ns.Print("barcode corner: " .. corner)
  elseif cmd == "chat" then
    s.hideChat = boolArg(rest, s.hideChat)
    ns.Print("hide chat before screenshots: " .. onoff(s.hideChat))
  elseif cmd == "mode" then
    if rest ~= "screenshot" and rest ~= "band" then ns.Print("usage: /navtok mode screenshot|band") return end
    s.mode = rest
    ns.Print("mode: " .. rest .. (rest == "band" and " (set plan_b_band_capture=true in the companion config)" or ""))
  elseif cmd == "settings" or cmd == "options" or cmd == "config" then
    ns.Options.Open()
  elseif cmd == "on" or cmd == "off" then
    if rest == "death" then ns.Print("deaths are always posted") return end
    if not ns.Options.SetEnabled(rest, cmd == "on") then
      local names = {}
      for _, k in ipairs(ns.Options.KINDS) do names[#names + 1] = k[1] end
      ns.Print("usage: /navtok " .. cmd .. " <" .. table.concat(names, "|") .. ">")
      return
    end
    local what = rest == "profshare" and "sharing professions with the guild bot " or rest .. " posts "
    ns.Print(what .. (cmd == "on" and "|cff00ff00on|r" or "|cffff0000off|r"))
    if cmd == "on" and (rest == "audit" or rest == "audittrade") then
      ns.Print("audit posts need their own channel: right-click the NAVTOK tray icon > Loot audit channel")
    end
  elseif cmd == "set" then
    local name, value = rest:match("^(%S+)%s*(.-)$")
    ns.Print(ns.Options.Set(name, value))
  elseif cmd == "perf" then
    C.Perf()
  elseif cmd == "errors" then
    local buf = ns.db.errors or {}
    if rest == "clear" then ns.db.errors = {} ns.Print("error list cleared") return end
    if #buf == 0 then ns.Print("no errors recorded") return end
    for i = math.max(1, #buf - 9), #buf do ns.Print(buf[i]) end
    ns.Print(#buf .. " error(s) kept in NavtokDiscordDB.errors (/navtok errors clear)")
  elseif cmd == "done" then
    ns.notifiers.dungeon:Done()
  elseif cmd == "debug" then
    s.debug = boolArg(rest, s.debug)
    ns.Print("debug: " .. onoff(s.debug))
  elseif cmd == "probe" then
    if rest == "shot" then
      ns.Probe.ShotTest()
    elseif rest == "loot" or rest == "loot on" or rest == "loot off" then
      ns.db.probeLoot = (rest == "loot on") or (rest == "loot" and not ns.db.probeLoot)
      ns.Print("loot probe " .. (ns.db.probeLoot
        and "|cff00ff00on|r: every loot/roll message is printed raw, plus the item ID of everything rolled on"
        or "|cffff0000off|r"))
    elseif rest == "quest" or rest == "quest on" or rest == "quest off" then
      ns.db.probeQuest = (rest == "quest on") or (rest == "quest" and not ns.db.probeQuest)
      ns.Print("quest probe " .. (ns.db.probeQuest and "|cff00ff00on|r: every quest turn-in window prints its IDs"
        or "|cffff0000off|r"))
    elseif rest == "prof" or rest == "professions" then
      ns.Professions.Probe()
    elseif rest == "clear" then
      ns.db.probe = {}
      ns.Print("probe buffer cleared")
    else
      ns.Probe.SetEnabled(boolArg(rest, ns.Probe.enabled))
    end
  else
    ns.Print("unknown command '" .. cmd .. "'")
    C.Status()
  end
end

SLASH_NAVTOK1 = "/navtok"
-- Only ever add a KEY to Blizzard's SlashCmdList. Assigning the global itself (even to the same
-- table: "SlashCmdList = SlashCmdList or {}") taints the variable that Blizzard's chat code reads
-- on every command, so /run, /dump and macros with protected calls (/tm, ...) were blocked with
-- "NavtokDiscord has been blocked from an action only available to the Blizzard UI".
if SlashCmdList then
  SlashCmdList["NAVTOK"] = function(msg)
    if not ns.Safe("/navtok", C.Handle, msg) then ns.Print("that command failed - /navtok errors shows why") end
  end
end
