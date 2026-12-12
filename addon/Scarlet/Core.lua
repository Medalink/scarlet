-- Core.lua: the line buffer, chunk sealing, SavedVariables and counters.
-- The chunk format is defined in docs/FORMAT.md; keep the two in step.
local ADDON, ns = ...

local floor, select, type, tostring, concat, wipe = math.floor, select, type, tostring, table.concat, wipe
local xpcall = xpcall
local min, max = math.min, math.max
local format, strbyte, find = string.format, string.byte, string.find
local GetTime, time = GetTime, time
local issecretvalue = issecretvalue or function(_) return false end

local FORMAT_VERSION = 1
local CHUNK_LINES = 1000
local BUDGET_BYTES = 8000000  -- oldest chunks are dropped past this much payload
local WARN_BYTES = 6000000    -- warn in chat that an export is due
local LIVE_LINES = 40

ns.VERSION = C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?"

local BETA_LABEL = ns.VERSION:find("-beta", 1, true) and " |cff7cc4ffBeta|r" or ""
function ns.TitleLabel()
    return "Scarlet" .. BETA_LABEL
end

ns.STAT_KEYS = { "kills", "blows", "casts", "deaths", "foot", "mount", "swim", "fly", "jumps", "xp",
    "earned", "spent", "loot", "quests", "dungeons", "bosses", "combat", "flights", "levels", "achievements",
    "tracked", "camps", "camptime", "buffs", "sold", "walk", "footTime", "walkTime", "mountTime", "swimTime",
    "flyTime", "taxiTime", "stillTime", "castTime", "afkTime", "restedTime", "unrestedTime", "groupTime",
    "soloTime", "emotes", "saidLol", "saidRip", "damage", "healing", "damageTaken", "absorbs", "interrupts",
    "dispels", "rezzes", "spiritRez", "duelsWon", "duelsLost", "discoveries", "restedXP", "breathTime", "repairs",
    "npcTalks", "abandoned", "spellsLearned", "recipes", "honorKills", "honor", "pvpTime", "screenshots", "rolls", "crafted", "ccTaken",
    "collected", "avoidableDamage" }

local DEFAULT_OPT = { path = true, combatLog = true, chat = true, paused = false, shots = false, shareLoot = true, shareSquad = false, shareGuild = false, featAlerts = "off", remindFood = false, remindCamp = false, campWhen = "gone" }

-- The open buffer lives in SavedVariables (db.buf) rather than a local, so
-- whatever the client writes on reload, logout or disconnect includes it,
-- whichever addon's logout handler runs last. InitDB seals a leftover
-- buffer from the last session before anything new is written.
local db, chunks
local buf, bufN = {}, 0
local parts = {}
local chunkT, lastG
local sealQueued, storedBytes, bufDt = false, 0, 0
local live, liveHead = {}, 0

--- Hands an error that was caught or came from a coroutine to the client's error handler. Errors.lua replaces it.
function ns.Report(err)
    return geterrorhandler()(err)
end

ns.sess = {}
for _, k in ipairs(ns.STAT_KEYS) do ns.sess[k] = 0 end

-- Every value from the client goes through here. A secret value is never
-- compared, concatenated or indexed; it is written as "?".
local function Field(v)
    if issecretvalue(v) then return "?" end
    if v == nil then return "" end
    local t = type(v)
    if t == "string" then
        if v:find("[\t\n\r]") then v = v:gsub("[\t\n\r]", " ") end
        return v
    elseif t == "number" then
        if v == floor(v) then return tostring(v) end
        return ("%.2f"):format(v)
    elseif t == "boolean" then
        return v and "1" or "0"
    end
    return ""
end
ns.Field = Field

function ns.Plain(v)
    return not issecretvalue(v) and v ~= nil
end

local KEY_PRIME_HI, KEY_MULTIPLIER_HI = 1048573, 65599
local KEY_PRIME_LO, KEY_MULTIPLIER_LO = 1048571, 1000003

--- The corpse key of a creature, vehicle or object GUID: 10 hex digits that every client computes the same
--- way (docs/FORMAT.md, "Corpse key"). nil for any other GUID, so a player's GUID is never hashed.
function ns.CorpseKey(guid)
    if issecretvalue(guid) or type(guid) ~= "string" then return nil end
    if not (find(guid, "^Creature%-") or find(guid, "^Vehicle%-") or find(guid, "^GameObject%-")) then
        return nil
    end
    local hi, lo = 0, 0
    for i = 1, #guid do
        local byte = strbyte(guid, i)
        hi = (hi * KEY_MULTIPLIER_HI + byte) % KEY_PRIME_HI
        lo = (lo * KEY_MULTIPLIER_LO + byte) % KEY_PRIME_LO
    end
    return format("%05x%05x", hi, lo)
end

function ns.DisplayName(name)
    if type(name) ~= "string" then return "" end
    return (name:gsub("%-", " ", 1))
end

-- Max level -----------------------------------------------------------------------
-- The one place that knows whether the character is still levelling. The cap comes from the
-- client (never a constant here): the effective max level Blizzard's own UI uses, else the lower of
-- the expansion's and the player's cap. A character at the cap, or with experience turned off, is not
-- levelling: the levelling-only events are unregistered (not just ignored) and levelling-only
-- functions are swapped for no-ops, both in Apply below. An unreadable cap leaves the character
-- levelling, so a bad read never stops XP recording.

local Cap = { level = nil, atCap = false, xpOff = false }
ns.Cap = Cap
local capWatch, capSwap, capHooks = {}, {}, {}
local capApplied -- levelling state last applied; nil before the first Refresh
local function Noop() end

-- A client value through pcall; a secret or failed call reads as nil.
local function Probe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if ok and not issecretvalue(v) then return v end
    return nil
end

local function PlainNum(v)
    if type(v) == "number" and v == v and not issecretvalue(v) then return v end
    return nil
end

-- The level cap this character levels to, nil when the client does not say.
function Cap.Read()
    local rules = _G.GameRulesUtil
    local cap = rules and PlainNum(Probe(rules.GetEffectiveMaxLevelForPlayer))
    if not cap then
        local a, b = PlainNum(Probe(_G.GetMaxLevelForPlayerExpansion)), PlainNum(Probe(_G.GetMaxPlayerLevel))
        cap = (a and b and math.min(a, b)) or a or b
    end
    if cap and cap > 0 then return cap end
    return nil
end

-- True while levelling work should run.
function Cap.Levelling()
    return not (Cap.atCap or Cap.xpOff)
end

local function ValidEvent(event)
    local valid = C_EventUtils and C_EventUtils.IsEventValid
    return not valid or valid(event)
end

local function Apply()
    local levelling = Cap.Levelling()
    if capApplied == levelling then return end
    capApplied = levelling
    for _, w in ipairs(capWatch) do
        for _, event in ipairs(w.events) do
            if levelling then
                if ValidEvent(event) then w.frame:RegisterEvent(event) end
            else
                w.frame:UnregisterEvent(event)
            end
        end
    end
    for _, s in ipairs(capSwap) do s.tbl[s.key] = levelling and s.real or Noop end
    for _, fn in ipairs(capHooks) do fn(levelling) end
end

-- Reads the cap and the experience switches and applies the result. level is the level the
-- client just reported (PLAYER_LEVEL_UP carries it before UnitLevel does). grace, in seconds,
-- keeps the events registered a little longer when levelling just ended, so the last
-- experience line of the final level is still written.
function Cap.Refresh(level, grace)
    local lv = PlainNum(level) or PlainNum(UnitLevel("player"))
    Cap.level = Cap.Read() or Cap.level
    Cap.atCap = Cap.level ~= nil and lv ~= nil and lv >= Cap.level
    local off = Probe(_G.IsXPUserDisabled) == true
    if not off then
        local rules, enum = _G.C_GameRules, _G.Enum and _G.Enum.GameRule
        if rules and enum and enum.ExperienceBarDisabled then
            off = Probe(rules.IsGameRuleActive, enum.ExperienceBarDisabled) == true
        end
    end
    Cap.xpOff = off
    if capApplied ~= nil and not Cap.Levelling() and grace then
        C_Timer.After(grace, function() if not Cap.Levelling() then Apply() end end)
    else
        Apply()
    end
