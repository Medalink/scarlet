local _, ns = ...

local floor, abs, format = math.floor, math.abs, string.format
local ipairs, pairs, type, wipe, sort, tremove = ipairs, pairs, type, wipe, table.sort, table.remove
local UI, Dg, Alerts = ns.UI, ns.Dg, ns.Alerts
local T, Fill, Border, Hair, Text, Num, Money = UI.T, UI.Fill, UI.Border, UI.Hair, UI.Text, UI.Num, UI.Money

local SplitHUD = {}
ns.SplitHUD = SplitHUD

local W, TITLE_H, ROW_H, FOOT_H, PAD = 268, 34, 22, 26, 10
local TIME_W, DELTA_W = 50, 48
local CARD_W, CARD_H, CARD_HOLD = 300, 88, 20
local RATE_AFTER = 60
local EMPTY = {}

local frame, card, ticker
local rows = {}
local entries, count = {}, 0
local seen, byName, extra, scratch = {}, {}, {}, {}
local watch, folded, dragged
local pending = {}
local drawn = { height = 0 }
local complete = false

local function Enabled()
    local opt = ns.opt
    return opt and opt.splitHud ~= false
end

local function Clock(secs)
    secs = floor(secs + 0.5)
    local h, m, s = floor(secs / 3600), floor(secs / 60) % 60, secs % 60
    if h > 0 then return format("%d:%02d:%02d", h, m, s) end
    return format("%d:%02d", m, s)
end

local function Signed(d)
    if abs(d) < 0.5 then return "0:00" end
    return (d < 0 and "-" or "+") .. Clock(abs(d))
end

local function Say(fs, text)
    if fs.said ~= text then
        fs:SetText(text)
        fs.said = text
    end
end

local function Tint(fs, color)
    if fs.tint ~= color then
        fs:SetTextColor(color[1], color[2], color[3])
        fs.tint = color
    end
end

local function Norm(name)
    return (name:lower():gsub("[^%w]", ""))
end

local function Add(name, id)
    count = count + 1
    local e = entries[count]
    if not e then
        e = {}
        entries[count] = e
    end
    e.name, e.id = name, id
end

local function ByKill(at)
    return function(a, b)
        local x, y = at[a] or 1e9, at[b] or 1e9
        if x ~= y then return x < y end
        return a < b
    end
end

