local _, ns = ...
local C_Timer = ns.Timer

local floor, ceil, max, min, pi = math.floor, math.ceil, math.max, math.min, math.pi
local format, type, tonumber = string.format, type, tonumber
local ipairs = ipairs
local UI, XPData = ns.UI, ns.XPData
local T, Fill, Border, Num = UI.T, UI.Fill, UI.Border, UI.Num

local XPBar = {}
ns.XPBar = XPBar

local DEFAULT_POS = { "TOP", "TOP", 0, -24 }
local ANCHORS = { TOP = true, BOTTOM = true, LEFT = true, RIGHT = true, CENTER = true, TOPLEFT = true,
    TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true }
local OUTLINE_FLAGS = { none = "", outline = "OUTLINE", thick = "THICKOUTLINE" }
local SHADOWS = { none = { 0, 0 }, soft = { 1, 0.8 }, heavy = { 2, 1 } }
local PACES = { quarter = true, hour = true, session = true }

XPBar.LIMITS = {
    fontSize = { 9, 24, 1, 13 },
    width = { 300, 1400, 20, 760 },
    barHeight = { 6, 40, 1, 14 },
    scale = { 50, 200, 5, 100 },
    background = { 0, 100, 5, 0 },
}

local PAD_X, PAD_TOP, PAD_BOTTOM, ROW_GAP, TRACK_GAP = 10, 7, 8, 5, 6
local GAP, SEP_GAP, LINE_FIT_GAP = 4, 6, 16
local HOVER_CLOSE_DELAY = 0.25
local PANEL_MIN_WIDTH = 640
local DASH, DASH_GAP = 6, 4
local QUEST_ORANGE = { 0xff / 255, 0x96 / 255, 0x3c / 255 }
local RECENT_PINK = { 0xff / 255, 0xa3 / 255, 0xb8 / 255 }
local SLICE_CUT_MIN = 4
local LAND_SECS, LAND_MIN = 1.2, 8
local POP_SECS, POP_IN, POP_HOLD, POP_SLIDE, POP_PAD = 2.4, 0.15, 1.8, 8, 5
local FX_STEP = 1 / 60

local STYLES = {
    m = { "body", T.muted }, n = { "body", T.text }, f = { "strong", T.fg }, a = { "strong", T.accentSoft },
    s = { "body", T.rest }, q = { "strong", QUEST_ORANGE }, r = { "strong", T.s4 },
}

local fallbackOpt
local bar, view, panel, outline, ticker
local fontGen = 0
local state = { preview = false, dragging = false, dragged = false }

local function Snap(v, limits)
    local lo, hi, step, default = limits[1], limits[2], limits[3], limits[4]
    v = tonumber(v) or default
    return min(hi, max(lo, lo + floor((v - lo) / step + 0.5) * step))
end

--- The XP bar's options in ns.opt.xpbar, with every value brought into range. Safe before login.
function XPBar.Opt()
    local root = ns.opt
    local o
    if type(root) == "table" then
        if type(root.xpbar) ~= "table" then root.xpbar = {} end
        o = root.xpbar
    else
        fallbackOpt = fallbackOpt or {}
        o = fallbackOpt
    end
    o.enabled = o.enabled == true
    o.locked = o.locked == true
    local pos = o.pos
    if type(pos) ~= "table" or not ANCHORS[pos[1]] or not ANCHORS[pos[2]] or type(pos[3]) ~= "number"
        or type(pos[4]) ~= "number" or (pos[5] ~= nil and (type(pos[5]) ~= "number" or pos[5] <= 0)) then
        o.pos = nil
    end
    if type(o.font) ~= "string" or o.font == "" then o.font = nil end
    local lim = XPBar.LIMITS
    o.fontSize = Snap(o.fontSize, lim.fontSize)
    o.width = Snap(o.width, lim.width)
    o.barHeight = Snap(o.barHeight, lim.barHeight)
    o.scale = Snap(o.scale, lim.scale)
    o.background = Snap(o.background, lim.background)
    if not OUTLINE_FLAGS[o.outline] then o.outline = "none" end
    if not SHADOWS[o.shadow] then o.shadow = "soft" end
    if o.ticks ~= 0 and o.ticks ~= 4 then o.ticks = 10 end
    if o.open ~= "hover" then o.open = "click" end
    if not PACES[o.pace] then o.pace = "hour" end
    if type(o.lines) ~= "table" then o.lines = {} end
    o.lines.top = o.lines.top ~= false
    o.lines.bottom = o.lines.bottom ~= false
    return o
