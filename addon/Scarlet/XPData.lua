local _, ns = ...
local C_Timer = ns.Timer

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local format, type, pairs, ipairs, sort, wipe = string.format, type, pairs, ipairs, table.sort, wipe
local GetTime, time = GetTime, time
local Plain = ns.Plain

local XPData = {}
ns.XPData = XPData

local NEED = ns.LevelNeed
local KEEP_SECONDS = 3600
local MAX_GAINS = 6000
local MINUTES = 60
local MIN_SECONDS = 30
local DAY_WINDOW = 14
local MAX_DAYS = 3650
local FALLBACK_CAP = 60
local HISTORY = 6
local CLOCK_SKEW = 60
local QUEST_SCAN_DELAY = 1
local RECENT_GAINS = 10

local WINDOWS = {
    { key = "m5", label = "Last 5 min", secs = 300 },
    { key = "m15", label = "Last 15 min", secs = 900 },
    { key = "m60", label = "Last hour", secs = 3600 },
}
local PACES = { quarter = "m15", hour = "m60", session = "session" }
local PACE_LABEL = { m15 = "last 15 min", m60 = "last hour", session = "this session", level = "this level",
    all = "all levels" }
local SOURCES = { { "xk", "Kills" }, { "xq", "Quests" }, { "xd", "Dungeons" }, { "xe", "Exploring" }, { "xo", "Other" } }

local PREFIX = {}
do
    local sum = 0
    for n = 1, #NEED do
        sum = sum + NEED[n]
        PREFIX[n] = sum
    end
end

local lastXP, lastMax, lastLevel
local playedLevel, playedAt
local ready = false
local listeners = {}
local closed = { sig = "", levels = {}, sessions = {} }
local scratch, openScratch, shareScratch = {}, {}, {}

local function N(v)
    if type(v) == "number" and v == v and v > -1e15 and v < 1e15 then return v end
    return 0
end

local function Reading(v)
    if Plain(v) and type(v) == "number" and v == v then return v end
end

