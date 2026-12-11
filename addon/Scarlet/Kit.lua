local _, ns = ...
local UI = ns.UI

local floor, max, min, sin, cos, pi, format = math.floor, math.max, math.min, math.sin, math.cos, math.pi, string.format
local T, Fill, Border, Hair, Text = UI.T, UI.Fill, UI.Border, UI.Hair, UI.Text

local MEDIA = "Interface\\AddOns\\Scarlet\\Media\\"
local TICK, GLYPHS = MEDIA .. "Tick.tga", MEDIA .. "Glyphs.tga"
local NAV_ICONS, PILL = MEDIA .. "NavIcons.tga", MEDIA .. "Pill.tga"
local DRAG_STEP = 1 / 60

local GLYPH_NAMES = { "characters", "level", "hours", "kills", "deaths", "quests", "dungeons", "gold", "zones",
    "distance", "skills", "fish", "gather", "jumps", "swim", "emote", "crown", "shield", "clock", "pin", "creature",
    "item", "talents", "spell", "pet", "heal", "fire", "wing", "link", "arrow", "lock", "check" }
local GLYPH_CELL = {}
for i, name in ipairs(GLYPH_NAMES) do GLYPH_CELL[name] = i - 1 end

local function Tint(t, c, a)
    t:SetVertexColor(c[1], c[2], c[3], a or c[4] or 1)
end

local function Glyph(t, name)
    local i = GLYPH_CELL[name] or GLYPH_CELL.spell
    local col, row = i % 8, floor(i / 8)
    t:SetTexture(GLYPHS)
    t:SetTexCoord(col / 8, (col + 1) / 8, row / 4, (row + 1) / 4)
end
UI.SetGlyph = Glyph

local NAV_ICON_NAMES = { "recap", "feats", "dungeons", "overview", "stats", "characters", "items", "settings", "pin",
    "close" }
local NAV_ICON_CELL = {}
for i, name in ipairs(NAV_ICON_NAMES) do NAV_ICON_CELL[name] = i - 1 end

--- Points texture t at the icon called name in NavIcons.tga: recap, feats, dungeons, overview, stats, characters, items,
--- settings, pin or close. Tint it with SetVertexColor.
function UI.SetNavIcon(t, name)
    local i = NAV_ICON_CELL[name] or NAV_ICON_CELL.recap
    local col, row = i % 8, floor(i / 8)
    t:SetTexture(NAV_ICONS)
    t:SetTexCoord(col / 8, (col + 1) / 8, row / 2, (row + 1) / 2)
end

--- A filled capsule, w by h, in colour at alpha.
function UI.Pill(parent, w, h, color, alpha, layer, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(PILL)
    t:SetSize(w, h)
    Tint(t, color, alpha)
    return t
end

--- A gradient fill from c1 at a1 to c2 at a2. orientation is "HORIZONTAL" (left to right) or "VERTICAL" (bottom to top).
--- Without gradient support it is flat in c1 at a1.
function UI.Gradient(parent, orientation, c1, a1, c2, a2, layer, sub)
    local t = Fill(parent, c1, a1, layer, sub)
    local ok = pcall(function()
        t:SetVertexColor(1, 1, 1, 1)
        t:SetGradient(orientation, CreateColor(c1[1], c1[2], c1[3], a1), CreateColor(c2[1], c2[2], c2[3], a2))
    end)
    if not ok then Tint(t, c1, a1) end
    return t
end

local function Pool(make)
    local p, used = {}, 0
    function p.Reset() used = 0 end
    function p.Get()
        local o = p[used + 1]
        if not o then
            o = make()
            if not o then return nil end
            p[used + 1] = o
        end
        used = used + 1
        o:Show()
        return o
    end
    function p.Finish()
        for i = used + 1, #p do p[i]:Hide() end
    end
    return p
end

UI.Pool = Pool

local function Rect(parent, layer, sub)
    return function() return Fill(parent, T.fg, 1, layer or "ARTWORK", sub) end
end

local Clock = ns.Clock

function UI.Tile(parent, w, h)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h)
    f.rightHair = Hair(f, "RIGHT")
    f.bottomHair = Hair(f, "BOTTOM")
    f.label = Text(f, 11.5, T.muted)
    f.label:SetPoint("TOPLEFT", 12, -8)
    f.value = Text(f, 28, T.fg, "LEFT", "display")
    f.value:SetPoint("TOPLEFT", 12, -20)
    f.value:SetPoint("TOPRIGHT", -12, -20)
    f.note = Text(f, 11, T.muted)
    f.note:SetPoint("BOTTOMLEFT", 12, 7)
    f.note:SetPoint("BOTTOMRIGHT", -12, 7)
    --- Set takes the label, the number and the note line.
    function f:Set(label, value, note)
        self.label:SetText(label or "")
        self.value:SetText(value or "")
        self.note:SetText(note or "")
    end
    return f
end

function UI.Ring(parent, size, n)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    n = n or (size < 60 and 20 or 36)
    local small = size < 60
    local len, thick = size * (small and 0.2 or 0.09), size * (small and 0.08 or 0.04)
    local r = size / 2 - len / 2
    local ticks = {}
    for i = 1, n do
        local t = f:CreateTexture(nil, "ARTWORK")
        t:SetTexture(TICK)
        t:SetSize(thick, len * 32 / 22)
        local a = (i - 1) / n * 2 * pi
        t:SetPoint("CENTER", f, "CENTER", sin(a) * r, cos(a) * r)
        t:SetRotation(-a)
        ticks[i] = t
    end
    f.text = Text(f, max(12, floor(size * 0.3)), T.fg, "CENTER", "display")
    f.text:SetPoint("CENTER")
    function f:Set(fraction, text, color)
        local c = color or T.accent
        local lit = floor(min(1, max(0, fraction or 0)) * n + 0.5)
        for i = 1, n do
            if i <= lit then Tint(ticks[i], c, 1) else Tint(ticks[i], T.fg, 0.16) end
        end
        self.text:SetText(text or "")
    end
    return f
