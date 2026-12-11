local _, ns = ...
local C_Timer = ns.Timer

local floor, max, format = math.floor, math.max, string.format

local Coach = { version = 0 }
ns.Coach = Coach

local TOAST_W, TOAST_H = 300, 30
local HOLD, COOLDOWN, TICK = 8, 1800, 5
local OIL_COMBAT = 600
local MIN_FIGHT = 10
local RING = 20
local RING_NOTE = 5
local GEAR_LOW, GEAR_REARM = 30, 50
local SLOTS = { [0] = "Main hand", [1] = "Off hand", [2] = "Ranged" }
local KINDS = { "weapon", "gear", "casts" }
local COVERS = { "ScarletAutopsy", "ScarletSplitCard" }

local frame = CreateFrame("Frame")
local Events = {}
local combatFrom
local ended = {}
local ring, ringAt = {}, 0
local queue, shownAt = {}, {}
local gearArmed = true
local ticker, toast
local names = {}

local function Leaks()
    return ns.opt ~= nil and ns.opt.leaks == true
end

local function Paused()
    return ns.opt ~= nil and ns.opt.paused == true
end

local function Bump()
    Coach.version = Coach.version + 1
end

local function NewSession(key)
    return { key = key, fights = 0, spells = { d = {}, h = {} }, best = {}, i = 0, x = 0, iRun = 0, iBest = 0,
        xRun = 0, xBest = 0 }
end

local function Valid(cf, key)
    return type(cf) == "table" and cf.key == key and type(cf.spells) == "table" and type(cf.spells.d) == "table"
        and type(cf.spells.h) == "table" and type(cf.best) == "table" and type(cf.fights) == "number"
        and type(cf.i) == "number" and type(cf.x) == "number" and type(cf.iRun) == "number"
        and type(cf.iBest) == "number" and type(cf.xRun) == "number" and type(cf.xBest) == "number"
end

local function SessionKey()
    if not (ns.char and ns.Ov) then return nil end
    local _, key = ns.Ov.OpenKeys()
    return key
end

local function Session()
    local key = SessionKey()
    if not key then return nil end
    local ch = ns.char
    if not Valid(ch.cf, key) then
        ch.cf = NewSession(key)
        Bump()
    end
    return ch.cf
end

--- This session's combat record, or nil when nothing has been recorded under the session's key.
function Coach.View()
    local key = SessionKey()
    local cf = key and ns.char.cf
    if key and Valid(cf, key) then return cf end
    return nil
end

--- The all-time best per second for meter "d" or "h" as { perSecond, epoch }, or nil.
function Coach.Best(meter)
    local cb = ns.char and ns.char.cbest
    local b = type(cb) == "table" and cb[meter]
    if type(b) == "table" and type(b[1]) == "number" then return b end
    return nil
end

local function SpellName(id)
    local name = names[id]
    if name then return name end
    local ok, got = pcall(C_Spell.GetSpellName, id)
    if ok and ns.Plain(got) and type(got) == "string" and got ~= "" then
        names[id] = got
        return got
    end
    return "Spell " .. id
end

