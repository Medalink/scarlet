-- Shots.lua: screenshots at key moments, off until the setting is turned on (Settings page).
-- Callers (Capture, Track) name the moment with ns.AutoShot(trigger) where they already see it:
--   lv level up, de death, bk boss kill, ep epic or better item, nc new collectible,
--   dw duel won, pk PvP kill.
-- One screenshot per COOLDOWN seconds at most, by comparing GetTime (no timer). The client's own
-- Screenshot() is called and nothing is hidden. The trigger goes to the SS line through
-- ns.shotTrigger, which Track reads when the client reports the file. Event driven only.
local _, ns = ...

local type, pcall = type, pcall
local GetTime = GetTime

local COOLDOWN = 5
local last = -100

ns.shotTrigger, ns.shotT, ns.shooting = nil, 0, false

function ns.AutoShot(trigger)
    local opt = ns.opt
    if not opt or not opt.shots or opt.paused then return end
    local shoot = _G.Screenshot
    if type(shoot) ~= "function" then return end
    local now = GetTime()
    if now - last < COOLDOWN then return end
    last = now
    ns.shotTrigger, ns.shotT = trigger, now
    -- Track's hook on Screenshot marks calls made by a key or another addon; this one is Scarlet's own.
    ns.shooting = true
    local ok = pcall(shoot)
    ns.shooting = false
    if not ok then ns.shotTrigger = nil end
end

local NOTE_BYTES = 80

local function HealthPercent(unit)
    local hp, max = UnitHealth(unit), UnitHealthMax(unit)
    if not ns.Plain(hp) or not ns.Plain(max) or type(hp) ~= "number" or type(max) ~= "number" or max <= 0 then
        return ""
    end
    return math.floor(hp / max * 100 + 0.5)
end

local function ShortNote(note)
    note = ns.CleanTip(note or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #note <= NOTE_BYTES then return note end
    local cut = NOTE_BYTES
    while cut > 0 and (note:byte(cut + 1) or 0) >= 128 and note:byte(cut + 1) < 192 do cut = cut - 1 end
    return note:sub(1, cut)
end

local function Target()
    if not UnitExists("target") then return "", "" end
    local guid = UnitGUID("target")
    local id = ns.NpcID(guid)
    if type(id) == "number" then
        ns.NameNpc(id, guid)
        return id, HealthPercent("target")
    end
    return id == "p" and id or "", HealthPercent("target")
end

--- Writes a PN line for /scarlet pin (docs/FORMAT.md) and takes a screenshot when the setting allows; returns the
--- note as kept.
function ns.Pin(note)
    local map, x, y = ns.MapPoint()
    local npc, targetHealth = Target()
    note = ShortNote(note)
    ns.Emit("PN", map, x, y, HealthPercent("player"), npc, targetHealth, note)
    ns.AutoShot("pn")
    return note
end
