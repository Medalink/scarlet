local _, ns = ...
local C_Timer = ns.Timer

local Share = ns.Share
if not Share then return end

local floor, type, tostring, tonumber, format, random = math.floor, type, tostring, tonumber, string.format, math.random
local GetTime = GetTime
local Emit, Plain = ns.Emit, ns.Plain

local TOKEN_WAIT = 5
local ANSWER_GAP = 10
local RECAP_DELAY = 10
local CHAT_RETRY = 3
local CHAT_MAX = 40
local SHOWN_FOR = 60

local Squad = {}
ns.Squad = Squad

local function On()
    local opt = ns.opt
    return opt ~= nil and opt.shareSquad == true and not opt.paused
end

local function WithGuild(opt)
    return opt.shareSquad == true and opt.shareGuild == true
end

local function Yes(v)
    return Plain(v) and v == true
end

local run, done
local lastAnswer = -ANSWER_GAP

local BASE32 = "abcdefghijklmnopqrstuvwxyz234567"
local RUN_ID_LENGTH = 10

local function Mint()
    local out = {}
    for i = 1, RUN_ID_LENGTH do
        local n = random(1, 32)
        out[i] = BASE32:sub(n, n)
    end
    return table.concat(out)
end

local function Clock(secs)
    local h, m, s = floor(secs / 3600), floor(secs / 60) % 60, secs % 60
    if h > 0 then return format("%d:%02d:%02d", h, m, s) end
    return format("%d:%02d", m, s)
end

local function InstanceName(inst)
    local data = ns.DUNGEONS and ns.DUNGEONS[inst]
    return data and data.name
end


local lines = {}
local flushing = false

local function Flush()
    flushing = false
    if ns.Alerts and ns.Alerts.Quiet() then
        flushing = true
        C_Timer.After(CHAT_RETRY, Flush)
        return
    end
    for i = 1, #lines do ns.Print(lines[i]) end
    lines = {}
end

