---@class DungeonBoss
---@field name string?
---@field kills integer
---@field wipes integer
---@field best number? seconds of the fastest kill
---@field split number? fewest seconds into any run at its kill

---@class DungeonBest
---@field s number inside seconds of the run that set DungeonRecord.best
---@field at table<integer, number> seconds into that run at each boss kill, by encounter id
---@field t integer the start of that run, DungeonRun.t

---@class DungeonRun
---@field t integer start, epoch seconds
---@field s number seconds inside
---@field b integer bosses killed
---@field d integer deaths
---@field u integer epoch seconds of the last event
---@field k table<integer, true>? encounter ids killed, kept on the newest run only
---@field at table<integer, number>? seconds into the run at each boss kill, by encounter id
---@field x number? experience gained inside
---@field g number? copper earned inside
---@field ref DungeonBest? the record's pb when the run began, kept on the newest run only
---@field sm true? the summary card was shown for this run
---@field hid true? the player hid the split timer for this run

---@class DungeonRecord
---@field name string? the instance's name as the client gave it
---@field runs integer
---@field secs number seconds inside
---@field best number? fewest inside seconds of a run that killed Dg.Needed bosses
---@field pb DungeonBest? the run that set best
---@field last integer? epoch seconds of the last event inside
---@field deaths integer
---@field bosses table<integer, DungeonBoss>? by encounter id
---@field npcs table<integer, integer>? kills by npc id
---@field nm table<integer, string>? names by npc id
---@field loot table<integer, integer>? counts by item id, first reads of corpses and objects only
---@field places integer[]? npc id, x, y, z for each kill, oldest first; x, y, z are world yards times 10, z 0 when none
---@field recent DungeonRun[]? newest first

local _, ns = ...

local type, pairs, time, min, max = type, pairs, time, math.min, math.max
local tinsert, tremove = table.insert, table.remove

local INSTANCES, BOSSES, NPCS, LOOT, PLACES, RECENT = 80, 40, 300, 300, 400, 8
local SAME_KILL_SECS = 5
local FULL_SHARE = 0.75

local Dg = {}
ns.Dg = Dg
Dg.RECENT = RECENT
Dg.version = 0

local inside, since, lastKill = nil, nil, {}

local function Touch() Dg.version = Dg.version + 1 end

local function Table(owner, key)
    local t = owner[key]
    if type(t) ~= "table" then t = {}; owner[key] = t end
    return t
end

local function Count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

