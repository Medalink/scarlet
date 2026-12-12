-- Combat.lua: the Combat-domain trackers beyond Capture, Track and Metrics:
--   TW  totems placed in the player's totem slots
--   IL  instance locks: inside an instance you are saved to, with its bosses
--   SKN your corpse was skinned by someone
--   SR  self-resurrect options available while dead
-- Codes are in docs/FORMAT.md. Event driven only; every client value through
-- Plain() before it is compared or indexed.
local _, ns = ...
local C_Timer, hooksecurefunc = ns.Timer, ns.HookFor("Combat")

local type, pcall = type, pcall
local Emit, Plain = ns.Emit, ns.Plain
local SpellName, ItemName, Round1 = ns.SpellName, ns.ItemName, ns.Round1

local frame = CreateFrame("Frame")
local H = {}

-- Totems -----------------------------------------------------------------------------
-- TW <slot> <spellID> <seconds>: a totem entered a slot, with its duration;
-- spellID 0 when the slot emptied. GetTotemInfo can return secret values
-- (SecretWhenTotemSlotSecret), so a read during combat is retried after it.

local totemState, totemPending = {}, {}

local function ReadTotem(slot)
    local n
    if _G.GetNumTotemSlots then
        local okN, v = pcall(_G.GetNumTotemSlots)
        n = okN and v or nil
    end
    if not Plain(n) or type(n) ~= "number" or slot > n then return end
    if not _G.GetTotemInfo then return end
    -- haveTotem is false for an empty slot; keep it apart from nil (no answer).
    local ok, have, _, _, dur, _, _, spellID = pcall(_G.GetTotemInfo, slot)
    if not ok then return end
    if not Plain(have) then
        -- Field writes a secret as "?": secret during combat, read it after.
        if ns.Field(have) == "?" then totemPending[slot] = true end
        return
    end
    if have and (not Plain(spellID) or not Plain(dur)) then
        totemPending[slot] = true
        return
    end
    local key = have and tostring(spellID) or "0"
    if totemState[slot] == key then return end
    totemState[slot] = key
    if have then
        SpellName(spellID)
        Emit("TW", slot, spellID, Round1(dur))
    else
        Emit("TW", slot, 0)
    end
end

function H.PLAYER_TOTEM_UPDATE(slot)
    if not Plain(slot) or type(slot) ~= "number" then return end
    ReadTotem(slot)
end

-- Instance lock ----------------------------------------------------------------------
-- IL 1 <seconds> <name> <complete> <total>: the client's lock popup is up, so
-- you are in (or entering) an instance you are saved to. IL 0 when it closes.
-- The bosses left come from GetInstanceLockTimeRemaining.

-- The last IL written: nil before any, "0" after a stop. A stop is written only
-- for a lock this load saw open; a session's end closes the saved tag anyway.
local lockKey

local function InstanceName()
    if not _G.GetInstanceInfo then return "" end
    local ok, name = pcall(_G.GetInstanceInfo)
    if ok and Plain(name) and type(name) == "string" then return name end
    return ""
end

function H.INSTANCE_LOCK_START()
    local left, done, total = 0, "", ""
    if _G.GetInstanceLockTimeRemaining then
        local ok, tl, _, tot, comp = pcall(_G.GetInstanceLockTimeRemaining)
        if ok and Plain(tl) then
            left, total, done = Round1(tl), Plain(tot) and tot or "", Plain(comp) and comp or ""
        end
    end
    local name = InstanceName()
    local key = name .. ":" .. done .. ":" .. total
    if key == lockKey then return end
    lockKey = key
    Emit("IL", 1, left, name, done, total)
end

-- The client sends a stop at every logout; only a lock this load saw open is closed.
function H.INSTANCE_LOCK_STOP()
    if lockKey == nil or lockKey == "0" then return end
    lockKey = "0"
    Emit("IL", 0)
end

