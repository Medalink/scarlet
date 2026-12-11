local _, ns = ...
local C_Timer = ns.Timer

local floor, abs, format, min = math.floor, math.abs, string.format, math.min
local ipairs, pairs, type, wipe, sort, tremove, pcall = ipairs, pairs, type, wipe, table.sort, table.remove, pcall
local UI, Dg, Alerts = ns.UI, ns.Dg, ns.Alerts
local T, Fill, Border, Hair, Text, Num, Money = UI.T, UI.Fill, UI.Border, UI.Hair, UI.Text, UI.Num, UI.Money

local SplitHUD = {}
ns.SplitHUD = SplitHUD

local W, PAD = 300, 10
local HEAD_H, ROW_H, PORT = 50, 34, 26
local CELL_W, CELL_H, CELL_PORT, PER_ROW = 56, 56, 44, 5
local RARE_H, CHIP, CHIPS = 28, 20, 8
local FOOT_H = 40
local MAX_LIST, MAX_CELLS = 12, 25
local TIME_W, DELTA_W = 46, 46
local CARD_W, CARD_H, CARD_HOLD = 300, 112, 20
local RATE_AFTER = 60
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local EMPTY = {}

local STYLE = {
    next = { ring = T.gold, art = 1, gray = false, tick = false },
    idle = { ring = T.line2, art = 0.9, gray = false, tick = false },
    dead = { ring = T.line2, art = 0.45, gray = true, tick = true },
    unseen = { ring = T.line, art = 0.35, gray = true, tick = false },
    spotted = { ring = T.dn, art = 1, gray = false, tick = false },
    killed = { ring = T.gold, art = 0.6, gray = true, tick = true },
}

local SetPortrait = _G.SetPortraitTextureFromCreatureDisplayID

local frame, card, ticker
local rows, cells, chips = {}, {}, {}
local entries, count = {}, 0
local scratch, extra = {}, {}
local watch, folded, dragged
local pending = {}
local drawn = { height = 0 }
local view = { done = 0, total = 0, complete = false, nextAt = nil }
local questFor, questList = {}, nil
local rareEntries, rareCount = {}, 0

local function Enabled()
    local opt = ns.opt
    return opt and opt.splitHud ~= false
end

local function Grid()
    return ns.opt and ns.opt.hudMode == "grid"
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
        return true
    end
    return false
end

local function Tint(fs, color)
    if fs.tint ~= color then
        fs:SetTextColor(color[1], color[2], color[3])
        fs.tint = color
    end
end

local function Plural(n, one, many)
    return format("%d %s", n, n == 1 and one or many)
end

local function Round(v)
    return floor(v + 0.5)
end

local function Masked(owner, texture)
    if not owner.CreateMaskTexture then return end
    local m = owner:CreateMaskTexture()
    m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    m:SetAllPoints(texture)
    texture:AddMaskTexture(m)
end

local function Disc(parent, size)
    local d = CreateFrame("Frame", nil, parent)
    d:SetSize(size, size)
    d.ring = Fill(d, T.line2, nil, "BACKGROUND")
    d.ring:SetAllPoints()
    d.back = Fill(d, T.card, 1, "BORDER")
    d.back:SetPoint("TOPLEFT", 2, -2)
    d.back:SetPoint("BOTTOMRIGHT", -2, 2)
    d.art = d:CreateTexture(nil, "ARTWORK")
    d.art:SetPoint("TOPLEFT", 2, -2)
    d.art:SetPoint("BOTTOMRIGHT", -2, 2)
    d.letter = Text(d, size * 0.5, T.muted, "CENTER", "display")
    d.letter:SetPoint("CENTER", 0, 0)
    d.tick = Fill(d, T.up, 1, "OVERLAY")
    d.tick:SetSize(10, 10)
    d.tick:SetPoint("BOTTOMRIGHT", 1, -1)
    Masked(d, d.ring)
    Masked(d, d.back)
    Masked(d, d.art)
    Masked(d, d.tick)
    d.tick:Hide()
    return d
end