local function Order(inst, rec, run)
    count, complete = 0, false
    wipe(seen)
    wipe(byName)
    wipe(extra)
    local bosses = type(rec.bosses) == "table" and rec.bosses or EMPTY
    for id, boss in pairs(bosses) do
        if type(boss) == "table" and type(boss.name) == "string" then byName[Norm(boss.name)] = id end
    end
    local ref = run.ref
    local at = run.at or EMPTY
    local pbAt = ref and ref.at or EMPTY
    local killed = run.k or EMPTY
    local data = ns.DUNGEONS and ns.DUNGEONS[inst]
    if data then
        local names, all, last = data.bosses, true, false
        for i, name in ipairs(names) do
            local id = byName[Norm(name)]
            local hit = id and killed[id] or false
            if i == #names then last = hit end
            if not hit then all = false end
            if not data.wings or (id and (hit or pbAt[id])) then
                Add(name, id)
                if id then seen[id] = true end
            end
        end
        complete = not data.wings and #names > 0 and (last or all)
    end
    for id in pairs(killed) do
        if not seen[id] then extra[#extra + 1] = id end
    end
    sort(extra, ByKill(at))
    for _, id in ipairs(extra) do
        local boss = bosses[id]
        Add(type(boss) == "table" and boss.name or "Boss", id)
    end
end

local function Row(i)
    local row = rows[i]
    if row then return row end
    row = {}
    local top = TITLE_H + (i - 1) * ROW_H
    row.delta = Text(frame, 10.5, T.muted, "RIGHT", "mono")
    row.delta:SetPoint("TOPRIGHT", -PAD, -top - 5)
    row.delta:SetWidth(DELTA_W)
    row.time = Text(frame, 10.5, T.muted, "RIGHT", "mono")
    row.time:SetPoint("TOPRIGHT", -PAD - DELTA_W - 4, -top - 5)
    row.time:SetWidth(TIME_W)
    row.name = Text(frame, 12, T.muted)
    row.name:SetPoint("TOPLEFT", PAD, -top - 4)
    row.name:SetPoint("RIGHT", row.time, "LEFT", -6, 0)
    row.div = Fill(frame, T.line, nil, "ARTWORK")
    row.div:SetPoint("TOPLEFT", PAD, -top - ROW_H)
    row.div:SetPoint("TOPRIGHT", -PAD, -top - ROW_H)
    row.div:SetHeight(1)
    rows[i] = row
    return row
end

local function DrawRow(row, e, rec, run)
    local id = e.id
    local at = run.at and id and run.at[id]
    local pbAt = run.ref and run.ref.at
    local pbT = pbAt and id and pbAt[id]
    local killed = id and run.k and run.k[id]
    local boss = id and type(rec.bosses) == "table" and rec.bosses[id]
    Say(row.name, e.name)
    Tint(row.name, killed and T.fg or T.muted)
    if killed and at then
        Say(row.time, Clock(at))
        local record = type(boss) == "table" and boss.split and boss.kills > 1 and at <= boss.split + 0.01
        Tint(row.time, record and T.gold or T.fg)
    elseif pbT then
        Say(row.time, Clock(pbT))
        Tint(row.time, T.muted)
    else
        Say(row.time, "-")
        Tint(row.time, T.muted)
    end
    if killed and at and pbT then
        local d = at - pbT
        Say(row.delta, Signed(d))
        Tint(row.delta, abs(d) < 0.5 and T.muted or d < 0 and T.up or T.dn)
    else
        Say(row.delta, "")
    end
    row.name:Show()
    row.time:Show()
    row.delta:Show()
end

local function Foot(run)
    local best = run.ref and run.ref.s
    local rates = ""
    if run.s >= RATE_AFTER then
        local hours = run.s / 3600
        rates = format("%s XP/h  %s/h", Num((run.x or 0) / hours), Money((run.g or 0) / hours))
    end
    Say(frame.rates, rates)
    Say(frame.best, best and ("Best " .. Clock(best)) or "")
end

local function Draw(inst, rec, run)
    local data = ns.DUNGEONS and ns.DUNGEONS[inst]
    Say(frame.title, rec.name or data and data.name or "Instance")
    Say(frame.clock, Clock(run.s))
    local height = TITLE_H
    local shown = not folded
    for i = 1, count do
        local row = Row(i)
        if shown then DrawRow(row, entries[i], rec, run) end
    end
    for i = 1, #rows do
        if folded or i > count then
            rows[i].name:Hide()
            rows[i].time:Hide()
            rows[i].delta:Hide()
        end
        rows[i].div:SetShown(shown and i < count)
    end
    if shown then
        Foot(run)
        height = TITLE_H + count * ROW_H + FOOT_H
    end
    frame.footBg:SetShown(shown)
    frame.foot:SetShown(shown)
    frame.rates:SetShown(shown)
    frame.best:SetShown(shown)
    if drawn.height ~= height then
        drawn.height = height
        frame:SetHeight(height)
    end
end

local function Place()
    local pos = ns.opt and ns.opt.splitPos
    frame:ClearAllPoints()
    if type(pos) == "table" and type(pos[1]) == "number" and type(pos[2]) == "number" then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    else
        frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -240)
    end
end

local function SavePos()
    local left, top = frame:GetLeft(), frame:GetTop()
    if ns.opt and ns.Plain(left) and ns.Plain(top) then ns.opt.splitPos = { left, top } end
end