end
local Opt = XPBar.Opt

--- Sets a font string to a role ("body", "strong" or "display") at a size, in the font, outline and shadow of the options.
function XPBar.SetFont(fs, role, size)
    local opt = Opt()
    local path, factor = UI.FaceOf(opt.font, role)
    size = max(6, floor(size * factor + 0.5))
    local flags = OUTLINE_FLAGS[opt.outline]
    if not (path and fs:SetFont(path, size, flags)) then fs:SetFont((GameFontNormal:GetFont()), size, flags) end
    local shadow = SHADOWS[opt.shadow]
    fs:SetShadowOffset(shadow[1], -shadow[1])
    fs:SetShadowColor(0, 0, 0, shadow[2])
end

--- A string that changes whenever a font setting or the font Scarlet follows changes.
function XPBar.FontSig(opt)
    return fontGen .. "|" .. opt.outline .. "|" .. opt.shadow .. "|" .. (UI.FaceOf(opt.font, "body") or "") .. "|"
        .. (UI.FaceOf(opt.font, "strong") or "") .. "|" .. (UI.FaceOf(opt.font, "display") or "")
end

local function K(n)
    if n >= 1e6 then return format("%.2fM", n / 1e6) end
    if n >= 99950 then return format("%dK", floor(n / 1000 + 0.5)) end
    if n >= 1000 then return format("%.1fK", n / 1000) end
    return format("%d", floor(n + 0.5))
end

local function Span(secs, minute)
    if not secs then return "-" end
    if secs < 60 then return minute and "<1m" or format("%ds", floor(secs)) end
    local m = floor(secs / 60 + 0.5)
    local h = floor(m / 60)
    if h >= 100 then return format("%dd %dh", floor(h / 24), h % 24) end
    if h > 0 then return format("%dh %02dm", h, m % 60) end
    return format("%dm", m)
end

local function Pct(v)
    return format("%.1f%%", v)
end

XPBar.Fmt = { K = K, Span = Span, Pct = Pct }

local function Put(line, n, text, style, size, sig, joined)
    local p = line.parts[n]
    if not p then
        p = { fs = line.host:CreateFontString(nil, "OVERLAY") }
        p.fs:SetWordWrap(false)
        line.parts[n] = p
    end
    if p.style ~= style or p.size ~= size or p.sig ~= sig then
        local def = STYLES[style]
        XPBar.SetFont(p.fs, def[1], size)
        p.fs:SetTextColor(def[2][1], def[2][2], def[2][3])
        p.style, p.size, p.sig, p.text = style, size, sig, nil
    end
    if p.text ~= text then
        p.fs:SetText(text)
        p.text = text
        p.w = p.fs:GetStringWidth() or 0
    elseif p.w == 0 and text ~= "" then
        p.w = p.fs:GetStringWidth() or 0
    end
    if not p.shown then
        p.fs:Show()
        p.shown = true
    end
    p.sep = style == "s"
    p.joined = joined
end

local function Place(line, n)
    local parts, host, align = line.parts, line.host, line.align
    local total = 0
    local gaps, placedW = line.gaps, line.placedW
    local moved = n ~= line.placedN
    for i = 1, n do
        local p = parts[i]
        local gap = (i == 1 or p.joined) and 0 or (p.sep or parts[i - 1].sep) and SEP_GAP or GAP
        if gaps[i] ~= gap or placedW[i] ~= p.w then
            gaps[i], placedW[i], moved = gap, p.w, true
        end
        total = total + p.w + gap
    end
    line.width = total
    if not moved then return end
    line.placedN = n
    if align == "RIGHT" then
        for i = n, 1, -1 do
            local fs = parts[i].fs
            fs:ClearAllPoints()
            if i == n then
                fs:SetPoint("RIGHT", host, "RIGHT", 0, 0)
            else
                fs:SetPoint("RIGHT", parts[i + 1].fs, "LEFT", -gaps[i + 1], 0)
            end
        end
    else
        for i = 1, n do
            local fs = parts[i].fs
            fs:ClearAllPoints()
            if i > 1 then
                fs:SetPoint("LEFT", parts[i - 1].fs, "RIGHT", gaps[i], 0)
            elseif align == "CENTER" then
                fs:SetPoint("LEFT", host, "CENTER", -total / 2, 0)
            else
                fs:SetPoint("LEFT", host, "LEFT", 0, 0)
            end
        end
    end