local function Paint(d, name, display, state)
    if d.display ~= display or d.named ~= name then
        d.display, d.named = display, name
        local ok = false
        if display and SetPortrait then ok = pcall(SetPortrait, d.art, display) end
        d.art:SetShown(ok)
        d.letter:SetShown(not ok)
        if not ok then d.letter:SetText((name:match("%w") or "?"):upper()) end
    end
    if d.state == state then return end
    d.state = state
    local s = STYLE[state]
    d.ring:SetVertexColor(s.ring[1], s.ring[2], s.ring[3], s.ring[4] or 1)
    d.art:SetAlpha(s.art)
    d.art:SetDesaturated(s.gray)
    d.letter:SetAlpha(s.art)
    d.tick:SetShown(s.tick)
end

local function QuestsByBoss(inst, wing)
    local list = Dg.ActiveQuests(inst, wing)
    if list ~= questList then
        questList = list
        wipe(questFor)
        for _, q in ipairs(list) do
            for id in pairs(q.bosses) do
                local l = questFor[id]
                if not l then
                    l = {}
                    questFor[id] = l
                end
                l[#l + 1] = q
            end
        end
    end
    return questFor
end

local function Entry()
    count = count + 1
    local e = entries[count]
    if not e then
        e = {}
        entries[count] = e
    end
    return e
end

local sortAt
local function CmpKill(a, b)
    local x, y = sortAt[a] or 1e9, sortAt[b] or 1e9
    if x ~= y then return x < y end
    return a < b
end

local function Build(inst, rec, run)
    count = 0
    local at = run.at or EMPTY
    local wipes = run.bossWipes or EMPTY
    local durs = run.bossDur or EMPTY
    local list = Dg.WingBosses(inst, run.w)
    local done, firstOpen = 0, nil
    for _, b in ipairs(list) do
        local e = Entry()
        e.id, e.name, e.display = b.id, b.name, b.display
        e.at = at[b.id]
        e.killed = e.at ~= nil
        local w = wipes[b.id]
        e.wipes, e.hp = w and w.c or 0, w and w.hp
        e.dur = durs[b.id]
        e.record = Dg.BossRecord(rec, b)
        if e.killed then done = done + 1 elseif not firstOpen then firstOpen = count end
    end
    view.done, view.total, view.nextAt = done, #list, firstOpen
    view.complete = #list > 0 and (done == #list or (not Dg.Wings(inst) and at[list[#list].id] ~= nil))
    wipe(extra)
    for id in pairs(at) do
        if not Dg.FindBoss(inst, id) then extra[#extra + 1] = id end
    end
    sortAt = at
    sort(extra, CmpKill)
    local known = type(rec.bosses) == "table" and rec.bosses or EMPTY
    for _, id in ipairs(extra) do
        local e = Entry()
        local boss = known[id]
        e.id, e.name, e.display = id, type(boss) == "table" and boss.name or "Boss", nil
        e.at, e.killed, e.wipes, e.hp, e.dur, e.record = at[id], true, 0, nil, durs[id], boss
    end
    if #list == 0 then view.done = count end
end

local function Tip(self)
    local e = self.entry
    if not e then return end
    local run = select(3, Dg.Live())
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(e.name, T.fg[1], T.fg[2], T.fg[3])
    if e.killed and e.at then
        GameTooltip:AddDoubleLine("Defeated", Clock(e.at), T.muted[1], T.muted[2], T.muted[3], T.fg[1], T.fg[2], T.fg[3])
    end
    local pbAt = run and run.ref and run.ref.at
    local pbT = pbAt and pbAt[e.id]
    if pbT then
        local text = Clock(pbT)
        if e.at then
            local d = e.at - pbT
            text = format("%s  (%s)", text, Signed(d))
        end
        GameTooltip:AddDoubleLine("Best", text, T.muted[1], T.muted[2], T.muted[3], T.fg[1], T.fg[2], T.fg[3])
    end
    if e.dur then
        GameTooltip:AddDoubleLine("Fight", Clock(e.dur), T.muted[1], T.muted[2], T.muted[3], T.fg[1], T.fg[2], T.fg[3])
    end
    if e.wipes > 0 then
        local text = Plural(e.wipes, "wipe", "wipes")
        if e.hp then text = format("%s, lowest %d%%", text, Round(e.hp)) end
        GameTooltip:AddDoubleLine("Wipes", text, T.muted[1], T.muted[2], T.muted[3], T.dn[1], T.dn[2], T.dn[3])
    end
    local quests = questFor[e.id]
    if quests then
        for _, q in ipairs(quests) do
            GameTooltip:AddLine(q.title, T.gold[1], T.gold[2], T.gold[3])
            for _, o in ipairs(q.objectives) do
                local c = o.done and T.up or T.text
                GameTooltip:AddLine(o.text, c[1], c[2], c[3])
            end
        end
    end
    GameTooltip:Show()
end

local function Untip()
    GameTooltip:Hide()
end

local function Row(i)
    local row = rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -(HEAD_H + (i - 1) * ROW_H))
    row:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -(HEAD_H + (i - 1) * ROW_H))
    row.hl = Fill(row, T.accent, 0.1, "BACKGROUND")
    row.hl:SetAllPoints()
    row.rail = Fill(row, T.accent, 1, "ARTWORK")
    row.rail:SetPoint("TOPLEFT", 0, 0)
    row.rail:SetPoint("BOTTOMLEFT", 0, 0)
    row.rail:SetWidth(2)
    row.disc = Disc(row, PORT)
    row.disc:SetPoint("LEFT", PAD - 1, 0)
    row.delta = Text(row, 10.5, T.muted, "RIGHT", "mono")
    row.delta:SetPoint("TOPRIGHT", -PAD, -6)
    row.delta:SetWidth(DELTA_W)
    row.time = Text(row, 10.5, T.muted, "RIGHT", "mono")
    row.time:SetPoint("TOPRIGHT", -PAD - DELTA_W - 2, -6)
    row.time:SetWidth(TIME_W)
    row.quest = Text(row, 13, T.gold, "CENTER", "display")
    row.quest:SetPoint("TOPRIGHT", row.time, "TOPLEFT", -2, 1)
    row.quest:SetWidth(10)
    row.name = Text(row, 12, T.text)
    row.name:SetPoint("TOPLEFT", PAD + PORT + 6, -5)
    row.name:SetPoint("RIGHT", row.quest, "LEFT", -2, 0)
    row.sub = Text(row, 10, T.dim)
    row.sub:SetPoint("BOTTOMLEFT", PAD + PORT + 6, 5)
    row.wipe = Text(row, 10, T.dn, "RIGHT")
    row.wipe:SetPoint("BOTTOMRIGHT", -PAD, 5)
    row.div = Fill(row, T.line, nil, "ARTWORK")
    row.div:SetPoint("BOTTOMLEFT", PAD, 0)
    row.div:SetPoint("BOTTOMRIGHT", -PAD, 0)
    row.div:SetHeight(1)
    row:SetScript("OnEnter", Tip)
    row:SetScript("OnLeave", Untip)
    rows[i] = row
    return row