end

-- Events only a levelling character needs: registered while levelling, unregistered otherwise.
-- The handlers stay in the file's table; Listen's lazy set keeps them unregistered at load.
function Cap.Watch(frame, events)
    capWatch[#capWatch + 1] = { frame = frame, events = events }
    if capApplied then
        for _, event in ipairs(events) do
            if ValidEvent(event) then frame:RegisterEvent(event) end
        end
    end
end

-- tbl[key] runs while levelling and is a no-op otherwise.
function Cap.Swap(tbl, key)
    capSwap[#capSwap + 1] = { tbl = tbl, key = key, real = tbl[key] }
    if capApplied == false then tbl[key] = Noop end
end

-- fn(levelling) runs each time the state is applied.
function Cap.OnChange(fn)
    capHooks[#capHooks + 1] = fn
end

--- Records that chunks from..to of store were dropped, so the companion can tell a gap from a quiet time. A drop
--- that starts right after the last recorded one extends it: a full store drops a little on every seal.
function ns.NoteGap(store, from, to)
    local gaps = store.gaps or {}
    store.gaps = gaps
    local last = gaps[#gaps]
    if last and type(last.to) == "number" and last.to + 1 == from then
        last.to, last.at = to, time()
    else
        gaps[#gaps + 1] = { from = from, to = to, at = time() }
    end
end

local SESSION_KEYS = 4096
local heldOf = setmetatable({}, { __mode = "k" })

--- t[key] = value for a table that remembers what this session already wrote. Past SESSION_KEYS keys it empties
--- first: a session that meets more distinct items, npcs or places than that writes a few lines twice instead of
--- holding every key until logout.
function ns.Remember(t, key, value)
    if t[key] == nil then
        local n = heldOf[t] or 0
        if n >= SESSION_KEYS then
            wipe(t)
            n = 0
        end
        heldOf[t] = n + 1
    end
    t[key] = value
end

local function Prune()
    local total = storedBytes
    local drop = 0
    while total > BUDGET_BYTES and drop < #chunks - 1 do
        drop = drop + 1
        total = total - #chunks[drop].z
    end
    if drop > 0 then
        ns.NoteGap(db, chunks[1].q, chunks[drop].q)
        for _ = 1, drop do table.remove(chunks, 1) end
        storedBytes = total
    end
    if total > WARN_BYTES and not db.warned then
        db.warned = true
        if ns.Print then ns.Print("storage is nearly full; run the companion export soon.") end
    elseif total <= WARN_BYTES then
        db.warned = nil
    end
end

local function Encode(text)
    local util = C_EncodingUtil
    if not util or not util.CompressString then return "txt", text end
    local ok, packed = pcall(util.CompressString, text, Enum.CompressionMethod.Deflate,
        Enum.CompressionLevel.OptimizeForSize)
    if not ok or type(packed) ~= "string" then return "txt", text end
    local ok2, b64 = pcall(util.EncodeBase64, packed)
    if not ok2 or type(b64) ~= "string" then return "txt", text end
    return "d64", b64
end

-- Shared with Addons.lua, whose chunks are compressed the same way.
ns.Encode = Encode

local function Store(text, count)
    local enc, z = ns.Encode(text)
    db.seq = db.seq + 1
    chunks[#chunks + 1] = { q = db.seq, c = ns.charKey or "?", s = ns.session or 0, t = chunkT, n = count, e = enc, z = z }
    storedBytes = storedBytes + #z
end

local function LineDt(line)
    local dt, at = 0, 1
    local b = strbyte(line, at)
    while b and b >= 48 and b <= 57 do
        dt = dt * 10 + (b - 48)
        at = at + 1
        b = strbyte(line, at)
    end
    return dt
end

local function SealHead(count)
    Store(concat(buf, "\n", 1, count), count)
    local rest = bufN - count
    if rest > 0 then
        local kept = 0
        for i = count + 1, bufN do kept = kept + LineDt(buf[i]) end
        local first = buf[count + 1]
        buf[1] = (bufDt - kept + LineDt(first)) .. first:sub((find(first, "\t", 1, true)))
        for i = 2, rest do buf[i] = buf[count + i] end
        for i = rest + 1, bufN do buf[i] = nil end
        bufN = rest
    else
        wipe(buf)
        bufN, chunkT, bufDt = 0, nil, 0
        db.bufT, db.bufC, db.bufS = nil, nil, nil
    end
    Prune()
end

local function Drain()
    sealQueued = false
    if not db then return end
    if bufN >= CHUNK_LINES then ns.Seal(CHUNK_LINES) end
    if bufN >= CHUNK_LINES then
        sealQueued = true
        C_Timer.After(0, Drain)
    end
end

--- Seals up to limit buffered lines (or all buffered lines) into one chunk now.
function ns.Seal(limit)
    if bufN == 0 or not db then return end
    local count = type(limit) == "number" and limit < bufN and limit or bufN
    SealHead(count)
end

local taps = {}

--- Calls fn with the fields of every code line written from now on, as the strings the line holds (docs/FORMAT.md).
--- An error in fn is reported and never stops the line.
function ns.Tap(code, fn)
    local list = taps[code]
    if not list then list = {}; taps[code] = list end
    list[#list + 1] = fn
end

function ns.Emit(code, ...)
    if not db or db.opt.paused then return end
    local now = GetTime()
    if not chunkT then
        chunkT, lastG = time(), now
        -- Saved with the buffer: every dt in it counts from this time.
        db.bufT, db.bufC, db.bufS = chunkT, ns.charKey or "?", ns.session or 0
    end
    local dt = floor((now - lastG) * 100 + 0.5)
    if dt < 0 then dt = 0 end
    lastG = lastG + dt / 100
    bufDt = bufDt + dt
    parts[1], parts[2] = dt, code
    local n = select("#", ...)
    for i = 1, n do parts[i + 2] = Field((select(i, ...))) end
    local line = concat(parts, "\t", 1, n + 2)
    bufN = bufN + 1
    buf[bufN] = line
    liveHead = liveHead % LIVE_LINES + 1
    live[liveHead] = line
    local list = taps[code]
    if list then
        for i = 1, #list do
            ---@diagnostic disable-next-line: redundant-parameter
            xpcall(list[i], ns.Report, unpack(parts, 3, n + 2))
        end
    end
    if bufN >= CHUNK_LINES and not sealQueued then
        sealQueued = true
        C_Timer.After(0, Drain)
    end
end

-- Newest first, for the Live page.
function ns.LiveLines(out)
    wipe(out)
    for i = 0, LIVE_LINES - 1 do
        local line = live[(liveHead - 1 - i) % LIVE_LINES + 1]
        if not line then break end
        out[#out + 1] = line
    end
    return out
end

local watch = {}
ns.AddWatch = watch

function ns.Add(key, n)
    n = n or 1
    ns.sess[key] = ns.sess[key] + n
    if ns.char then ns.char[key] = (ns.char[key] or 0) + n end
    local w = watch[key]
    if w then w(key, n) end
end

function ns.Pending()
    return bufN
end

function ns.StoredChunks()
    return #chunks, storedBytes
end

function ns.InitDB()
    ScarletDB = type(ScarletDB) == "table" and ScarletDB or {}
    db = ScarletDB
    db.v = FORMAT_VERSION
    db.seq = db.seq or 0
    db.chunks = db.chunks or {}
    db.chars = db.chars or {}
    db.opt = db.opt or {}
    for k, v in pairs(DEFAULT_OPT) do
        if db.opt[k] == nil then db.opt[k] = v end
    end
    chunks = db.chunks
    storedBytes = 0
    for i = 1, #chunks do storedBytes = storedBytes + #chunks[i].z end
    ns.db = db
    ns.opt = db.opt
    -- A buffer left by the last session (reload, disconnect, or an addon
    -- that errored in its logout handler) becomes a chunk with its own
    -- start time and character. r = 1 marks it recovered.
    if type(db.buf) == "table" and #db.buf > 0 and db.bufT then
        local enc, z = Encode(concat(db.buf, "\n", 1, #db.buf))
        db.seq = db.seq + 1
        chunks[#chunks + 1] = { q = db.seq, c = db.bufC or "?", s = db.bufS or 0, t = db.bufT, n = #db.buf,
            e = enc, z = z, r = 1 }
        storedBytes = storedBytes + #z
        Prune()
    end
    db.buf = buf
    db.bufT, db.bufC, db.bufS = nil, nil, nil
end

ns.OnRenamed = {}

--- Points every chunk in a list that names `old` at `new`.
function ns.RenameChunks(list, old, new)
    for i = 1, #list do
        if list[i].c == old then list[i].c = new end
    end
end

local function PlayerGUID(guid)
    if type(guid) ~= "string" or issecretvalue(guid) then return nil end
    return guid:find("^Player%-%d+%-%x%x%x%x%x%x%x%x$") and guid or nil
end

local function KeyOfGUID(chars, guid, except)
    local found
    for k, c in pairs(chars) do
        if k ~= except and type(c) == "table" and c.guid == guid and (not found or k < found) then found = k end
    end
    return found
end

local function RecordWas(ch, old, new)
    local was = {}
    local seen = { [new] = true }
    for _, k in ipairs(type(ch.was) == "table" and ch.was or {}) do
        if type(k) == "string" and not seen[k] then seen[k] = true; was[#was + 1] = k end
    end
    if not seen[old] then was[#was + 1] = old end
    ch.was = was
end

local function MoveChar(old, new)
    local ch = db.chars[old]
    db.chars[new], db.chars[old] = ch, nil
    RecordWas(ch, old, new)
    ns.RenameChunks(chunks, old, new)
    for _, fn in ipairs(ns.OnRenamed) do
        local ok, err = pcall(fn, old, new)
        if not ok then ns.Report(err) end
    end
end

--- Selects the character this session records. `guid` is the player's GUID: a key with no table yet takes over
--- the table of the key that held the same GUID (a rename), and no key but this one keeps the GUID.
function ns.InitChar(key, guid)
    ns.charKey = key
    guid = PlayerGUID(guid)
    local chars = db.chars
    if guid and not chars[key] then
        local old = KeyOfGUID(chars, guid, key)
        if old then MoveChar(old, key) end
    end
    local ch = chars[key] or {}
    chars[key] = ch
    if guid then
        for k, c in pairs(chars) do
            if k ~= key and type(c) == "table" and c.guid == guid then c.guid = nil end
        end
        ch.guid = guid
    end
    for _, k in ipairs(ns.STAT_KEYS) do ch[k] = ch[k] or 0 end
    ns.char = ch
end

-- Session rows -------------------------------------------------------------------
-- ScarletDB.chars[key].ov = { sess = { rows, oldest first }, cur = the open row, run = last dungeon run }.
-- A row sums one session as events happen; its shape and counting rules are in docs/OVERVIEW.md.
-- Capture.lua calls these where it already sees each event. Nothing here runs on a timer.

local OV_ROWS = 120  -- closed rows kept
local OV_ZONES = 40  -- zones with their own split in one row
local RUN_GAP = 1800 -- leaving a dungeon and coming back within this is the same run

local Ov = {}
ns.Ov = Ov
Ov.ROWS = OV_ROWS
local ov, cur                          -- the character's ov table and its open row
local mark, level, zone, instType      -- clock, level, zone name and instance type now
local zoneN                            -- zones with a split in the open row
local seen = {}                        -- distinct zone names in the open row
local readAt, readTotal, credited       -- the latest /played read of the open session (epoch s, total), whether its start was credited
local holed
local sessionOrigin
local GAP_SECS, XP_GAP_DIV, DING_READ = 120, 50, 1800

local function Bump(t, k, n) t[k] = (t[k] or 0) + n end

local function MarkHole(from, to)
    local lo, hi = min(from, to), max(from, to)
    for l = lo, min(hi, lo + 120) do ov.hole[l] = true end
end

-- The open row's share of the current level and of the current zone.
local function Slots()
    local lvS, znS
    if level then
        lvS = cur.lv[level]
        if not lvS then lvS = {}; cur.lv[level] = lvS end
    end
    if zone then
        znS = cur.zn[zone]
        if not znS and zoneN < OV_ZONES then
            znS = {}
            cur.zn[zone] = znS
            zoneN = zoneN + 1
        end
    end
    return lvS, znS
end

-- Adds the time since the last mark to the row, the level and the zone it was spent in.
local function Tick()
    local now = GetTime()
    local dt = now - mark
    mark = now
    cur.last = time()
    if dt <= 0 then return end
    cur.p = cur.p + dt
    local l, z = Slots()
    if l then Bump(l, "p", dt) end
    if z then Bump(z, "p", dt) end
end

local function Round(row)
    row.p = floor(row.p + 0.5)
    for _, s in pairs(row.lv) do
        if s.p then s.p = floor(s.p + 0.5) end
    end
    for _, s in pairs(row.zn) do
        if s.p then s.p = floor(s.p + 0.5) end
    end
end

-- Closes a row into ov.sess. A row from an older version, or one a crash left damaged, is dropped.
local function Push(row)
    if type(row) ~= "table" or type(row.t) ~= "number" then return end
    row.p = type(row.p) == "number" and row.p or 0
    row.lv = type(row.lv) == "table" and row.lv or {}
    row.zn = type(row.zn) == "table" and row.zn or {}
    Round(row)
    local sess = ov.sess
    sess[#sess + 1] = row
    while #sess > OV_ROWS do table.remove(sess, 1) end
end

local function Active() return cur ~= nil and not ns.opt.paused end

local function SumInto(dst, src)
    for k, v in pairs(src) do
        local kind = type(v)
        if kind == "number" then
            dst[k] = (dst[k] or 0) + v
        elseif kind == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            SumInto(dst[k], v)
        elseif v == true then
            dst[k] = true
        end
    end
end

local function JoinLoads(rows, start)
    local whole = {}
    for i = 1, #rows do SumInto(whole, rows[i]) end
    local first, last = rows[1], rows[#rows]
    local zones = 0
    for _ in pairs(whole.zn or {}) do zones = zones + 1 end
    whole.z = zones
    whole.t, whole.o, whole.l0, whole.l1, whole.m, whole.last = start, start, first.l0, last.l1, last.m, last.last
    return whole
end

local function ClosedLoadsOf(start)
    local rows, sess = {}, ov and ov.sess
    if type(sess) == "table" then
        local i = #sess
        while i >= 1 and type(sess[i]) == "table" and sess[i].o == start do i = i - 1 end
        for j = i + 1, #sess do rows[#rows + 1] = sess[j] end
    end
    return rows
end

--- The open row's key and the key of the session it belongs to (its first load's), for a reload to carry on.
function Ov.OpenKeys()
    if not cur then return nil end
    return cur.t, sessionOrigin or cur.t
end

--- The open row continues the session that began at start, whose last load closed as the row keyed closedT.
--- False, with nothing changed, when that row is not the last closed one.
function Ov.Join(start, closedT)
    local sess = ov and ov.sess
    local last = type(sess) == "table" and sess[#sess]
    if not cur or type(last) ~= "table" or type(start) ~= "number" or type(closedT) ~= "number" then return false end
    if last.t ~= closedT or start > closedT or (last.o ~= nil and last.o ~= start) then return false end
    last.o, cur.o, sessionOrigin = start, start, start
    return true
end

local SAME_KEY_SECS = 3
Ov.SAME_KEY_SECS = SAME_KEY_SECS
Ov.RUN_GAP = RUN_GAP

--- Whether a load that began at t belongs to a session a reload split: one closed, or the one still open. t may be
--- the app's key for the load, which is within SAME_KEY_SECS of the row's.
function Ov.InJoined(t)
    if type(t) ~= "number" then return false end
    if sessionOrigin and t >= sessionOrigin - SAME_KEY_SECS then return true end
    local sess = ov and ov.sess
    if type(sess) ~= "table" then return false end
    for i = 1, #sess do
        local row = sess[i]
        if type(row) == "table" and type(row.o) == "number" and type(row.t) == "number"
            and t >= row.o - SAME_KEY_SECS and t <= row.t + SAME_KEY_SECS then
            return true
        end
    end
    return false
end

--- Fills out with the row keys of the loads a reload closed before the open one in this session, and returns how many.
--- secs, when given, gets each of those loads' own seconds played at the same index.
function Ov.PriorLoads(out, secs)
    local n = 0
    local sess = sessionOrigin and ov and ov.sess
    if sess then
        for i = #sess, 1, -1 do
            local row = sess[i]
            if type(row) ~= "table" or row.o ~= sessionOrigin then break end
            n = n + 1
            out[n] = row.t
            if secs then secs[n] = tonumber(row.p) or 0 end
        end
    end
    for i = #out, n + 1, -1 do out[i] = nil end
    if secs then
        for i = #secs, n + 1, -1 do secs[i] = nil end
    end
    return n
end

--- Seconds played in the whole session: the open row and the loads a reload closed before it. Allocates nothing.
function Ov.WholeSeconds()
    local live = Ov.Live()
    if not live then return 0 end
    local secs = live.p
    local sess = sessionOrigin and ov.sess
    if sess then
        for i = #sess, 1, -1 do
            local row = sess[i]
            if type(row) ~= "table" or row.o ~= sessionOrigin then break end
            secs = secs + (tonumber(row.p) or 0)
        end
    end
    return secs
end

-- The session starts: t is the S line's time. A row left open by a session that never closed
-- (an error in the logout handler) is closed first, with what it has.
function Ov.Start(t, lv, money, xp, xpMax)
    local ch = ns.char
    if not ch then return end
    if type(ch.ov) ~= "table" then ch.ov = {} end
    ov = ch.ov
    if type(ov.sess) ~= "table" then ov.sess = {} end
    if type(ov.ding) ~= "table" then ov.ding = {} end
    if type(ov.hole) ~= "table" then ov.hole = {} end
    ov.dl = nil
    local stale = ov.cur
    if type(stale) == "table" and type(stale.t) == "number" then
        -- Left open by a disconnect or an error at logout: its time runs to the last change seen.
        local last = type(stale.last) == "number" and stale.last or stale.t
        if type(stale.p) == "number" and last - stale.t > stale.p then stale.p = last - stale.t end
        if type(ov.run) == "table" and ov.run.left == nil then ov.run.left = last end
    end
    if stale ~= nil then Push(stale) end
    local prev = ov.sess[#ov.sess]
    if not ov.f0 then
        local oldest = ov.sess[1]
        ov.f0 = type(oldest) == "table" and tonumber(oldest.l0) or lv
    end
    local ahead = false
    if type(prev) == "table" and type(lv) == "number" and type(prev.l1) == "number" then
        if lv ~= prev.l1 then
            ahead = lv > prev.l1
        elseif xp and xpMax and xpMax == ov.xm and type(ov.xe) == "number" then
            ahead = xp > ov.xe + max(1, floor(xpMax / XP_GAP_DIV))
        end
        if ahead then MarkHole(prev.l1, lv) end
    end
    sessionOrigin = nil
    cur = { t = t, p = 0, l0 = lv, l1 = lv, m = money, z = 0, lv = {}, zn = {} }
    holed = ahead
    ov.cur = cur
    readAt, readTotal, credited = nil, nil, false
    mark, level, zone, instType, zoneN = GetTime(), lv, nil, nil, 0
    wipe(seen)
    ns.Recap.Start(t)
    if ns.Feats then ns.Feats.Start(t) end
end

--- The load ends: a logout, a reload or a disconnect that still writes SavedVariables. The recap is sealed for the whole session.
function Ov.End(xp, xpMax)
    if not cur then return end
    Tick()
    cur.l1 = level or cur.l1
    ov.xe, ov.xm = xp, xpMax
    -- Where the client's played counter stood now, for the next session to credit the reload between.
    local now = time()
    if readAt and readTotal then
        ov.pe, ov.pw, ov.pt, ov.pl, ov.pz = readTotal + (now - readAt), now, cur.t, cur.l1, zone
    else
        ov.pe = nil
    end
    ns.Recap.Seal(Ov.Whole())
    Push(cur)
    ov.cur, cur = nil, nil
    -- Logging out inside a dungeon leaves it; coming back within RUN_GAP is the same run.
    if type(ov.run) == "table" and ov.run.left == nil then ov.run.left = time() end
end

--- The open row after adding the time up to now, for the window. nil before login. After a reload this is
--- the load's own row, which is what the digest the app writes holds a session by.
function Ov.Live()
    if cur then Tick() end
    return cur
end

--- The session as one row: the open row with the loads a reload closed before it. The open row itself when
--- there were none. A new table each time.
function Ov.Whole()
    local live = Ov.Live()
    if not live or not sessionOrigin then return live end
    local rows = ClosedLoadsOf(sessionOrigin)
    if rows[#rows] == live then rows[#rows] = nil end
    if #rows == 0 then return live end
    rows[#rows + 1] = live
    return JoinLoads(rows, sessionOrigin)
end

--- Fills out with the closed sessions, newest first, a session a reload split being one row. The open session is left out.
function Ov.Sessions(out)
    for i = #out, 1, -1 do out[i] = nil end
    local ch = ns.char
    local sess = ch and type(ch.ov) == "table" and ch.ov.sess
    if type(sess) ~= "table" then return out end
    local i = #sess
    while i >= 1 do
        local row = sess[i]
        if type(row) ~= "table" or type(row.t) ~= "number" then
            i = i - 1
        elseif type(row.o) ~= "number" then
            out[#out + 1] = row
            i = i - 1
        else
            local group, start = {}, row.o
            while i >= 1 and type(sess[i]) == "table" and sess[i].o == start do
                table.insert(group, 1, sess[i])
                i = i - 1
            end
            if start ~= sessionOrigin then out[#out + 1] = JoinLoads(group, start) end
        end
    end
    return out
end

local function IsCount(v)
    return type(v) == "number" and v == v and v >= 0 and v < 1e15
end

--- Whether saved holds the session's counters a reload kept: a table whose counters are all counts or absent.
function ns.SessFits(saved)
    if type(saved) ~= "table" then return false end
    for _, k in ipairs(ns.STAT_KEYS) do
        local v = saved[k]
        if v ~= nil and not IsCount(v) then return false end
    end
    return true
end

local SESS_CEILING = {
    kills = { 1.5, 200 }, blows = { 1.5, 200 }, casts = { 6, 200 }, deaths = { 0.2, 50 },
    jumps = { 2.5, 30 }, quests = { 0.25, 25 }, dungeons = { 0.05, 10 }, bosses = { 0.1, 20 },
    flights = { 0.1, 10 }, levels = { 0.05, 5 },
    foot = { 120, 500 }, mount = { 120, 500 }, swim = { 120, 500 }, fly = { 120, 500 }, walk = { 120, 500 },
    earned = { 500000000, 5000000000 }, spent = { 500000000, 5000000000 }, sold = { 500000000, 5000000000 },
    repairs = { 500000000, 5000000000 },
    damage = { 100000, 1000000 }, healing = { 100000, 1000000 }, damageTaken = { 100000, 1000000 },
    absorbs = { 100000, 1000000 },
    emotes = { 3, 200 }, saidLol = { 3, 200 }, saidRip = { 3, 200 },
    crafted = { 3, 300 }, loot = { 3, 300 }, rolls = { 3, 300 }, collected = { 3, 300 },
    xp = { 100000, 2000000 }, honor = { 10000, 1000000 }, restedXP = { 100, 100000 },
    honorKills = { 2, 200 },
    tracked = { 1, 60 },
    combat = { 1, 60 }, camptime = { 1, 60 }, footTime = { 1, 60 }, walkTime = { 1, 60 },
    mountTime = { 1, 60 }, swimTime = { 1, 60 }, flyTime = { 1, 60 }, taxiTime = { 1, 60 },
    stillTime = { 1, 60 }, castTime = { 1, 60 }, afkTime = { 1, 60 }, restedTime = { 1, 60 },
    unrestedTime = { 1, 60 }, groupTime = { 1, 60 }, soloTime = { 1, 60 }, breathTime = { 1, 60 },
    pvpTime = { 1, 60 },
}
local SESS_CEILING_DEFAULT = { 20, 10000 }

--- Adds the counters of the session a reload kept to those this load has counted so far (ns.SessFits).
--- secs is the session's elapsed seconds; a kept counter counts no further than its ceiling for it.
function ns.RestoreSess(saved, secs)
    local elapsed = max(0, secs or 0)
    for _, k in ipairs(ns.STAT_KEYS) do
        local v = saved[k]
        if IsCount(v) then
            local c = SESS_CEILING[k] or SESS_CEILING_DEFAULT
            ns.sess[k] = ns.sess[k] + min(v, c[2] + c[1] * elapsed)
        end
    end
end

-- A /played read (TP): the client keeps counting through a reload, which the rows do not cover. The
-- first read of a session gives the counter at its start; what it stands above where the session before
-- ended is that gap, added to that session, its last level and zone, up to the wall time between the two.
function Ov.Played(total)
    if not cur or type(total) ~= "number" then return end
    local now = time()
    readAt, readTotal = now, total
    local dl, ding = ov.dl, ov.dl and ov.ding[ov.dl]
    if dl and type(ding) == "table" and dl == level and now - ding.t <= DING_READ then
        ding.p = total - (now - ding.t)
        ov.dl = nil
    end
    if credited then return end
    credited = true
    local pe, row = ov.pe, ov.sess[#ov.sess]
    ov.pe = nil
    if not pe or type(row) ~= "table" or row.t ~= ov.pt then return end
    -- Both sides are whole seconds: under 2 is rounding.
    local gap = total - (now - cur.t) - pe
    if gap > GAP_SECS then
        if not holed then MarkHole(tonumber(ov.pl) or level or 0, level or tonumber(ov.pl) or 0) end
        holed = true
        return
    end
    if gap < 2 then return end
    local credit = floor(math.min(gap, cur.t - (tonumber(ov.pw) or cur.t) + 2) + 0.5)
    if credit <= 0 then return end
    row.p = row.p + credit
    local l = type(row.lv) == "table" and row.lv[ov.pl]
    if type(l) == "table" then l.p = (l.p or 0) + credit end
    local z = type(row.zn) == "table" and ov.pz and row.zn[ov.pz]
    if type(z) == "table" then z.p = (z.p or 0) + credit end
end

function Ov.Level(lv)
    if not cur or type(lv) ~= "number" then return end
    Tick()
    if lv ~= level then
        ov.ding[lv] = { t = time(), p = 0 }
        ov.dl = lv
    end
    level = lv
    cur.l1 = lv
    ns.Recap.Level(lv)
end

-- Z: name is the zone's name, kind its instanceType, inst its instanceMapID (any may be nil).
function Ov.Zone(name, kind, inst)
    if not cur then return end
    Tick()
    zone, instType = name, kind
    if name and not seen[name] then
        seen[name] = true
        cur.z = cur.z + 1
    end
    if name then ns.Recap.Zone(name, kind) end
    if name and (kind == "party" or kind == "raid") then
        if type(cur.zi) ~= "table" then cur.zi = {} end
        cur.zi[name] = true
    end
    local run = ov.run
    if kind == "party" or kind == "raid" then
        local same = type(run) == "table" and run.inst == inst and (run.left == nil or time() - run.left < RUN_GAP)
        if not same then
            Bump(cur, "r", 1)
            local l = Slots()
            if l then Bump(l, "r", 1) end
        end
        if type(run) ~= "table" then run = {}; ov.run = run end
        run.inst, run.left = inst, nil
    elseif type(run) == "table" and run.left == nil then
        run.left = time()
    end
end

--- X: the amount once its source is known. kind is the X line's source: k, q, e or o. lv is the level
--- the gain was made at, when it is not the current one; Capture.lua carries it on the pending entry.
function Ov.XP(kind, amount, lv)
    if not Active() or type(amount) ~= "number" then return end
    local key = "xo"
    if kind == "k" then
        key = (instType == "party" or instType == "raid") and "xd" or "xk"
    elseif kind == "q" then
        key = "xq"
    elseif kind == "e" then
        key = "xe"
    end
    cur.last = time()
    ns.Recap.XP(amount)
    local l, z = Slots()
    Bump(cur, key, amount)
    if l and (type(lv) ~= "number" or lv == level) then
        Bump(l, key, amount)
    elseif type(lv) == "number" and lv > 0 then
        local row = cur.lv[lv]
        if not row then row = {}; cur.lv[lv] = row end
        Bump(row, key, amount)
    end
    if z then Bump(z, "x", amount) end
end

local function Count(key, zoneKey)
    if not Active() then return end
    cur.last = time()
    local l, z = Slots()
    Bump(cur, key, 1)
    if l then Bump(l, key, 1) end
    if z and zoneKey then Bump(z, zoneKey, 1) end
end

function Ov.Kill() Count("k", "k") end    -- K, any by
function Ov.Death()
    Count("dd", "dd")
    ns.Recap.Moment("death", zone)
end
function Ov.Quest() Count("q") end        -- Q 2

-- M: net is the change minus the part transferred between your own characters; balance what you carry now.
function Ov.Money(net, balance)
    if not Active() then return end
    cur.last = time()
    local l = Slots()
    if net > 0 then
        Bump(cur, "g", net)
        if l then Bump(l, "g", net) end
    elseif net < 0 then
        Bump(cur, "s", -net)
        if l then Bump(l, "s", -net) end
    end
    if type(balance) == "number" then cur.m = balance end
end

-- Events about the player that are unit events: registered for "player" only.
local UNIT_EVENTS = {
    UNIT_SPELLCAST_SUCCEEDED = true, UNIT_SPELLCAST_START = true, UNIT_SPELLCAST_CHANNEL_START = true,
    UNIT_SPELLCAST_CHANNEL_STOP = true, UNIT_SPELLCAST_INTERRUPTED = true, UNIT_AURA = true,
    PLAYER_FLAGS_CHANGED = true, UNIT_PET = true, PLAYER_PVP_KILLS_CHANGED = true,
    LOSS_OF_CONTROL_ADDED = true, UNIT_STATS = true, UNIT_RESISTANCES = true, UNIT_ATTACK_POWER = true,
    UNIT_RANGED_ATTACK_POWER = true, UNIT_MAXHEALTH = true, UNIT_MAXPOWER = true, UNIT_ATTACK_SPEED = true,
    UNIT_SPELL_HASTE = true, UNIT_DEFENSE = true, PLAYER_DAMAGE_DONE_MODS = true,
    UNIT_SPELLCAST_SENT = true, UNIT_SPELLCAST_DELAYED = true, UNIT_SPELLCAST_FAILED = true,
    UNIT_SPELLCAST_STOP = true, UNIT_INVENTORY_CHANGED = true,
}

-- Profiler -----------------------------------------------------------------------

local Perf = { on = false }
ns.Perf = Perf

local profilestop = _G.debugprofilestop
local SPIKES, MAX_ROWS, BOOT_ROWS = 10, 60, 12
local listeners, probes = {}, {}  -- every ns.Listen call; functions wrapped while on
local rows, extra = {}, {}        -- rows with calls this run; label -> row for probes and Perf.Fn
local spikes, spikeMin = {}, 0    -- the slowest single calls, slowest first
local startedAt, stoppedAt, skipped = 0, nil, 0
local combatTime, combatAt, instTime, instAt, instKind = 0, nil, 0, nil, nil
local startKB, startHeap
local extraEvents = {}
local booting, bootStart, bootFilesMs = true, type(profilestop) == "function" and profilestop() or nil, nil
local bootRows = {}
local openSpans, openSpansFrameTime = 0, nil

local function OpenSpanIsOutermost()
    local frameTime = GetTime()
    if frameTime ~= openSpansFrameTime then openSpans, openSpansFrameTime = 0, frameTime end
    openSpans = openSpans + 1
    return openSpans == 1
end

local function NewRow(name)
    local row = { name = name, calls = 0, total = 0, max = 0, outermostTotal = 0 }
    rows[#rows + 1] = row
    return row
end

local function ByTime(a, b) return a.dt > b.dt end

local function Spike(name, dt)
    spikes[#spikes + 1] = { name = name, dt = dt, at = GetTime() - startedAt }
    table.sort(spikes, ByTime)
    if #spikes > SPIKES then spikes[#spikes] = nil end
    if #spikes == SPIKES then spikeMin = spikes[SPIKES].dt end
end

local function Note(row, dt, outermost)
    openSpans = openSpans > 0 and openSpans - 1 or 0
    -- Another addon calling debugprofilestart in between makes dt negative: not a measurement.
    if dt < 0 then skipped = skipped + 1 return end
    row.calls = row.calls + 1
    row.total = row.total + dt
    if outermost then row.outermostTotal = row.outermostTotal + dt end
    if dt > row.max then row.max = dt end
    if dt > spikeMin then Spike(row.name, dt) end
end

local function ReadInstance(now)
    local inside, kind = IsInInstance()
    if inside and ns.Plain(inside) then
        instAt = instAt or now
        if ns.Plain(kind) and type(kind) == "string" then instKind = kind end
    elseif instAt then
        instTime, instAt = instTime + now - instAt, nil
    end
end

-- Combat and instance time for the report header; the handlers are the only clock needed.
local function Context(event)
    local now = GetTime()
    if event == "PLAYER_REGEN_DISABLED" then
        combatAt = combatAt or now
    elseif event == "PLAYER_REGEN_ENABLED" then
        if combatAt then combatTime, combatAt = combatTime + now - combatAt, nil end
    else
        ReadInstance(now)
    end
end

-- The OnEvent closure that times each call of listener l, one row per event.
local function Timed(l)
    local handlers, byEvent, label = l.handlers, l.rows, l.label
    local guarded, report = ns.Guarded, ns.Report
    return function(_, event, ...)
        local outermost = OpenSpanIsOutermost()
        local t0 = profilestop()
        ---@diagnostic disable-next-line: redundant-parameter
        if guarded then xpcall(handlers[event], report, ...) else handlers[event](...) end
        local dt = profilestop() - t0
        local row = byEvent[event]
        if not row then
            row = NewRow(label .. ":" .. event)
            byEvent[event] = row
        end
        Note(row, dt, outermost)
        if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED"
            or event == "PLAYER_ENTERING_WORLD" then
            Context(event)
        end
    end
end

local function Done(row, outermost, t0, ...)
    Note(row, profilestop() - t0, outermost)
    return ...
end

local function Wrap(label, fn)
    return function(...)
        if not Perf.on then return fn(...) end
        local row = extra[label]
        if not row then
            row = NewRow(label)
            extra[label] = row
        end
        local outermost = OpenSpanIsOutermost()
        return Done(row, outermost, profilestop(), fn(...))
    end
end

--- fn for a ticker or an OnUpdate, timed while profiling is on even when the ticker started before /scarlet perf.
--- Off, the wrapper costs one flag check a call.
function Perf.Fn(label, fn)
    return Wrap(label, ns.Guard and ns.Guard(fn) or fn)
end

-- tbl[key] is wrapped while profiling. Callers must reach it through the table, not a local.
function Perf.Probe(tbl, key, label)
    probes[#probes + 1] = { tbl = tbl, key = key, label = label }
end

--- fn timed under label while profiling is on, with no error guard: for hooks and scripts the client calls, whose
--- errors keep going where they went before.
function Perf.Time(label, fn)
    return Wrap(label, fn)
end

local bootEvents = {}

local function NoteBoot(row, dt)
    if dt < 0 then return end
    row.calls, row.total = row.calls + 1, row.total + dt
    if dt > row.max then row.max = dt end
end

local function BootDone(row, t0, ...)
    NoteBoot(row, profilestop() - t0)
    return ...
end

local function BootRow(label, event)
    local byEvent = bootEvents[label]
    if not byEvent then
        byEvent = {}
        bootEvents[label] = byEvent
    end
    local row = byEvent[event]
    if not row then
        row = { name = label .. ":" .. event, calls = 0, total = 0, max = 0 }
        byEvent[event] = row
        bootRows[#bootRows + 1] = row
    end
    return row
end

--- An OnEvent script timed per event as "label:EVENT" while profiling is on and while loading, for frames that do
--- not go through ns.Listen.
function Perf.Events(label, fn)
    return function(self, event, ...)
        if type(event) ~= "string" then return fn(self, event, ...) end
        if not Perf.on then
            if booting and bootStart then return BootDone(BootRow(label, event), profilestop(), fn(self, event, ...)) end
            return fn(self, event, ...)
        end
        local byEvent = extraEvents[label]
        if not byEvent then
            byEvent = {}
            extraEvents[label] = byEvent
        end
        local row = byEvent[event]
        if not row then
            row = NewRow(label .. ":" .. event)
            byEvent[event] = row
        end
        local outermost = OpenSpanIsOutermost()
        return Done(row, outermost, profilestop(), fn(self, event, ...))
    end
end

local stackOf = _G.debugstack
local STACK_FILE_LINE = ADDON:gsub("%p", "%%%0") .. "[\\/]([%w_]+)%.lua\"?%]?:(%d+)"

local function Origin()
    if type(stackOf) ~= "function" then return "?", "?" end
    local ok, stack = pcall(stackOf, 3, 6, 0)
    if not ok or type(stack) ~= "string" then return "?", "?" end
    for line in stack:gmatch("[^\n]+") do
        local file, at = line:match(STACK_FILE_LINE)
        if file and file ~= "Core" then return file, at end
    end
    return "?", "?"
end

local After = C_Timer.After

--- C_Timer for Scarlet's files: After times its callback while profiling as "<file>:timer@<line>", the line that
--- scheduled it. Tickers are made with ns.Perf.Fn by their callers.
ns.Timer = { NewTicker = C_Timer.NewTicker, NewTimer = C_Timer.NewTimer }

local timedCallbackOf = setmetatable({}, { __mode = "k" })

function ns.Timer.After(delay, fn)
    if Perf.on and type(fn) == "function" then
        local timed = timedCallbackOf[fn]
        if not timed then
            local file, at = Origin()
            timed = Wrap(file .. ":timer@" .. at, fn)
            timedCallbackOf[fn] = timed
        end
        fn = timed
    end
    return After(delay, fn)
end

--- hooksecurefunc for one of Scarlet's files, the same arguments: the hook is timed while profiling as
--- "<file>:hook <name>".
function ns.HookFor(file)
    return function(target, name, fn)
        if type(target) == "string" then target, name, fn = nil, target, name end
        local timed = Wrap(file .. ":hook " .. tostring(name), fn)
        if target == nil then return hooksecurefunc(name, timed) end
        return hooksecurefunc(target, name, timed)
    end
end

Perf.Probe(ns, "Seal", "Core:Seal")
Perf.Probe(ns, "Encode", "Core:Encode")
Perf.Probe(ns, "Toggle", "UI:Toggle")
Perf.Probe(Ov, "Live", "Core:Ov.Live")
Perf.Probe(Ov, "WholeSeconds", "Core:Ov.WholeSeconds")

local function AddonKB()
    local api = _G.C_AddOns
    local update = api and api.UpdateAddOnMemoryUsage or _G.UpdateAddOnMemoryUsage
    local get = api and api.GetAddOnMemoryUsage or _G.GetAddOnMemoryUsage
    if type(update) ~= "function" or type(get) ~= "function" then return end
    local ok, kb = pcall(function()
        update()
        return get(ADDON)
    end)
    if ok and type(kb) == "number" then return kb end
end

local MEM_EVERY, MEM_KEEP = 60, 120
local memT, memKB, memTicker = {}, {}, nil

local function ReadMemoryOutOfCombat()
    if not Perf.on or InCombatLockdown() then return end
    local kb = AddonKB()
    if not kb then return end
    if #memT >= MEM_KEEP then
        table.remove(memT, 1)
        table.remove(memKB, 1)
    end
    memT[#memT + 1], memKB[#memKB + 1] = GetTime() - startedAt, kb
end

--- Starts /scarlet perf: times every handler ns.Listen routes, the Perf.Fn tickers and the probes, and reads Scarlet's
--- memory once a minute out of combat (a reading walks every addon). Stop puts the plain handlers back. The numbers
--- stay in memory for Perf.Report; nothing is written to ScarletDB.
function Perf.Start()
    if Perf.on then return true end
    if type(profilestop) ~= "function" then return false end
    wipe(rows)
    wipe(extra)
    wipe(extraEvents)
    wipe(spikes)
    spikeMin, skipped, combatTime, instTime, instKind = 0, 0, 0, 0, nil
    for _, l in ipairs(listeners) do
        l.rows = {}
        l.frame:SetScript("OnEvent", Timed(l))
    end
    for _, p in ipairs(probes) do
        local fn = p.tbl[p.key]
        if type(fn) == "function" then
            p.orig, p.wrapped = fn, Wrap(p.label, fn)
            p.tbl[p.key] = p.wrapped
        end
    end
    startedAt, stoppedAt = GetTime(), nil
    combatAt = InCombatLockdown() and startedAt or nil
    instAt = nil
    ReadInstance(startedAt)
    startKB, startHeap = AddonKB(), collectgarbage("count")
    wipe(memT)
    wipe(memKB)
    if startKB then memT[1], memKB[1] = 0, startKB end
    memTicker = C_Timer.NewTicker(MEM_EVERY, ReadMemoryOutOfCombat)
    Perf.on = true
    return true
end

function Perf.Stop()
    if not Perf.on then return end
    Perf.on = false
    if memTicker then
        memTicker:Cancel()
        memTicker = nil
    end
    stoppedAt = GetTime()
    if combatAt then combatTime, combatAt = combatTime + stoppedAt - combatAt, nil end
    if instAt then instTime, instAt = instTime + stoppedAt - instAt, nil end
    for _, l in ipairs(listeners) do l.frame:SetScript("OnEvent", l.plain) end
    for _, p in ipairs(probes) do
        -- Leave it alone if another addon replaced our wrapper meanwhile.
        if p.wrapped and p.tbl[p.key] == p.wrapped then p.tbl[p.key] = p.orig end
        p.orig, p.wrapped = nil, nil
    end
end

local BOOT_TAIL = 2

local function BootTimed(l)
    local handlers, label, byEvent = l.handlers, l.label, {}
    local guarded, report = ns.Guarded, ns.Report
    return function(_, event, ...)
        local t0 = profilestop()
        ---@diagnostic disable-next-line: redundant-parameter
        if guarded then xpcall(handlers[event], report, ...) else handlers[event](...) end
        local dt = profilestop() - t0
        local row = byEvent[event]
        if not row then
            row = { name = label .. ":" .. event, calls = 0, total = 0, max = 0 }
            byEvent[event] = row
            bootRows[#bootRows + 1] = row
        end
        NoteBoot(row, dt)
    end
end

local function EndBoot()
    booting = false
    if Perf.on then return end
    for _, l in ipairs(listeners) do l.frame:SetScript("OnEvent", l.plain) end
end

local bootFrame = CreateFrame("Frame")
bootFrame:RegisterEvent("ADDON_LOADED")
bootFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
bootFrame:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" then
        if name == ADDON and bootStart and profilestop() >= bootStart then bootFilesMs = profilestop() - bootStart end
        return
    end
    self:UnregisterAllEvents()
    After(BOOT_TAIL, EndBoot)
end)

-- Seconds the last run covered, nil before the first.
function Perf.Seconds()
    if not (stoppedAt or Perf.on) then return nil end
    return (stoppedAt or GetTime()) - startedAt
end

local SUMMARY_TOP = 3

local function ClientRecentMs()
    local prof, enum = _G.C_AddOnProfiler, _G.Enum and _G.Enum.AddOnProfilerMetric
    local metric = type(enum) == "table" and enum.RecentAverageTime
    if not (prof and prof.GetAddOnMetric and metric) then return nil end
    local ok, v = pcall(prof.GetAddOnMetric, ADDON, metric)
    if ok and type(v) == "number" then return v end
end

--- Fills out with the numbers the live /scarlet perf popup shows and returns it, or nil before the first run:
--- seconds, calls, ms (handler time), the SUMMARY_TOP rows with the most time in out.top, the slowest call,
--- the latest memory reading against the first, and the client's recent ms a frame. out and out.top are reused.
function Perf.Summary(out)
    local secs = Perf.Seconds()
    if not secs then return nil end
    local top = out.top or {}
    out.top = top
    wipe(top)
    local calls, ms = 0, 0
    for i = 1, #rows do
        local row = rows[i]
        if row.calls > 0 then
            calls = calls + row.calls
            ms = ms + row.outermostTotal
            local slot = #top + 1
            while slot > 1 and row.total > top[slot - 1].total do
                if slot <= SUMMARY_TOP then top[slot] = top[slot - 1] end
                slot = slot - 1
            end
            if slot <= SUMMARY_TOP then top[slot] = row end
        end
    end
    out.on, out.seconds, out.calls, out.ms = Perf.on, secs, calls, ms
    out.spike = spikes[1]
    out.startKB, out.kb = startKB, memKB[#memKB]
    out.frameMs = ClientRecentMs()
    return out
end

local function ClientMetrics()
    local prof, enum = _G.C_AddOnProfiler, _G.Enum and _G.Enum.AddOnProfilerMetric
    if not (prof and prof.GetAddOnMetric and type(enum) == "table") then return end
    local names = {}
    for name in pairs(enum) do names[#names + 1] = name end
    table.sort(names)
    local out = {}
    for _, name in ipairs(names) do
        local ok, v = pcall(prof.GetAddOnMetric, ADDON, enum[name])
        if ok and type(v) == "number" then out[#out + 1] = format("%s %.2f", name, v) end
    end
    return #out > 0 and concat(out, ", ") or nil
end

local function ByTotal(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return a.name < b.name
end

-- The report as plain text for pasting into a chat. It holds counts and times and names of
-- handlers, never a player, guild, chat or item name.
function Perf.Report()
    local secs = Perf.Seconds()
    if not secs then return nil end
    local now = stoppedAt or GetTime()
    local out = {}
    local version, build, _, toc = GetBuildInfo()
    out[#out + 1] = format("Scarlet %s profile, client %s build %s, interface %s", ns.VERSION, tostring(version),
        tostring(build), tostring(toc))
    local combat = combatTime + (combatAt and now - combatAt or 0)
    local inst = instTime + (instAt and now - instAt or 0)
    out[#out + 1] = format("ran %.1f s%s, combat %.1f s, instance %.1f s%s", secs, Perf.on and " (still running)" or "",
        combat, inst, instKind and (" (" .. instKind .. ")") or "")

    local list, handlerMs, calls = {}, 0, 0
    for _, row in ipairs(rows) do
        if row.calls > 0 then
            list[#list + 1] = row
            calls = calls + row.calls
            handlerMs = handlerMs + row.outermostTotal
        end
    end
    table.sort(list, ByTotal)
    out[#out + 1] = format("timed %d calls, %.1f ms in total, %.2f ms per second of play", calls, handlerMs,
        secs > 0 and handlerMs / secs or 0)
    if skipped > 0 then out[#out + 1] = format("skipped %d calls (another addon reset the timer)", skipped) end

    out[#out + 1] = ""
    out[#out + 1] = "handlers by total time:"
    local shown = math.min(#list, MAX_ROWS)
    for i = 1, shown do
        local r = list[i]
        out[#out + 1] = format("%s  calls %d  total %.2f ms  avg %.1f us  max %.2f ms", r.name, r.calls, r.total,
            r.total / r.calls * 1000, r.max)
    end
    if #list > shown then
        local rest = 0
        for i = shown + 1, #list do rest = rest + list[i].total end
        out[#out + 1] = format("%d more handlers, %.2f ms in total", #list - shown, rest)
    end

    out[#out + 1] = ""
    out[#out + 1] = "slowest single calls:"
    for i, s in ipairs(spikes) do
        out[#out + 1] = format("%d. %.2f ms  %s  at %.1f s", i, s.dt, s.name, s.at)
    end

    out[#out + 1] = ""
    out[#out + 1] = "loading, the last login or /reload:"
    if bootFilesMs then
        out[#out + 1] = format("from Core.lua loading to Scarlet's ADDON_LOADED (its files and saved data): %.1f ms",
            bootFilesMs)
    end
    local bootList, bootMs, bootCalls = {}, 0, 0
    for _, row in ipairs(bootRows) do
        bootList[#bootList + 1] = row
        bootMs, bootCalls = bootMs + row.total, bootCalls + row.calls
    end
    table.sort(bootList, ByTotal)
    out[#out + 1] = format("event handlers until %d s after entering the world: %d calls, %.1f ms%s", BOOT_TAIL,
        bootCalls, bootMs, booting and " (still loading)" or "")
    for i = 1, math.min(#bootList, BOOT_ROWS) do
        local r = bootList[i]
        out[#out + 1] = format("%s  calls %d  total %.2f ms  max %.2f ms", r.name, r.calls, r.total, r.max)
    end

    out[#out + 1] = ""
    out[#out + 1] = "memory:"
    local kb, heap = AddonKB(), collectgarbage("count")
    if kb and startKB then
        out[#out + 1] = format("Scarlet: %.0f KB at start, %.0f KB now (%+.0f KB)", startKB, kb, kb - startKB)
    elseif kb then
        out[#out + 1] = format("Scarlet: %.0f KB now", kb)
    else
        out[#out + 1] = "Scarlet: this client has no GetAddOnMemoryUsage"
    end
    out[#out + 1] = format("Lua heap, all addons: %.0f KB at start, %.0f KB now (%+.0f KB)", startHeap, heap,
        heap - startHeap)
    local n = #memKB
    if n > 0 then
        out[#out + 1] = format("Scarlet KB once a minute out of combat, %d readings from %.0f min:", n, memT[1] / 60)
        local line = {}
        for i = 1, n do
            line[#line + 1] = format("%.0f", memKB[i])
            if #line == 12 or i == n then
                out[#out + 1] = "  " .. concat(line, " ")
                wipe(line)
            end
        end
    end
    if n >= 6 then
        local half = floor(n / 2)
        local low1, low2 = memKB[1], memKB[half + 1]
        for i = 2, half do low1 = min(low1, memKB[i]) end
        for i = half + 2, n do low2 = min(low2, memKB[i]) end
        out[#out + 1] = format("lowest reading, first half %.0f KB, second half %.0f KB (%+.0f KB). A reading includes "
            .. "garbage not yet collected, so steady growth shows as rising lowest readings.", low1, low2, low2 - low1)
    end
    local client = ClientMetrics()
    if client then
        out[#out + 1] = ""
        out[#out + 1] = "client profiler, Scarlet: " .. client
    end

    out[#out + 1] = ""
    out[#out + 1] = "not timed: clicks and other scripts on Scarlet's windows and the Loot HUD (opening and refreshing "
        .. "the window are timed), and timers scheduled before profiling started. Rows named file:timer@line are "
        .. "delayed callbacks by the line that scheduled them; file:hook name are hooks on game functions; "
        .. "Defer:key is work held until combat ended. A call made inside another timed call (Core:Seal, "
        .. "XPBar:Draw, a hook Scarlet itself sets off) has its own row and counts once in the total."
    return concat(out, "\n")
end

-- Route each event to handlers[event] and register every event the client
-- knows. Unknown events are skipped, so one bad name never breaks loading.
-- label names the file in the profiler's rows. lazy is a set of events left unregistered here:
-- the file registers them itself while it has a use for them.
function ns.Listen(frame, handlers, label, lazy)
    local plain = function(_, event, ...) handlers[event](...) end
    if ns.Guarded then
        local report = ns.Report
        ---@diagnostic disable-next-line: redundant-parameter
        plain = function(_, event, ...) xpcall(handlers[event], report, ...) end
    end
    local l = { label = label or "?", frame = frame, handlers = handlers, plain = plain }
    listeners[#listeners + 1] = l
    if Perf.on then
        l.rows = {}
        frame:SetScript("OnEvent", Timed(l))
    elseif booting and bootStart then
        frame:SetScript("OnEvent", BootTimed(l))
    else
        frame:SetScript("OnEvent", plain)
    end
    local valid = C_EventUtils and C_EventUtils.IsEventValid
    for event in pairs(handlers) do
        if (not lazy or not lazy[event]) and (not valid or valid(event)) then
            if UNIT_EVENTS[event] then
                frame:RegisterUnitEvent(event, "player")
            else
                frame:RegisterEvent(event)
            end
        end
    end
end

local combatQueue = CreateFrame("Frame")
local deferKeys, deferFns, drainKeys, drainFns = {}, {}, {}, {}

local function DrainCombatQueue()
    combatQueue:UnregisterEvent("PLAYER_REGEN_ENABLED")
    local keys, fns = deferKeys, deferFns
    deferKeys, deferFns, drainKeys, drainFns = drainKeys, drainFns, keys, fns
    for i = 1, #keys do
        local key = keys[i]
        local fn = fns[key]
        keys[i], fns[key] = nil, nil
        if Perf.on then
            local label = "Defer:" .. tostring(key)
            local row = extra[label]
            if not row then
                row = NewRow(label)
                extra[label] = row
            end
            local outermost = OpenSpanIsOutermost()
            local t0 = profilestop()
            xpcall(fn, ns.Report)
            Note(row, profilestop() - t0, outermost)
        else
            xpcall(fn, ns.Report)
        end
    end
end

-- guardrails-allow: regen-deferral by owner: the combat queue that every deferral goes through
ns.Listen(combatQueue, { PLAYER_REGEN_ENABLED = DrainCombatQueue }, "Core", { PLAYER_REGEN_ENABLED = true })

--- Runs fn once combat ends. A later Defer with the same key replaces fn and keeps its place; fn may Defer again for
--- the next combat end. Callers check InCombatLockdown() first: a Defer made out of combat waits for the next fight.
function ns.Defer(key, fn)
    if deferFns[key] == nil then
        deferKeys[#deferKeys + 1] = key
        -- guardrails-allow: regen-deferral by owner: the combat queue registers only while an entry waits
        if #deferKeys == 1 then combatQueue:RegisterEvent("PLAYER_REGEN_ENABLED") end
    end
    deferFns[key] = fn
end

local MAIL_INFO = _G.Enum and _G.Enum.PlayerInteractionType and _G.Enum.PlayerInteractionType.MailInfo or 17

local function DispatchMailClosed(_, _, kind)
    if not (ns.Plain(kind) and kind == MAIL_INFO) then return end
    for _, l in ipairs(listeners) do
        if l.handlers.MAIL_CLOSED then l.frame:GetScript("OnEvent")(l.frame, "MAIL_CLOSED") end
    end
end

local mailCloser = CreateFrame("Frame")
if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid("PLAYER_INTERACTION_MANAGER_FRAME_HIDE") then
    mailCloser:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
end
mailCloser:SetScript("OnEvent", DispatchMailClosed)

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffff2d55Scarlet|r " .. msg)
end