local Tick

local function Make()
    frame = CreateFrame("Frame", "ScarletSplitHUD", UIParent)
    frame:SetSize(W, TITLE_H)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    if frame.SetDontSavePosition then frame:SetDontSavePosition(true) end
    Fill(frame, T.bg, 0.94):SetAllPoints()
    Border(frame, T.line2)
    local head = CreateFrame("Button", nil, frame)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(TITLE_H - 1)
    head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    head:RegisterForDrag("LeftButton")
    Fill(head, T.panel, 1, "BACKGROUND"):SetAllPoints()
    Hair(head, "BOTTOM")
    frame.clock = Text(head, 22, T.accent, "RIGHT", "display")
    frame.clock:SetPoint("RIGHT", -PAD + 1, 0)
    frame.title = Text(head, 19, T.fg, "LEFT", "display")
    frame.title:SetPoint("LEFT", PAD - 1, 0)
    frame.title:SetPoint("RIGHT", frame.clock, "LEFT", -8, 0)
    frame.footBg = Fill(frame, T.win, 1, "BACKGROUND", 1)
    frame.footBg:SetPoint("BOTTOMLEFT", 1, 1)
    frame.footBg:SetPoint("BOTTOMRIGHT", -1, 1)
    frame.footBg:SetHeight(FOOT_H - 1)
    frame.foot = Fill(frame, T.line, nil, "ARTWORK")
    frame.foot:SetPoint("BOTTOMLEFT", 0, FOOT_H)
    frame.foot:SetPoint("BOTTOMRIGHT", 0, FOOT_H)
    frame.foot:SetHeight(1)
    frame.rates = Text(frame, 11, T.muted)
    frame.rates:SetPoint("BOTTOMLEFT", PAD, 8)
    frame.best = Text(frame, 11, T.muted, "RIGHT")
    frame.best:SetPoint("BOTTOMRIGHT", -PAD, 8)
    head:SetScript("OnDragStart", function()
        dragged = true
        frame:StartMoving()
    end)
    head:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePos()
        C_Timer.After(0, function() dragged = false end)
    end)
    head:SetScript("OnClick", function(_, button)
        if dragged then return end
        if button == "RightButton" then
            local _, _, run = Dg.Live()
            if run then run.hid = true end
        else
            folded = not folded
        end
        Tick()
    end)
    frame:SetScript("OnHide", function(self)
        self:StopMovingOrSizing()
    end)
    Place()
    frame:Hide()
end

local function Plural(n, one, many)
    return format("%d %s", n, n == 1 and one or many)
end