end

local function Cell(i)
    local cell = cells[i]
    if cell then return cell end
    cell = CreateFrame("Button", nil, frame)
    cell:SetSize(CELL_W, CELL_H)
    local col, line = (i - 1) % PER_ROW, floor((i - 1) / PER_ROW)
    cell:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + col * CELL_W, -(HEAD_H + 4 + line * CELL_H))
    cell.disc = Disc(cell, CELL_PORT)
    cell.disc:SetPoint("TOP", 0, -2)
    cell.at = Text(cell, 10, T.muted, "CENTER", "mono")
    cell.at:SetPoint("BOTTOM", 0, 0)
    cell:SetScript("OnEnter", Tip)
    cell:SetScript("OnLeave", Untip)
    cells[i] = cell
    return cell
end

local function DrawRow(row, e, isNext, run)
    row.entry = e
    local state = e.killed and "dead" or isNext and "next" or "idle"
    Paint(row.disc, e.name, e.display, state)
    row.hl:SetShown(isNext)
    row.rail:SetShown(isNext)
    Say(row.name, e.name)
    Tint(row.name, e.killed and T.muted or isNext and T.fg or T.text)
    local pbAt = run.ref and run.ref.at
    local pbT = pbAt and pbAt[e.id]
    if e.killed and e.at then
        Say(row.time, Clock(e.at))
        local boss = e.record
        local record = type(boss) == "table" and boss.split and boss.kills > 1 and e.at <= boss.split + 0.01
        Tint(row.time, record and T.gold or T.fg)
    elseif pbT then
        Say(row.time, Clock(pbT))
        Tint(row.time, T.dim)
    else
        Say(row.time, "-")
        Tint(row.time, T.dim)
    end
    if e.killed and e.at and pbT then
        local d = e.at - pbT
        Say(row.delta, Signed(d))
        Tint(row.delta, abs(d) < 0.5 and T.muted or d < 0 and T.up or T.dn)
    else
        Say(row.delta, "")
    end
    Say(row.sub, e.dur and ("Fight " .. Clock(e.dur)) or "")
    if e.wipes > 0 then
        Say(row.wipe, e.hp and format("%dw %d%%", e.wipes, Round(e.hp)) or format("%dw", e.wipes))
    else
        Say(row.wipe, "")
    end
    Say(row.quest, questFor[e.id] and "!" or "")