--- This session's top spells for meter "d" or "h", up to n, as { name, amount, pct } with pct the share of all summed
--- amounts. Empty when none.
function Coach.Rows(meter, n)
    local cf = Coach.View()
    local rows, sum = {}, 0
    if not cf then return rows end
    for id, amount in pairs(cf.spells[meter]) do
        if type(id) == "number" and type(amount) == "number" and amount > 0 then
            rows[#rows + 1] = { id = id, amount = amount }
            sum = sum + amount
        end
    end
    table.sort(rows, function(a, b)
        if a.amount ~= b.amount then return a.amount > b.amount end
        return a.id < b.id
    end)
    for i = #rows, n + 1, -1 do rows[i] = nil end
    for i = 1, #rows do
        rows[i].name = SpellName(rows[i].id)
        rows[i].pct = sum > 0 and floor(rows[i].amount / sum * 100 + 0.5) or 0
    end
    return rows
end

local function OpenFight(cf)
    cf.open = {}
    cf.fights = cf.fights + 1
    Bump()
end

local function CloseFight(cf)
    local open = cf.open
    if type(open) ~= "table" then return end
    if not open.i then cf.iRun = 0 end
    if not open.x then cf.xRun = 0 end
    cf.open = nil
end

local function Best(cf, meter, per, secs)
    local mine = cf.best[meter]
    if type(mine) == "table" and type(mine[1]) == "number" and per <= mine[1] then return end
    local ch = ns.char
    if type(ch.cbest) ~= "table" then ch.cbest = {} end
    local ever = ch.cbest[meter]
    local beat = type(ever) ~= "table" or type(ever[1]) ~= "number" or per > ever[1]
    if beat then ch.cbest[meter] = { per, time() } end
    cf.best[meter] = { per, secs, beat or (type(mine) == "table" and mine[3] == true) or nil }
end

ns.Tap("DM", function(meter, total, perSecond, seconds)
    local cf = Session()
    if not cf then return end
    if type(cf.open) ~= "table" then OpenFight(cf) end
    local open = cf.open
    local n, per, secs = tonumber(total), tonumber(perSecond), tonumber(seconds)
    if meter == "d" or meter == "h" then
        if per and secs and secs >= MIN_FIGHT and per > 0 then Best(cf, meter, per, secs) end
    elseif (meter == "i" or meter == "x") and n and n > 0 then
        cf[meter] = cf[meter] + n
        if not open[meter] then
            open[meter] = true
            cf[meter .. "Run"] = cf[meter .. "Run"] + 1
            cf[meter .. "Best"] = max(cf[meter .. "Best"], cf[meter .. "Run"])
        end
    end
    Bump()
end)

ns.Tap("DS", function(meter, spellID, amount)
    if meter ~= "d" and meter ~= "h" then return end
    local id, n = tonumber(spellID), tonumber(amount)
    if not id or not n or n <= 0 then return end
    local cf = Session()
    if not cf then return end
    local spells = cf.spells[meter]
    spells[id] = (spells[id] or 0) + n
    Bump()
end)

local function Ago(secs)
    local m = floor(secs / 60)
    if m >= 120 then return format("%dh", floor(m / 60)) end
    return format("%dm", max(1, m))
end

local function Build()
    local ui = ns.UI
    local T = ui.T
    local f = CreateFrame("Frame", "ScarletLeakToast", UIParent)
    f:SetFrameStrata("HIGH")
    ui.Fill(f, T.bg, 0.96):SetAllPoints()
    ui.Border(f, T.line2)
    f.rail = ui.Fill(f, T.accent, 1, "ARTWORK")
    f.rail:SetPoint("TOPLEFT", 1, -1)
    f.rail:SetPoint("BOTTOMLEFT", 1, 1)
    f.rail:SetWidth(3)
    f.text = ui.Text(f, 12.5, T.fg)
    f.text:SetPoint("LEFT", 14, 0)
    f.text:SetPoint("RIGHT", -10, 0)
    f:Hide()
    ns.Alerts.Fade(f, HOLD)
    ns.Alerts.Closable(f)
    return f
end

local function Show(kind, note)
    toast = toast or Build()
    ns.Alerts.Beside(toast, TOAST_W, TOAST_H)
    toast.text:SetText(note.text)
    shownAt[kind] = GetTime()
    if note.done then note.done() end
    ns.Alerts.Raise(toast)
end

local function Flush()
    if not Leaks() then
        wipe(queue)
    end
    if next(queue) == nil then
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
        return
    end
    if Paused() or ns.Alerts.Quiet() or (toast and toast:IsShown()) then return end
    for i = 1, #COVERS do
        local f = _G[COVERS[i]]
        if f and f:IsShown() then return end
    end
    local now = GetTime()
    for i = 1, #KINDS do
        local kind = KINDS[i]
        local note = queue[kind]
        if note and (not shownAt[kind] or now - shownAt[kind] >= COOLDOWN) then
            queue[kind] = nil
            Show(kind, note)
            return
        end
    end
end

local function Queue(kind, text, done)
    queue[kind] = { text = text, done = done }
    if not ticker then ticker = C_Timer.NewTicker(TICK, ns.Perf.Fn("Coach:Flush", Flush)) end
end

function Events.PLAYER_REGEN_DISABLED()
    combatFrom = GetTime()
    if Paused() then return end
    local cf = Session()
    if not cf then return end
    CloseFight(cf)
    OpenFight(cf)
end

function Events.PLAYER_REGEN_ENABLED()
    local secs = combatFrom and GetTime() - combatFrom or 0
    combatFrom = nil
    if not Leaks() or Paused() then return end
    for slot, e in pairs(ended) do
        e.combat = e.combat + secs
        if e.combat >= OIL_COMBAT and not e.noted then
            Queue("weapon", format("%s oil ran out %s ago", SLOTS[slot], Ago(time() - e.at)), function()
                e.noted = true
            end)
        end
    end
    Flush()
end

ns.Listen(frame, Events, "Coach")

ns.Tap("WE", function(slot, enchantID)
    local s, id = tonumber(slot), tonumber(enchantID)
    if not s or not id or not SLOTS[s] then return end
    if id == 0 then
        ended[s] = { at = time(), combat = 0 }
    else
        ended[s] = nil
    end
end)

ns.Tap("DB", function(_, lowestPct)
    local low = tonumber(lowestPct)
    if not low or not Leaks() then return end
    if low >= GEAR_REARM then
        gearArmed = true
    elseif low < GEAR_LOW and gearArmed then
        Queue("gear", format("Gear at %d%% durability", low), function() gearArmed = false end)
    end
end)

local function Cast(interrupted)
    if not Leaks() then return end
    ringAt = ringAt % RING + 1
    ring[ringAt] = interrupted
    if not interrupted then return end
    local n = 0
    for i = 1, RING do
        if ring[i] then n = n + 1 end
    end
    if n >= RING_NOTE then Queue("casts", format("%d of your last %d casts were interrupted", n, RING)) end
end

ns.Tap("C", function() Cast(false) end)
ns.Tap("CI", function() Cast(true) end)