-- Leaving the instance closes its lock even if the client sent no stop.
function H.PLAYER_ENTERING_WORLD()
    if lockKey == nil or lockKey == "0" then return end
    local inside = IsInInstance()
    if Plain(inside) and not inside then
        lockKey = "0"
        Emit("IL", 0)
    end
end

-- Corpse skinned ---------------------------------------------------------------------

function H.PLAYER_SKINNED(freeRepop)
    Emit("SKN", Plain(freeRepop) and freeRepop or 0)
end

-- Self-resurrect options while dead ----------------------------------------------------
-- SR <optionType> <id> for each option that can be used (soulstone, Reincarnation):
-- optionType 0 is a spell, 1 an item. Once per death.

local selfResSeen = {}

local function SelfRes()
    local dead = UnitIsDeadOrGhost("player")
    if not Plain(dead) or not dead then return end
    local DI = C_DeathInfo
    if not DI or not DI.GetSelfResurrectOptions then return end
    local ok, options = pcall(DI.GetSelfResurrectOptions)
    if not ok or type(options) ~= "table" then return end
    for _, opt in ipairs(options) do
        if type(opt) == "table" and Plain(opt.canUse) and opt.canUse then
            local t = Plain(opt.optionType) and opt.optionType or -1
            local id = Plain(opt.id) and opt.id or nil
            if id then
                local key = t .. ":" .. id
                if not selfResSeen[key] then
                    selfResSeen[key] = true
                    if t == 0 then
                        SpellName(id)
                    elseif t == 1 then
                        ItemName(id)
                    end
                    Emit("SR", t, id)
                end
            end
        end
    end
end

H.SELF_RES_SPELL_CHANGED = SelfRes

function H.PLAYER_DEAD()
    selfResSeen = {}
    -- The option list is filled a moment after the death.
    C_Timer.After(1, SelfRes)
end

-- PLAYER_ALIVE also fires on release to a ghost, which is the same death.
function H.PLAYER_ALIVE()
    local ghost = UnitIsGhost("player")
    if Plain(ghost) and ghost then return end
    selfResSeen = {}
end

function H.PLAYER_UNGHOST()
    selfResSeen = {}
end

if _G.ResetInstances then
    hooksecurefunc("ResetInstances", function()
        Emit("IX")
        if ns.Dg then ns.Dg.Reset() end
    end)
end

local GetTime = GetTime
local floor = math.floor

local EVENT_KEY = {
    DODGE = "dodge", PARRY = "parry", BLOCK = "block", MISS = "miss", RESIST = "resist",
    IMMUNE = "immune", ABSORB = "absorb", REFLECT = "reflect", EVADE = "evade",
}
local FLAG_KEY = { CRITICAL = "critIn", CRUSHING = "crushIn", GLANCING = "glanceIn" }
local YOU_KEYS = { "dodge", "parry", "block", "miss", "resist", "immune", "absorb", "reflect", "evade",
    "critIn", "crushIn", "glanceIn", "healCritIn" }
local PET_KEYS = { "dodge", "parry", "block", "miss", "resist", "critIn", "hits" }
local INPUT_KEYS = { "l", "r", "o", "m" }
local SWING_TYPES = 3
local MAX_LATENCY_MS = 5000
local MAX_OPEN_CASTS = 60

local fight = { on = false }

local function Ammo()
    if not _G.UnitUsesAmmo or not _G.GetInventoryItemCount then return end
    local okU, uses = pcall(_G.UnitUsesAmmo, "player")
    if not okU or not Plain(uses) or not uses then return end
    local okN, n = pcall(_G.GetInventoryItemCount, "player", 0)
    if okN and Plain(n) and type(n) == "number" then return n end
end

local function NewFight()
    return {
        on = true, you = {}, pet = {}, schools = {}, input = {}, casts = {}, openCasts = 0,
        swings = { 0, 0, 0 }, swingSecs = { 0, 0, 0 }, inRange = 0, outRange = 0, swaps = 0,
        pushbacks = 0, failed = 0, cancels = 0, latencies = 0, latencySum = 0, latencyMax = 0,
        procs = 0, reflectText = 0, evadeText = 0, ammo = Ammo(),
    }