end

local function DrawCell(cell, e, isNext)
    cell.entry = e
    Paint(cell.disc, e.name, e.display, e.killed and "dead" or isNext and "next" or "idle")
    Say(cell.at, e.killed and e.at and Clock(e.at) or "")
    if questFor[e.id] then Tint(cell.at, T.gold) else Tint(cell.at, T.muted) end
end

local function RareEntry()
    rareCount = rareCount + 1
    local e = rareEntries[rareCount]
    if not e then
        e = {}
        rareEntries[rareCount] = e
    end
    return e
end

local function BuildRares(inst, run)
    rareCount = 0
    local list = Dg.WingRares(inst, run.w)
    local saved = run.rares or EMPTY
    local seen, killed = 0, 0
    for pass = 1, 2 do
        for _, r in ipairs(list) do
            local s = saved[r.key]
            local state = s and s.killed and "killed" or s and s.spotted and "spotted" or "unseen"
            if (pass == 1) == (state ~= "unseen") then
                local e = RareEntry()
                e.key, e.name, e.display, e.state = r.key, r.name, r.display, state
            end
            if pass == 1 then
                if state == "killed" then killed = killed + 1 elseif state == "spotted" then seen = seen + 1 end
            end
        end
    end
    local total = #list
    for key, s in pairs(saved) do
        local known = false
        for _, r in ipairs(list) do
            if r.key == key then known = true end
        end
        if not known then
            local e = RareEntry()
            e.key, e.name, e.display = key, s.name or "Rare", nil
            e.state = s.killed and "killed" or "spotted"
            total = total + 1
            if s.killed then killed = killed + 1 end
        end
    end
    local unnamed = run.rareSpotted or 0
    if unnamed > 0 then
        local e = RareEntry()
        e.key, e.name, e.display, e.state = "?", unnamed == 1 and "Rare spawn" or format("Rare spawns (%d)", unnamed), nil, "spotted"
    end
    return total, killed
end

local function RareTip(self)
    local e = self.entry
    if not e then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(e.name, T.fg[1], T.fg[2], T.fg[3])
    local label = e.state == "killed" and "Killed" or e.state == "spotted" and "Spotted" or "Not seen"
    local c = e.state == "killed" and T.gold or e.state == "spotted" and T.dn or T.muted
    GameTooltip:AddLine(label, c[1], c[2], c[3])
    GameTooltip:Show()
end