end

local BAR_ROW = 30

function UI.Bars(parent, w, rows, rowHeight)
    local BAR_ROW = rowHeight or BAR_ROW
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, BAR_ROW * rows)
    local list = {}
    for i = 1, rows do
        local row = CreateFrame("Frame", nil, f)
        row:SetHeight(BAR_ROW)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * BAR_ROW)
        row:SetPoint("TOPRIGHT", 0, -(i - 1) * BAR_ROW)
        row.label = Text(row, 13, T.text)
        row.label:SetPoint("TOPLEFT", 0, -3)
        row.label:SetPoint("TOPRIGHT", -70, -3)
        row.value = Text(row, 13, T.fg, "RIGHT", "strong")
        row.value:SetPoint("TOPRIGHT", 0, -3)
        row.track = Fill(row, T.fg, 0.07)
        row.track:SetPoint("BOTTOMLEFT", 0, 5)
        row.track:SetPoint("BOTTOMRIGHT", 0, 5)
        row.track:SetHeight(4)
        row.bar = Fill(row, T.accent, 1, "ARTWORK")
        row.bar:SetPoint("BOTTOMLEFT", 0, 5)
        row.bar:SetHeight(4)
        list[i] = row
    end
    function f:Set(items)
        local top = 0
        for i = 1, #items do top = max(top, items[i].value or 0) end
        for i = 1, rows do
            local item, row = items[i], list[i]
            row:SetShown(item ~= nil)
            if item then
                row.label:SetText(item.label or "")
                row.value:SetText(item.text or UI.Num(item.value or 0))
                local frac = top > 0 and (item.value or 0) / top or 0
                row.bar:SetWidth(max(1, w * frac))
                Tint(row.bar, item.color or T.accent)
            end
        end
    end
    return f
end

