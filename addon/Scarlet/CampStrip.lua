local _, ns = ...

local floor, max, min, format = math.floor, math.max, math.min, string.format
local Plain = ns.Plain

local CampStrip = {}
ns.CampStrip = CampStrip

local W = 240
local PAD, ROW_H, BAR_H = 10, 16, 6
local TOP_GAP, FALLBACK_TOP = 6, -60
local SAMPLE_EVERY, SAMPLES_KEPT, RATE_AFTER = 10, 180, 60
local FULL = 1.5
local BUFFS = {
    { id = 1229741, name = "Camp Benefits" },
    { id = 1289378, name = "Warmth" },
    { id = 1232234, name = "Cozy Fire" },
}
local HEIGHT = PAD * 2 + ROW_H + BAR_H + 6 + ROW_H + 4 + #BUFFS * ROW_H

local frame, ticker
local open, dismissed, hiding = false, false, false
local samples = {}
local anchoredTo

local function Enabled()
    return not ns.opt or ns.opt.campStrip ~= false
end

local function Rested()
    if not ns.Cap.Levelling() then return end
    local m = UnitXPMax("player")
    if not Plain(m) or type(m) ~= "number" or m <= 0 then return end
    local x = GetXPExhaustion()
    if issecretvalue(x) then return end
    if x == nil then return 0, m end
    if type(x) ~= "number" then return end
    return x, m
end

local function Aura(id)
    local units = C_UnitAuras
    if not (units and units.GetPlayerAuraBySpellID) then return end
    local a = units.GetPlayerAuraBySpellID(id)
    if not Plain(a) or type(a) ~= "table" then return end
    local expires, duration = a.expirationTime, a.duration
    if not (Plain(expires) and Plain(duration) and type(expires) == "number" and type(duration) == "number") then
        return true
    end
    if duration <= 0 then return true end
    return true, max(0, expires - GetTime())
end

local function Build()
    local ui = ns.UI
    local T = ui.T
    local f = CreateFrame("Frame", "ScarletCampStrip", UIParent)
    f:SetSize(W, HEIGHT)
    f:SetFrameStrata("MEDIUM")
    ui.Fill(f, T.bg, 0.92):SetAllPoints()
    ui.Border(f, T.line2)
    f.share = ui.Text(f, 13, T.fg, "LEFT", "strong")
    f.share:SetPoint("TOPLEFT", PAD, -PAD)
    f.track = CreateFrame("Frame", nil, f)
    f.track:SetPoint("TOPLEFT", PAD, -(PAD + ROW_H))
    f.track:SetPoint("TOPRIGHT", -PAD, -(PAD + ROW_H))
    f.track:SetHeight(BAR_H)
    ui.Fill(f.track, T.card, 1):SetAllPoints()
    f.fill = ui.Fill(f.track, T.s4, 0.8, "ARTWORK")
    f.fill:SetPoint("TOPLEFT")
    f.fill:SetPoint("BOTTOMLEFT")
    f.fill:SetWidth(1)
    local mark = ui.Fill(f.track, T.line2, nil, "OVERLAY")
    local markX = floor((W - PAD * 2) / FULL)
    mark:SetPoint("TOPLEFT", markX, 0)
    mark:SetPoint("BOTTOMLEFT", markX, 0)
    mark:SetWidth(1)
    f.rate = ui.Text(f, 12, T.text, "LEFT")
    f.rate:SetPoint("TOPLEFT", f.track, "BOTTOMLEFT", 0, -6)
    f.eta = ui.Text(f, 12, T.muted, "RIGHT")
    f.eta:SetPoint("TOPRIGHT", f.track, "BOTTOMRIGHT", 0, -6)
    f.buffs = {}
    for i, b in ipairs(BUFFS) do
        local row = {}
        row.name = ui.Text(f, 12, T.muted, "LEFT")
        row.name:SetPoint("TOPLEFT", PAD, -(PAD + ROW_H + BAR_H + 6 + ROW_H + 4 + (i - 1) * ROW_H))
        row.name:SetText(b.name)
        row.left = ui.Text(f, 12, T.text, "RIGHT")
        row.left:SetPoint("TOPRIGHT", -PAD, -(PAD + ROW_H + BAR_H + 6 + ROW_H + 4 + (i - 1) * ROW_H))
        f.buffs[i] = row
    end
    f:Hide()
    ns.Alerts.Closable(f)
    f:HookScript("OnHide", function()
        if open and not hiding then dismissed = true end
    end)
    return f