local function Chip(i)
    local chip = chips[i]
    if chip then return chip end
    chip = CreateFrame("Button", nil, frame.rares)
    chip:SetSize(CHIP, CHIP)
    chip:SetPoint("LEFT", frame.rares, "LEFT", PAD + 64 + (i - 1) * (CHIP + 4), 0)
    chip.disc = Disc(chip, CHIP)
    chip.disc:SetAllPoints()
    chip:SetScript("OnEnter", RareTip)
    chip:SetScript("OnLeave", Untip)
    chips[i] = chip
    return chip
end

local function DrawRares(inst, run)
    local total, killed = BuildRares(inst, run)
    if rareCount == 0 then
        frame.rares:Hide()
        return false
    end
    frame.rares:Show()
    Say(frame.rareLabel, total > 0 and format("Rares %d/%d", killed, total) or "Rares")
    for i = 1, min(rareCount, CHIPS) do
        local chip = Chip(i)
        local e = rareEntries[i]
        chip.entry = e
        Paint(chip.disc, e.name, e.display, e.state)
        chip:Show()
    end
    for i = min(rareCount, CHIPS) + 1, #chips do chips[i]:Hide() end
    return true
end

local function Joined(parts)
    return table.concat(parts, "   ")
end

local lineA, lineB = {}, {}

local function MaxLevel()
    local cap = _G.GetMaxPlayerLevel and _G.GetMaxPlayerLevel() or 60
    return type(cap) == "number" and cap or 60
end

