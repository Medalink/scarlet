local _, ns = ...

local floor, max, min, format = math.floor, math.max, math.min, string.format
local ipairs, date, time = ipairs, date, time
local UI, XPBar = ns.UI, ns.XPBar
local T, Fill, Border, Hair, Num = UI.T, UI.Fill, UI.Border, UI.Hair, UI.Num
local K, Span, Pct = XPBar.Fmt.K, XPBar.Fmt.Span, XPBar.Fmt.Pct

local PAD, COL_GAP = 14, 18
local TILE_H, TITLE_H, SPARK_H, HEAD_H, ROW_H, KV_H = 74, 22, 62, 18, 20, 21
local MINUTES, TABLE_ROWS, KV_ROWS, LEGEND_LINES, LEGEND_H = 60, 6, 9, 3, 16
local BAR_MAX, MINI_H = 44, 4
local SOURCE_COLORS = { xk = T.accent, xq = T.s3, xd = T.s4, xe = T.s2, xo = T.rest }
local WEEKDAYS = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function Say(fs, text)
    if fs.said ~= text then
        fs:SetText(text)
        fs.said = text
    end
end

local function ClockShort(t)
    local p = date("*t", t)
    return format("%d:%02d", p.hour % 12 == 0 and 12 or p.hour % 12, p.min)
end

local function Midnight(t)
    local p = date("*t", t)
    return t - (p.hour * 3600 + p.min * 60 + p.sec)
end

local function When(t)
    local clock = ns.Clock(t)
    local days = floor((Midnight(time()) - Midnight(t)) / 86400 + 0.5)
    if days <= 0 then return "Today " .. clock end
    if days < 7 then return WEEKDAYS[date("*t", t).wday] .. " " .. clock end
    return ns.Day(t) .. " " .. clock
end

local function RateOf(m, key)
    for _, r in ipairs(m.rates) do
        if r.key == key then return r end
    end
end

local STYLE = {
    n = { "body", T.text }, v = { "strong", T.fg }, m = { "body", T.muted }, d = { "body", T.dim },
}

local function NewTable(parent, make, cols)
    local t = { frame = CreateFrame("Frame", nil, parent), cols = cols, head = {}, rows = {} }
    for i = 1, #cols do t.head[i] = make("body", 11, T.muted, i == 1 and "LEFT" or "RIGHT", t.frame) end
    for r = 1, TABLE_ROWS do
        local row = { hair = Fill(t.frame, T.line, 1, "ARTWORK"), cells = {}, bars = {} }
        row.hair:SetHeight(1)
        for i = 1, #cols do
            row.cells[i] = make("body", 12.5, T.text, i == 1 and "LEFT" or "RIGHT", t.frame)
            row.bars[i] = Fill(t.frame, T.accent, 1, "ARTWORK")
            row.bars[i]:SetHeight(MINI_H)
        end
        t.rows[r] = row
    end

    function t:Layout(w)
        self.w = w
        local x = 0
        for i, c in ipairs(self.cols) do
            local cw = w * c[2]
            self.head[i]:ClearAllPoints()
            if i == 1 then
                self.head[i]:SetPoint("LEFT", self.frame, "TOPLEFT", x, -HEAD_H / 2)
            else
                self.head[i]:SetPoint("RIGHT", self.frame, "TOPLEFT", x + cw, -HEAD_H / 2)
            end
            c.x, c.right = x, x + cw
            x = x + cw
        end
        for r, row in ipairs(self.rows) do
            local y = HEAD_H + (r - 1) * ROW_H
            row.hair:ClearAllPoints()
            row.hair:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -(y + ROW_H - 1))
            row.hair:SetPoint("TOPRIGHT", self.frame, "TOPLEFT", w, -(y + ROW_H - 1))
            row.y = y + ROW_H / 2
        end
        self.frame:SetSize(w, HEAD_H + TABLE_ROWS * ROW_H)
    end

    function t:Set(labels, data)
        for i = 1, #self.cols do Say(self.head[i], labels[i] or self.cols[i][1]) end
        for r, row in ipairs(self.rows) do
            local d = data[r]
            row.hair:SetShown(d ~= nil)
            for i, c in ipairs(self.cols) do
                local cell = d and d[i]
                local fs, bar = row.cells[i], row.bars[i]
                fs:SetShown(cell ~= nil)
                bar:SetShown(type(cell) == "table" and cell.bar ~= nil)
                if cell ~= nil then
                    local text, style = cell, "n"
                    if type(cell) == "table" then text, style = cell[1], cell[2] or "n" end
                    local def = STYLE[style]
                    if fs.style ~= style then
                        fs.style = style
                        fs:SetTextColor(def[2][1], def[2][2], def[2][3])
                        fs.entry.role = def[1]
                        XPBar.SetFont(fs, def[1], 12.5)
                    end
                    Say(fs, text)
                    local reach = 0
                    if type(cell) == "table" and cell.bar then
                        local bw = max(1, cell.bar * BAR_MAX)
                        bar:ClearAllPoints()
                        bar:SetPoint("RIGHT", self.frame, "TOPLEFT", c.right, -row.y)
                        bar:SetWidth(bw)
                        local col = cell.color or T.accent
                        bar:SetVertexColor(col[1], col[2], col[3], 1)
                        reach = bw + 6
                    end
                    fs:ClearAllPoints()
                    if i == 1 then
                        fs:SetPoint("LEFT", self.frame, "TOPLEFT", c.x, -row.y)
                    else
                        fs:SetPoint("RIGHT", self.frame, "TOPLEFT", c.right - reach, -row.y)
                    end
                end
            end
        end
    end
    return t