end

local function Bump(t, key)
    t[key] = (t[key] or 0) + 1
end

local function Counts(t, keys)
    local out, any = {}, false
    for i = 1, #keys do
        local n = t[keys[i]] or 0
        out[i] = n
        if n > 0 then any = true end
    end
    return out, any
end

local function SchoolList(schools)
    local masks = {}
    for mask in pairs(schools) do masks[#masks + 1] = mask end
    table.sort(masks)
    for i, mask in ipairs(masks) do masks[i] = mask .. ":" .. schools[mask] end
    return table.concat(masks, ",")
end

local function NoteRange(f, now, state)
    if f.rangeAt and f.inside ~= nil then
        if f.inside then f.inRange = f.inRange + now - f.rangeAt else f.outRange = f.outRange + now - f.rangeAt end
    end
    f.rangeAt, f.inside = now, state
end

local function EmitCounts(kind, t, keys, tail)
    local counts, any = Counts(t, keys)
    if tail then counts[#counts + 1] = tail end
    if any or tail and tail ~= "" then Emit("CF", kind, unpack(counts)) end
end

local function FlushFight()
    local f = fight
    if not f.on then return end
    fight = { on = false }
    NoteRange(f, GetTime(), nil)
    if f.you.reflect == nil and f.reflectText > 0 then f.you.reflect = f.reflectText end
    if f.you.evade == nil and f.evadeText > 0 then f.you.evade = f.evadeText end
    EmitCounts("a", f.you, YOU_KEYS, SchoolList(f.schools))
    EmitCounts("p", f.pet, PET_KEYS)
    local swung = f.swings[1] + f.swings[2] + f.swings[3]
    if swung > 0 or f.swaps > 0 then
        local avg = {}
        for i = 1, SWING_TYPES do
            avg[i] = f.swings[i] > 0 and floor(f.swingSecs[i] / f.swings[i] * 100 + 0.5) / 100 or ""
        end
        Emit("CF", "s", f.swings[1], f.swings[2], f.swings[3], avg[1], avg[2], avg[3],
            Round1(f.inRange), Round1(f.outRange), f.swaps)
    end
    local ammoUsed = ""
    local ammoNow = f.ammo and Ammo()
    if ammoNow and f.ammo > ammoNow then ammoUsed = f.ammo - ammoNow end
    if f.pushbacks + f.failed + f.cancels + f.latencies + f.procs > 0 or ammoUsed ~= "" then
        local timed = f.latencies > 0
        Emit("CF", "c", f.pushbacks, f.failed, f.cancels, timed and floor(f.latencySum / f.latencies + 0.5) or "",
            timed and floor(f.latencyMax + 0.5) or "", ammoUsed, f.procs)
    end
    EmitCounts("i", f.input, INPUT_KEYS)
end

local function Count(counts, event, flag)
    local key = EVENT_KEY[event]
    if key then
        Bump(counts, key)
    elseif event == "WOUND" then
        key = FLAG_KEY[flag]
        if key then Bump(counts, key) end
    end
end

function H.UNIT_COMBAT(unit, event, flagText, _, schoolMask)
    local f = fight
    if not f.on or not Plain(unit) or not Plain(event) or type(event) ~= "string" then return end
    local flag = Plain(flagText) and type(flagText) == "string" and flagText or ""
    if unit == "player" then
        Count(f.you, event, flag)
        if event == "WOUND" and Plain(schoolMask) and type(schoolMask) == "number" then
            f.schools[schoolMask] = (f.schools[schoolMask] or 0) + 1
        elseif event == "HEAL" and flag == "CRITICAL" then
            Bump(f.you, "healCritIn")
        end
    elseif unit == "pet" then
        Count(f.pet, event, flag)
        if event == "WOUND" then Bump(f.pet, "hits") end
    end
end

function H.COMBAT_TEXT_UPDATE(kind)
    local f = fight
    if not f.on or not Plain(kind) then return end
    if kind == "SPELL_ACTIVE" then
        f.procs = f.procs + 1
    elseif kind == "SPELL_REFLECT" then
        f.reflectText = f.reflectText + 1
    elseif kind == "SPELL_EVADE" then
        f.evadeText = f.evadeText + 1
    end
end

function H.PLAYER_SWING(duration, kind)
    local f = fight
    if not f.on or not Plain(duration) or not Plain(kind) then return end
    if type(duration) ~= "number" or type(kind) ~= "number" then return end
    local i = kind + 1
    if i < 1 or i > SWING_TYPES then return end
    f.swings[i] = f.swings[i] + 1
    f.swingSecs[i] = f.swingSecs[i] + duration
end

function H.PLAYER_SWING_RANGE_UPDATE(_, inRange, checks)
    local f = fight
    if not f.on or not Plain(inRange) or not Plain(checks) then return end
    local state
    if checks then state = inRange and true or false end
    NoteRange(f, GetTime(), state)
end

function H.WEAPON_SLOT_CHANGED()
    if fight.on then fight.swaps = fight.swaps + 1 end
end

local function CastKey(castGUID)
    return Plain(castGUID) and type(castGUID) == "string" and castGUID or nil
end

function H.UNIT_SPELLCAST_SENT(_, _, castGUID)
    local f, key = fight, CastKey(castGUID)
    if not f.on or not key then return end
    if f.openCasts >= MAX_OPEN_CASTS then f.casts, f.openCasts = {}, 0 end
    f.casts[key] = GetTime()
    f.openCasts = f.openCasts + 1
end

local function CastBegan(castGUID)
    local key = CastKey(castGUID)
    local c = fight.on and key and fight.casts[key]
    if not c or c == true then return end
    fight.casts[key] = true
    local ms = math.min(math.max((GetTime() - c) * 1000, 0), MAX_LATENCY_MS)
    fight.latencies, fight.latencySum = fight.latencies + 1, fight.latencySum + ms
    if ms > fight.latencyMax then fight.latencyMax = ms end
end

local function CastEnded(castGUID)
    local key = CastKey(castGUID)
    if not fight.on or not key or not fight.casts[key] then return end
    fight.casts[key] = nil
    fight.openCasts = fight.openCasts - 1
end

function H.UNIT_SPELLCAST_START(_, castGUID)
    CastBegan(castGUID)
end

function H.UNIT_SPELLCAST_SUCCEEDED(_, castGUID)
    CastBegan(castGUID)
    CastEnded(castGUID)
end

function H.UNIT_SPELLCAST_INTERRUPTED(_, castGUID)
    local key = CastKey(castGUID)
    if not fight.on or not key or not fight.casts[key] then return end
    fight.cancels = fight.cancels + 1
    CastEnded(castGUID)
end

function H.UNIT_SPELLCAST_FAILED(_, castGUID)
    if not fight.on then return end
    fight.failed = fight.failed + 1
    CastEnded(castGUID)
end

function H.UNIT_SPELLCAST_DELAYED()
    if fight.on then fight.pushbacks = fight.pushbacks + 1 end
end

function H.UNIT_SPELLCAST_STOP(_, castGUID)
    CastEnded(castGUID)
end

--- Counts one input in the fight in progress: `l` left click, `r` right click, `o` another button, `m` a modifier key.
function ns.CombatInput(kind)
    if fight.on and Plain(kind) then Bump(fight.input, kind) end
end

function H.PLAYER_REGEN_DISABLED()
    fight = NewFight()
end

function H.PLAYER_REGEN_ENABLED()
    for slot in pairs(totemPending) do
        totemPending[slot] = nil
        ReadTotem(slot)
    end
    FlushFight()
end

local PET_UNIT_EVENT = { UNIT_COMBAT = true }
ns.Listen(frame, H, "Combat", PET_UNIT_EVENT)
local valid = C_EventUtils and C_EventUtils.IsEventValid
if not valid or valid("UNIT_COMBAT") then frame:RegisterUnitEvent("UNIT_COMBAT", "player", "pet") end
