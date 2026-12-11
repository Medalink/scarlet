local _, ns = ...
local C_Timer = ns.Timer

local floor, max, min, format = math.floor, math.max, math.min, string.format
local sort, tremove = table.sort, table.remove

local Autopsy = {}
ns.Autopsy = Autopsy

local UI = ns.UI
local T, Fill, Border, Text = UI.T, UI.Fill, UI.Border, UI.Text

local W = 340
local PAD = 14
local BAR_W, BAR_H = W - PAD * 2, 34
local BAR_TOP = 50
local LINES_TOP, LINE_H, MAX_LINES = BAR_TOP + BAR_H + 8, 16, 9
local WINDOW, CC_WINDOW, CC_KEEP = 5, 10, 15
local DEBOUNCE, RETRY = 0.3, 1
local KB_TIMES, KB_NAMES = 30, 100
local SAME_SESSION = 3

local frame = CreateFrame("Frame")
local H = {}
local card
local death
local ccRing = {}
local ticker

local CLASSIFICATION = { rareelite = "rare elite", worldboss = "world boss" }

local function Enabled()
    return not ns.opt or ns.opt.autopsy ~= false
end

local function IsDead()
    local v = UnitIsDeadOrGhost("player")
    return ns.Plain(v) and v == true
end

local function IsGhost()
    local v = UnitIsGhost("player")
    return ns.Plain(v) and v == true
end

local function Ordinal(n)
    local last = n % 100
    local suffix = "th"
    if last < 11 or last > 13 then
        local d = n % 10
        suffix = d == 1 and "st" or d == 2 and "nd" or d == 3 and "rd" or "th"
    end
    return n .. suffix
end

local function SpellLabel(id)
    id = tonumber(id)
    if not id or id <= 0 then return nil end
    local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
    if ns.Plain(name) and type(name) == "string" and name ~= "" then return name end
    return "Spell " .. id
end

local function ItemLabel(id)
    id = tonumber(id)
    if not id or id <= 0 then return nil end
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    if ns.Plain(name) and type(name) == "string" and name ~= "" then return name end
    return "Item " .. id
end

local function HitLabel(h)
    if h.env and h.envType ~= "" and h.envType ~= "?" then return h.envType end
    local name = SpellLabel(h.spell)
    if name then return name end
    if h.event == "RANGE_DAMAGE" then return "Ranged" end
    return "Melee"
end

local function Known(s)
    return s and s ~= "" and s ~= "?"
end

