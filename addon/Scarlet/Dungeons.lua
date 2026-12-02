---@class DungeonBoss
---@field name string?
---@field kills integer
---@field wipes integer
---@field best number? seconds of the fastest kill
---@field split number? fewest seconds into any run at its kill

---@class DungeonBest
---@field s number inside seconds of the run that set the record
---@field at table<integer, number> seconds into that run at each boss kill, by encounter id
---@field t integer the start of that run, DungeonRun.t

---@class DungeonRare
---@field name string?
---@field spotted true?
---@field killed true?

---@class BossWipes
---@field c integer wipes on the boss in this run
---@field hp number? the lowest health percent the boss was left at

---@class RunCombat
---@field dmg number?
---@field heal number?
---@field intr number?
---@field disp number?
---@field avoid number?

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
---@field ref DungeonBest? the wing's or dungeon's pb when the run began, kept on the newest run only
---@field sm true? the summary card was shown for this run
---@field hid true? the player hid the split timer for this run
---@field closed true? an instance reset ended the run
---@field e number? elapsed inside seconds at the latest re-entry from outside
---@field mixed true? manual wing switch happened after bosses were killed
---@field w string? the wing the run is in
---@field ws integer? how the wing was set: 1 default, 2 found from where the player is, 3 picked by the player
---@field mk integer? creatures that died to the group, counted with or without their ids
---@field mobsByNpc table<integer, integer>? creatures recovered by npc id
---@field rares table<integer|string, DungeonRare>? rare spawns met
---@field rareSpotted integer? rare spawns seen whose identity the client withheld
---@field wipes integer? group wipes on bosses
---@field bossWipes table<integer, BossWipes>? by encounter id
---@field bossDur table<integer, number>? seconds each boss fight lasted, by encounter id
---@field lv number? copper the looted items are worth
---@field combat RunCombat? damage, healing, interrupts, dispels and avoidable damage taken
---@field subzones string[]? the subzones visited, in order

---@class DungeonRecord
---@field name string? the instance's name as the client gave it
---@field runs integer
---@field secs number seconds inside
---@field best number? fewest inside seconds of a run that killed Dg.Needed bosses, for a dungeon with no wings
---@field pb DungeonBest? the run that set best
---@field wingPb table<string, DungeonBest>? the fastest qualifying run of each wing
---@field last integer? epoch seconds of the last event inside
---@field deaths integer
---@field bosses table<integer, DungeonBoss>? by encounter id
---@field npcs table<integer, integer>? kills by npc id
---@field nm table<integer, string>? names by npc id
---@field loot table<integer, integer>? counts by item id, first reads of corpses and objects only
---@field places integer[]? npc id, x, y, z for each kill, oldest first; x, y, z are world yards times 10, z 0 when none
---@field recent DungeonRun[]? newest first

---@class DungeonRareEntry
---@field key integer|string
---@field name string
---@field npc integer?
---@field id integer? encounter id, when the game lists it as a boss
---@field display integer?
---@field wing string?

---@class DungeonQuest
---@field title string
---@field questID integer
---@field objectives { text: string, done: boolean }[]
---@field bosses table<integer, true> encounter ids named in the objectives

local _, ns = ...

local type, pairs, ipairs, pcall, time, min, max = type, pairs, ipairs, pcall, time, math.min, math.max
local tinsert, tremove = table.insert, table.remove
local GetTime = GetTime
local Plain = ns.Plain

local INSTANCES, BOSSES, NPCS, LOOT, PLACES, RECENT = 80, 40, 300, 300, 400, 8
local RECOVERED, RARES, SUBZONES = 80, 24, 24
local SAME_KILL_SECS = 5
local FULL_SHARE = 0.75
local QUEST_REFRESH = 20
local UNNAMED_RARE_GAP = 90
local DEFAULT, FOUND, PICKED = 1, 2, 3
local COMBAT_FIELD = { d = "dmg", h = "heal", i = "intr", x = "disp", v = "avoid" }
local EMPTY = {}

local Dg = {}
ns.Dg = Dg
Dg.RECENT = RECENT
Dg.version = 0