local function Chat(text)
    lines[#lines + 1] = text
    while #lines > CHAT_MAX do table.remove(lines, 1) end
    if not flushing then
        flushing = true
        Flush()
    end
end

local shown = {}

local function Fresh(key)
    local now = GetTime()
    local at = shown[key]
    if at and now - at < SHOWN_FOR then return false end
    for k, t in pairs(shown) do
        if now - t >= SHOWN_FOR then shown[k] = nil end
    end
    shown[key] = now
    return true
end


local function Grouped()
    return Yes(IsInGroup())
end

local function Settle(mine)
    if run ~= mine or mine.id then return end
    if not On() then
        run = nil
        return
    end
    if mine.outside then
        mine.settleInside = true
        return
    end
    local from = mine.heard and "p" or "s"
    mine.id = mine.heard or Mint()
    Emit("RJ", mine.id, mine.inst, from)
    Share.Send("J", { mine.id, tostring(mine.inst) })
end

local function Begin(inst)
    if not On() or not Grouped() then return end
    local mine = { inst = inst, copper = 0, interrupts = 0, dispels = 0, roll = 0, members = {} }
    run = mine
    Share.Send("Q", { tostring(inst) })
    C_Timer.After(TOKEN_WAIT, function() Settle(mine) end)
end

local function Most(r, field)
    local total, best, who = r[field], r[field], r[field] > 0 and "you" or nil
    for name, m in pairs(r.members) do
        total = total + m[field]
        if m[field] > best then best, who = m[field], name end
    end
    return total, who, best
end

local function Count(label, r, field)
    local total, who, best = Most(r, field)
    if who then return format("%s: %d, most by %s (%d)", label, total, who, best) end
    return format("%s: %d", label, total)
end

local function Recap(r)
    if done ~= r then return end
    done = nil
    if not next(r.members) then return end
    local coin = r.copper
    for _, m in pairs(r.members) do coin = coin + m.copper end
    Chat(format("%s: the group looted %s", InstanceName(r.inst) or "Run", ns.UI.Money(coin)))
    if r.roll > 0 then Chat(format("Highest roll: %d, %s", r.roll, r.rollBy)) end
    Chat(Count("Interrupts", r, "interrupts"))
    Chat(Count("Dispels", r, "dispels"))
end

local function Leave()
    local r = run
    run = nil
    if not r or not r.id or not On() then return end
    Share.Send("R", { r.id, tostring(r.copper), tostring(r.interrupts), tostring(r.dispels) })
    done = r
    C_Timer.After(RECAP_DELAY, function() Recap(r) end)
end

local function Dead()
    return Yes(UnitIsDeadOrGhost("player"))
end

local insideInstance

--- Starts the run token for the instance you are in when you got a group or turned the setting on after entering, or
--- when the group was not known yet at a reload.
function Squad.Join()
    if insideInstance and not run then Begin(insideInstance) end
end

--- Z: the area changed. kind is the instance type and inst its instanceMapID, nil outside an instance.
function Squad.Zone(kind, inst)
    insideInstance = (kind == "party" or kind == "raid") and inst or nil
    if insideInstance then
        if run and run.inst == inst then
            run.outside = false
            if run.settleInside then Settle(run) end
            if run.unwritten then
                run.unwritten = nil
                Emit("RJ", run.id, run.inst, "p")
            end
            return
        end
        Leave()
        Begin(inst)
    elseif run then
        if Dead() then run.outside = true else Leave() end
    end
end

local function Alive()
    if run and run.outside and not Dead() then Leave() end
end

local function Roll(who, n)
    if not run or type(n) ~= "number" or n <= run.roll then return end
    run.roll = n
    run.rollBy = who
end


ns.Tap("M", function(delta, moved)
    delta = tonumber(delta)
    if not run or not delta or delta <= 0 or ns.OpenWindow() ~= "l" then return end
    local gained = delta - (tonumber(moved) or 0)
    if gained > 0 then run.copper = run.copper + gained end
end)

ns.Tap("DM", function(meter, total)
    total = tonumber(total)
    if not run or not total then return end
    if meter == "i" then
        run.interrupts = run.interrupts + total
    elseif meter == "x" then
        run.dispels = run.dispels + total
    end
end)

ns.Tap("LD", function(kind, who, _, _, roll)
    if kind ~= "r" and kind ~= "w" then return end
    Roll(who ~= "" and ns.RosterKey(who) or "a player", tonumber(roll))
end)

ns.Tap("RW", function(kind, _, _, roll)
    if kind == "w" or kind == "l" then Roll("you", tonumber(roll)) end
end)


ns.Feats.OnTier(function(def, _, tier)
    local ch = ns.char
    if tier < 4 or not ch or not On() then return end
    if type(ch.featSent) ~= "table" then ch.featSent = {} end
    if tier <= (ch.featSent[def.key] or 0) then return end
    ch.featSent[def.key] = tier
    Share.Send("F", { tier >= 5 and "s" or "l", def.key })
end)

ns.Dg.OnBest(function(inst, secs)
    local whole = floor(secs)
    if whole >= 1 and InstanceName(inst) then Share.Send("P", { tostring(inst), tostring(whole) }) end
end)


local function Number(text, digits)
    return text:match("^%d+$") and #text <= digits and tonumber(text) or nil
end

local function RunId(text)
    return #text == RUN_ID_LENGTH and not text:find("[^a-z2-7]") and text or nil
end

Share.Kind("Q", {
    n = 1,
    on = On,
    parse = function(fields)
        local inst = Number(fields[3], 6)
        return inst and { inst = inst }
    end,
    apply = function(_, p)
        local now = GetTime()
        if not run or not run.id or run.inst ~= p.inst or now - lastAnswer < ANSWER_GAP then return end
        lastAnswer = now
        Share.Send("J", { run.id, tostring(run.inst) })
    end,
})

Share.Kind("J", {
    n = 2,
    on = On,
    parse = function(fields)
        local id, inst = RunId(fields[3]), Number(fields[4], 6)
        return id and inst and { id = id, inst = inst }
    end,
    apply = function(_, p)
        if not run or run.inst ~= p.inst then return end
        if not run.id then
            if not run.heard or p.id < run.heard then run.heard = p.id end
        elseif p.id < run.id then
            run.id = p.id
            if run.outside then
                run.unwritten = true
                return
            end
            Emit("RJ", p.id, p.inst, "p")
        end
    end,
})

Share.Kind("F", {
    n = 2,
    on = On,
    guild = WithGuild,
    parse = function(fields)
        local tier, key = fields[3], fields[4]
        if (tier ~= "l" and tier ~= "s") or #key > 40 or not key:match("^[%l%d_%-]+$") then return end
        return { tier = tier == "s" and 5 or 4, key = key }
    end,
    apply = function(who, p)
        local def = ns.Feats.Def(p.key)
        if not def or (ns.opt.featAlerts or "off") == "off" or not Fresh("F" .. who .. p.key .. p.tier) then return end
        Chat(format("%s earned %s (%s)", who, def.name, ns.TierName(p.tier)))
    end,
})

Share.Kind("P", {
    n = 2,
    on = On,
    guild = WithGuild,
    parse = function(fields)
        local inst, secs = Number(fields[3], 6), Number(fields[4], 6)
        return inst and secs and secs >= 1 and InstanceName(inst) and { inst = inst, secs = secs }
    end,
    apply = function(who, p)
        if not Fresh("P" .. who .. p.inst .. p.secs) then return end
        Chat(format("%s set a best time in %s: %s", who, InstanceName(p.inst), Clock(p.secs)))
    end,
})

Share.Kind("R", {
    n = 4,
    on = On,
    parse = function(fields)
        local id, copper, interrupts, dispels = RunId(fields[3]), Number(fields[4], 12), Number(fields[5], 6),
            Number(fields[6], 6)
        return id and copper and interrupts and dispels
            and { id = id, copper = copper, interrupts = interrupts, dispels = dispels }
    end,
    apply = function(who, p)
        local r = (run and run.id == p.id and run) or (done and done.id == p.id and done) or nil
        if r then r.members[who] = { copper = p.copper, interrupts = p.interrupts, dispels = p.dispels } end
    end,
})

local frame = CreateFrame("Frame")
local H = {}

function H.PLAYER_ALIVE() Alive() end
function H.PLAYER_UNGHOST() Alive() end

ns.Listen(frame, H, "Squad")