local function RecentGains(gains, origin, xp)
    local newestFirst, room = {}, xp
    for i = #gains, 1, -1 do
        local g = gains[i]
        if #newestFirst >= RECENT_GAINS or room <= 0 or g.t < origin then break end
        local part = min(g.x, room)
        newestFirst[#newestFirst + 1] = part
        room = room - part
    end
    local recent = {}
    for i = #newestFirst, 1, -1 do recent[#recent + 1] = newestFirst[i] end
    return recent
end

local function XPOf(row)
    return N(row.xk) + N(row.xd) + N(row.xq) + N(row.xe) + N(row.xo)
end

local function PerHour(amount, secs)
    if secs and secs >= MIN_SECONDS then return amount / secs * 3600 end
end

local function Notify()
    for i = 1, #listeners do listeners[i]() end
end

local function Store()
    local ch = ns.char
    if not ch then return end
    local x = ch.xpbar
    if type(x) ~= "table" then
        x = {}
        ch.xpbar = x
    end
    if type(x.gains) ~= "table" then x.gains = {} end
    return x
end

local function CleanGains(x, now)
    local out, cut = {}, now - KEEP_SECONDS
    for _, g in ipairs(x.gains) do
        if type(g) == "table" and type(g.t) == "number" and type(g.x) == "number" and g.x > 0
            and g.t >= cut and g.t <= now + CLOCK_SKEW then
            out[#out + 1] = g
        end
    end
    sort(out, function(a, b) return a.t < b.t end)
    x.gains = out
end

local function Trim(gains, now)
    local cut, drop, count = now - KEEP_SECONDS, 0, #gains
    while drop < count and gains[drop + 1].t < cut do drop = drop + 1 end
    drop = max(drop, count - MAX_GAINS)
    if drop <= 0 then return end
    for i = 1, count - drop do gains[i] = gains[i + drop] end
    for i = count - drop + 1, count do gains[i] = nil end
end

local function Extras(x)
    local t, origin = ns.Ov.OpenKeys()
    local key = origin or t
    local s = x.sess
    if type(s) ~= "table" or (key and s.key ~= nil and s.key ~= key) then
        s = { key = key, biggest = 0, n = 0 }
        x.sess = s
    elseif key and s.key == nil then
        s.key = key
    end
    s.biggest, s.n = N(s.biggest), N(s.n)
    return s, key
end

local H = {}

local function ReadBaseline()
    local cur, cap = Reading(UnitXP("player")), Reading(UnitXPMax("player"))
    if cur and cap and cap > 0 then
        lastXP, lastMax, lastLevel = cur, cap, Reading(UnitLevel("player"))
    else
        lastXP, lastMax, lastLevel = nil, nil, nil
    end
end

local function Gain(cur, cap, level)
    if level and lastLevel and level > lastLevel then
        local gain = (lastMax - lastXP) + cur
        for n = lastLevel + 1, level - 1 do gain = gain + (NEED[n] or 0) end
        return gain, level
    end
    if cur < lastXP or cap ~= lastMax then return (lastMax - lastXP) + cur, lastLevel and lastLevel + 1 end
    return cur - lastXP, lastLevel or level
end

local gainSeq = 0

local function Record(gain)
    local x = Store()
    if not x then return end
    gainSeq = gainSeq + 1
    local gains = x.gains
    local last = gains[#gains]
    local now = max(time(), last and last.t or 0)
    gains[#gains + 1] = { t = now, x = gain }
    Trim(gains, now)
    if not ready then return end
    local s = Extras(x)
    s.n = s.n + 1
    if gain > s.biggest then s.biggest = gain end
end

function H.PLAYER_XP_UPDATE()
    local cur, cap = Reading(UnitXP("player")), Reading(UnitXPMax("player"))
    if not (cur and cap) then return end
    if cap <= 0 then
        lastXP, lastMax, lastLevel = nil, nil, nil
        return
    end
    local level = Reading(UnitLevel("player"))
    if lastXP then
        local gain, after = Gain(cur, cap, level)
        if gain > 0 then Record(gain) end
        level = after
    end
    lastXP, lastMax, lastLevel = cur, cap, level
    Notify()
end

local readyQuests = { count = 0, xp = 0 }
local questScanDue = false
local readySent = false

local function ScanReadyQuests()
    local log = C_QuestLog
    local count, xp = 0, 0
    for i = 1, Reading(log.GetNumQuestLogEntries()) or 0 do
        local info = log.GetInfo(i)
        local questID = type(info) == "table" and not info.isHeader and not info.isHidden and Reading(info.questID)
        if questID and log.IsComplete(questID) == true then
            local reward = Reading(GetQuestLogRewardXP(questID)) or 0
            if reward > 0 then count, xp = count + 1, xp + reward end
        end
    end
    return count, xp
end

local function ReadReadyQuests()
    local ok, count, xp = pcall(ScanReadyQuests)
    if not ok then count, xp = 0, 0 end
    local changed = count ~= readyQuests.count or xp ~= readyQuests.xp
    if (changed or not readySent) and not ns.opt.paused then
        readySent = true
        readyQuests.count, readyQuests.xp = count, xp
        ns.Emit("QT", count, xp)
    end
    if changed then Notify() end
end

function H.QUEST_LOG_UPDATE()
    if questScanDue then return end
    questScanDue = true
    C_Timer.After(QUEST_SCAN_DELAY, function()
        questScanDue = false
        if ns.Cap.Levelling() then ReadReadyQuests() end
    end)
end

function H.PLAYER_LEVEL_UP()
    playedLevel, playedAt = nil, nil
    closed.sig = ""
    H.QUEST_LOG_UPDATE()
    Notify()
end

function H.TIME_PLAYED_MSG(_, thisLevel)
    thisLevel = Reading(thisLevel)
    if thisLevel then playedLevel, playedAt = thisLevel, GetTime() end
end

function H.PLAYER_ENTERING_WORLD()
    if ready then return end
    local x = Store()
    if x then CleanGains(x, time()) end
    if ns.Cap.Levelling() then ReadBaseline() end
    C_Timer.After(0, function()
        ready = true
        H.QUEST_LOG_UPDATE()
        Notify()
    end)
end

local frame = CreateFrame("Frame")
ns.Listen(frame, H, "XPData", { PLAYER_XP_UPDATE = true, QUEST_LOG_UPDATE = true })
ns.Cap.Watch(frame, { "PLAYER_XP_UPDATE", "QUEST_LOG_UPDATE" })

ns.Cap.OnChange(function(levelling)
    if levelling then
        ReadBaseline()
        H.QUEST_LOG_UPDATE()
    else
        lastXP, lastMax, lastLevel = nil, nil, nil
        readyQuests.count, readyQuests.xp = 0, 0
        readySent = false
    end
    Notify()
end)

local TICK_CHOICES = { [0] = true, [4] = true, [10] = true }
local CAMP_CHOICES = { gone = true, near = true, tent = true }
local lastOptions = ""

local function Flag(v)
    return v and 1 or 0
end

--- Writes the XO line when one of the leveling options differs from the last line written this session.
function XPData.OptionsChanged()
    if ns.Reminders then ns.Reminders.Apply() end
    local db, opt, bar = ns.db, ns.opt, ns.XPBar
    if not (db and opt and bar) or opt.paused then return end
    local o = bar.Opt()
    local food, camp, when = Flag(opt.remindFood == true), Flag(opt.remindCamp == true),
        CAMP_CHOICES[opt.campWhen] and opt.campWhen or "gone"
    local sig = table.concat({ Flag(o.enabled), o.pace, o.ticks, Flag(opt.summary ~= false), Flag(opt.danger ~= false),
        Flag(opt.tooltips ~= false), N(db.optionsMade), food, camp, when }, "\t")
    if sig == lastOptions then return end
    lastOptions = sig
    ns.Emit("XO", Flag(o.enabled), o.pace, o.ticks, Flag(opt.summary ~= false), Flag(opt.danger ~= false),
        Flag(opt.tooltips ~= false), N(db.optionsMade), food, camp, when)
end

--- Copies the fields present in ScarletData's Options.lua into the options once per made stamp, then writes XO.
function XPData.ApplyOptions()
    local file, db, opt, bar = _G.ScarletOptions, ns.db, ns.opt, ns.XPBar
    if type(file) == "table" and file.v == 1 and db and opt and bar and type(file.made) == "number"
        and file.made > N(db.optionsMade) then
        local from = type(file.xpbar) == "table" and file.xpbar or {}
        local o = bar.Opt()
        if type(from.enabled) == "boolean" then o.enabled = from.enabled end
        if PACES[from.pace] then o.pace = from.pace end
        if TICK_CHOICES[from.ticks] then o.ticks = from.ticks end
        bar.Opt()
        if type(file.summary) == "boolean" then opt.summary = file.summary end
        if type(file.danger) == "boolean" then opt.danger = file.danger end
        if type(file.tooltips) == "boolean" then opt.tooltips = file.tooltips end
        if type(file.remindFood) == "boolean" then opt.remindFood = file.remindFood end
        if type(file.remindCamp) == "boolean" then opt.remindCamp = file.remindCamp end
        if CAMP_CHOICES[file.campWhen] then opt.campWhen = file.campWhen end
        db.optionsMade = file.made
    end
    XPData.OptionsChanged()
end

--- Runs fn after every XP gain, level up and change between levelling and not.
function XPData.OnChange(fn)
    listeners[#listeners + 1] = fn
end

local function Entry(key, label, xph, xpMax, toGo)
    local e = { key = key, label = label, xph = xph }
    if xph then
        e.pct = xph / xpMax * 100
        if xph > 0 then e.secs = toGo / xph * 3600 end
    end
    return e
end

local function Targets(level, xp, xpMax, capLevel, pace)
    local list = { level + 1 }
    local major = (floor(level / 10) + 1) * 10
    if major ~= level + 1 and major < capLevel then list[#list + 1] = major end
    if level + 1 ~= capLevel then list[#list + 1] = capLevel end
    local out = {}
    for i, target in ipairs(list) do
        local need = max(0, xpMax - xp)
        for n = level + 1, target - 1 do need = need + (NEED[n] or 0) end
        out[i] = { level = target, xp = need, secs = pace and pace > 0 and need / pace * 3600 or nil }
    end
    return out
end

local function CapShare(level, xp, capLevel)
    local total = PREFIX[min(capLevel - 1, #NEED)] or 0
    local done = (PREFIX[min(level - 1, #NEED)] or 0) + xp
    return done, total, total > 0 and min(1, done / total) or 0
end

local function CapLevel()
    return min(ns.Cap.level or FALLBACK_CAP, #NEED + 1)
end

local prefix = { n = -1 }

local function Prefix(gains)
    local n = #gains
    local first, last = gains[1], gains[n]
    if prefix.n == n and prefix.first == first and prefix.last == last then return prefix end
    local sum = 0
    for i = 1, n do
        sum = sum + gains[i].x
        prefix[i] = sum
    end
    for i = n + 1, max(prefix.n, 0) do prefix[i] = nil end
    prefix.n, prefix.first, prefix.last = n, first, last
    return prefix
end

local function FirstIndex(gains, cut, after)
    local lo, hi = 1, #gains + 1
    while lo < hi do
        local mid = floor((lo + hi) / 2)
        local t = gains[mid].t
        if t < cut or (after and t == cut) then lo = mid + 1 else hi = mid end
    end
    return lo
end

local function Windows(gains, now, origin, minutes)
    local sums = { m5 = 0, m15 = 0, m60 = 0 }
    local sum = Prefix(gains)
    local n = #gains
    local from = FirstIndex(gains, origin)
    for k = 1, #WINDOWS do
        local w = WINDOWS[k]
        local start = max(from, FirstIndex(gains, now - w.secs, true))
        if start <= n then sums[w.key] = sum[n] - (sum[start - 1] or 0) end
    end
    if not minutes then return sums end
    for i = 1, MINUTES do minutes[i] = 0 end
    for i = max(from, FirstIndex(gains, now - KEEP_SECONDS, true)), n do
        local g = gains[i]
        local age = now - g.t
        if age < 0 then age = 0 end
        local at = MINUTES - floor(age / 60)
        minutes[at] = minutes[at] + g.x
    end
    local peak, peakAt = 0, nil
    for i = 1, MINUTES do
        if minutes[i] > peak then peak, peakAt = minutes[i], now - (MINUTES - i) * 60 - 30 end
    end
    return sums, minutes, peak, peakAt
end

local function LevelSlot(levels, n)
    local s = levels[n]
    if not s then
        s = { p = 0, x = 0, kx = 0, k = 0, qx = 0, q = 0 }
        levels[n] = s
    end
    return s
end

local function AddShare(slot, s)
    if type(s) ~= "table" then return end
    slot.p = slot.p + N(s.p)
    slot.x = slot.x + XPOf(s)
    slot.kx = slot.kx + N(s.xk) + N(s.xd)
    slot.k = slot.k + N(s.k)
    slot.qx = slot.qx + N(s.xq)
    slot.q = slot.q + N(s.q)
end

local function Closed(sess, level)
    local last = sess[#sess]
    local sig = level .. ":" .. #sess .. ":" .. (type(last) == "table" and N(last.t) .. ":" .. N(last.p) or "")
    if closed.sig == sig then return closed end
    closed.sig = sig
    wipe(closed.levels)
    wipe(closed.sessions)
    for i = 1, #sess do
        local row = sess[i]
        if type(row) == "table" and type(row.lv) == "table" then
            for n, s in pairs(row.lv) do
                if type(n) == "number" then AddShare(LevelSlot(closed.levels, n), s) end
            end
        end
    end
    local rows = ns.Ov.Sessions(scratch)
    for i = 1, min(#rows, HISTORY - 1) do
        local r = rows[i]
        local xp, secs = XPOf(r), N(r.p)
        closed.sessions[i] = { start = N(r.t), secs = secs, xp = xp, xph = PerHour(xp, secs) }
    end
    return closed
end

local function LevelShare(level, live)
    local out = shareScratch
    local slot = closed.levels[level]
    if slot then
        out.p, out.x, out.kx, out.k, out.qx, out.q = slot.p, slot.x, slot.kx, slot.k, slot.qx, slot.q
    else
        out.p, out.x, out.kx, out.k, out.qx, out.q = 0, 0, 0, 0, 0, 0
    end
    AddShare(out, live and type(live.lv) == "table" and live.lv[level])
    return out
end

local function DayRate(sess, live, now)
    local cut = now - DAY_WINDOW * 86400
    local secs, oldest = 0, now
    if live then
        oldest = N(live.t)
        if oldest >= cut then secs = N(live.p) end
    end
    for i = 1, #sess do
        local r = sess[i]
        if type(r) == "table" then
            local t = N(r.t)
            if t >= cut then secs = secs + N(r.p) end
            if t > 0 and t < oldest then oldest = t end
        end
    end
    return secs / min(DAY_WINDOW, max(1, (now - oldest) / 86400))
end

local function LevelHistory(m, level, ov, live, levelRate)
    local ding = type(ov.ding) == "table" and ov.ding or {}
    local out = {}
    for n = level, max(1, level - HISTORY + 1), -1 do
        local share = LevelShare(n, live)
        local secs, xph = share.p, PerHour(share.x, share.p)
        local exact = n == level and m.levelExact
        if n == level and m.levelSecs then secs, xph = m.levelSecs, levelRate end
        if secs > 0 or n == level then
            local d = ding[n]
            local whole = ns.LevelFacts(ns.charKey, n)
            out[#out + 1] = { level = n, secs = secs, xph = xph, at = type(d) == "table" and N(d.t) > 0 and d.t or nil,
                partial = not (whole or exact), current = n == level }
        end
    end
    return out
end

local function AllLevels(live)
    local p, x, lo = 0, 0, nil
    local function Take(n, secs, xp)
        if type(n) == "number" and secs > 0 then
            p, x = p + secs, x + xp
            if not lo or n < lo then lo = n end
        end
    end
    for n, s in pairs(closed.levels) do Take(n, s.p, s.x) end
    if live and type(live.lv) == "table" then
        for n, s in pairs(live.lv) do
            if type(s) == "table" then Take(n, N(s.p), XPOf(s)) end
        end
    end
    return PerHour(x, p), lo
end

local function SessionHistory(m, row, origin)
    local start = N(row.t) > 0 and row.t or origin or m.now
    local out = { { start = start, secs = m.sessionSecs, xp = m.sessionXP, xph = PerHour(m.sessionXP, m.sessionSecs),
        current = true } }
    for i = 1, #closed.sessions do out[#out + 1] = closed.sessions[i] end
    return out
end

local function PickPace(byKey, paceKey)
    local want = PACES[paceKey] or PACES.hour
    for _, key in ipairs({ want, "session", "level" }) do
        local e = byKey[key]
        if e and e.xph and e.xph > 0 then return e end
    end
end

--- The numbers the XP bar and its panel draw, as one table that is rebuilt on every call: nil when the character
--- is not levelling or the client gives no XP. paceKey is "quarter", "hour" or "session" (the rate that the
--- times use). Rates divide by the shorter of the window and the time since the session began, and are left out
--- for the first 30 seconds. Without full, only what the bar itself draws is filled: the panel's history, sources,
--- rates list and per-minute chart are left out.
function XPData.Model(paceKey, full)
    if not ready or not ns.char or not ns.Cap.Levelling() then return nil end
    local level, xp, xpMax = Reading(UnitLevel("player")), Reading(UnitXP("player")), Reading(UnitXPMax("player"))
    if not (level and xp and xpMax and xpMax > 0) then return nil end
    local Ov = ns.Ov
    local now = time()
    local m = { now = now, level = level, xp = xp, xpMax = xpMax, toGo = max(0, xpMax - xp),
        percent = xp / xpMax * 100 }

    local rested = Reading(GetXPExhaustion()) or 0
    m.rested, m.restedPct = rested, floor(rested / xpMax * 100 + 0.5)
    m.questsReady, m.questXP = readyQuests.count, readyQuests.xp

    local x = Store()
    local extras, origin = { biggest = 0, n = 0 }, nil
    if x then extras, origin = Extras(x) end
    local live = Ov.Live()
    local ov = type(ns.char.ov) == "table" and ns.char.ov or {}
    local sess = type(ov.sess) == "table" and ov.sess or {}
    Closed(sess, level)

    local sessionSecs, sessionXP = Ov.WholeSeconds(), N(ns.sess.xp)
    m.sessionSecs, m.sessionXP = sessionSecs, sessionXP

    local gains = x and x.gains or {}
    local sums, minutes, peak, peakAt = Windows(gains, now, origin or now, full and {} or nil)
    local elapsed = origin and max(0, now - origin) or 0

    local share = LevelShare(level, live)
    local levelSecs, levelXP
    if playedLevel then
        levelSecs, levelXP = playedLevel + (GetTime() - playedAt), xp
    elseif share.p > 0 then
        levelSecs, levelXP = share.p, share.x
    end
    m.levelSecs, m.levelExact = levelSecs, playedLevel ~= nil
    local kills, killXP, quests, questXP = share.k, share.kx, share.q, share.qx

    local rates, byKey = {}, {}
    local function Add(key, label, xph)
        local e = Entry(key, label, xph, xpMax, m.toGo)
        rates[#rates + 1] = e
        byKey[key] = e
    end
    for _, w in ipairs(WINDOWS) do Add(w.key, w.label, PerHour(sums[w.key], min(w.secs, elapsed))) end
    Add("session", "This session", PerHour(sessionXP, sessionSecs))
    Add("level", "This level", levelSecs and PerHour(levelXP, levelSecs))

    local pace = PickPace(byKey, paceKey)
    m.pace = pace and pace.xph
    m.paceKey = pace and pace.key
    m.paceLabel = pace and PACE_LABEL[pace.key]
    m.levelsPerHour = pace and pace.xph / xpMax
    m.barPerHour = pace and pace.pct

    local capLevel = CapLevel()
    m.capLevel = capLevel
    m.capDone, m.capTotal, m.capFraction = CapShare(level, xp, capLevel)
    m.targets = level < capLevel and Targets(level, xp, xpMax, capLevel, m.pace) or {}

    local last = gains[#gains]
    m.lastGain = last and origin and last.t >= origin and last.x or nil
    m.recent = origin and RecentGains(gains, origin, xp) or {}
    m.gainSeq = gainSeq
    if not full then return m end

    local allRate, firstLevel = AllLevels(live)
    local allLabel = firstLevel and firstLevel < level and format("Levels %d to %d", firstLevel, level) or "All levels"
    Add("all", allLabel, allRate)
    m.rates = rates

    local capTarget = m.targets[#m.targets]
    if capTarget and capTarget.level == capLevel and capTarget.secs then
        local perDay = DayRate(sess, live, now)
        if perDay > 0 and capTarget.secs / perDay <= MAX_DAYS then m.capAt = now + capTarget.secs / perDay * 86400 end
    end

    local row = Ov.Whole() or {}
    if N(row.k) > 0 and N(row.xk) + N(row.xd) > 0 then kills, killXP = N(row.k), N(row.xk) + N(row.xd) end
    if N(row.q) > 0 and N(row.xq) > 0 then quests, questXP = N(row.q), N(row.xq) end
    m.kills, m.quests = N(row.k), N(row.q)
    m.killsPerHour = PerHour(m.kills, sessionSecs)
    m.xpPerKill = kills > 0 and killXP > 0 and killXP / kills or nil
    m.xpPerQuest = quests > 0 and questXP > 0 and questXP / quests or nil
    local first = m.targets[1]
    m.killsToLevel = first and m.xpPerKill and ceil(first.xp / m.xpPerKill) or nil

    m.sources = {}
    for i, def in ipairs(SOURCES) do m.sources[i] = { key = def[1], label = def[2], value = N(row[def[1]]) } end
    m.biggest, m.gains = extras.biggest, extras.n
    m.gainEvery = extras.n > 0 and sessionSecs > 0 and sessionSecs / extras.n or nil
    m.deaths = N(row.dd)
    m.restedUsed = N(ns.sess.restedXP)
    local timers = ns.OpenTimers and ns.OpenTimers(openScratch) or openScratch
    local combat = N(ns.sess.combat) + (timers.combat or 0)
    m.combatPct = sessionSecs > 0 and min(100, combat / sessionSecs * 100) or nil

    m.minutes, m.peak, m.peakAt = minutes, peak, peakAt
    m.avgPerMinute = byKey.m60.xph and byKey.m60.xph / 60

    m.levels = LevelHistory(m, level, ov, live, byKey.level.xph)
    m.sessions = SessionHistory(m, row, origin)
    return m
end

ns.Perf.Probe(XPData, "Model", "XPData:Model", true)

local SAMPLE_MINUTES = { 620, 710, 540, 0, 0, 880, 940, 1210, 760, 690, 820, 1530, 980, 640, 700, 560, 910, 1020,
    1100, 870, 0, 0, 620, 710, 980, 2410, 1500, 880, 760, 640, 700, 820, 910, 1000, 1130, 1260, 980, 720, 640, 600,
    880, 760, 0, 540, 690, 830, 1010, 1180, 940, 860, 780, 700, 920, 1080, 1210, 980, 870, 760, 1020, 1150 }
local SAMPLE_LEVELS = { { 47, 7800, 43300, 1 }, { 46, 9660, 45900, 2 }, { 45, 10920, 38700, 3 }, { 44, 8700, 46200, 4 },
    { 43, 10020, 38200, 4 }, { 42, 7080, 51400, 6 } }
local SAMPLE_SESSIONS = { { 4860, 64212 }, { 13440, 171000 }, { 7680, 83000 }, { 15120, 196000 }, { 10500, 108000 },
    { 19200, 273000 } }
local SAMPLE_SOURCES = { 26300, 19200, 5800, 2600, 1300 }
local SAMPLE_RATES = { m5 = 58900, m15 = 52100, m60 = 47600, session = 47600, level = 43300, all = 38000 }

--- The same table as Model, filled with a made-up character at level 47, for a preview when the character is not
--- levelling. `sample` is true.
function XPData.Sample(paceKey)
    local now = time()
    local level, xp, xpMax = 47, 93934, 129100
    local m = { sample = true, now = now, level = level, xp = xp, xpMax = xpMax, toGo = xpMax - xp,
        percent = xp / xpMax * 100, rested = 0, restedPct = 0, levelSecs = 7800, sessionSecs = 4860,
        sessionXP = 64212, questsReady = 3, questXP = 9700 }
    local rates, byKey = {}, {}
    for _, def in ipairs({ { "m5", "Last 5 min" }, { "m15", "Last 15 min" }, { "m60", "Last hour" },
        { "session", "This session" }, { "level", "This level" }, { "all", "Levels 1 to 47" } }) do
        local e = Entry(def[1], def[2], SAMPLE_RATES[def[1]], xpMax, m.toGo)
        rates[#rates + 1] = e
        byKey[def[1]] = e
    end
    m.rates = rates
    local pace = PickPace(byKey, paceKey)
    m.pace, m.paceKey, m.paceLabel = pace.xph, pace.key, PACE_LABEL[pace.key]
    m.levelsPerHour, m.barPerHour = pace.xph / xpMax, pace.pct
    m.capLevel = 60
    m.capDone, m.capTotal, m.capFraction = CapShare(level, xp, 60)
    m.targets = Targets(level, xp, xpMax, 60, m.pace)
    m.capAt = now + 12 * 86400
    m.kills, m.killsPerHour, m.xpPerKill, m.killsToLevel = 158, 117, 166, 212
    m.quests, m.xpPerQuest = 6, 3200
    m.sources = {}
    for i, def in ipairs(SOURCES) do m.sources[i] = { key = def[1], label = def[2], value = SAMPLE_SOURCES[i] } end
    m.biggest, m.gains, m.gainEvery = 4850, 412, 12
    m.deaths, m.restedUsed, m.combatPct, m.lastGain = 1, 8420, 38, 1850
    m.recent = { 166, 181, 158, 3300, 172, 166, 181, 160, 175, 1850 }
    m.minutes, m.peak, m.peakAt, m.avgPerMinute = SAMPLE_MINUTES, 2410, now - 34 * 60 - 30, 793
    m.levels = {}
    for i, d in ipairs(SAMPLE_LEVELS) do
        m.levels[i] = { level = d[1], secs = d[2], xph = d[3], at = now - d[4] * 86400, partial = false, current = i == 1 }
    end
    m.sessions = {}
    for i, d in ipairs(SAMPLE_SESSIONS) do
        m.sessions[i] = { start = now - d[1] - (i - 1) * 86400, secs = d[1], xp = d[2], xph = d[2] / d[1] * 3600,
            current = i == 1 }
    end
    return m
end