local function Copy(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end

local function Records()
    local ch = ns.char
    if not ch or ns.opt.paused then return end
    return Table(ch, "dg")
end

local function Record(inst, create)
    local all = Records()
    if not all or type(inst) ~= "number" then return end
    local rec = all[inst]
    if type(rec) ~= "table" then
        if not create or Count(all) >= INSTANCES then return end
        rec = { runs = 0, secs = 0, deaths = 0 }
        all[inst] = rec
    end
    return rec
end

local function Current()
    if not inside then return end
    local rec = Record(inside)
    return rec, rec and type(rec.recent) == "table" and rec.recent[1] or nil
end

local bestHooks = {}

--- Calls fn(inst, secs) when a run lowers the best time of a dungeon, the first one included.
function Dg.OnBest(fn) bestHooks[#bestHooks + 1] = fn end

--- Bosses a run must kill to count as the dungeon done: three quarters of the game's list, of one wing's share when the id holds several.
function Dg.Needed(inst)
    local data = ns.DUNGEONS and ns.DUNGEONS[inst]
    if not data or #data.bosses == 0 then return nil end
    local share = #data.bosses
    if data.wings then share = math.ceil(share / #data.wings) end
    return max(1, math.ceil(share * FULL_SHARE))
end

local function Bank()
    local rec, run = Current()
    if not rec or not since then return end
    local now = GetTime()
    local d = now - since
    since = now
    if d <= 0 then return end
    rec.secs = rec.secs + d
    rec.last = time()
    if run then run.s, run.u = run.s + d, time() end
end

local function StartRun(rec, name)
    rec.runs = rec.runs + 1
    local recent = Table(rec, "recent")
    if recent[1] then recent[1].k, recent[1].ref = nil, nil end
    local ref = rec.pb or (rec.best and { s = rec.best, at = {} }) or nil
    tinsert(recent, 1, { t = time(), s = 0, b = 0, d = 0, u = time(), k = {}, ref = ref })
    while #recent > RECENT do tremove(recent) end
    if name then rec.name = name end
end

--- Z: the area changed. name is the instance's name, kind its instanceType, inst its instanceMapID.
function Dg.Zone(name, kind, inst)
    Bank()
    Touch()
    inside, since = nil, nil
    if (kind ~= "party" and kind ~= "raid") or type(inst) ~= "number" then return end
    local rec = Record(inst, true)
    if not rec then return end
    local run = type(rec.recent) == "table" and rec.recent[1] or nil
    local same = run and ns.char.dgLast == inst and time() - (run.u or 0) < ns.Ov.RUN_GAP
    if not same then StartRun(rec, name) end
    ns.char.dgLast = inst
    if name and not rec.name then rec.name = name end
    inside, since = inst, GetTime()
    rec.last = time()
end

--- K: a creature died while you were inside.
function Dg.Kill(npcID, name)
    local rec = Current()
    if not rec or type(npcID) ~= "number" then return end
    Bank()
    Touch()
    local npcs = Table(rec, "npcs")
    if npcs[npcID] or Count(npcs) < NPCS then npcs[npcID] = (npcs[npcID] or 0) + 1 end
    local names = Table(rec, "nm")
    if name and not names[npcID] and Count(names) < NPCS then names[npcID] = name end
end

--- KP: where you stood when it died.
function Dg.Place(npcID, x, y, z)
    local rec = Current()
    if not rec then return end
    Touch()
    local places = Table(rec, "places")
    while #places > (PLACES - 1) * 4 do
        for _ = 1, 4 do tremove(places, 1) end
    end
    places[#places + 1], places[#places + 2], places[#places + 3], places[#places + 4] = npcID, x, y, z or 0
end

--- E 0 and BOSS_KILL: an encounter ended. secs is the fight's length when the client gave it.
function Dg.Boss(id, name, success, secs)
    local rec, run = Current()
    if not rec or type(id) ~= "number" then return end
    Bank()
    Touch()
    local bosses = Table(rec, "bosses")
    local boss = bosses[id]
    if not boss then
        if Count(bosses) >= BOSSES then return end
        boss = { name = name, kills = 0, wipes = 0 }
        bosses[id] = boss
    end
    if name and not boss.name then boss.name = name end
    if not success then
        boss.wipes = boss.wipes + 1
        return
    end
    local now = GetTime()
    if lastKill[id] and now - lastKill[id] < SAME_KILL_SECS then
        if type(secs) == "number" and (not boss.best or secs < boss.best) then boss.best = secs end
        return
    end
    lastKill[id] = now
    boss.kills = boss.kills + 1
    if type(secs) == "number" and (not boss.best or secs < boss.best) then boss.best = secs end
    if not run then return end
    local killed, at = Table(run, "k"), Table(run, "at")
    if not killed[id] then
        killed[id] = true
        run.b = run.b + 1
        at[id] = run.s
        boss.split = boss.split and min(boss.split, run.s) or run.s
    end
    local needed = Dg.Needed(inside)
    if not (needed and run.b >= needed) then return end
    if not rec.best or run.s < rec.best then
        rec.best = run.s
        rec.pb = { s = run.s, at = Copy(at), t = run.t }
        for i = 1, #bestHooks do bestHooks[i](inside, rec.best) end
    elseif rec.pb and rec.pb.t == run.t then
        rec.pb.at = Copy(at)
    end
end

--- D: you died.
function Dg.Death()
    local rec, run = Current()
    if not rec then return end
    Bank()
    Touch()
    rec.deaths = rec.deaths + 1
    if run then run.d = run.d + 1 end
end

--- LO: items from a first read of a corpse or object. items is the line's list, "itemID" or "itemIDxcount" separated by commas.
function Dg.Loot(items)
    local rec = Current()
    if not rec or type(items) ~= "string" then return end
    Touch()
    local loot = Table(rec, "loot")
    for token in items:gmatch("[^,]+") do
        local id, n = token:match("^(%d+)x?(%d*)$")
        id = tonumber(id)
        if id and (loot[id] or Count(loot) < LOOT) then loot[id] = (loot[id] or 0) + (tonumber(n) or 1) end
    end
end

--- The record of one instance, or nil. Banks the time up to now first, so the window shows a running visit.
function Dg.Get(inst)
    if inst == inside then Bank() end
    local ch = ns.char
    local all = ch and ch.dg
    return type(all) == "table" and all[inst] or nil
end

--- Recording pauses (on) or resumes: the time inside is banked up to the pause, and the paused time is never counted.
function Dg.Pause(on)
    if on then
        Bank()
    elseif since then
        since = GetTime()
    end
end

--- The instance you are in, its record and its newest run, with the time inside banked up to now. Nothing outside one.
function Dg.Live()
    local rec, run = Current()
    if not (rec and run) then return end
    Bank()
    return inside, rec, run
end

--- The instance map ids with a record, as a list.
function Dg.Ids(out)
    local ch = ns.char
    local all = ch and ch.dg
    for i = #out, 1, -1 do out[i] = nil end
    if type(all) == "table" then
        for id, rec in pairs(all) do
            if type(rec) == "table" then out[#out + 1] = id end
        end
    end
    return out
end

--- PLAYER_LOGOUT: bank the time inside.
function Dg.Flush()
    Bank()
end

ns.Tap("X", function(amount)
    local gained = tonumber(amount)
    local _, run = Current()
    if gained and gained > 0 and run then run.x = (run.x or 0) + gained end
end)

ns.Tap("M", function(copper, transfer)
    local change = tonumber(copper)
    local _, run = Current()
    if not (change and run) then return end
    local earned = change - (tonumber(transfer) or 0)
    if earned > 0 then run.g = (run.g or 0) + earned end
end)