end

local function Place()
    local bar = _G.ScarletXPBar
    local under = bar and bar:IsShown() and bar or nil
    if under == anchoredTo and frame:GetNumPoints() > 0 then return end
    anchoredTo = under
    frame:ClearAllPoints()
    if under then
        frame:SetPoint("TOP", under, "BOTTOM", 0, -TOP_GAP)
    else
        frame:SetPoint("TOP", UIParent, "TOP", 0, FALLBACK_TOP)
    end
end

local function HideStrip()
    if not (frame and frame:IsShown()) then return end
    hiding = true
    frame:Hide()
    hiding = false
end

local function Sample(x)
    local now = GetTime()
    local last = samples[#samples]
    if last and now - last[1] < SAMPLE_EVERY then return end
    samples[#samples + 1] = { now, x }
    if #samples > SAMPLES_KEPT then table.remove(samples, 1) end
end

local function Rate()
    local first, last = samples[1], samples[#samples]
    if not (first and last) then return end
    local span = last[1] - first[1]
    if span < RATE_AFTER then return end
    return (last[2] - first[2]) / span
end

local function Draw(x, m)
    local T = ns.UI.T
    local share = x / m
    frame.share:SetText(format("%d%% of a level", floor(share * 100)))
    local trackW = W - PAD * 2
    frame.fill:SetWidth(max(1, min(1, share / FULL) * trackW))
    frame.fill:SetShown(x > 0)
    local rate = Rate()
    if rate then
        frame.rate:SetText(format("%+.1f%% an hour", rate * 3600 / m * 100))
    else
        frame.rate:SetText("")
    end
    if x >= m * FULL - 0.5 then
        frame.eta:SetText("Full")
    elseif rate and rate > 0 then
        frame.eta:SetText(ns.UI.Duration((m * FULL - x) / rate) .. " to 150%")
    else
        frame.eta:SetText("")
    end
    for i, b in ipairs(BUFFS) do
        local row = frame.buffs[i]
        local on, left = Aura(b.id)
        local c = on and T.fg or T.muted
        row.name:SetTextColor(c[1], c[2], c[3])
        row.left:SetText(left and ns.UI.Duration(left) or "")
    end
end

local function Tick()
    if not open or not Enabled() then
        HideStrip()
        return
    end
    local x, m = Rested()
    if not x then
        HideStrip()
        return
    end
    Sample(x)
    if dismissed then return end
    if not (frame and frame:IsShown()) then
        if ns.Alerts.Quiet() then return end
        frame = frame or Build()
        Place()
        frame:Show()
    end
    Place()
    Draw(x, m)
end

local function Stop()
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
    HideStrip()
    wipe(samples)
end

local function Start()
    if ticker then return end
    ticker = C_Timer.NewTicker(1, ns.Perf.Fn("CampStrip:Tick", Tick))
    Tick()
end

--- Applies the Settings switch: starts the strip when it is on in an open camp visit and removes it when it is off.
function CampStrip.Apply()
    if open and Enabled() then
        dismissed = false
        Start()
        Tick()
    else
        Stop()
    end
end

ns.Tap("CP", function(state)
    if state == "1" then
        open = true
        dismissed = false
        wipe(samples)
        if Enabled() then Start() end
    elseif state == "0" then
        open = false
        dismissed = false
        Stop()
    end
end)