local function Foot(rec, run)
    wipe(lineA)
    lineA[#lineA + 1] = "Mobs " .. Dg.Mobs(run)
    lineA[#lineA + 1] = "Deaths " .. run.d
    if (run.wipes or 0) > 0 then lineA[#lineA + 1] = "Wipes " .. run.wipes end
    local intr = run.combat and run.combat.intr or 0
    if intr > 0 then lineA[#lineA + 1] = "Int " .. Num(intr) end
    Say(frame.footA, Joined(lineA))

    wipe(lineB)
    local pb = Dg.Pb(rec, run.w)
    if pb then lineB[#lineB + 1] = "Best " .. Clock(pb.s) end
    local hours = run.s / 3600
    local xp = run.s >= RATE_AFTER and (run.x or 0) / hours or 0
    if xp > 0 then
        lineB[#lineB + 1] = Num(xp) .. " XP/h"
    elseif run.s >= RATE_AFTER and (UnitLevel("player") or 0) >= MaxLevel() and run.combat and run.combat.dmg then
        lineB[#lineB + 1] = Num(run.combat.dmg / run.s) .. " DPS"
    end
    local loot = (run.lv or 0) + (run.g or 0)
    if loot > 0 then
        local text = "Loot " .. Money(loot)
        if run.s >= RATE_AFTER then text = text .. " (" .. Money(loot / hours) .. "/h)" end
        lineB[#lineB + 1] = text
    end
    Say(frame.footB, Joined(lineB))
end

local function Draw(inst, rec, run)
    local data = Dg.Data(inst)
    local winged = Dg.Wings(inst) ~= nil
    local title = run.w or rec.name or data and data.name or "Instance"
    if Say(frame.title, title) or frame.arrowFor ~= winged then
        frame.arrowFor = winged
        frame.arrow:SetShown(winged)
        frame.arrow:ClearAllPoints()
        frame.arrow:SetPoint("LEFT", frame.title, "LEFT", min(frame.title:GetStringWidth(), W - 120) + 4, 0)
    end
    frame.cycle:SetShown(winged)
    Say(frame.clock, Clock(run.s))
    Tint(frame.clock, view.complete and T.gold or T.accent)
    local grid = Grid()
    Say(frame.mode.text, grid and "List" or "Grid")

    Build(inst, rec, run)
    QuestsByBoss(inst, run.w)
    if view.total > 0 then
        Say(frame.progress, format("%d / %d defeated", view.done, view.total))
    else
        Say(frame.progress, view.done > 0 and (view.done .. " defeated") or "")
    end

    local shown = not folded
    local height = HEAD_H
    local cap = grid and MAX_CELLS or MAX_LIST
    local used = min(count, cap)
    local start = 1
    if not grid and count > cap then
        local focus = view.nextAt or count
        start = math.max(1, min(focus - 3, count - cap + 1))
    end
    if shown then
        if grid then
            for i = 1, used do DrawCell(Cell(i), entries[i], i == view.nextAt) end
        else
            for i = 1, used do
                local idx = start + i - 1
                DrawRow(Row(i), entries[idx], idx == view.nextAt, run)
            end
        end
    end
    for i = 1, #rows do
        local on = shown and not grid and i <= used
        rows[i]:SetShown(on)
        if on then rows[i].div:SetShown(i < used) end
    end
    for i = 1, #cells do cells[i]:SetShown(shown and grid and i <= used) end
    local body = 0
    if shown then
        body = grid and (used > 0 and floor((used - 1) / PER_ROW + 1) * CELL_H + 8 or 0) or used * ROW_H
        height = height + body
        if DrawRares(inst, run) then
            local top = HEAD_H + body
            if drawn.rareTop ~= top then
                drawn.rareTop = top
                frame.rares:ClearAllPoints()
                frame.rares:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -top)
                frame.rares:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -top)
            end
            height = height + RARE_H
        end
        Foot(rec, run)
        height = height + FOOT_H
    else
        frame.rares:Hide()
    end
    frame.footBg:SetShown(shown)
    frame.footLine:SetShown(shown)
    frame.footA:SetShown(shown)
    frame.footB:SetShown(shown)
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

local function Button(parent, text, color)
    local b = CreateFrame("Button", nil, parent)
    b.text = Text(b, 11, color, "RIGHT")
    b.text:SetAllPoints()
    b:SetScript("OnEnter", function(self) self.text:SetTextColor(T.fg[1], T.fg[2], T.fg[3]) end)
    b:SetScript("OnLeave", function(self) self.text:SetTextColor(color[1], color[2], color[3]) end)
    b.text:SetText(text)
    return b
end

local function Make()
    frame = CreateFrame("Frame", "ScarletSplitHUD", UIParent)
    frame:SetSize(W, HEAD_H)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    if frame.SetDontSavePosition then frame:SetDontSavePosition(true) end
    Fill(frame, T.bg, 0.94):SetAllPoints()
    Border(frame, T.line2)
    local head = CreateFrame("Button", nil, frame)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(HEAD_H - 1)
    head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    head:RegisterForDrag("LeftButton")
    Fill(head, T.panel, 1, "BACKGROUND"):SetAllPoints()
    Hair(head, "BOTTOM")
    frame.clock = Text(head, 24, T.accent, "RIGHT", "display")
    frame.clock:SetPoint("TOPRIGHT", -PAD + 1, -6)
    frame.title = Text(head, 18, T.fg, "LEFT", "display")
    frame.title:SetPoint("TOPLEFT", PAD - 1, -7)
    frame.title:SetPoint("RIGHT", frame.clock, "LEFT", -22, 0)
    frame.arrow = Text(head, 14, T.muted, "LEFT", "display")
    frame.arrow:SetText(">")
    frame.arrow:Hide()
    frame.progress = Text(head, 11, T.muted)
    frame.progress:SetPoint("BOTTOMLEFT", PAD - 1, 8)
    frame.mode = Button(head, "Grid", T.muted)
    frame.mode:SetSize(40, 14)
    frame.mode:SetPoint("BOTTOMRIGHT", -PAD + 1, 8)
    frame.mode:SetScript("OnClick", function()
        if ns.opt then ns.opt.hudMode = Grid() and "list" or "grid" end
        Tick()
    end)
    frame.cycle = CreateFrame("Button", nil, head)
    frame.cycle:SetPoint("TOPLEFT", frame.title, "TOPLEFT", 0, 2)
    frame.cycle:SetPoint("BOTTOMRIGHT", frame.title, "BOTTOMRIGHT", 0, -2)
    frame.cycle:SetScript("OnClick", function()
        Dg.NextWing()
        Tick()
    end)
    frame.cycle:Hide()
    frame.rares = CreateFrame("Frame", nil, frame)
    frame.rares:SetHeight(RARE_H)
    Hair(frame.rares, "TOP")
    frame.rareLabel = Text(frame.rares, 11, T.muted)
    frame.rareLabel:SetPoint("LEFT", PAD, 0)
    frame.rares:Hide()
    frame.footBg = Fill(frame, T.win, 1, "BACKGROUND", 1)
    frame.footBg:SetPoint("BOTTOMLEFT", 1, 1)
    frame.footBg:SetPoint("BOTTOMRIGHT", -1, 1)
    frame.footBg:SetHeight(FOOT_H - 1)
    frame.footLine = Fill(frame, T.line, nil, "ARTWORK")
    frame.footLine:SetPoint("BOTTOMLEFT", 0, FOOT_H)
    frame.footLine:SetPoint("BOTTOMRIGHT", 0, FOOT_H)
    frame.footLine:SetHeight(1)
    frame.footA = Text(frame, 11, T.text)
    frame.footA:SetPoint("BOTTOMLEFT", PAD, 22)
    frame.footA:SetPoint("RIGHT", -PAD, 0)
    frame.footB = Text(frame, 11, T.muted)
    frame.footB:SetPoint("BOTTOMLEFT", PAD, 7)
    frame.footB:SetPoint("RIGHT", -PAD, 0)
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

local function Cleared(inst, run, needed)
    local at = run.at
    if not (at and needed) then return nil end
    wipe(scratch)
    for _, b in ipairs(Dg.WingBosses(inst, run.w)) do
        if at[b.id] then scratch[#scratch + 1] = at[b.id] end
    end
    if #scratch < needed then return nil end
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
    card.bosses = Text(card, 12, T.text)
    card.bosses:SetPoint("TOPLEFT", 14, -58)
    card.bosses:SetPoint("RIGHT", -10, 0)
    card.counts = Text(card, 12, T.text)
    card.counts:SetPoint("TOPLEFT", 14, -75)
    card.counts:SetPoint("RIGHT", -10, 0)
    card.gains = Text(card, 12, T.text)
    card.gains:SetPoint("TOPLEFT", 14, -92)
    card.gains:SetPoint("RIGHT", -10, 0)
    card:Hide()
    Alerts.Fade(card, CARD_HOLD)
    Alerts.Closable(card)
end

local function ShowCard(w)
    if not card then BuildCard() end
    local inst, rec, run = w.inst, w.rec, w.run
    local needed = Dg.Needed(inst, run.w)
    local qualifying = Cleared(inst, run, needed)
    local best = run.ref and run.ref.s
    local list = Dg.WingBosses(inst, run.w)
    local done = 0
    for _, b in ipairs(list) do
        if run.at and run.at[b.id] then done = done + 1 end
    end
    card.name:SetText(run.w or rec.name or Dg.Data(inst) and Dg.Data(inst).name or "Instance")
    card.time:SetText(Clock(qualifying or run.s))
    if qualifying and rec.pb and rec.pb.t == run.t or qualifying and run.w and rec.wingPb and rec.wingPb[run.w]
        and rec.wingPb[run.w].t == run.t then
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
    card.bosses:SetText(#list > 0 and format("%d / %d bosses", done, #list) or Plural(run.b, "boss", "bosses"))
    local counts = { "Mobs " .. Dg.Mobs(run), run.d == 0 and "No deaths" or Plural(run.d, "death", "deaths") }
    if (run.wipes or 0) > 0 then counts[#counts + 1] = Plural(run.wipes, "wipe", "wipes") end
    card.counts:SetText(Joined(counts))
    card.gains:SetText(format("%s XP   %s", Num(run.x or 0), Money((run.lv or 0) + (run.g or 0))))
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
    if Dg.Cleared(w.inst, w.run) >= (Dg.Needed(w.inst, w.run.w) or 1e9) then Offer(w) end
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
        if not run.hid then
            if not frame then Make() end
            Draw(inst, rec, run)
            frame:Show()
            if view.complete then Offer(watch) end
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