local inside, since, lastKill = nil, nil, {}
local lastSub, lastUnnamedRare = nil, -UNNAMED_RARE_GAP
local evidence = setmetatable({}, { __mode = "k" })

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

local function Norm(name)
    return (name:lower():gsub("[^%w]", ""))
end
Dg.Norm = Norm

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

local catalogs = {}

local function Catalog(inst)
    local c = catalogs[inst]
    if c ~= nil then return c or nil end
    local data = ns.DUNGEONS and ns.DUNGEONS[inst]
    if not data then
        catalogs[inst] = false
        return nil
    end
    c = {
        data = data, winged = type(data.wings) == "table" and #data.wings > 1,
        byId = {}, byName = {}, all = {}, byWing = {}, wingByName = {}, wingBySub = {},
        rares = {}, rareByNpc = {}, rareByName = {}, rareById = {}, raresByWing = {},
    }
    for _, w in ipairs(data.wings or EMPTY) do
        c.wingByName[Norm(w.name)] = w
        if w.short then c.wingByName[Norm(w.short)] = w end
        for _, sub in ipairs(w.subzones or EMPTY) do c.wingBySub[Norm(sub)] = w.name end
    end
    local function AddRare(entry)
        c.rares[#c.rares + 1] = entry
        if entry.npc then c.rareByNpc[entry.npc] = entry end
        c.rareByName[Norm(entry.name)] = entry
        if entry.id then c.rareById[entry.id] = entry end
    end
    for _, r in ipairs(data.rares or EMPTY) do
        AddRare({ key = r.npc or ("n:" .. Norm(r.name)), name = r.name, npc = r.npc, wing = r.wing })
    end
    for _, b in ipairs(data.bosses) do
        c.byId[b.id] = b
        c.byName[Norm(b.name)] = b
        if b.rare then
            AddRare({ key = b.npc or ("e:" .. b.id), name = b.name, npc = b.npc, id = b.id, display = b.display, wing = b.wing })
        else
            c.all[#c.all + 1] = b
            if b.wing then
                local list = c.byWing[b.wing]
                if not list then list = {}; c.byWing[b.wing] = list end
                list[#list + 1] = b
            end
        end
    end
    catalogs[inst] = c
    return c
end

local function FindBoss(c, id, name)
    if not c then return end
    local b = c.byId[id]
    if b then return b end
    if type(name) == "string" then return c.byName[Norm(name)] end
end

--- The game's data for an instance map id, or nil.
function Dg.Data(inst)
    local c = Catalog(inst)
    return c and c.data or nil
end

--- The wings of an instance, nil when it has one wing.
function Dg.Wings(inst)
    local c = Catalog(inst)
    return c and c.winged and c.data.wings or nil
end

--- A wing's table by its name or short name.
function Dg.WingNamed(inst, name)
    local c = Catalog(inst)
    return c and type(name) == "string" and c.wingByName[Norm(name)] or nil
end

--- The bosses to kill in a wing in the game's order: every boss when the dungeon has one wing or wing is nil.
function Dg.WingBosses(inst, wing)
    local c = Catalog(inst)
    if not c then return EMPTY end
    if not c.winged or not wing then return c.all end
    return c.byWing[wing] or EMPTY
end

local wingRares = {}

--- The rare spawns of a wing: the data's rares and the bosses the game marks rare, each as { key, name, npc, id, display, wing }.
function Dg.WingRares(inst, wing)
    local c = Catalog(inst)
    if not c then return EMPTY end
    if not c.winged or not wing then return c.rares end
    local cacheKey = inst .. ":" .. wing
    local list = wingRares[cacheKey]
    if not list then
        list = {}
        for _, r in ipairs(c.rares) do
            if not r.wing or r.wing == wing then list[#list + 1] = r end
        end
        wingRares[cacheKey] = list
    end
    return list
end

--- The catalog boss a received encounter matches, by id first and then by name.
function Dg.FindBoss(inst, id, name)
    return FindBoss(Catalog(inst), id, name)
end

--- The saved record of a catalog boss in a dungeon record: by encounter id, else by name.
function Dg.BossRecord(rec, boss)
    local list = type(rec) == "table" and rec.bosses
    if type(list) ~= "table" or not boss then return nil end
    local hit = list[boss.id]
    if hit then return hit end
    local key = Norm(boss.name)
    for _, b in pairs(list) do
        if type(b) == "table" and type(b.name) == "string" and Norm(b.name) == key then return b end
    end
end

local bestHooks = {}

--- Calls fn(inst, secs) when a run lowers the best time of a dungeon or wing, the first one included.
function Dg.OnBest(fn) bestHooks[#bestHooks + 1] = fn end

--- Bosses a run must kill to count as the dungeon done: three quarters of the bosses of the wing, or of the dungeon when it has one.
function Dg.Needed(inst, wing)
    local list = Dg.WingBosses(inst, wing)
    if #list == 0 then return nil end
    return max(1, math.ceil(#list * FULL_SHARE))
end

--- The best qualifying run of a wing, or of a dungeon without wings. With no wing given for a dungeon with wings, the fastest of them.
function Dg.Pb(rec, wing)
    if type(rec) ~= "table" then return nil end
    if wing then return rec.wingPb and rec.wingPb[wing] or nil end
    local best = rec.pb
    for _, p in pairs(rec.wingPb or EMPTY) do
        if not best or p.s < best.s then best = p end
    end
    return best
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

local function RefFor(rec, run, wing)
    if wing then
        local pb = rec.wingPb and rec.wingPb[wing]
        if pb and pb.t ~= run.t then return pb end
        return nil
    end
    return rec.pb or (rec.best and { s = rec.best, at = {} }) or nil
end

local function SetWing(rec, run, wing, source)
    local c = Catalog(inside)
    if not (c and c.winged) then return false end
    local w = c.wingByName[Norm(wing)]
    if not w then return false end
    if source < (run.ws or 0) then return false end
    run.ws = source
    if run.w == w.name then return true end
    if source == PICKED and run.b > 0 then run.mixed = true end
    run.w = w.name
    run.ref = RefFor(rec, run, w.name)
    Touch()
    return true
end

local function StartRun(rec, name, carry, elapsed)
    rec.runs = rec.runs + 1
    local recent = Table(rec, "recent")
    if recent[1] then recent[1].k, recent[1].ref = nil, nil end
    local run = { t = time(), s = elapsed or 0, b = 0, d = 0, u = time(), k = {} }
    tinsert(recent, 1, run)
    while #recent > RECENT do tremove(recent) end
    if name then rec.name = name end
    local c = Catalog(inside)
    if c and c.winged then
        if carry and carry.w then
            run.w, run.ws = carry.w, carry.ws
            run.ref = RefFor(rec, run, run.w)
        end
    else
        run.ref = RefFor(rec, run, nil)
    end
    return run
end

local function SplitAtReentry(rec, run, wing, source)
    local cut = run.e or run.s
    local elapsed = max(0, run.s - cut)
    run.s = cut
    run.closed = true
    local fresh = StartRun(rec, nil, nil, elapsed)
    if wing then SetWing(rec, fresh, wing, source or FOUND) end
    ns.char.dgLast = inside
    return fresh
end

local function Settle(rec, run)
    local c = Catalog(inside)
    if not (c and c.winged) then return end
    if lastSub and c.wingBySub[lastSub] then SetWing(rec, run, c.wingBySub[lastSub], FOUND) end
    if not run.w then SetWing(rec, run, c.data.wings[1].name, DEFAULT) end
end

local function NoteSubzone(run, sub)
    local list = Table(run, "subzones")
    for i = 1, #list do
        if list[i] == sub then return end
    end
    if #list < SUBZONES then list[#list + 1] = sub end
end

--- Z: the area changed. name is the instance's name, kind its instanceType, inst its instanceMapID.
function Dg.Zone(name, kind, inst)
    Bank()
    Touch()
    local wasInside = inside
    inside, since = nil, nil
    if (kind ~= "party" and kind ~= "raid") or type(inst) ~= "number" then return end
    local rec = Record(inst, true)
    if not rec then return end
    local run = type(rec.recent) == "table" and rec.recent[1] or nil
    local same = run and not run.closed and ns.char.dgLast == inst and time() - (run.u or 0) < ns.Ov.RUN_GAP
    inside = inst
    if not same then
        run = StartRun(rec, name)
    elseif wasInside ~= inst then
        run.e = run.s
    end
    ns.char.dgLast = inst
    if name and not rec.name then rec.name = name end
    since = GetTime()
    rec.last = time()
    Settle(rec, run)
end

--- Z: the subzone changed. It names the wing when it is one of a wing's areas, and is kept on the run.
function Dg.Subzone(sub)
    if not Plain(sub) or type(sub) ~= "string" or sub == "" or sub == "?" then
        lastSub = nil
        return
    end
    lastSub = Norm(sub)
    local rec, run = Current()
    if not (rec and run) then return end
    local c = Catalog(inside)
    local foundWing = c and c.winged and c.wingBySub[lastSub]
    if foundWing and c.data.separateWings and run.w and run.w ~= foundWing and (run.b > 0 or (run.e and run.e > 0)) then
        run = SplitAtReentry(rec, run, foundWing, FOUND)
    elseif foundWing then
        SetWing(rec, run, foundWing, FOUND)
    end
    NoteSubzone(run, sub)
    Touch()
end

--- The player picked a wing for the run in progress. True when it was taken.
function Dg.SetWing(wing)
    local rec, run = Current()
    if not (rec and run and type(wing) == "string") then return false end
    return SetWing(rec, run, wing, PICKED)
end

--- Picks the next wing of the dungeon you are in, wrapping around. Returns its name.
function Dg.NextWing()
    local rec, run = Current()
    local wings = Dg.Wings(inside)
    if not (rec and run and wings) then return nil end
    local at = 0
    for i, w in ipairs(wings) do
        if w.name == run.w then at = i end
    end
    local nextWing = wings[at % #wings + 1]
    SetWing(rec, run, nextWing.name, PICKED)
    return nextWing.name
end

--- IX: the instances were reset. The run in progress ends; coming in again starts a new one.
function Dg.Reset()
    local ch = ns.char
    if not ch or inside then return end
    local last = ch.dgLast
    local rec = type(last) == "number" and Record(last) or nil
    local run = rec and type(rec.recent) == "table" and rec.recent[1] or nil
    if run then run.closed = true end
    ch.dgLast = nil
    Touch()
end

local function Evidence(run)
    local e = evidence[run]
    if not e then
        e = { k = {}, l = {}, e = {} }
        evidence[run] = e
    end
    return e
end

local function Recount(run, npc)
    local ev = Evidence(run)
    local n = max(ev.k[npc] or 0, ev.l[npc] or 0, ev.e[npc] or 0)
    local by = Table(run, "mobsByNpc")
    local had = by[npc]
    if n > (had or 0) and (had or Count(by) < RECOVERED) then by[npc] = n end
end

--- The creatures that died in a run: the larger of the deaths counted and the creatures recovered from loot and the damage meter.
function Dg.Mobs(run)
    if type(run) ~= "table" then return 0 end
    local sum = 0
    for _, n in pairs(run.mobsByNpc or EMPTY) do sum = sum + n end
    return max(run.mk or 0, sum)
end

local function MarkRare(run, entry, state)
    local rares = Table(run, "rares")
    local r = rares[entry.key]
    if type(r) ~= "table" then
        if Count(rares) >= RARES then return end
        r = { name = entry.name }
        rares[entry.key] = r
    elseif r.spotted and (state ~= "killed" or r.killed) then
        return
    end
    r.spotted = true
    if state == "killed" then r.killed = true end
    Touch()
end

local function MarkDynamicRare(run, npc, name, killed)
    local rares = type(run.rares) == "table" and run.rares or nil
    if not rares then return end
    local nKey = type(name) == "string" and ("n:" .. Norm(name)) or nil
    local byId = type(npc) == "number" and rares[npc] or nil
    local byName = nKey and rares[nKey] or nil
    local target = byId or byName
    if not target then return end
    if type(npc) == "number" and byName and not byId then
        rares[npc] = byName
        rares[nKey] = nil
        target = byName
    end
    if type(name) == "string" and not target.name then target.name = name end
    if killed and not target.killed then
        target.killed = true
        Touch()
    end
end

local function RareOf(c, npc, name)
    if not c then return end
    if npc and c.rareByNpc[npc] then return c.rareByNpc[npc] end
    if name then return c.rareByName[Norm(name)] end
end

local function FoundRare(rec, run, c, entry, state)
    MarkRare(run, entry, state)
    if entry.wing and c.winged then SetWing(rec, run, entry.wing, FOUND) end
end

--- K: a creature died while you were inside.
function Dg.Kill(npcID, name)
    local rec, run = Current()
    if not rec or type(npcID) ~= "number" then return end
    Bank()
    Touch()
    local npcs = Table(rec, "npcs")
    if npcs[npcID] or Count(npcs) < NPCS then npcs[npcID] = (npcs[npcID] or 0) + 1 end
    local names = Table(rec, "nm")
    if name and not names[npcID] and Count(names) < NPCS then names[npcID] = name end
    if not run then return end
    run.mk = (run.mk or 0) + 1
    local ev = Evidence(run)
    ev.k[npcID] = (ev.k[npcID] or 0) + 1
    Recount(run, npcID)
    local c = Catalog(inside)
    local rare = RareOf(c, npcID, name)
    if rare then
        FoundRare(rec, run, c, rare, "killed")
    else
        MarkDynamicRare(run, npcID, name, true)
    end
end

--- K: a creature died and the client withheld which.
function Dg.KillCount()
    local rec, run = Current()
    if not (rec and run) then return end
    Bank()
    Touch()
    run.mk = (run.mk or 0) + 1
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

--- A rare spawn was targeted or seen. npc and name are nil when the client withheld them.
function Dg.RareSpotted(npc, name)
    local rec, run = Current()
    if not (rec and run) then return end
    local c = Catalog(inside)
    local entry = RareOf(c, npc, name)
    if entry then
        FoundRare(rec, run, c, entry, "spotted")
        return
    end
    if npc or name then
        local rares = Table(run, "rares")
        local nKey = type(name) == "string" and ("n:" .. Norm(name)) or nil
        if type(npc) == "number" and nKey and rares[nKey] and not rares[npc] then
            rares[npc] = rares[nKey]
            rares[nKey] = nil
        end
        local key = type(npc) == "number" and npc or nKey
        if key and not rares[key] and Count(rares) < RARES then
            rares[key] = { name = name, spotted = true }
            Touch()
        end
        return
    end
    local now = GetTime()
    if now - lastUnnamedRare < UNNAMED_RARE_GAP then return end
    lastUnnamedRare = now
    run.rareSpotted = (run.rareSpotted or 0) + 1
    Touch()
end

--- The damage meter listed an enemy of a fight: classification is the client's, deathTime is set when that creature died.
function Dg.EnemySeen(npc, name, classification, deathTime)
    local rec, run = Current()
    if not (rec and run) or type(npc) ~= "number" then return end
    local names = Table(rec, "nm")
    if type(name) == "string" and not names[npc] and Count(names) < NPCS then
        names[npc] = name
        Touch()
    end
    local c = Catalog(inside)
    local entry = RareOf(c, npc, name)
    local rareClass = type(classification) == "string" and classification:lower():find("rare", 1, true) ~= nil
    local died = type(deathTime) == "number" and deathTime > 0
    if entry then
        FoundRare(rec, run, c, entry, died and "killed" or "spotted")
    elseif rareClass then
        Dg.RareSpotted(npc, name)
        if died then MarkDynamicRare(run, npc, name, true) end
    elseif died then
        MarkDynamicRare(run, npc, name, true)
    end
    if died then
        local ev = Evidence(run)
        ev.e[npc] = (ev.e[npc] or 0) + 1
        Recount(run, npc)
        Touch()
    end
end

--- DM: your totals from a fight. kind is the meter's letter: d damage, h healing, i interrupts, x dispels, v avoidable damage taken.
function Dg.Combat(kind, amount)
    local field = COMBAT_FIELD[kind]
    local _, run = Current()
    if not (field and run and type(amount) == "number") then return end
    local combat = Table(run, "combat")
    combat[field] = (combat[field] or 0) + amount
    Touch()
end

--- Count of non-rare catalog bosses killed in a run for its active wing (or all bosses when unwed).
function Dg.Cleared(inst, run)
    if type(run) ~= "table" then return 0 end
    local c = Catalog(inst)
    local list = Dg.WingBosses(inst, c and c.winged and run.w or nil)
    if #list == 0 then return run.b or 0 end
    local map = run.at or run.k
    if type(map) ~= "table" then return run.b or 0 end
    local n = 0
    for _, b in ipairs(list) do
        if map[b.id] then n = n + 1 end
    end
    return n
end

local function Qualify(rec, run, c)
    if run.s <= 0 or run.mixed then return end
    local at = Table(run, "at")
    if c and c.winged and run.w then
        local prevBest = Dg.Pb(rec)
        local pbs = Table(rec, "wingPb")
        local pb = pbs[run.w]
        if not pb or run.s < pb.s then
            pbs[run.w] = { s = run.s, at = Copy(at), t = run.t }
            if not prevBest or run.s < prevBest.s then
                for i = 1, #bestHooks do bestHooks[i](inside, run.s) end
            end
        elseif pb.t == run.t then
            pb.at = Copy(at)
        end
        return
    end
    if not rec.best or run.s < rec.best then
        rec.best = run.s
        rec.pb = { s = run.s, at = Copy(at), t = run.t }
        for i = 1, #bestHooks do bestHooks[i](inside, rec.best) end
    elseif rec.pb and rec.pb.t == run.t then
        rec.pb.at = Copy(at)
    end
end

--- E 0 and BOSS_KILL: an encounter ended. secs is the fight's length when the client gave it, lowHp the lowest health percent a boss was left at on a wipe.
function Dg.Boss(id, name, success, secs, lowHp)
    local rec, run = Current()
    if not rec or type(id) ~= "number" then return end
    Bank()
    Touch()
    local c = Catalog(inside)
    local entry = FindBoss(c, id, name)
    if entry then
        id = entry.id
        name = name or entry.name
    end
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
        if run then
            run.wipes = (run.wipes or 0) + 1
            local list = Table(run, "bossWipes")
            local w = list[id]
            if not w then
                w = { c = 0 }
                list[id] = w
            end
            w.c = w.c + 1
            if type(lowHp) == "number" and (not w.hp or lowHp < w.hp) then w.hp = lowHp end
            if entry and entry.wing and c.winged then
                if c.data.separateWings and run.w and run.w ~= entry.wing and (run.b > 0 or (run.e and run.e > 0)) then
                    run = SplitAtReentry(rec, run, entry.wing, FOUND)
                else
                    SetWing(rec, run, entry.wing, FOUND)
                end
            end
        end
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
    if entry and entry.wing and c and c.data.separateWings and run.w and run.w ~= entry.wing and (run.b > 0 or (run.e and run.e > 0)) then
        run = SplitAtReentry(rec, run, entry.wing, FOUND)
    elseif run.k and run.k[id] then
        local prevAt = run.at and run.at[id] or 0
        if run.e and run.e > prevAt then
            run = SplitAtReentry(rec, run, entry and entry.wing or run.w, entry and entry.wing and FOUND or run.ws)
        else
            return
        end
    end
    local killed, at = Table(run, "k"), Table(run, "at")
    killed[id] = true
    at[id] = run.s
    if run.s > 0 then boss.split = boss.split and min(boss.split, run.s) or run.s end
    if type(secs) == "number" then Table(run, "bossDur")[id] = secs end
    if entry and entry.rare then
        local rare = c.rareById[id]
        if rare then FoundRare(rec, run, c, rare, "killed") end
    else
        run.b = run.b + 1
        if entry and entry.wing and c.winged then SetWing(rec, run, entry.wing, FOUND) end
    end
    local needed = Dg.Needed(inside, c and c.winged and run.w or nil)
    if not needed then return end
    if Dg.Cleared(inside, run) >= needed then Qualify(rec, run, c) end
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

--- LO c: a creature's corpse was read for the first time. Its npc id is a creature that died in the run, and its items add to the run's loot value.
function Dg.LootCorpse(npc, items)
    local rec, run = Current()
    if not (rec and run) or type(npc) ~= "number" then return end
    Touch()
    local ev = Evidence(run)
    ev.l[npc] = (ev.l[npc] or 0) + 1
    Recount(run, npc)
    local c = Catalog(inside)
    local entry = RareOf(c, npc, nil)
    if entry then
        FoundRare(rec, run, c, entry, "killed")
    else
        MarkDynamicRare(run, npc, nil, true)
    end
    if type(items) ~= "string" or not ns.ItemValue then return end
    local value = 0
    for token in items:gmatch("[^,]+") do
        local id, n = token:match("^(%d+)x?(%d*)$")
        local each = id and ns.ItemValue(tonumber(id))
        if each then value = value + each * (tonumber(n) or 1) end
    end
    if value > 0 then run.lv = (run.lv or 0) + value end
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

local quests = { key = nil, at = -QUEST_REFRESH, list = {} }

local function Objectives(questID)
    local out = {}
    local ok, list = pcall(C_QuestLog.GetQuestObjectives, questID)
    if not ok or not Plain(list) or type(list) ~= "table" then return out end
    for _, o in ipairs(list) do
        if type(o) == "table" and Plain(o.text) and type(o.text) == "string" and o.text ~= "" then
            out[#out + 1] = { text = o.text, done = Plain(o.finished) and o.finished == true }
        end
    end
    return out
end

local function HeaderMatches(header, names)
    for i = 1, #names do
        local n = names[i]
        if #n >= 4 and #header >= 4 and (header:find(n, 1, true) or n:find(header, 1, true)) then return true end
    end
    return false
end

--- The quests in your log tied to this dungeon or wing: filed under its name in the log, or naming one of its bosses in an objective. Read again at most every 20 seconds.
---@return DungeonQuest[]
function Dg.ActiveQuests(inst, wing)
    local key = tostring(inst) .. ":" .. (wing or "")
    local now = GetTime()
    if quests.key == key and now - quests.at < QUEST_REFRESH then return quests.list end
    quests.key, quests.at, quests.list = key, now, {}
    local log = C_QuestLog
    local c = Catalog(inst)
    if not (log and log.GetNumQuestLogEntries and log.GetInfo and log.GetQuestObjectives) then return quests.list end
    local names = {}
    local rec = Dg.Get(inst)
    local label = (rec and rec.name) or (c and c.data.name)
    if label then names[#names + 1] = Norm(label) end
    if wing then
        names[#names + 1] = Norm(wing)
        local w = c and c.wingByName[Norm(wing)]
        if w and w.short then names[#names + 1] = Norm(w.short) end
    end
    local okN, total = pcall(log.GetNumQuestLogEntries)
    if not okN or not Plain(total) or type(total) ~= "number" then return quests.list end
    local header = ""
    for i = 1, total do
        local okI, info = pcall(log.GetInfo, i)
        if okI and Plain(info) and type(info) == "table" then
            if Plain(info.isHeader) and info.isHeader then
                header = Plain(info.title) and type(info.title) == "string" and Norm(info.title) or ""
            elseif Plain(info.questID) and type(info.questID) == "number" and Plain(info.title)
                and type(info.title) == "string" then
                local objectives = Objectives(info.questID)
                local named = {}
                local hit = false
                for _, b in ipairs(c and c.all or EMPTY) do
                    local bn = Norm(b.name)
                    for _, o in ipairs(objectives) do
                        if Norm(o.text):find(bn, 1, true) then
                            named[b.id] = true
                            hit = true
                        end
                    end
                end
                if hit or HeaderMatches(header, names) then
                    quests.list[#quests.list + 1] =
                        { title = info.title, questID = info.questID, objectives = objectives, bosses = named }
                end
            end
        end
    end
    return quests.list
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