function UI.Stack(parent, w, h)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h + 24)
    --- Changes the width the next :Set lays the stack out in.
    function f:Resize(width)
        w = width
        self:SetWidth(width)
    end
    local segs = Pool(Rect(f))
    local keys = Pool(function()
        local k = CreateFrame("Frame", nil, f)
        k:SetSize(10, 14)
        k.swatch = UI.Dot(k, T.fg, 1, "ARTWORK")
        k.swatch:SetSize(8, 8)
        k.swatch:SetPoint("LEFT")
        k.text = Text(k, 12, T.muted)
        k.text:SetPoint("LEFT", 14, 0)
        return k
    end)
    function f:Set(rows, noKey)
        local sum = 0
        for i = 1, #rows do sum = sum + max(0, rows[i].value or 0) end
        segs.Reset()
        keys.Reset()
        local x, kx, keyY = 0, 0, h + 10
        local gap = 2
        local usable = w - gap * max(0, #rows - 1)
        for i = 1, #rows do
            local r = rows[i]
            local share = sum > 0 and max(0, r.value or 0) / sum or 0
            local sw = max(share > 0 and 1 or 0, floor(usable * share + 0.5))
            local seg = segs.Get()
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", f, "TOPLEFT", x, 0)
            seg:SetSize(max(0.01, sw), h)
            Tint(seg, r.color or T.rest)
            x = x + sw + gap
            if not noKey then
                local k = keys.Get()
                k:ClearAllPoints()
                Tint(k.swatch, r.color or T.rest)
                k.text:SetText(format("%s |cfff0f1f3%s|r", r.label or "", r.text or UI.Num(r.value or 0)))
                local kw = 14 + (k.text:GetStringWidth() or 60)
                if kx > 0 and kx + kw > w then
                    kx = 0
                    keyY = keyY + 16
                end
                k:SetPoint("TOPLEFT", f, "TOPLEFT", kx, -keyY)
                kx = kx + kw + 14
            end
        end
        f:SetHeight(noKey and h or keyY + 14)
        segs.Finish()
        keys.Finish()
    end
    return f
end

local CHIP_EDGES = { { "TOPLEFT", "TOPRIGHT", false }, { "BOTTOMLEFT", "BOTTOMRIGHT", false },
    { "TOPLEFT", "BOTTOMLEFT", true }, { "TOPRIGHT", "BOTTOMRIGHT", true } }

--- A tier's name in a chip: light text on the tier's colour at 20% with a border of it at 70%; Scarlet is solid with
--- its `on` text. Not earned is muted text alone. :Set(tier) fits the chip to the name.
function UI.TierChip(parent, size)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(size + 7)
    f.bg = Fill(f, T.fg, 0.2, "BACKGROUND")
    f.bg:SetAllPoints()
    f.edges = {}
    for i, e in ipairs(CHIP_EDGES) do
        local t = Fill(f, T.fg, 0.7, "BORDER")
        t:SetPoint(e[1])
        t:SetPoint(e[2])
        if e[3] then t:SetWidth(1) else t:SetHeight(1) end
        f.edges[i] = t
    end
    f.text = Text(f, size, T.fg, "CENTER", "strong")
    f.text:SetPoint("CENTER")
    function f:Set(tier)
        local q = ns.Tiers[tier or 0]
        local solid = tier == 5
        local c, ink = q.color, tier and tier > 0 and (solid and q.on or ns.Tiers.look.light) or T.muted
        self.text:SetText(q.name)
        self.text:SetTextColor(ink[1], ink[2], ink[3])
        self:SetWidth((self.text:GetStringWidth() or 0) + 12)
        local tinted = tier ~= nil and tier > 0
        self.bg:SetShown(tinted)
        self.bg:SetVertexColor(c[1], c[2], c[3], solid and 1 or 0.2)
        for i = 1, #self.edges do
            self.edges[i]:SetShown(tinted)
            self.edges[i]:SetVertexColor(c[1], c[2], c[3], solid and 1 or 0.7)
        end
    end
    return f
end

function UI.FeatRow(parent, w)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(w, 44)
    local hover = Fill(f, T.fg, 0.03)
    hover:SetAllPoints()
    hover:Hide()
    f.bottomHair = Hair(f, "BOTTOM")
    f.crest = UI.Crest(f, 28)
    f.crest:SetPoint("LEFT", 0, 1)
    f.name = Text(f, 13, T.fg, "LEFT", "strong")
    f.name:SetPoint("TOPLEFT", 36, -4)
    f.name:SetPoint("TOPRIGHT", -4, -4)
    f.line = Text(f, 11.5, T.muted)
    f.line:SetPoint("TOPLEFT", 36, -19)
    f.line:SetPoint("TOPRIGHT", -4, -19)
    f.track = Fill(f, T.fg, 0.08)
    f.track:SetPoint("BOTTOMLEFT", 36, 7)
    f.track:SetPoint("BOTTOMRIGHT", -4, 7)
    f.track:SetHeight(3)
    f.bar = Fill(f, T.accent, 1, "ARTWORK")
    f.bar:SetPoint("BOTTOMLEFT", 36, 7)
    f.bar:SetHeight(3)
    f:SetScript("OnEnter", function() hover:Show() end)
    f:SetScript("OnLeave", function() hover:Hide() end)
    function f:Set(feat)
        self.feat = feat
        self.crest:Set(feat.crest, feat.glyph, feat.tier or 0, feat.progress, feat.spell, feat.state)
        self.name:SetText(feat.name or "")
        self.line:SetText(feat.line or "")
        self.bar:SetWidth(max(0.01, (w - 40) * min(1, max(0, feat.progress or 0))))
        Tint(self.bar, ns.Tiers[min(5, (feat.tier or 0) + 1)].color)
        local c = (feat.tier or 0) > 0 and T.fg or T.text
        self.name:SetTextColor(c[1], c[2], c[3])
    end
    return f
end

--- A crest that opens its feat on the Feats page. Set takes the feat definition, its tier, progress and whether the addon
--- moves it while the player plays (the scarlet mark).
function UI.FeatCrest(parent, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size, size)
    b.crest = UI.Crest(b, size)
    b.crest:SetAllPoints()
    b.dot = Fill(b, T.accent, 1, "OVERLAY")
    b.dot:SetSize(5, 5)
    b.dot:SetRotation(pi / 4)
    b.dot:SetPoint("CENTER", b, "TOPRIGHT", -2, -2)
    b:SetScript("OnClick", function(self)
        if self.featKey and ns.OpenFeat then ns.OpenFeat(self.featKey) end
    end)
    b:SetScript("OnEnter", function(self)
        if not self.featKey then return end
        local info = ns.Feats.Info(self.featKey)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(info.def.name)
        GameTooltip:AddLine(ns.Feats.Count(info.def, info.value), T.muted[1], T.muted[2], T.muted[3])
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    function b:Set(def, info, moves)
        self.featKey = def.key
        local spells = ns.char and ns.char.featSpell
        self.crest:Set(def.crest, def.glyph, info.tier, info.progress, spells and spells[def.key])
        self.dot:SetShown(moves)
    end
    return b
end

--- A compare strip. Set takes a label, a spread of p10, p25, p50, p75, p90 and you, and the value text.
function UI.Compare(parent, w)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, 26)
    local left, right = 150, 64
    f.label = Text(f, 13, T.text)
    f.label:SetPoint("LEFT", 0, 0)
    f.label:SetWidth(left - 8)
    f.value = Text(f, 14, T.fg, "RIGHT", "strong")
    f.value:SetPoint("RIGHT", 0, 0)
    f.value:SetWidth(right)
    local span = w - left - right - 8
    local axis = Fill(f, T.line2, 1, "ARTWORK")
    axis:SetPoint("LEFT", left, 0)
    axis:SetSize(span, 1)
    local wide = Fill(f, T.dim, 0.5, "ARTWORK", 1)
    wide:SetHeight(2)
    local mid = Fill(f, T.rest, 1, "ARTWORK", 2)
    mid:SetHeight(8)
    local med = Fill(f, T.text, 1, "ARTWORK", 3)
    med:SetSize(2, 12)
    local you = Fill(f, T.accent, 1, "OVERLAY")
    you:SetSize(9, 9)
    you:SetRotation(pi / 4)
    function f:Set(label, spread, valueText)
        self.label:SetText(label or "")
        self.value:SetText(valueText or "")
        local ok = type(spread) == "table" and spread.p50 ~= nil
        wide:SetShown(ok)
        mid:SetShown(ok)
        med:SetShown(ok)
        axis:SetShown(ok)
        you:SetShown(type(spread) == "table" and spread.you ~= nil)
        if not (type(spread) == "table" and spread.you) then return end
        local lo, hi = spread.you, spread.you
        if ok then
            lo, hi = min(spread.p10, spread.you), max(spread.p90, spread.you)
        end
        local pad = (hi - lo) * 0.06 + 1e-9
        lo, hi = lo - pad, hi + pad
        local function X(v) return left + (v - lo) / (hi - lo) * span end
        if ok then
            wide:ClearAllPoints()
            wide:SetPoint("LEFT", f, "LEFT", X(spread.p10), 0)
            wide:SetWidth(max(1, X(spread.p90) - X(spread.p10)))
            mid:ClearAllPoints()
            mid:SetPoint("LEFT", f, "LEFT", X(spread.p25), 0)
            mid:SetWidth(max(1, X(spread.p75) - X(spread.p25)))
            med:ClearAllPoints()
            med:SetPoint("CENTER", f, "LEFT", X(spread.p50), 0)
        end
        you:ClearAllPoints()
        you:SetPoint("CENTER", f, "LEFT", X(spread.you), 0)
    end
    return f
end

function UI.Tabs(parent, defs, onSelect)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(28)
    local rule = Fill(f, T.line, nil, "ARTWORK")
    rule:SetPoint("BOTTOMLEFT")
    rule:SetHeight(1)
    local tabs, x = {}, 0
    local function FitRule()
        local pw, left, parentLeft = parent:GetWidth(), f:GetLeft(), parent:GetLeft()
        rule:SetWidth(max(f:GetWidth(), (pw and left and parentLeft) and pw - (left - parentLeft) or 0))
    end
    for i, def in ipairs(defs) do
        local b = CreateFrame("Button", nil, f)
        b.on = Text(b, 14, T.fg, "CENTER", "strong")
        b.on:SetPoint("CENTER")
        b.on:SetText(def.label)
        b.off = Text(b, 14, T.muted, "CENTER", "body")
        b.off:SetPoint("CENTER")
        b.off:SetText(def.label)
        local width = max(40, (b.on:GetStringWidth() or 60) + 22)
        b:SetSize(width, 28)
        b:SetPoint("TOPLEFT", x, 0)
        x = x + width
        local line = Fill(b, T.accent, 1, "ARTWORK", 2)
        line:SetPoint("BOTTOMLEFT")
        line:SetPoint("BOTTOMRIGHT")
        line:SetHeight(2)
        line:Hide()
        b.key, b.line = def.key, line
        b:SetScript("OnClick", function() f:Select(def.key) end)
        b:SetScript("OnEnter", function() b.off:SetTextColor(T.fg[1], T.fg[2], T.fg[3]) end)
        b:SetScript("OnLeave", function() b.off:SetTextColor(T.muted[1], T.muted[2], T.muted[3]) end)
        tabs[i] = b
    end
    f:SetWidth(x)
    f:SetScript("OnShow", FitRule)
    parent:HookScript("OnSizeChanged", ns.Perf.Time("Kit:FitRule", FitRule))
    function f:Select(key, silent)
        self.active = key
        for _, b in ipairs(tabs) do
            local on = b.key == key
            b.line:SetShown(on)
            b.on:SetShown(on)
            b.off:SetShown(not on)
        end
        if onSelect and not silent then onSelect(key) end
    end
    --- Shows or hides one tab. The others keep their places, so only a last tab hides without leaving a gap.
    function f:SetTabShown(key, shown)
        local w = 0
        for _, b in ipairs(tabs) do
            if b.key == key then b:SetShown(shown) end
            if b:IsShown() then w = w + b:GetWidth() end
        end
        self:SetWidth(w)
    end
    f:Select(defs[1].key, true)
    return f
end

--- A vertical scroll area. Returns the scroll frame, for the caller to anchor, and its child, which is as wide as the
--- frame; the caller sets the child's height to its content. A wheel notch moves step pixels.
function UI.Scroll(parent, step)
    local scroll = CreateFrame("ScrollFrame", nil, parent)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(1, 1)
    scroll:SetScrollChild(child)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local top = max(0, child:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(min(top, max(0, self:GetVerticalScroll() - delta * step)))
    end)
    scroll:SetScript("OnSizeChanged", function(_, w) child:SetWidth(w) end)
    return scroll, child
end

--- A card-coloured button with a hairline border and a hover wash, for secondary actions. Its text is `.label`.
function UI.SecondaryButton(parent, label, w, h, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    Fill(b, T.card):SetAllPoints()
    Border(b, T.line2)
    local hover = Fill(b, T.fg, 0.06, "BORDER")
    hover:SetAllPoints()
    hover:Hide()
    b.label = Text(b, 13, T.fg, "CENTER", "strong")
    b.label:SetPoint("CENTER")
    b.label:SetText(label)
    b:SetScript("OnEnter", function() hover:Show() end)
    b:SetScript("OnLeave", function() hover:Hide() end)
    b:SetScript("OnClick", onClick)
    return b
end

--- A settings row with a slider and -/+ buttons for a whole number from lo to hi in steps of `step` (default 1). get
--- reads the value and set stores it; fmt is a format string or a function that makes the readout. onChange runs after
--- a change. Returns the function that redraws the row.
function UI.StepRow(body, y, label, lo, hi, get, set, fmt, onChange, step)
    step = step or 1
    local row = CreateFrame("Frame", nil, body)
    row:SetPoint("TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", 0, y)
    row:SetHeight(32)

    local text = Text(row, 14, T.fg)
    text:SetPoint("LEFT", 0, 0)
    text:SetText(label)

    local value = Text(row, 13, T.text, "RIGHT")
    value:SetPoint("RIGHT", 0, 0)
    value:SetWidth(46)

    local slider = CreateFrame("Frame", nil, row)
    slider:SetSize(220, 24)
    slider:EnableMouse(true)

    local track = Fill(slider, T.grey, nil, "BACKGROUND")
    track:SetPoint("LEFT", 0, 0)
    track:SetPoint("RIGHT", 0, 0)
    track:SetHeight(4)

    local fill = Fill(slider, T.accent, 1, "ARTWORK")
    fill:SetPoint("LEFT", track, "LEFT", 0, 0)
    fill:SetHeight(4)

    local thumb = Fill(slider, T.fg, 1, "OVERLAY")
    thumb:SetSize(10, 16)

    local function Refresh()
        local pos = (get() - lo) / (hi - lo) * (max(20, slider:GetWidth() or 220) - 10)
        fill:SetWidth(max(1, pos + 5))
        thumb:ClearAllPoints()
        thumb:SetPoint("LEFT", slider, "LEFT", pos, 0)
        value:SetText(type(fmt) == "function" and fmt(get()) or format(fmt, get()))
    end

    local function Set(v)
        local snapped = lo + floor((v - lo) / step + 0.5) * step
        local clamped = min(hi, max(lo, snapped))
        if clamped == get() then return end
        set(clamped)
        Refresh()
        if onChange then onChange() end
    end

    local function FromCursor()
        local left, width, eff = slider:GetLeft(), slider:GetWidth(), slider:GetEffectiveScale()
        if not left or not width or width <= 0 or not eff or eff <= 0 then return end
        local cx = GetCursorPosition()
        Set(lo + min(1, max(0, (cx / eff - left) / width)) * (hi - lo))
    end

    local since = 0
    local function Follow(_, elapsed)
        since = since + elapsed
        if since < DRAG_STEP then return end
        since = 0
        FromCursor()
    end

    slider:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        FromCursor()
        since = 0
        self:SetScript("OnUpdate", ns.Perf.Time("Kit:SliderDrag", Follow))
    end)
    slider:SetScript("OnMouseUp", function(self, button)
        if button ~= "LeftButton" then return end
        FromCursor()
        self:SetScript("OnUpdate", nil)
    end)
    slider:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)

    local plus = UI.SecondaryButton(row, "+", 26, 26, function() Set(get() + step) end)
    plus:SetPoint("RIGHT", value, "LEFT", -10, 0)
    slider:SetPoint("RIGHT", plus, "LEFT", -10, 0)
    local minus = UI.SecondaryButton(row, "-", 26, 26, function() Set(get() - step) end)
    minus:SetPoint("RIGHT", slider, "LEFT", -10, 0)

    return Refresh