end

--- The details panel under or over the bar: tiles, a chart of the last hour, the pace table, where the XP came from,
--- the session numbers and the level and session history. :Apply(model) fills it; its width is the caller's.
function XPBar.NewPanel(bar)
    local p = CreateFrame("Frame", "ScarletXPPanel", bar)
    p:SetFrameStrata("HIGH")
    p:SetClampedToScreen(true)
    p:EnableMouse(true)
    Fill(p, T.win, 0.96, "BACKGROUND"):SetAllPoints()
    Border(p, T.line2)

    local styled = {}
    local function Make(role, size, color, justify, parent)
        local fs = parent:CreateFontString(nil, "OVERLAY")
        fs:SetJustifyH(justify or "LEFT")
        fs:SetWordWrap(false)
        fs:SetTextColor(color[1], color[2], color[3])
        XPBar.SetFont(fs, role, size)
        fs.entry = { fs = fs, role = role, size = size }
        styled[#styled + 1] = fs.entry
        return fs
    end
    local function Frame(parent)
        return CreateFrame("Frame", nil, parent or p)
    end

    local tilesHost = Frame()
    Hair(tilesHost, "TOP")
    Hair(tilesHost, "LEFT")
    local tiles = {}
    for i = 1, 5 do
        local tile = UI.Tile(tilesHost, 100, TILE_H)
        for _, def in ipairs({ { tile.label, "body", 11.5 }, { tile.value, "display", 27 }, { tile.note, "body", 11 } }) do
            XPBar.SetFont(def[1], def[2], def[3])
            styled[#styled + 1] = { fs = def[1], role = def[2], size = def[3] }
        end
        tiles[i] = tile
    end

    local colL, colR = Frame(), Frame()
    local sparkTitle = Make("strong", 14, T.accentSoft, "LEFT", colL)
    sparkTitle:SetText("XP a minute, last hour")
    local sparkPeak = Make("body", 11.5, T.muted, "RIGHT", colL)
    local spark = Frame(colL)
    Hair(spark, "BOTTOM", T.line2)
    local sparkBars = {}
    for i = 1, MINUTES do sparkBars[i] = Fill(spark, T.accent, 1, "ARTWORK") end
    local avgLine = Frame(spark)
    avgLine:SetHeight(1)
    local avgDashes = {}
    local avgLabel = Make("body", 10.5, T.text, "RIGHT", avgLine)
    local axis = {}
    for i = 1, 5 do axis[i] = Make("body", 10.5, T.muted, "CENTER", colL) end
    local paceTitle = Make("strong", 14, T.accentSoft, "LEFT", colL)
    paceTitle:SetText("Pace")
    local pace = NewTable(colL, Make, { { "Window", 0.32 }, { "XP/h", 0.26 }, { "% bar/h", 0.2 }, { "", 0.22 } })

    local whereTitle = Make("strong", 14, T.accentSoft, "LEFT", colR)
    whereTitle:SetText("Where it came from")
    local whereNote = Make("body", 11.5, T.muted, "RIGHT", colR)
    whereNote:SetText("this session")
    local stackHost = Frame(colR)
    Fill(stackHost, T.fg, 0.07, "BACKGROUND"):SetAllPoints()
    local stack, stackWidth
    local legend = {}
    for i = 1, 5 do
        local e = { host = Frame(colR) }
        e.swatch = UI.Dot(e.host, T.fg, 1, "ARTWORK")
        e.swatch:SetSize(8, 8)
        e.swatch:SetPoint("LEFT", 0, 0)
        e.label = Make("body", 11.5, T.muted, "LEFT", e.host)
        e.label:SetPoint("LEFT", 14, 0)
        e.value = Make("strong", 11.5, T.fg, "LEFT", e.host)
        e.host:SetHeight(LEGEND_H)
        legend[i] = e
    end
    local numbersTitle = Make("strong", 14, T.accentSoft, "LEFT", colR)
    numbersTitle:SetText("Numbers")
    local kv = {}
    for i = 1, KV_ROWS do
        local r = { hair = Fill(colR, T.line, 1, "ARTWORK") }
        r.hair:SetHeight(1)
        r.label = Make("body", 12.5, T.text, "LEFT", colR)
        r.value = Make("strong", 12.5, T.fg, "RIGHT", colR)
        kv[i] = r
    end

    local rowL, rowR = Frame(), Frame()
    local levelsTitle = Make("strong", 14, T.accentSoft, "LEFT", rowL)
    levelsTitle:SetText("Levels")
    local levelsNote = Make("body", 11.5, T.muted, "RIGHT", rowL)
    levelsNote:SetText("played time")
    local levels = NewTable(rowL, Make, { { "Level", 0.2 }, { "Played", 0.34 }, { "XP/h", 0.22 }, { "Reached", 0.24 } })
    local sessionsTitle = Make("strong", 14, T.accentSoft, "LEFT", rowR)
    sessionsTitle:SetText("Sessions")
    local sessionsNote = Make("body", 11.5, T.muted, "RIGHT", rowR)
    sessionsNote:SetText("XP an hour")
    local sessions = NewTable(rowR, Make, { { "Started", 0.34 }, { "Played", 0.2 }, { "XP", 0.2 }, { "XP/h", 0.26 } })
    local footL = Make("body", 11, T.muted, "LEFT", p)
    local footR = Make("body", 11, T.muted, "RIGHT", p)

    local laidWidth
    local function Layout(w)
        laidWidth = w
        local inner = w - 2 * PAD
        local tw = inner / 5
        tilesHost:ClearAllPoints()
        tilesHost:SetPoint("TOPLEFT", PAD, -PAD)
        tilesHost:SetSize(inner, TILE_H)
        for i, tile in ipairs(tiles) do
            tile:ClearAllPoints()
            tile:SetPoint("TOPLEFT", tilesHost, "TOPLEFT", (i - 1) * tw, 0)
            tile:SetWidth(tw)
        end
        local top = PAD + TILE_H + 14
        local lw = floor((inner - COL_GAP) * 1.35 / 2.35)
        local rw = inner - COL_GAP - lw
        local axisY = TITLE_H + SPARK_H + 10
        local paceTop = TITLE_H + SPARK_H + 28
        local leftH = paceTop + TITLE_H + HEAD_H + TABLE_ROWS * ROW_H
        local legendTop = TITLE_H + 18
        local numbersTop = legendTop + LEGEND_LINES * LEGEND_H + 14
        local kvTop = numbersTop + TITLE_H
        local rightH = kvTop + KV_ROWS * KV_H
        local colH = max(leftH, rightH)
        colL:ClearAllPoints()
        colL:SetPoint("TOPLEFT", PAD, -top)
        colL:SetSize(lw, colH)
        colR:ClearAllPoints()
        colR:SetPoint("TOPLEFT", PAD + lw + COL_GAP, -top)
        colR:SetSize(rw, colH)

        sparkTitle:ClearAllPoints()
        sparkTitle:SetPoint("LEFT", colL, "TOPLEFT", 0, -TITLE_H / 2)
        sparkPeak:ClearAllPoints()
        sparkPeak:SetPoint("RIGHT", colL, "TOPRIGHT", 0, -TITLE_H / 2)
        spark:ClearAllPoints()
        spark:SetPoint("TOPLEFT", colL, "TOPLEFT", 0, -TITLE_H)
        spark:SetSize(lw, SPARK_H)
        local bw = (lw - (MINUTES - 1)) / MINUTES
        for i, b in ipairs(sparkBars) do
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", spark, "BOTTOMLEFT", (i - 1) * (bw + 1), 1)
            b:SetWidth(bw)
        end
        local dashes = floor(lw / 7)
        for i = 1, max(dashes, #avgDashes) do
            local d = avgDashes[i]
            if i <= dashes and not d then
                d = Fill(avgLine, T.fg, 0.35, "ARTWORK")
                d:SetSize(4, 1)
                avgDashes[i] = d
            end
            if d then
                d:SetShown(i <= dashes)
                d:ClearAllPoints()
                d:SetPoint("LEFT", avgLine, "LEFT", (i - 1) * 7, 0)
            end
        end
        avgLine:SetWidth(lw)
        avgLabel:ClearAllPoints()
        avgLabel:SetPoint("BOTTOMRIGHT", avgLine, "TOPRIGHT", 0, 2)
        for i, a in ipairs(axis) do
            a:ClearAllPoints()
            if i == 1 then
                a:SetPoint("LEFT", colL, "TOPLEFT", 0, -axisY)
            elseif i == 5 then
                a:SetPoint("RIGHT", colL, "TOPLEFT", lw, -axisY)
            else
                a:SetPoint("CENTER", colL, "TOPLEFT", lw * (i - 1) / 4, -axisY)
            end
        end
        paceTitle:ClearAllPoints()
        paceTitle:SetPoint("LEFT", colL, "TOPLEFT", 0, -(paceTop + TITLE_H / 2))
        pace.frame:ClearAllPoints()
        pace.frame:SetPoint("TOPLEFT", colL, "TOPLEFT", 0, -(paceTop + TITLE_H))
        pace:Layout(lw)

        whereTitle:ClearAllPoints()
        whereTitle:SetPoint("LEFT", colR, "TOPLEFT", 0, -TITLE_H / 2)
        whereNote:ClearAllPoints()
        whereNote:SetPoint("RIGHT", colR, "TOPRIGHT", 0, -TITLE_H / 2)
        stackHost:ClearAllPoints()
        stackHost:SetPoint("TOPLEFT", colR, "TOPLEFT", 0, -TITLE_H)
        stackHost:SetSize(rw, 10)
        if not stack then
            stack = UI.Stack(stackHost, rw, 10)
            stack:SetPoint("TOPLEFT")
        elseif stackWidth ~= rw then
            stack:Resize(rw)
        end
        stackWidth = rw
        numbersTitle:ClearAllPoints()
        numbersTitle:SetPoint("LEFT", colR, "TOPLEFT", 0, -(numbersTop + TITLE_H / 2))
        for i, r in ipairs(kv) do
            local y = kvTop + (i - 1) * KV_H
            r.hair:ClearAllPoints()
            r.hair:SetPoint("TOPLEFT", colR, "TOPLEFT", 0, -(y + KV_H - 1))
            r.hair:SetPoint("TOPRIGHT", colR, "TOPRIGHT", 0, -(y + KV_H - 1))
            r.label:ClearAllPoints()
            r.label:SetPoint("LEFT", colR, "TOPLEFT", 0, -(y + KV_H / 2))
            r.value:ClearAllPoints()
            r.value:SetPoint("RIGHT", colR, "TOPRIGHT", 0, -(y + KV_H / 2))
        end
        p.legendTop, p.legendWidth = legendTop, rw

        local rowTop = top + colH + 14
        local half = floor((inner - COL_GAP) / 2)
        local rowH = TITLE_H + HEAD_H + TABLE_ROWS * ROW_H
        rowL:ClearAllPoints()
        rowL:SetPoint("TOPLEFT", PAD, -rowTop)
        rowL:SetSize(half, rowH)
        rowR:ClearAllPoints()
        rowR:SetPoint("TOPLEFT", PAD + half + COL_GAP, -rowTop)
        rowR:SetSize(inner - half - COL_GAP, rowH)
        for _, def in ipairs({ { levelsTitle, levelsNote, rowL, levels, half },
            { sessionsTitle, sessionsNote, rowR, sessions, inner - half - COL_GAP } }) do
            def[1]:ClearAllPoints()
            def[1]:SetPoint("LEFT", def[3], "TOPLEFT", 0, -TITLE_H / 2)
            def[2]:ClearAllPoints()
            def[2]:SetPoint("RIGHT", def[3], "TOPRIGHT", 0, -TITLE_H / 2)
            def[4].frame:ClearAllPoints()
            def[4].frame:SetPoint("TOPLEFT", def[3], "TOPLEFT", 0, -TITLE_H)
            def[4]:Layout(def[5])
        end
        local footY = rowTop + rowH + 12
        footL:ClearAllPoints()
        footL:SetPoint("LEFT", p, "TOPLEFT", PAD, -footY)
        footR:ClearAllPoints()
        footR:SetPoint("RIGHT", p, "TOPRIGHT", -PAD, -footY)
        p:SetHeight(footY + 12 + PAD)
    end

    local function DrawTiles(m)
        local other = RateOf(m, m.paceKey == "m15" and "m60" or "m15")
        local note = ""
        if other and other.xph then
            note = format("last %s |cffff6b8e%s|r", other.key == "m15" and "15m" or "hour", K(other.xph))
        end
        tiles[1]:Set("XP an hour", m.pace and K(m.pace) or "-", note)
        for i = 2, 4 do
            local t = m.targets[i - 1]
            if t then
                local sub = Num(t.xp) .. " XP"
                if i == 2 and m.killsToLevel then sub = sub .. " · " .. Num(m.killsToLevel) .. " kills" end
                if t.level == m.capLevel and m.capAt then sub = "about |cffff6b8e" .. ns.Day(m.capAt) .. "|r" end
                tiles[i]:Set("Level " .. t.level, Span(t.secs, true), sub)
            else
                tiles[i]:Set("", "", "")
            end
        end
        tiles[5]:Set("Level an hour", m.levelsPerHour and format("%.2f", m.levelsPerHour) or "-",
            m.barPerHour and format("%.1f%% of this bar", m.barPerHour) or "")
    end

    local function DrawSpark(m)
        local peak = m.peak
        local at
        for i = 1, MINUTES do
            local v = m.minutes[i]
            local b = sparkBars[i]
            b:SetHeight(peak > 0 and max(1, v / peak * (SPARK_H - 2)) or 1)
            if peak > 0 and v == peak and not at then
                at = i
                b:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 1)
            else
                b:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 0.62)
            end
        end
        Say(sparkPeak, peak > 0 and m.peakAt and format("peak %s · %s", Num(peak), ns.Clock(m.peakAt)) or "")
        local avg = m.avgPerMinute
        avgLine:SetShown(avg ~= nil and avg > 0 and peak > 0)
        if avg and avg > 0 and peak > 0 then
            avgLine:ClearAllPoints()
            avgLine:SetPoint("BOTTOMLEFT", spark, "BOTTOMLEFT", 0, 1 + min(SPARK_H - 3, avg / peak * (SPARK_H - 2)))
            Say(avgLabel, "avg " .. Num(avg))
        end
        for i, a in ipairs(axis) do
            Say(a, i == 5 and "now" or ClockShort(m.now - (MINUTES - 15 * (i - 1)) * 60))
        end
    end

    local function DrawLegend(m)
        local rows = {}
        for i, s in ipairs(m.sources) do rows[i] = { label = s.label, value = s.value, color = SOURCE_COLORS[s.key] } end
        stack:Set(rows, true)
        local x, line = 0, 0
        for i, s in ipairs(m.sources) do
            local e = legend[i]
            local c = SOURCE_COLORS[s.key]
            e.swatch:SetVertexColor(c[1], c[2], c[3], 1)
            Say(e.label, s.label)
            Say(e.value, K(s.value))
            e.value:ClearAllPoints()
            e.value:SetPoint("LEFT", e.label, "RIGHT", 4, 0)
            local w = 14 + e.label:GetStringWidth() + 4 + e.value:GetStringWidth()
            if x > 0 and x + w > p.legendWidth then
                x = 0
                line = min(LEGEND_LINES - 1, line + 1)
            end
            e.host:ClearAllPoints()
            e.host:SetPoint("TOPLEFT", colR, "TOPLEFT", x, -(p.legendTop + line * LEGEND_H))
            e.host:SetWidth(w)
            x = x + w + 12
        end
    end

    local function DrawNumbers(m)
        local pair = function(a, b) return b and (a .. " · " .. b) or a end
        local rows = {
            { "XP this session", Num(m.sessionXP) },
            { "Kills, an hour", pair(Num(m.kills), m.killsPerHour and Num(m.killsPerHour)) },
            { "XP a kill", m.xpPerKill and Num(m.xpPerKill) or "-" },
            { "Quests, XP a quest", pair(Num(m.quests), m.xpPerQuest and Num(m.xpPerQuest)) },
            { "Biggest gain", m.biggest > 0 and Num(m.biggest) or "-" },
            { "Gains, every", m.gains > 0 and pair(Num(m.gains), m.gainEvery and Span(m.gainEvery)) or "-" },
            { "Deaths", Num(m.deaths) },
            { "Rested used", Num(m.restedUsed) },
            { "Time in combat", m.combatPct and format("%d%%", floor(m.combatPct + 0.5)) or "-" },
        }
        for i, r in ipairs(kv) do
            Say(r.label, rows[i][1])
            Say(r.value, rows[i][2])
        end
    end

    local function DrawTables(m)
        local top = 0
        for _, r in ipairs(m.rates) do top = max(top, r.xph or 0) end
        local data = {}
        for i, r in ipairs(m.rates) do
            data[i] = { r.label, { r.xph and K(r.xph) or "-", "v", bar = top > 0 and r.xph and r.xph > 0 and r.xph / top or nil },
                r.pct and Pct(r.pct) or "-", Span(r.secs, true) }
        end
        pace:Set({ "Window", "XP/h", "% bar/h", "Level " .. (m.level + 1) .. " in" }, data)

        local widest = 0
        for _, l in ipairs(m.levels) do widest = max(widest, l.secs) end
        data = {}
        for i, l in ipairs(m.levels) do
            data[i] = { l.current and (l.level .. " |cff8a8a93now|r") or tostring(l.level),
                { Span(l.secs) .. (l.partial and "+" or ""), "n", bar = widest > 0 and l.secs / widest or 0, color = T.rest },
                { l.xph and K(l.xph) or "-", "v" }, { l.at and ns.Day(l.at) or "", "m" } }
        end
        levels:Set({}, data)

        local fastest = 0
        for _, s in ipairs(m.sessions) do fastest = max(fastest, s.xph or 0) end
        data = {}
        for i, s in ipairs(m.sessions) do
            data[i] = { When(s.start), Span(s.secs), K(s.xp),
                { s.xph and K(s.xph) or "-", "v", bar = fastest > 0 and s.xph and s.xph > 0 and s.xph / fastest or nil } }
        end
        sessions:Set({}, data)
    end

    --- Fills every part of the panel from a model of XPData.
    function p:Apply(m)
        local w = self:GetWidth()
        local opt = XPBar.Opt()
        local sig = XPBar.FontSig(opt)
        if sig ~= self.fontSig then
            self.fontSig = sig
            for _, s in ipairs(styled) do XPBar.SetFont(s.fs, s.role, s.size) end
            laidWidth = nil
        end
        if w ~= laidWidth then Layout(w) end
        DrawTiles(m)
        DrawSpark(m)
        DrawLegend(m)
        DrawNumbers(m)
        DrawTables(m)
        Say(footL, m.paceLabel and format("Times are played time at the pace chosen in settings (%s).", m.paceLabel)
            or "Rates start after 30 seconds of play.")
        Say(footR, format("%s of all XP to %d · %s of %s", Pct(m.capFraction * 100), m.capLevel, Num(m.capDone),
            Num(m.capTotal)))
    end

    p:Hide()
    return p
end