local function Cleared(run, needed)
    local at = run.at
    if not (at and needed and run.b >= needed) then return nil end
    wipe(scratch)
    for _, s in pairs(at) do scratch[#scratch + 1] = s end
    sort(scratch)
    return scratch[needed]
end

local function BuildCard()
    card = CreateFrame("Frame", "ScarletSplitCard", UIParent)
    card:SetFrameStrata("HIGH")
    Fill(card, T.card, 0.96):SetAllPoints()
    Border(card, T.line2)
    local rail = Fill(card, T.accent, 1, "ARTWORK")
    rail:SetPoint("TOPLEFT", 1, -1)
    rail:SetPoint("BOTTOMLEFT", 1, 1)
    rail:SetWidth(3)
    card.name = Text(card, 12, T.muted)
    card.name:SetPoint("TOPLEFT", 14, -10)
    card.name:SetPoint("RIGHT", -10, 0)
    card.time = Text(card, 24, T.fg, "LEFT", "display")
    card.time:SetPoint("TOPLEFT", 14, -26)
    card.delta = Text(card, 14, T.muted, "LEFT", "strong")
    card.delta:SetPoint("BOTTOMLEFT", card.time, "BOTTOMRIGHT", 10, 3)
    card.detail = Text(card, 12, T.text)
    card.detail:SetPoint("BOTTOMLEFT", 14, 10)
    card.detail:SetPoint("RIGHT", -10, 0)
    card:Hide()
    Alerts.Fade(card, CARD_HOLD)
    Alerts.Closable(card)
end

local function ShowCard(w)
    if not card then BuildCard() end
    local inst, rec, run = w.inst, w.rec, w.run
    local data = ns.DUNGEONS and ns.DUNGEONS[inst]
    local needed = Dg.Needed(inst)
    local qualifying = Cleared(run, needed)
    local best = run.ref and run.ref.s
    card.name:SetText(rec.name or data and data.name or "Instance")
    card.time:SetText(Clock(qualifying or run.s))
    if qualifying and rec.pb and rec.pb.t == run.t then
        card.delta:SetText("New best")
        card.delta:SetTextColor(T.gold[1], T.gold[2], T.gold[3])
    elseif qualifying and best then
        local d = qualifying - best
        card.delta:SetText(Signed(d))
        local c = d < 0 and T.up or T.dn
        card.delta:SetTextColor(c[1], c[2], c[3])
    else
        card.delta:SetText("")
    end
    card.detail:SetText(format("%s  %s  %s XP  %s", Plural(run.b, "boss", "bosses"),
        run.d == 0 and "No deaths" or Plural(run.d, "death", "deaths"), Num(run.x or 0), Money(run.g or 0)))
    Alerts.Beside(card, CARD_W, CARD_H)
    Alerts.Raise(card)
end

local function Remember(inst, rec, run)
    watch = watch or {}
    watch.inst, watch.rec, watch.run = inst, rec, run
end

local function Offer(w)
    if w.run.sm then return end
    for _, p in ipairs(pending) do
        if p.run == w.run then return end
    end
    pending[#pending + 1] = { inst = w.inst, rec = w.rec, run = w.run }
end

local function Leave(w)
    if w.run.b >= (Dg.Needed(w.inst) or 1e9) then Offer(w) end
end

local function Release()
    while pending[1] and pending[1].run.sm do tremove(pending, 1) end
    local w = pending[1]
    if not w or Alerts.Quiet() or (card and card:IsShown()) then return end
    tremove(pending, 1)
    w.run.sm = true
    ShowCard(w)
end

local function Keep(active)
    if active and not ticker then
        ticker = C_Timer.NewTicker(1, ns.Perf.Fn("SplitHUD:Tick", Tick))
    elseif not active and ticker then
        ticker:Cancel()
        ticker = nil
    end
end

function Tick()
    if not Enabled() then
        watch = nil
        wipe(pending)
        if frame then frame:Hide() end
        if card then Alerts.Dismiss(card) end
        Keep(false)
        return
    end
    if ns.opt.paused then
        local _, kind = IsInInstance()
        if frame and ns.Plain(kind) and kind ~= "party" and kind ~= "raid" then frame:Hide() end
        return
    end
    local inst, rec, run = Dg.Live()
    if inst and rec and run then
        if watch and watch.run ~= run then Leave(watch) end
        Remember(inst, rec, run)
        Order(inst, rec, run)
        if complete then Offer(watch) end
        if not run.hid then
            if not frame then Make() end
            Draw(inst, rec, run)
            frame:Show()
        elseif frame then
            frame:Hide()
        end
    else
        if frame then frame:Hide() end
        if watch then Leave(watch) end
        watch = nil
    end
    Release()
    Keep(inst ~= nil or pending[1] ~= nil)
end

--- The settings switch changed: show or hide the timer for the run in progress.
function SplitHUD.Apply()
    Tick()
end

ns.Tap("Z", function()
    C_Timer.After(0, Tick)
end)

local frameEvents = CreateFrame("Frame")
local H = {}

function H.PLAYER_ENTERING_WORLD()
    C_Timer.After(3, Tick)
end

ns.Listen(frameEvents, H, "SplitHUD")