end

--- A settings row with a button per option, right-aligned, the chosen one marked in scarlet. options is a list of
--- { value, name }. onChange runs after a click. Returns the function that redraws the marks.
function UI.Segmented(body, y, label, options, get, set, onChange)
    local text = Text(body, 14, T.fg)
    text:SetPoint("TOPLEFT", 0, y - 8)
    text:SetText(label)
    local group = CreateFrame("Frame", nil, body)
    group:SetSize(96 * #options, 28)
    group:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, y)
    Border(group, T.line2)
    local buttons = {}
    for i, option in ipairs(options) do
        local value, name = option[1], option[2]
        local b = CreateFrame("Button", nil, group)
        b:SetSize(96, 28)
        b:SetPoint("TOPLEFT", (i - 1) * 96, 0)
        b.fill = Fill(b, T.fg, 1, "BACKGROUND")
        b.fill:SetPoint("TOPLEFT", 1, -1)
        b.fill:SetPoint("BOTTOMRIGHT", -1, 1)
        b.hover = Fill(b, T.fg, 0.05, "BACKGROUND", 1)
        b.hover:SetPoint("TOPLEFT", 1, -1)
        b.hover:SetPoint("BOTTOMRIGHT", -1, 1)
        b.hover:Hide()
        if i > 1 then Hair(b, "LEFT", T.line2) end
        b.label = Text(b, 13, T.muted, "CENTER", "strong")
        b.label:SetPoint("CENTER")
        b.label:SetText(name)
        b:SetScript("OnEnter", function() if get() ~= value then b.hover:Show() end end)
        b:SetScript("OnLeave", function() b.hover:Hide() end)
        b:SetScript("OnClick", function()
            set(value)
            b.hover:Hide()
            if onChange then onChange() end
        end)
        buttons[value] = b
    end
    return function()
        local current = get()
        for value, b in pairs(buttons) do
            local on = current == value
            b.fill:SetShown(on)
            local c = on and T.ink or T.muted
            b.label:SetTextColor(c[1], c[2], c[3])
        end
    end