end

--- A line of text parts on host, font strings chained edge to edge so that a label and its value can use different
--- faces. align is "LEFT", "RIGHT" or "CENTER" and is where the line sticks to host. :Set(groups, size, sig) takes
--- groups, each a list of { text, style, joined } with a style from STYLES, and puts a separator between groups. A
--- part with joined set sits against the part before it with no gap.
function XPBar.Line(host, align)
    local line = { host = host, align = align, parts = {}, gaps = {}, placedW = {}, width = 0 }
    function line:Set(groups, size, sig)
        local n = 0
        for gi = 1, #groups do
            if gi > 1 then
                n = n + 1
                Put(self, n, "·", "s", size, sig)
            end
            for _, seg in ipairs(groups[gi]) do
                n = n + 1
                Put(self, n, seg[1], seg[2], size, sig, seg[3])
            end
        end
        for i = n + 1, #self.parts do
            local p = self.parts[i]
            if p.shown then
                p.fs:Hide()
                p.shown = false
            end
        end
        Place(self, n)
    end
    return line
end

local function Fit(a, b, ga, gb, avail, size, sig)
    a:Set(ga, size, sig)
    b:Set(gb, size, sig)
    while a.width + b.width + LINE_FIT_GAP > avail and (#ga > 1 or #gb > 1) do
        if #gb > 1 and (b.width >= a.width or #ga <= 1) then gb[#gb] = nil else ga[#ga] = nil end
        a:Set(ga, size, sig)
        b:Set(gb, size, sig)
    end
end

local function TopGroups(m)
    local left, right = {}, {}
    if m.levelSecs then left[#left + 1] = { { Span(m.levelSecs), "f" }, { "this level", "m" } } end
    left[#left + 1] = { { Span(m.sessionSecs), "f" }, { "session", "m" } }
    right[1] = { { Pct(m.capFraction * 100), "f" }, { "to " .. m.capLevel, "m" } }
    return left, right
end

local function BottomGroups(m)
    local left, right = {}, {}
    for i, t in ipairs(m.targets) do
        left[i] = { { tostring(t.level), i == 1 and "a" or "m" }, { Span(t.secs, true), i == 1 and "f" or "n" } }
    end
    right[1] = { { m.pace and K(m.pace) or "-", "a" }, { "/h", "m", true } }
    if m.questXP > 0 then
        local count = m.questsReady == 1 and "1 quest" or (m.questsReady .. " quests")
        right[#right + 1] = { { "+" .. K(m.questXP), "q" }, { count, "m" } }
    end
    if m.restedPct > 0 then right[#right + 1] = { { m.restedPct .. "%", "r" }, { "rested", "m" } } end
    return left, right
end

local function Holder(parent)
    local h = CreateFrame("Frame", nil, parent)
    return h
end

local function RowAt(h, y, height)
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", PAD_X, -y)
    h:SetPoint("TOPRIGHT", -PAD_X, -y)
    h:SetHeight(height)
end

--- The compact bar: a frame on parent, sized by :Apply(model, opt, width). It owns its frames and does not move
--- itself. Used for the bar on screen and for the preview in the settings.
function XPBar.NewView(parent)
    local f = CreateFrame("Frame", nil, parent)
    local edges = Border(f, T.line2)
    local backFill = Fill(f, T.bg, 1)
    backFill:SetAllPoints()
    local v = { frame = f }

    local topHost, mainHost, bottomHost = Holder(f), Holder(f), Holder(f)
    local topL, topR = XPBar.Line(topHost, "LEFT"), XPBar.Line(topHost, "RIGHT")
    local mid = XPBar.Line(mainHost, "CENTER")
    local botL, botR = XPBar.Line(bottomHost, "LEFT"), XPBar.Line(bottomHost, "RIGHT")

    local dia = Fill(mainHost, T.accent, 1, "ARTWORK")
    dia:SetSize(8, 8)
    dia:SetRotation(pi / 4)
    dia:SetPoint("LEFT", 5, 0)
    local levelText = mainHost:CreateFontString(nil, "OVERLAY")
    levelText:SetTextColor(T.fg[1], T.fg[2], T.fg[3])
    levelText:SetPoint("LEFT", dia, "RIGHT", 7, 0)
    local pctText = mainHost:CreateFontString(nil, "OVERLAY")
    pctText:SetTextColor(T.fg[1], T.fg[2], T.fg[3])
    pctText:SetPoint("RIGHT", 0, 0)

    local track = CreateFrame("Frame", nil, f)
    Fill(track, T.win, 0.9, "BACKGROUND"):SetAllPoints()
    for _, edge in ipairs(Border(track, T.line2)) do edge:SetDrawLayer("OVERLAY", 1) end
    local rested = Fill(track, T.s4, 0.45, "ARTWORK", 0)
    local fill = Fill(track, T.accent, 1, "ARTWORK", 1)
    local gradOk = pcall(function()
        fill:SetVertexColor(1, 1, 1, 1)
        fill:SetGradient("HORIZONTAL", CreateColor(T.accentDeep[1], T.accentDeep[2], T.accentDeep[3], 1),
            CreateColor(T.accent[1], T.accent[2], T.accent[3], 1))
    end)
    if not gradOk then fill:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 1) end
    local questFill = Fill(track, QUEST_ORANGE, 1, "ARTWORK", 1)
    local recentBand = Fill(track, RECENT_PINK, 1, "ARTWORK", 2)
    local cuts = {}
    local ticks = {}
    local marker = Fill(track, T.fg, 1, "OVERLAY")
    marker:SetWidth(2)
    local fx = CreateFrame("Frame", nil, track)
    fx:SetAllPoints()
    fx:Hide()
    local land = Fill(fx, T.fg, 1, "ARTWORK")
    local pop = fx:CreateFontString(nil, "OVERLAY")
    XPBar.SetFont(pop, "strong", XPBar.LIMITS.fontSize[4])
    pop:SetTextColor(T.fg[1], T.fg[2], T.fg[3])
    local edge = { x = 0, slice = 0, age = 0, font = XPBar.LIMITS.fontSize[4] }

    local function PlaceLand()
        local width = min(edge.x, max(LAND_MIN, edge.slice))
        land:SetShown(width > 0)
        land:ClearAllPoints()
        land:SetPoint("TOPRIGHT", track, "TOPLEFT", edge.x, 0)
        land:SetPoint("BOTTOMRIGHT", track, "BOTTOMLEFT", edge.x, 0)
        land:SetWidth(max(0.01, width))
    end

    local since = 0
    fx:SetScript("OnUpdate", ns.Perf.Time("XPBar:GainFlash", function(self, dt)
        local t = edge.age + dt
        edge.age = t
        if t >= POP_SECS then
            self:Hide()
            return
        end
        since = since + dt
        if since < FX_STEP then return end
        since = 0
        PlaceLand()
        land:SetAlpha(max(0, 1 - t / LAND_SECS))
        local fadeOut = max(0, 1 - (t - POP_HOLD) / (POP_SECS - POP_HOLD))
        pop:SetAlpha(t < POP_IN and t / POP_IN or t < POP_HOLD and 1 or fadeOut)
        local slide = POP_SLIDE * max(0, 1 - t / POP_IN)
        pop:ClearAllPoints()
        if edge.x >= pop:GetStringWidth() + 2 * POP_PAD then
            pop:SetPoint("RIGHT", track, "LEFT", edge.x - POP_PAD - slide, 0)
        else
            pop:SetPoint("LEFT", track, "LEFT", edge.x + POP_PAD + slide, 0)
        end
    end))

    --- Lights the end of the fill and shows "+amount" inside the bar beside it, then fades both.
    function v:Flash(amount)
        PlaceLand()
        land:SetAlpha(1)
        XPBar.SetFont(pop, "strong", edge.font)
        pop:SetShadowOffset(1, -1)
        pop:SetShadowColor(0, 0, 0, 1)
        pop:SetText(amount and ("+" .. Num(amount)) or "")
        pop:SetAlpha(0)
        edge.age = 0
        fx:Show()
    end

    local drawn = { recent = {} }

    local function SameBar(m, opt, w)
        local d, recent = drawn, m.recent
        local same = d.w == w and d.percent == m.percent and d.xpMax == m.xpMax and d.questXP == m.questXP
            and d.rested == m.rested and d.ticks == opt.ticks and d.barHeight == opt.barHeight
            and d.fontSize == opt.fontSize and #d.recent == #recent
        for i = 1, #recent do
            if d.recent[i] ~= recent[i] then same = false end
            d.recent[i] = recent[i]
        end
        for i = #recent + 1, #d.recent do d.recent[i] = nil end
        d.w, d.percent, d.xpMax, d.questXP, d.rested = w, m.percent, m.xpMax, m.questXP, m.rested
        d.ticks, d.barHeight, d.fontSize = opt.ticks, opt.barHeight, opt.fontSize
        return same
    end

    local function DrawBar(m, opt, w)
        if SameBar(m, opt, w) then return end
        local h = opt.barHeight
        local frac = min(1, max(0, m.percent / 100))
        fill:ClearAllPoints()
        fill:SetPoint("TOPLEFT")
        fill:SetPoint("BOTTOMLEFT")
        fill:SetWidth(max(0.01, w * frac))
        local ready = m.xpMax > 0 and min(m.questXP / m.xpMax, 1 - frac) or 0
        local lead = ready > 0.001 and ready or 0
        local over = m.xpMax > 0 and min(m.rested / m.xpMax, 1 - frac - lead) or 0
        rested:SetShown(over > 0.001)
        if over > 0.001 then
            rested:ClearAllPoints()
            rested:SetPoint("TOPLEFT", w * (frac + lead), 0)
            rested:SetPoint("BOTTOMLEFT", w * (frac + lead), 0)
            rested:SetWidth(w * over)
        end
        questFill:SetShown(ready > 0.001)
        if ready > 0.001 then
            questFill:ClearAllPoints()
            questFill:SetPoint("TOPLEFT", w * frac, 0)
            questFill:SetPoint("BOTTOMLEFT", w * frac, 0)
            questFill:SetWidth(w * ready)
        end
        local recentXP = 0
        for _, gain in ipairs(m.recent) do recentXP = recentXP + gain end
        local scale = m.xpMax > 0 and w / m.xpMax or 0
        local bandW = min(w * frac, recentXP * scale)
        recentBand:SetShown(bandW > 0)
        if bandW > 0 then
            recentBand:ClearAllPoints()
            recentBand:SetPoint("TOPLEFT", w * frac - bandW, 0)
            recentBand:SetPoint("BOTTOMLEFT", w * frac - bandW, 0)
            recentBand:SetWidth(bandW)
        end
        local at = w * frac - bandW
        for i = 1, max(#m.recent, #cuts) do
            local sliceW = (m.recent[i] or 0) * scale
            local cut = cuts[i]
            if i <= #m.recent and not cut then
                cut = Fill(track, T.win, 0.55, "ARTWORK", 3)
                cut:SetWidth(1)
                cuts[i] = cut
            end
            if cut then
                cut:SetShown(sliceW >= SLICE_CUT_MIN and floor(at) > 0)
                cut:ClearAllPoints()
                cut:SetPoint("TOPLEFT", floor(at), 0)
                cut:SetPoint("BOTTOMLEFT", floor(at), 0)
            end
            at = at + sliceW
        end
        edge.x, edge.slice = w * frac, (m.recent[#m.recent] or 0) * scale
        edge.font = max(8, min(opt.fontSize - 1, h - 1))
        local n = opt.ticks
        for i = 1, max(n - 1, #ticks) do
            local t = ticks[i]
            if i < n and not t then
                t = Fill(track, { 0, 0, 0 }, 0.45, "ARTWORK", 5)
                t:SetWidth(1)
                ticks[i] = t
            end
            if t then
                t:SetShown(i < n)
                if i < n then
                    t:ClearAllPoints()
                    t:SetPoint("TOPLEFT", floor(w * i / n), 0)
                    t:SetPoint("BOTTOMLEFT", floor(w * i / n), 0)
                end
            end
        end
        marker:ClearAllPoints()
        marker:SetPoint("CENTER", track, "LEFT", min(w - 1, max(1, w * frac)), 0)
        marker:SetHeight(h + 2)
    end

    local function Texts(m, opt, size, big, small, inner, sig)
        local tl, tr = TopGroups(m)
        local bl, br = BottomGroups(m)
        if opt.lines.top then Fit(topL, topR, tl, tr, inner, small, sig) end
        if opt.lines.bottom then Fit(botL, botR, bl, br, inner, small, sig) end
        local key = big .. sig
        if levelText.key ~= key then
            XPBar.SetFont(levelText, "display", big)
            XPBar.SetFont(pctText, "display", big)
            levelText.key, levelText.label = key, nil
        end
        local levelLabel, pct = "Level " .. m.level, Pct(m.percent)
        if levelText.label ~= levelLabel or pctText.label ~= pct or levelText.w == 0 then
            levelText:SetText(levelLabel)
            pctText:SetText(pct)
            levelText.label, pctText.label = levelLabel, pct
            levelText.w = levelText:GetStringWidth() + pctText:GetStringWidth()
        end
        local room = inner - levelText.w - 40
        local groups = { { { Num(m.xp), "f" }, { "/ " .. Num(m.xpMax), "m" } },
            { { Num(m.toGo), "n" }, { "left", "m" } } }
        mid:Set(groups, size, sig)
        if mid.width > room then
            groups[2] = nil
            mid:Set(groups, size, sig)
        end
        if mid.width > room then mid:Set({}, size, sig) end
    end

    local laid = {}

    local function SameLayout(opt, width)
        local same = laid.width == width and laid.fontSize == opt.fontSize and laid.barHeight == opt.barHeight
            and laid.background == opt.background and laid.top == opt.lines.top and laid.bottom == opt.lines.bottom
        laid.width, laid.fontSize, laid.barHeight, laid.background = width, opt.fontSize, opt.barHeight, opt.background
        laid.top, laid.bottom = opt.lines.top, opt.lines.bottom
        return same
    end

    function v:Apply(m, opt, width)
        width = width or opt.width
        local size = opt.fontSize
        local small, big = max(8, size - 1), floor(size * 1.55 + 0.5)
        local inner = width - 2 * PAD_X
        if not SameLayout(opt, width) then self:Layout(opt, width, small, big) end
        Texts(m, opt, size, big, small, inner, XPBar.FontSig(opt) .. f:GetEffectiveScale())
        DrawBar(m, opt, inner)
    end

    function v:Layout(opt, width, small, big)
        local lineH = ceil(small * 1.35)
        f:SetWidth(width)
        local opacity = opt.background / 100
        backFill:SetVertexColor(T.bg[1], T.bg[2], T.bg[3], opacity)
        local line = T.line2
        for _, edge in ipairs(edges) do edge:SetVertexColor(line[1], line[2], line[3], line[4] * opacity) end
        local y = PAD_TOP
        RowAt(mainHost, y, big)
        y = y + big + TRACK_GAP
        track:ClearAllPoints()
        track:SetPoint("TOPLEFT", PAD_X, -y)
        track:SetPoint("TOPRIGHT", -PAD_X, -y)
        track:SetHeight(opt.barHeight)
        y = y + opt.barHeight
        bottomHost:SetShown(opt.lines.bottom)
        if opt.lines.bottom then
            y = y + TRACK_GAP
            RowAt(bottomHost, y, lineH)
            y = y + lineH
        end
        topHost:SetShown(opt.lines.top)
        if opt.lines.top then
            y = y + (opt.lines.bottom and ROW_GAP or TRACK_GAP)
            RowAt(topHost, y, lineH)
            y = y + lineH
        end
        f:SetHeight(y + PAD_BOTTOM)
    end

    return v
end

local function NewOutline(host)
    local o = CreateFrame("Frame", nil, host)
    o:SetPoint("TOPLEFT", -1, 1)
    o:SetPoint("BOTTOMRIGHT", 1, -1)
    o:SetFrameLevel(host:GetFrameLevel() + 8)
    o.dashes = {}
    local tag = CreateFrame("Frame", nil, o)
    tag:SetPoint("TOPRIGHT", -6, 9)
    Fill(tag, T.accent, 1, "BACKGROUND"):SetAllPoints()
    local label = UI.Text(tag, 10.5, T.ink, "CENTER", "strong")
    label:SetPoint("CENTER")
    label:SetText("Drag to move")
    tag:SetSize(max(70, (label:GetStringWidth() or 60) + 10), 15)

    local function Dash(i)
        local t = o.dashes[i]
        if not t then
            t = Fill(o, T.accent, 1, "OVERLAY")
            o.dashes[i] = t
        end
        return t
    end

    --- Lays the dashes out along the four edges of a w by h box; nothing changes when the size has not.
    function o:Layout(w, h)
        local key = floor(w) .. ":" .. floor(h)
        if key == self.key then return end
        self.key = key
        w, h = w + 2, h + 2
        local n = 0
        local function Run(x, y, horizontal, length)
            local at = 0
            while at < length do
                n = n + 1
                local t = Dash(n)
                local len = min(DASH, length - at)
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", self, "TOPLEFT", x + (horizontal and at or 0), -(y + (horizontal and 0 or at)))
                t:SetSize(horizontal and len or 1, horizontal and 1 or len)
                t:Show()
                at = at + DASH + DASH_GAP
            end
        end
        Run(0, 0, true, w)
        Run(0, h - 1, true, w)
        Run(0, 0, false, h)
        Run(w - 1, 0, false, h)
        for i = n + 1, #self.dashes do self.dashes[i]:Hide() end
    end
    o:Hide()
    return o
end

local function PlaceBar()
    local opt = Opt()
    local pos = opt.pos or DEFAULT_POS
    local k = (pos[5] or 1) / (opt.scale / 100)
    bar:ClearAllPoints()
    bar:SetPoint(pos[1], UIParent, pos[2], pos[3] * k, pos[4] * k)
end

local function ApplyScale(opt)
    local s = opt.scale / 100
    if bar.appliedScale == s then return end
    bar.appliedScale = s
    bar:SetScale(s)
    PlaceBar()
end

local function SavePos()
    local x, top = bar:GetCenter(), bar:GetTop()
    if not (x and top) then return end
    Opt().pos = { "TOP", "BOTTOMLEFT", x, top, bar:GetScale() }
end

local function UpdateOutline()
    outline:SetShown(state.preview or state.dragging)
end

local function PlacePanel()
    local opt = Opt()
    local r = min(2, max(0.6, opt.fontSize / XPBar.LIMITS.fontSize[4]))
    panel:SetScale(r)
    panel:SetWidth(max(PANEL_MIN_WIDTH, floor(opt.width / r + 0.5)))
    local top, bottom = bar:GetTop(), bar:GetBottom()
    local s = bar:GetEffectiveScale()
    local screen = UIParent:GetHeight() * UIParent:GetEffectiveScale()
    local below = bottom and bottom * s or 0
    local above = top and screen - top * s or 0
    panel:ClearAllPoints()
    if below >= above then
        panel:SetPoint("TOP", bar, "BOTTOM", 0, 1 / r)
    else
        panel:SetPoint("BOTTOM", bar, "TOP", 0, -1 / r)
    end
end

local function HideBar()
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
    if panel then panel:Hide() end
    if bar then bar:Hide() end
end

local function Draw()
    local opt = Opt()
    local panelOpen = panel ~= nil and panel:IsShown()
    local m = XPData.Model(opt.pace, panelOpen)
    if not m and state.preview then m = XPData.Sample(opt.pace) end
    if not m then return false end
    ApplyScale(opt)
    view:Apply(m, opt)
    local w, h = view.frame:GetWidth(), view.frame:GetHeight()
    if bar.sizedW ~= w or bar.sizedH ~= h then
        bar:SetSize(w, h)
        outline:Layout(w, h)
        bar.sizedW, bar.sizedH = w, h
    end
    if m.gainSeq then
        if bar.gainSeq and m.gainSeq > bar.gainSeq then view:Flash(m.lastGain) end
        bar.gainSeq = m.gainSeq
    end
    if panelOpen then
        PlacePanel()
        panel:Apply(m)
    end
    return true
end

local function ShouldShow()
    return state.preview or (Opt().enabled and ns.Cap.Levelling())
end

local function Tick()
    if not ShouldShow() then
        HideBar()
    elseif Draw() and not bar:IsShown() then
        UpdateOutline()
        bar:Show()
    end
end

local function CursorOver(frame)
    local left, bottom, w, h, eff = frame:GetLeft(), frame:GetBottom(), frame:GetWidth(), frame:GetHeight(),
        frame:GetEffectiveScale()
    if not left or not bottom or not eff or eff <= 0 then return false end
    local x, y = GetCursorPosition()
    x, y = x / eff, y / eff
    return x >= left and x <= left + w and y >= bottom and y <= bottom + h
end

local function CloseSoon()
    C_Timer.After(HOVER_CLOSE_DELAY, function()
        if Opt().open == "hover" and panel and panel:IsShown() and not CursorOver(bar) and not CursorOver(panel) then
            panel:Hide()
        end
    end)
end

local function OpenPanel()
    if not (bar and bar:IsShown() and XPBar.NewPanel) then return end
    if not panel then
        panel = XPBar.NewPanel(bar)
        panel:SetScript("OnLeave", CloseSoon)
        panel:SetScript("OnMouseUp", function(self)
            if Opt().open == "click" then self:Hide() end
        end)
        tinsert(UISpecialFrames, panel:GetName())
    end
    PlacePanel()
    panel:Show()
    Draw()
end

local function BuildBar()
    bar = CreateFrame("Button", "ScarletXPBar", UIParent)
    bar:SetFrameStrata("MEDIUM")
    bar:SetClampedToScreen(true)
    bar:SetMovable(true)
    if bar.SetDontSavePosition then bar:SetDontSavePosition(true) end
    bar:RegisterForClicks("LeftButtonUp")
    bar:RegisterForDrag("LeftButton")
    view = XPBar.NewView(bar)
    ns.Perf.Probe(view, "Apply", "XPBar:Draw", true)
    view.frame:SetPoint("TOPLEFT")
    outline = NewOutline(bar)
    PlaceBar()

    bar:SetScript("OnDragStart", function(self)
        state.dragged = true
        if Opt().locked and not state.preview then return end
        state.dragging = true
        if panel then panel:Hide() end
        UpdateOutline()
        self:StartMoving()
    end)
    bar:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if state.dragging then
            state.dragging = false
            SavePos()
            PlaceBar()
            UpdateOutline()
        end
        C_Timer.After(0, function() state.dragged = false end)
    end)
    bar:SetScript("OnClick", function()
        if state.dragged or Opt().open ~= "click" then return end
        if panel and panel:IsShown() then panel:Hide() else OpenPanel() end
    end)
    bar:SetScript("OnEnter", function()
        if Opt().open == "hover" and not state.dragging then OpenPanel() end
    end)
    bar:SetScript("OnLeave", CloseSoon)
    bar:SetScript("OnHide", function(self)
        if state.dragging then
            self:StopMovingOrSizing()
            state.dragging = false
            SavePos()
            PlaceBar()
        end
        state.dragged = false
        UpdateOutline()
    end)
    bar:Hide()
end

local function Sync()
    if not ShouldShow() then
        HideBar()
        return
    end
    if not bar then BuildBar() end
    Tick()
    if not ticker then ticker = C_Timer.NewTicker(1, ns.Perf.Fn("XPBar:Refresh", Tick)) end
end

--- Builds nothing while the bar is off. Called once at login.
function XPBar.Init()
    Opt()
    XPData.OnChange(Sync)
    ns.Cap.OnChange(Sync)
    Sync()
end

--- Redraws the bar after an option changed.
function XPBar.Changed()
    Sync()
    XPData.OptionsChanged()
end

function XPBar.OnFontChanged()
    fontGen = fontGen + 1
    if bar and bar:IsShown() then Draw() end
end

--- Shows the bar on screen, unlocked and outlined, with sample numbers when the character is not levelling, until
--- called again with false.
function XPBar.SetPreview(on)
    state.preview = on == true
    Sync()
    if outline then UpdateOutline() end
end

function XPBar.Previewing()
    return state.preview
end

--- The model the bar would draw now, or the sample when the character is not levelling.
function XPBar.PreviewModel()
    local opt = Opt()
    return XPData.Model(opt.pace, true) or XPData.Sample(opt.pace)
end

function XPBar.ResetPosition()
    Opt().pos = nil
    if bar then PlaceBar() end
end

function XPBar.Command(arg)
    local opt = Opt()
    if arg == "reset" then
        XPBar.ResetPosition()
        ns.Print("XP bar moved back to the top of the screen.")
    elseif arg == "lock" then
        opt.locked = not opt.locked
        ns.Print(opt.locked and "XP bar locked." or "XP bar unlocked. Drag it to move it.")
    else
        opt.enabled = not opt.enabled
        XPBar.Changed()
        if not opt.enabled then
            ns.Print("XP bar off.")
        elseif ns.Cap.Levelling() then
            ns.Print("XP bar on.")
        else
            ns.Print("XP bar on. It shows while you can gain XP.")
        end
    end
end