local function Trim(kb)
    local count, oldest, oldestName = 0, nil, nil
    for name, list in pairs(kb) do
        count = count + 1
        local newest = list[#list] or 0
        if not oldest or newest < oldest then oldest, oldestName = newest, name end
    end
    if count > KB_NAMES and oldestName then kb[oldestName] = nil end
end

local function Remember(name)
    local ch = ns.char
    if not (ch and Known(name)) then return end
    local kb = ch.kb
    if type(kb) ~= "table" then kb = {}; ch.kb = kb end
    local list = kb[name]
    if type(list) ~= "table" then list = {}; kb[name] = list end
    list[#list + 1] = time()
    while #list > KB_TIMES do tremove(list, 1) end
    Trim(kb)
end

local function LastLength(rows, through)
    if type(rows) == "table" then
        for _, s in ipairs(rows) do
            if type(s) == "table" and math.abs((tonumber(s.t) or 0) - through) <= SAME_SESSION then
                return tonumber(s.p) or 0
            end
        end
    end
    return 0
end

local function DeathsTo(name)
    local n, through = 0, -1
    local d = _G.ScarletDigest
    local c = type(d) == "table" and type(d.chars) == "table" and ns.charKey and d.chars[ns.charKey]
    if type(c) == "table" then
        through = tonumber(c.through) or -1
        local ov = ns.char and ns.char.ov
        local length = LastLength(c.sessions, through)
        if length == 0 then length = LastLength(type(ov) == "table" and ov.sess, through) end
        through = through + length + SAME_SESSION
        if type(c.killers) == "table" then
            for _, k in ipairs(c.killers) do
                if type(k) == "table" and k.name == name then n = tonumber(k.n) or 0 end
            end
        end
    end
    local list = ns.char and type(ns.char.kb) == "table" and ns.char.kb[name]
    if type(list) == "table" then
        for _, t in ipairs(list) do
            if type(t) == "number" and t > through then n = n + 1 end
        end
    end
    return n
end

local function Build()
    local f = CreateFrame("Frame", "ScarletAutopsy", UIParent)
    f:SetFrameStrata("HIGH")
    Fill(f, T.bg, 0.96):SetAllPoints()
    Border(f, T.line2)
    f.rail = Fill(f, T.accent, 1, "ARTWORK")
    f.rail:SetPoint("TOPLEFT", 1, -1)
    f.rail:SetPoint("BOTTOMLEFT", 1, 1)
    f.rail:SetWidth(3)
    f.title = Text(f, 15, T.fg, "LEFT", "strong")
    f.title:SetPoint("TOPLEFT", PAD, -10)
    f.title:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
    f.sub = Text(f, 11.5, T.muted)
    f.sub:SetPoint("TOPLEFT", PAD, -29)
    f.sub:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
    f.bar = CreateFrame("Frame", nil, f)
    f.bar:SetSize(BAR_W, BAR_H)
    f.bar:SetPoint("TOPLEFT", PAD, -BAR_TOP)
    Fill(f.bar, T.panel, 1, "BACKGROUND"):SetAllPoints()
    f.segs = UI.Pool(function() return Fill(f.bar, T.accent, 0.45, "ARTWORK") end)
    f.ticks = UI.Pool(function() return Fill(f.bar, T.fg, 1, "OVERLAY") end)
    f.lines = {}
    for i = 1, MAX_LINES do
        local line = Text(f, 12, T.text)
        line:SetPoint("TOPLEFT", PAD, -(LINES_TOP + (i - 1) * LINE_H))
        line:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
        f.lines[i] = line
    end
    ns.Alerts.Closable(f)
    f:Hide()
    return f
end

local function Colour(t, c, a)
    t:SetVertexColor(c[1], c[2], c[3], a or c[4] or 1)
end

local function DrawBar(f, hits)
    f.segs.Reset()
    f.ticks.Reset()
    local pts = {}
    for _, h in ipairs(hits) do
        local before, hp, maxHP, amount = tonumber(h.before), tonumber(h.hp), tonumber(h.maxHP), tonumber(h.amount)
        if before and hp and maxHP and amount and maxHP > 0 and before >= 0 and before <= WINDOW then
            pts[#pts + 1] = { x = 1 - before / WINDOW, pre = min(hp / maxHP, 1),
                post = max(hp - amount, 0) / maxHP, avoid = h.flags:find("a", 1, true) ~= nil, pos = tonumber(h.pos) or 0 }
        end
    end
    sort(pts, function(a, b)
        if a.x ~= b.x then return a.x < b.x end
        return a.pos > b.pos
    end)
    local function Seg(x0, x1, level)
        if level <= 0 or x1 <= x0 then return end
        local s = f.segs.Get()
        s:ClearAllPoints()
        s:SetPoint("BOTTOMLEFT", f.bar, "BOTTOMLEFT", floor(x0 * BAR_W), 0)
        s:SetSize(max(1, floor((x1 - x0) * BAR_W)), max(1, floor(level * BAR_H)))
    end
    local x, level = 0, pts[1] and pts[1].pre or 0
    for _, p in ipairs(pts) do
        Seg(x, p.x, level)
        local t = f.ticks.Get()
        Colour(t, p.avoid and T.accent or T.fg, p.avoid and 1 or 0.7)
        t:ClearAllPoints()
        t:SetPoint("BOTTOMLEFT", f.bar, "BOTTOMLEFT", min(floor(p.x * BAR_W), BAR_W - 2), 0)
        t:SetSize(2, BAR_H)
        x, level = p.x, p.post
    end
    Seg(x, 1, level)
    f.segs.Finish()
    f.ticks.Finish()
end

local function Lines(d)
    local out = {}
    local best, avoidN, avoidSum = nil, 0, 0
    local sums = { absorbed = 0, resisted = 0, blocked = 0 }
    for _, h in ipairs(d.hits) do
        local amount = tonumber(h.amount)
        if amount and (not best or amount > tonumber(best.amount)) then best = h end
        if amount and h.flags:find("a", 1, true) then
            avoidN = avoidN + 1
            avoidSum = avoidSum + amount
        end
        for key in pairs(sums) do sums[key] = sums[key] + (tonumber(h[key]) or 0) end
    end
    if best then
        local share = tonumber(best.maxHP)
        local text = format("Biggest hit: %s, %s", HitLabel(best), UI.Num(tonumber(best.amount)))
        if share and share > 0 then text = format("%s (%d%% of max health)", text, floor(tonumber(best.amount) / share * 100 + 0.5)) end
        out[#out + 1] = text
    end
    if avoidN > 0 then
        out[#out + 1] = format("Avoidable damage: %d %s, %s", avoidN, avoidN == 1 and "hit" or "hits", UI.Num(avoidSum))
    end
    local parts = {}
    for _, key in ipairs({ "absorbed", "resisted", "blocked" }) do
        if sums[key] > 0 then parts[#parts + 1] = format("%s %s", key, UI.Num(sums[key])) end
    end
    if #parts > 0 then
        local s = table.concat(parts, ", ")
        out[#out + 1] = "Mitigated: " .. s
    end
    if #d.cc > 0 then
        out[#out + 1] = format("Lost control %d %s in the last %d seconds", #d.cc, #d.cc == 1 and "time" or "times", CC_WINDOW)
    end
    for _, o in ipairs(d.sr) do
        local name = o.kind == 1 and ItemLabel(o.id) or SpellLabel(o.id)
        if name then out[#out + 1] = name .. (d.released and " was not used" or " was ready") end
    end
    if Known(d.killer) and not d.env then
        local n = DeathsTo(d.killer)
        if n > 0 then out[#out + 1] = format("%s death to %s", Ordinal(n), ns.DisplayName(d.killer)) end
    end
    return out
end

local function Render()
    local d = death
    if not (card and d) then return end
    local title = d.env and Known(d.envType) and d.envType or Known(d.killer) and ns.DisplayName(d.killer) or "Unknown"
    local sub = {}
    local level = tonumber(d.level)
    if level and level > 0 then sub[#sub + 1] = "Level " .. level end
    local class = d.class
    if Known(class) then
        local names = _G.LOCALIZED_CLASS_NAMES_MALE
        if class ~= "normal" then sub[#sub + 1] = CLASSIFICATION[class] or names and names[class] or class:lower() end
    end
    card.title:SetText(title)
    card.sub:SetText(table.concat(sub, " "))
    DrawBar(card, d.hits)
    local lines = Lines(d)
    for i = 1, MAX_LINES do
        card.lines[i]:SetText(lines[i] or "")
    end
    ns.Alerts.Beside(card, W, LINES_TOP + min(#lines, MAX_LINES) * LINE_H + 10)
end

local function StopTicker()
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
end

local function Clear()
    StopTicker()
    death = nil
    if card then card:Hide() end
end

local Retry

local function Try()
    if not (death and death.ready) then return StopTicker() end
    if not Enabled() or not IsDead() then return StopTicker() end
    if ns.Alerts.Quiet() then
        if InCombatLockdown() then ns.Defer("Autopsy:card", Retry) end
        if not ticker then ticker = C_Timer.NewTicker(RETRY, ns.Perf.Time("Autopsy:Retry", Try)) end
        return
    end
    StopTicker()
    if not card then card = Build() end
    if IsGhost() then death.released = true end
    Render()
    card:Show()
end

function Retry()
    if death and death.ready and not (card and card:IsShown()) then C_Timer.After(0.2, Try) end
end

local function Fresh()
    return { at = GetTime(), hits = {}, cc = {}, sr = {}, env = false }
end

local function Settle()
    local d = death
    if not d then return end
    d.gen = (d.gen or 0) + 1
    local gen = d.gen
    C_Timer.After(DEBOUNCE, function()
        if death ~= d or d.gen ~= gen then return end
        d.ready = true
        Try()
    end)
end

ns.Tap("CC", function()
    local now = GetTime()
    while ccRing[1] and now - ccRing[1] > CC_KEEP do tremove(ccRing, 1) end
    ccRing[#ccRing + 1] = now
end)

ns.Tap("D", function()
    if card then card:Hide() end
    StopTicker()
    death = Fresh()
    for _, t in ipairs(ccRing) do
        if death.at - t <= CC_WINDOW then death.cc[#death.cc + 1] = t end
    end
end)

ns.Tap("DR", function(spell, amount, source, env, pos, _, hp, maxHP, before, _, _, level, class, _, _, _, event, envType,
                       absorbed, resisted, blocked, flags)
    if not death then death = Fresh() end
    local d = death
    d.hits[#d.hits + 1] = { spell = spell, amount = amount, source = source, env = env == "1", pos = pos, hp = hp,
        maxHP = maxHP, before = before, event = event or "", envType = envType or "", absorbed = absorbed,
        resisted = resisted, blocked = blocked, flags = flags or "" }
    if pos == "1" then
        d.env = env == "1"
        d.killer, d.level, d.class, d.envType = source, level, class, envType or ""
        if not d.env and not d.recorded then
            d.recorded = true
            Remember(source)
        end
    end
    Settle()
end)

ns.Tap("SR", function(kind, id)
    if not death then return end
    death.sr[#death.sr + 1] = { kind = tonumber(kind), id = id }
    if card and card:IsShown() then Render() end
    Settle()
end)

function H.PLAYER_ALIVE()
    if IsGhost() then
        if death and #death.sr > 0 and not death.released then
            death.released = true
            if card and card:IsShown() then Render() end
        end
    elseif not IsDead() then
        Clear()
    end
end

function H.PLAYER_UNGHOST()
    Clear()
end

function H.ENCOUNTER_END() Retry() end

ns.Listen(frame, H, "Autopsy")

--- Applies the Settings switch: hides the card when it is turned off, shows it again when the player is dead and it is turned on.
function Autopsy.Apply()
    if not Enabled() then
        StopTicker()
        if card then card:Hide() end
        return
    end
    Try()
end