end

--- The session strip of a recap (CONTRACTS.md, SessionRecap): zones, buckets, levels and moments. Compact drops the clock; by default it is compact under 70 px high. framed wraps it in a panel fill and border.
function UI.Strip(parent, w, h, compact, framed)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h)
    if framed then
        Fill(f, T.panel, 1, "BACKGROUND"):SetAllPoints()
        Border(f, T.line)
    end
    if compact == nil then compact = h < 70 end
    local padX, padY = framed and 12 or 0, framed and 8 or 0
    local iw = w - 2 * padX
    local zh, ph, py, cy, ey
    if framed then
        zh, ph = 14, 20
        py = padY + zh + 5
        cy, ey = py + ph + 3, py + ph + 4
        f.tStart = Text(f, 10, T.muted, "LEFT", "mono")
        f.tStart:SetPoint("BOTTOMLEFT", padX, 6)
        f.tEnd = Text(f, 10, T.muted, "RIGHT", "mono")
        f.tEnd:SetPoint("BOTTOMRIGHT", -padX, 6)
    else
        zh, ph = compact and 14 or 20, compact and 24 or 46
        py = zh + 6
        cy, ey = py + ph + 3, py + ph + 10
    end
    local rects = Pool(Rect(f))
    local texts = Pool(function()
        local t = Text(f, 11, T.muted, "LEFT", "strong")
        return t
    end)
    local marks = Pool(function() return f:CreateTexture(nil, "OVERLAY") end)
    local crests = Pool(function() return UI.Crest(f, 18) end)

    local function R(x, y, rw, rh, c, a, rot)
        local t = rects.Get()
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", f, "TOPLEFT", x, -y)
        t:SetSize(max(0.01, rw), rh)
        Tint(t, c, a)
        t:SetRotation(rot or 0)
        return t
    end
    local function Label(x, y, str, anchor, c)
        local t = texts.Get()
        t:ClearAllPoints()
        t:SetPoint(anchor or "TOPLEFT", f, "TOPLEFT", x, -y)
        t:SetText(str)
        local col = c or T.muted
        t:SetTextColor(col[1], col[2], col[3])
        return t
    end

    function f:Set(recap, span)
        rects.Reset()
        texts.Reset()
        marks.Reset()
        crests.Reset()
        span = max(60, span or ((recap["end"] or recap.start) - recap.start))
        local function X(sec) return padX + min(iw, max(0, sec / span * iw)) end
        local zones = recap.zones or {}
        for i = 1, #zones do
            local z = zones[i]
            local x0, x1 = X(z.at), X(z.at + z.secs)
            R(x0 + (i > 1 and 1 or 0), padY, x1 - x0 - (i > 1 and 1 or 0), zh, T.fg, i % 2 == 0 and 0.07 or 0.12)
            if x1 - x0 > #z.name * 6.4 + 12 then
                Label(x0 + (framed and 6 or 7), padY + (framed and 1 or 2), z.name, "TOPLEFT", T.fg)
            end
        end
        local b = recap.buckets
        local anyXP = false
        if b and b.xp then
            for i = 1, #b.xp do
                if b.xp[i] > 0 then anyXP = true break end
            end
        end
        if b and b.xp and #b.xp > 0 then
            local top = 1
            for i = 1, #b.xp do top = max(top, b.xp[i]) end
            local secW = X(b.secs) - padX
            for i = 1, #b.xp do
                local x0 = X((i - 1) * b.secs)
                local bw = X(i * b.secs) - x0
                local v = b.xp[i]
                if v > 0 and bw > 0 then
                    local bh = max(1, v / top * ph)
                    local inset = bw >= 3 and 1 or 0
                    R(x0 + inset, py + ph - bh, bw - 2 * inset, bh, T.accent, v == top and 1 or 0.62)
                end
                local c = b.combat and b.combat[i] or 0
                if c > 0 and bw > 0 then
                    R(x0, cy, min(padX + iw - x0, max(1.5, secW * min(1, c / b.secs))), 3, T.accentDeep)
                end
            end
        end
        if framed and not anyXP then
            local gap = 3
            local tw = (iw - 23 * gap) / 24
            for i = 0, 23 do
                R(padX + i * (tw + gap), py + ph - 3, tw, 3, T.fg, 0.06)
            end
        end
        R(padX, py + ph, iw, 1, T.line2)
        local levels = recap.levels or {}
        local moments = recap.moments or {}
        local leftCut, rightCut, hitStart, hitEnd
        if framed then
            self.tStart:SetText(Clock(recap.start))
            self.tEnd:SetText(Clock(recap.start + span))
            leftCut = padX + (self.tStart:GetStringWidth() or 48) + 8
            rightCut = w - padX - (self.tEnd:GetStringWidth() or 48) - 8
        end
        local function MarkSpan(x0, x1)
            if not framed then return end
            if x0 < leftCut then hitStart = true end
            if x1 > rightCut then hitEnd = true end
        end
        for i = 1, #levels do
            local at = X(levels[i].at)
            R(at - 0.5, padY, 1, ey + 4 - padY, T.fg, 0.45)
            R(at - 4, ey + 3, 8, 8, T.fg, 1, pi / 4)
            local lbl = Label(at + 8, ey + 3, tostring(levels[i].level), "TOPLEFT", T.fg)
            MarkSpan(at - 4, at + 8 + (lbl:GetStringWidth() or 18))
        end
        for i = 1, #moments do
            local m = moments[i]
            local at = X(m.at)
            if m.kind == "death" then
                local g = marks.Get()
                Glyph(g, "deaths")
                g:SetSize(11, 11)
                g:ClearAllPoints()
                g:SetPoint("TOP", f, "TOPLEFT", at, -(ey + 1))
                Tint(g, T.fg, 1)
                MarkSpan(at - 6, at + 6)
            elseif m.kind == "feat" then
                local g = crests.Get()
                local def = ns.Feats and ns.Feats.Def(m.feat)
                g:Set(def and def.crest, nil, max(1, min(5, m.tier or 1)), 0)
                g:ClearAllPoints()
                g:SetPoint("TOP", f, "TOPLEFT", at, -(ey - 4))
                MarkSpan(at - 9, at + 9)
            elseif m.kind == "boss" or m.kind == "discovery" then
                R(at - 1.5, ey + 6, 3, 3, T.muted)
                MarkSpan(at - 2, at + 2)
            end
        end
        if framed then
            self.tStart:SetShown(not hitStart)
            self.tEnd:SetShown(not hitEnd)
        end
        if not compact and not framed then
            Label(0, h - 13, Clock(recap.start))
            local t1 = Label(w, h - 13, Clock(recap.start + span), "TOPRIGHT")
            t1:SetJustifyH("RIGHT")
            local hour = 3600
            local first = recap.start + (hour - recap.start % hour) % hour
            for t = first, recap.start + span - 720, hour do
                if t - recap.start > 1200 then Label(X(t - recap.start) - 14, h - 13, ns.Hour(t)) end
            end
        end
        rects.Finish()
        texts.Finish()
        marks.Finish()
        crests.Finish()
    end
    return f
end

local ROUTE_PAD = 16
local VIOLET = T.s4

--- The route card. Set takes a sheet: aspect (width over height, 0.4 to 2.5), points (x, y pairs with the long side at
--- 1000, y up), breaks (the 1-based index of the first point of each leg after the first), air (true at a point reached
--- by a teleport or flight) and marks ({ point index, "level" or "death" }, only the addon's own recap has them).
--- fadeRight blends the right 46% into the panel colour and omits its own border, for a card inside a framed hero.
function UI.Route(parent, w, h, fadeRight)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h)
    Fill(f, T.win, 1, "BACKGROUND"):SetAllPoints()
    if f.SetClipsChildren then f:SetClipsChildren(true) end
    for gx = 40, w - 1, 40 do
        local t = Fill(f, T.fg, 0.035, "BACKGROUND", 1)
        t:SetPoint("TOPLEFT", gx, 0)
        t:SetSize(1, h)
    end
    for gy = 40, h - 1, 40 do
        local t = Fill(f, T.fg, 0.035, "BACKGROUND", 1)
        t:SetPoint("TOPLEFT", 0, -gy)
        t:SetSize(w, 1)
    end
    if fadeRight then
        local fade = UI.Gradient(f, "HORIZONTAL", T.panel, 0, T.panel, 1, "ARTWORK", 6)
        fade:SetPoint("TOPRIGHT")
        fade:SetPoint("BOTTOMRIGHT")
        fade:SetWidth(w * 0.46)
    else
        Border(f, T.line)
    end
    local lines = Pool(function()
        if not f.CreateLine then return nil end
        local ln = f:CreateLine(nil, "ARTWORK")
        if not ln then return nil end
        ln:SetThickness(2)
        return ln
    end)
    local dots = Pool(function()
        if fadeRight then return Fill(f, T.fg, 1, "ARTWORK", 2) end
        return Fill(f, T.fg, 1, "OVERLAY")
    end)
    local padR = fadeRight and 28 or ROUTE_PAD
    f.empty = Text(f, 13, T.muted, "CENTER")
    f.empty:SetPoint("CENTER")
    f.empty:SetText("No path recorded")

    local function Seg(x1, y1, x2, y2, c, a)
        local ln = lines.Get()
        if not ln then return end
        ln:SetColorTexture(c[1], c[2], c[3], a)
        ln:SetStartPoint("BOTTOMLEFT", f, x1, y1)
        ln:SetEndPoint("BOTTOMLEFT", f, x2, y2)
    end
    local function Dashes(x1, y1, x2, y2)
        local dx, dy = x2 - x1, y2 - y1
        local count = min(30, max(1, floor(math.sqrt(dx * dx + dy * dy) / 10)))
        for k = 0, count - 1 do
            local a, b = (k + 0.1) / count, (k + 0.6) / count
            Seg(x1 + dx * a, y1 + dy * a, x1 + dx * b, y1 + dy * b, VIOLET, 0.8)
        end
    end
    local function Dot(x, y, size, c, rot)
        local t = dots.Get()
        t:ClearAllPoints()
        t:SetPoint("CENTER", f, "BOTTOMLEFT", x, y)
        t:SetSize(size, size)
        t:SetRotation(rot or 0)
        Tint(t, c)
    end

    function f:Set(sheet)
        lines.Reset()
        dots.Reset()
        local pts = sheet and sheet.points
        local n = pts and floor(#pts / 2) or 0
        self.empty:SetShown(n < 2)
        if n >= 2 then
            local aw, ah = w - ROUTE_PAD - padR, h - 2 * ROUTE_PAD
            local aspect = max(0.4, min(2.5, tonumber(sheet.aspect) or 1))
            local sw, sh = aw, aw / aspect
            if sh > ah then sw, sh = ah * aspect, ah end
            local ox, oy = ROUTE_PAD + (aw - sw) / 2, (h - sh) / 2
            local long = 1000
            local sx, sy = sw / (aspect >= 1 and long or long * aspect), sh / (aspect >= 1 and long / aspect or long)
            local function P(i) return ox + pts[2 * i - 1] * sx, oy + pts[2 * i] * sy end
            local bi, breaks, air = 1, sheet.breaks or {}, sheet.air
            local chunk = max(1, floor(n / 6))
            for i = 2, n do
                if breaks[bi] == i then
                    bi = bi + 1
                else
                    local x1, y1 = P(i - 1)
                    local x2, y2 = P(i)
                    if air and air[i] then
                        Dashes(x1, y1, x2, y2)
                    else
                        Seg(x1, y1, x2, y2, T.accent, 0.38 + 0.62 * min(5, floor((i - 1) / chunk)) / 5)
                    end
                end
            end
            local x0, y0 = P(1)
            Dot(x0, y0, 9, T.fg)
            Dot(x0, y0, 5, T.win)
            local m = sheet.marks
            if m then
                for i = 1, #m do
                    local px, py = P(m[i][1])
                    if m[i][2] == "level" then Dot(px, py, 8, T.fg, pi / 4) else Dot(px, py, 7, T.fg) Dot(px, py, 3, T.win) end
                end
            end
            local xe, ye = P(n)
            Dot(xe, ye, 11, T.win, pi / 4)
            Dot(xe, ye, 8, T.accent, pi / 4)
        end
        lines.Finish()
        dots.Finish()
    end
    return f
end

local sheet

local function SampleRecap()
    local xp, combat = {}, {}
    for i = 1, 29 do
        xp[i] = floor(900 + 700 * sin(i / 3) + (i % 5) * 160)
        combat[i] = (i % 4 == 0) and 0 or floor(120 + 80 * sin(i))
    end
    return {
        start = 1760000000, ["end"] = 1760000000 + 8700,
        zones = { { name = "Duskwood", at = 0, secs = 1800 }, { name = "Redridge Mountains", at = 1800, secs = 4200 },
            { name = "Elwynn Forest", at = 6000, secs = 2700 } },
        buckets = { secs = 300, xp = xp, combat = combat },
        levels = { { level = 41, at = 2600 }, { level = 42, at = 7300 } },
        moments = { { at = 3500, kind = "death" }, { at = 5000, kind = "boss" }, { at = 6400, kind = "feat", feat = "slayer", tier = 2 } },
    }
end

local function SampleRoute()
    local pts, n = {}, 120
    for i = 1, n do
        local a = i / n
        pts[2 * i - 1] = 80 + 840 * a
        pts[2 * i] = 500 + 300 * sin(a * 9) * (1 - a * 0.4)
    end
    return { aspect = 1.6, points = pts, breaks = {}, air = { [100] = true }, marks = { { 30, "level" }, { 60, "death" } } }
end

local function BuildSheet()
    local f = CreateFrame("Frame", "ScarletSheet", UIParent)
    f:SetSize(880, 560)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    tinsert(UISpecialFrames, "ScarletSheet")
    Fill(f, T.win, 0.98):SetAllPoints()
    Border(f, T.line2)
    local title = Text(f, 24, T.fg, "LEFT", "display")
    title:SetPoint("TOPLEFT", 24, -12)
    title:SetText("Design sheet")
    UI.CloseButton(f, f):SetPoint("TOPRIGHT", -10, -10)

    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", 24, -52)
    scroll:SetPoint("BOTTOMRIGHT", -24, 16)
    local body = CreateFrame("Frame", nil, scroll)
    body:SetSize(832, 1000)
    scroll:SetScrollChild(body)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        self:SetVerticalScroll(min(max(0, body:GetHeight() - self:GetHeight()), max(0, self:GetVerticalScroll() - delta * 60)))
    end)

    local y = 0
    local function Heading(text)
        local h = Text(body, 19, T.fg, "LEFT", "display")
        h:SetPoint("TOPLEFT", 0, -y)
        h:SetText(text)
        y = y + 30
    end
    local function Place(obj, h, x)
        obj:SetPoint("TOPLEFT", body, "TOPLEFT", x or 0, -y)
        y = y + h
    end

    Heading("Numbers")
    local tiles = {
        { "Kills", "9,912", "63 an hour" }, { "Played since Monday", "16h 20m", "" },
        { "Hours recorded", "1,284", "" }, { "Distance", "9.4 mi", "on foot 6.1" },
    }
    for i, d in ipairs(tiles) do
        local t = UI.Tile(body, 160, 74)
        t:SetPoint("TOPLEFT", body, "TOPLEFT", (i - 1) * 160, -y)
        t:Set(d[1], d[2], d[3])
    end
    local ring = UI.Ring(body, 74)
    ring:SetPoint("TOPLEFT", body, "TOPLEFT", 680, -y)
    ring:Set(72 / 92, "72")
    y = y + 94

    Heading("Stacks and bar list")
    local stack = UI.Stack(body, 400, 12)
    Place(stack, 48)
    stack:Set({ { label = "Kills", value = 41200, color = T.accent }, { label = "Exploring", value = 2100, color = T.s2 },
        { label = "Quests", value = 38900, color = T.s3 }, { label = "Dungeons", value = 12400, color = T.s4 },
        { label = "Other", value = 4200, color = T.rest } })
    local travel = UI.Stack(body, 400, 12)
    Place(travel, 52)
    travel:Set({ { label = "Swimming", value = 540, color = T.s2, text = "9m" }, { label = "On foot", value = 3900, color = T.accent, text = "1h 05m" },
        { label = "Mounted", value = 1080, color = T.s3, text = "18m" }, { label = "Standing still", value = 3840, color = T.rest, text = "1h 04m" } })
    local bars = UI.Bars(body, 300, 5)
    bars:SetPoint("TOPLEFT", body, "TOPLEFT", 520, -(y - 100))
    bars:Set({ { label = "Wastewander Bandit", value = 58 }, { label = "Dunemaul Ogre", value = 44 }, { label = "Scorpid Hunter", value = 41 },
        { label = "Steeljaw Snapper", value = 29 }, { label = "Stonetusk Boar", value = 12 } })
    y = y + 10

    Heading("Session strip, full and compact")
    local recap = SampleRecap()
    local strip = UI.Strip(body, 832, 112)
    Place(strip, 122)
    strip:Set(recap)
    local compact = UI.Strip(body, 400, 60)
    Place(compact, 70)
    compact:Set(recap)
    local route = UI.Route(body, 236, 154)
    route:SetPoint("TOPLEFT", body, "TOPLEFT", 460, -(y - 70))
    route:Set(SampleRoute())
    y = y + 100

    Heading("Feat crests: six tiers in every scope, and the next tier outlined")
    local order = { "character", "class", "account" }
    local glyphOf = { character = "kills", class = "spell", account = "hours" }
    for row, scope in ipairs(order) do
        for tier = 0, 5 do
            local s = UI.Crest(body, 48)
            s:SetPoint("TOPLEFT", body, "TOPLEFT", tier * 56, -(y + (row - 1) * 56))
            s:Set(scope, glyphOf[scope], tier, 0.55)
            if tier < 5 then
                local n = UI.Crest(body, 48)
                n:SetPoint("TOPLEFT", body, "TOPLEFT", 380 + tier * 56, -(y + (row - 1) * 56))
                n:Set(scope, glyphOf[scope], tier, 0, nil, "next")
            end
        end
    end
    y = y + 3 * 56 + 12
    local x = 0
    for _, size in ipairs({ 104, 64, 48, 28, 18 }) do
        local s = UI.Crest(body, size)
        s:SetPoint("TOPLEFT", body, "TOPLEFT", x, -y)
        s:Set("account", "kills", 3, 0.5)
        x = x + size + 24
    end
    y = y + 116

    Heading("Feat rows")
    local rows = {
        { name = "Slayer", line = "9,912 kills  -  88 to Epic", tier = 2, progress = 0.82, crest = "character", glyph = "kills" },
        { name = "Rampage", line = "312 kills this session  -  268 to Epic", tier = 2, progress = 0.3, crest = "character", glyph = "kills" },
        { name = "Soloist", line = "1 run alone  -  1 to Uncommon", tier = 0, progress = 0, crest = "character", glyph = "dungeons" },
    }
    for _, d in ipairs(rows) do
        local r = UI.FeatRow(body, 380)
        Place(r, 46)
        r:Set(d)
    end

    Heading("Compare strips and tabs")
    local cmp = {
        { "Kills an hour", { p10 = 40, p25 = 62, p50 = 80, p75 = 96, p90 = 118, you = 104 }, "104" },
        { "Deaths an hour", { p10 = 0, p25 = 0.1, p50 = 0.2, p75 = 0.4, p90 = 0.7, you = 0.21 }, "0.21" },
        { "Jumps an hour", { p10 = 200, p25 = 600, p50 = 1200, p75 = 1900, p90 = 2500, you = 2770 }, "2,770" },
    }
    for _, d in ipairs(cmp) do
        local c = UI.Compare(body, 420)
        Place(c, 28)
        c:Set(d[1], d[2], d[3])
    end
    local tabs = UI.Tabs(body, { { key = "a", label = "Overview" }, { key = "b", label = "Feats" }, { key = "c", label = "Sessions" } })
    Place(tabs, 40)
    body:SetHeight(y)
    f:Hide()
    return f
end

function UI.ToggleSheet()
    if not sheet then sheet = BuildSheet() end
    sheet:SetShown(not sheet:IsShown())
end
