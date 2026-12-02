local _, ns = ...

local floor, max, min, abs, format = math.floor, math.max, math.min, math.abs, string.format

local TAB_ROW = 34
local PAGE_W, HERO_H, ROUTE_W, ROUTE_H = 655, 116, 180, 114
local MID_X, MID_W, EDGE_PAD = 192, 316, 13
local SPARK_W, SPARK_H, SPARK_BARS, SPARK_BAR = 104, 20, 9, 8
local GRID_Y, GRID_H, TILE_W = 122, 70, 164
local STRIP_Y, STRIP_H = 198, 72
local COL_Y, COL_W, COL_X = 276, 199, { 0, 228, 456 }
local FEAT_ROW, FEAT_ROWS, MORE_ROW = 44, 3, 21
local EARLIER_ROW = 26

local MORE = {
    { "Quests turned in", "quests" }, { "Deaths", "deaths" }, { "Casts", "casts" }, { "Damage done", "damage" },
    { "Items looted", "loot" }, { "Places discovered", "discoveries" }, { "Healing done", "healing" },
    { "Damage taken", "damageTaken" }, { "Interrupts", "interrupts" }, { "NPCs talked to", "npcTalks" },
    { "Jumps", "jumps" },
}
local MORE_ROWS = 6
local SESSION_TABS = { this = true, last = true, combat = true, earlier = true, log = true }
local LIST_W, LIST_X, LIST_ROWS, LIST_ROW = 320, { 0, 335 }, 7, 28
local KPI_H, CARD_Y, CARD_H, RECORDS_Y, RECORDS_H, CARD_PAD = 62, 72, 248, 330, 90, 12
local COUNT_W = 131
local COUNTS = {
    { "Fights", "fights" }, { "Interrupts", "i" }, { "Dispels", "x" },
    { "Longest interrupt run", "iBest" }, { "Longest dispel run", "xBest" },
}

local function Total(t)
    local sum = 0
    for _, v in pairs(t) do sum = sum + v end
    return sum
end

local function Rate(n, played)
    if played < 300 then return nil end
    return floor(n / (played / 3600) + 0.5)
end

local function Count(n, word)
    return format("%s %s%s", ns.UI.Num(n), word, n == 1 and "" or "s")
end

local current

--- Opens the Session page on one of its tabs: this, last, combat, earlier or log.
function ns.OpenSession(tab)
    ns.UI.Open("recap")
    if current then current:Open(tab) end
end

function ns.SessionPage(parent, ui)
    local T, Text, Hair, Fill, Num, Duration, Money = ui.T, ui.Text, ui.Hair, ui.Fill, ui.Num, ui.Duration, ui.Money
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    current = page
    local tab = "this"
    local drawn
    local fresh = { sheet = 0, buckets = 0, strip = 0, span = 0, minute = 0 }
    local memo = {}
    local function ForgetDrawn()
        for k, v in pairs(fresh) do memo[k] = v end
    end
    ForgetDrawn()

    local function Outline(f)
        local edge = CreateFrame("Frame", nil, f)
        edge:SetAllPoints()
        edge:SetFrameLevel(f:GetFrameLevel() + 10)
        ui.Border(edge, T.line)
        return edge
    end

    local function Diamond(parent, x, y)
        local d = Fill(parent, T.accent, 1, "ARTWORK")
        d:SetSize(5, 5)
        d:SetRotation(math.pi / 4)
        d:SetPoint("TOPLEFT", x, y)
        return d
    end

    local tabs = ui.Tabs(page, { { key = "this", label = "This session" }, { key = "last", label = "Last session" },
        { key = "combat", label = "Combat" }, { key = "earlier", label = "Earlier" }, { key = "log", label = "Log" } },
        function(key) page:Open(key) end)
    tabs:SetPoint("TOPLEFT")
    local started = Text(page, 12, T.muted, "RIGHT")
    started:SetPoint("TOPRIGHT", 0, -9)
    local startedAt
    local startedHot = CreateFrame("Frame", nil, page)
    startedHot:SetAllPoints(started)
    startedHot:EnableMouse(true)
    startedHot:SetScript("OnEnter", function(self) ns.ShowExact(self, startedAt, false, "ANCHOR_BOTTOM") end)
    startedHot:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local function ShowStarted(on)
        started:SetShown(on)
        startedHot:SetShown(on)
    end

    local view = CreateFrame("Frame", nil, page)
    view:SetPoint("TOPLEFT", 0, -TAB_ROW)
    view:SetPoint("BOTTOMRIGHT")

    local hero = CreateFrame("Frame", nil, view)
    hero:SetPoint("TOPLEFT")
    hero:SetSize(PAGE_W, HERO_H)
    Fill(hero, T.panel, 1):SetAllPoints()
    ui.Border(hero, T.line)
    local route = ui.Route(hero, ROUTE_W, ROUTE_H, true)
    route:SetPoint("TOPLEFT", 1, -1)
    local badgeHost = CreateFrame("Frame", nil, hero)
    badgeHost:SetSize(110, 14)
    badgeHost:SetPoint("BOTTOMLEFT", 11, 8)
    badgeHost:SetFrameLevel(route:GetFrameLevel() + 5)
    local badge = Text(badgeHost, 10, T.fg, "LEFT", "mono")
    badge:SetAllPoints()
    local meta = Text(hero, 11.5, T.muted)
    meta:SetPoint("TOPLEFT", MID_X, -14)
    meta:SetWidth(MID_W)
    local title = Text(hero, 25, T.fg, "LEFT", "display")
    title:SetPoint("TOPLEFT", meta, "BOTTOMLEFT", 0, -4)
    title:SetWidth(MID_W)
    local summary = Text(hero, 12.5, T.text)
    summary:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    summary:SetWidth(MID_W)
    local bestDot = Diamond(hero, 0, 0)
    bestDot:ClearAllPoints()
    bestDot:SetPoint("TOPLEFT", summary, "BOTTOMLEFT", 0, -10)
    local bestText = Text(hero, 11.5, T.accentSoft)
    bestText:SetPoint("LEFT", bestDot, "RIGHT", 7, 0)
    bestText:SetText("Best of the last 30 sessions")
    local rate = Text(hero, 32, T.fg, "RIGHT", "display")
    rate:SetPoint("TOPRIGHT", -EDGE_PAD, -14)
    rate:SetWidth(124)
    local rateLabel = Text(hero, 11, T.muted, "RIGHT")
    rateLabel:SetPoint("TOPRIGHT", rate, "BOTTOMRIGHT", 0, -2)
    rateLabel:SetWidth(124)
    local spark = CreateFrame("Frame", nil, hero)
    spark:SetSize(SPARK_W, SPARK_H)
    spark:SetPoint("BOTTOMRIGHT", -EDGE_PAD, 12)
    local sparkBars = {}
    for i = 1, SPARK_BARS do
        local b = Fill(spark, T.accent, 1, "ARTWORK")
        b:SetPoint("BOTTOMLEFT", (i - 1) * (SPARK_W - SPARK_BAR) / (SPARK_BARS - 1), 0)
        b:SetSize(SPARK_BAR, 2)
        sparkBars[i] = b
    end

    local grid = CreateFrame("Frame", nil, view)
    grid:SetPoint("TOPLEFT", 0, -GRID_Y)
    grid:SetSize(PAGE_W, GRID_H)
    local tiles = {}
    for i = 1, 4 do
        local t = ui.Tile(grid, i == 4 and PAGE_W - 3 * TILE_W or TILE_W, GRID_H)
        t:SetPoint("TOPLEFT", (i - 1) * TILE_W, 0)
        if i == 4 then t.rightHair:Hide() end
        t.bottomHair:Hide()
        tiles[i] = t
    end
    Outline(grid)

    local strip = ui.Strip(view, PAGE_W, STRIP_H, true, true)
    strip:SetPoint("TOPLEFT", 0, -STRIP_Y)

    local headings = {}
    local function Heading(x, text)
        local h = Text(view, 19, T.fg, "LEFT", "display")
        h:SetPoint("TOPLEFT", x, -COL_Y)
        h:SetText(text)
        headings[#headings + 1] = h
    end
    Heading(COL_X[1], "Feats")
    Heading(COL_X[2], "Time")
    Heading(COL_X[3], "More")
    local bodyTop = COL_Y + 25

    local featRows = {}
    for i = 1, FEAT_ROWS do
        local r = ui.FeatRow(view, COL_W)
        r:SetHeight(FEAT_ROW)
        r:SetPoint("TOPLEFT", COL_X[1], -(bodyTop + (i - 1) * FEAT_ROW))
        r:SetScript("OnClick", function(self)
            if ns.OpenFeat and self.feat and self.feat.key then ns.OpenFeat(self.feat.key) end
        end)
        featRows[i] = r
    end
    local noFeats = Text(view, 13, T.muted)
    noFeats:SetPoint("TOPLEFT", COL_X[1], -bodyTop)
    noFeats:SetText("No feats earned or near.")

    local travel = ui.Stack(view, COL_W, 6)
    travel:SetPoint("TOPLEFT", COL_X[2], -bodyTop)
    local combat = ui.Stack(view, COL_W, 6)
    combat:SetPoint("TOPLEFT", travel, "BOTTOMLEFT", 0, -6)
    local combatLine = Text(view, 12, T.muted)
    combatLine:SetPoint("TOPLEFT", combat, "TOPLEFT", 0, -12)
    combatLine:SetWidth(COL_W)

    local more = {}
    for i = 1, MORE_ROWS do
        local row = CreateFrame("Frame", nil, view)
        row:SetSize(COL_W, MORE_ROW)
        row:SetPoint("TOPLEFT", COL_X[3], -(bodyTop + (i - 1) * MORE_ROW))
        local hair = Hair(row, "BOTTOM")
        local label = Text(row, 13, T.text)
        label:SetPoint("LEFT")
        local value = Text(row, 13, T.fg, "RIGHT", "strong")
        value:SetPoint("RIGHT")
        more[i] = { row = row, label = label, value = value, hair = hair }
    end
    local empty = Text(view, 14, T.muted)
    empty:SetPoint("TOPLEFT", 0, 0)

    local function DrawFeats(recap)
        local rows = ns.Feats and ns.Feats.SessionRows and ns.Feats.SessionRows(recap) or nil
        for i = 1, FEAT_ROWS do
            local r = rows and rows[i]
            featRows[i]:SetShown(r ~= nil)
            featRows[i].bottomHair:SetShown(i < FEAT_ROWS and rows ~= nil and rows[i + 1] ~= nil)
            if r then
                r.bg = T.win
                featRows[i]:Set(r)
            end
        end
        noFeats:SetShown(not (rows and rows[1]))
    end

    local function DrawSpark(recap)
        local key = recap.buckets or false
        if memo.buckets == key then return end
        memo.buckets = key
        local xp = recap.buckets and recap.buckets.xp
        local n = xp and #xp or 0
        spark:SetShown(true)
        local values, top = {}, 0
        for i = 1, SPARK_BARS do
            local v = 0
            if n > 0 and n <= SPARK_BARS then
                v = xp[i] or 0
            elseif n > 0 then
                for k = floor((i - 1) * n / SPARK_BARS) + 1, floor(i * n / SPARK_BARS) do v = v + (xp[k] or 0) end
            end
            values[i] = v
            top = max(top, v)
        end
        for i = 1, SPARK_BARS do
            local b, v = sparkBars[i], values[i]
            local c = v > 0 and T.accent or T.line2
            b:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
            b:SetHeight(v > 0 and max(3, v / top * SPARK_H) or 3)
        end
    end

    local function DrawHero(recap, xp, xph)
        local c = recap.counters or {}
        local zones = recap.zones or {}
        local seen, kinds = {}, 0
        for _, z in ipairs(zones) do
            if z.name and not seen[z.name] then
                seen[z.name] = true
                kinds = kinds + 1
            end
        end
        local zone = recap.zone or (zones[1] and zones[1].name)
        badge:SetText(zone and (zone:upper() .. (kinds > 1 and (" +" .. (kinds - 1)) or "")) or "")
        badgeHost:SetShown(zone ~= nil)
        local lv = recap.level or {}
        local span
        if lv[1] and lv[2] and lv[2] ~= lv[1] then
            span = format("Level %s to %s", lv[1], lv[2])
        elseif lv[1] then
            span = "Level " .. lv[1]
        end
        local state = tab == "this" and "Live session" or ns.DayTime(recap.start)
        meta:SetText(span and (span .. "  ·  " .. state) or state)
        title:SetText(recap.title and recap.title.text or "")
        summary:SetText(format("%s  ·  %s  ·  %s", Count(c.quests or 0, "quest"), Count(c.kills or 0, "kill"),
            Count(c.deaths or 0, "death")))
        local best = recap.bests and #recap.bests > 0
        bestDot:SetShown(best)
        bestText:SetShown(best)
        rate:SetText(Num(xph or xp))
        rateLabel:SetText(xph and "XP an hour" or "Experience")
        DrawSpark(recap)
    end

    local STRIP_INNER = PAGE_W - 24

    local function DrawStrip(recap)
        local key = recap.buckets or false
        local span = max(60, (recap["end"] or recap.start) - recap.start)
        local minute = floor((recap.start + span) / 60)
        if memo.strip == key and memo.minute == minute and abs(span - memo.span) * STRIP_INNER / span < 0.5 then return end
        memo.strip, memo.span, memo.minute = key, span, minute
        strip:Set(recap)
    end

    local function Draw(recap, live)
        if not live then ForgetDrawn() end
        local c, played = recap.counters or {}, recap.played or 0
        local xp = Total(recap.xp or {})
        local xph = Rate(xp, played)
        DrawHero(recap, xp, xph)
        local kph = Rate(c.kills or 0, played)
        tiles[1]:Set("Experience", Num(xp), xph and (Num(xph) .. " an hour") or "")
        tiles[2]:Set("Kills", Num(c.kills or 0), kph and (Num(kph) .. " an hour") or "")
        local g = recap.gold or { earned = c.earned or 0, spent = c.spent or 0 }
        local net = g.earned - g.spent
        tiles[3]:Set("Gold", (net < 0 and "-" or "+") .. Money(math.abs(net)),
            g.spent > 0 and ("Spent " .. Money(g.spent)) or (g.earned > 0 and "Net gained" or ""))
        local swum, onFoot = c.swim or 0, (c.foot or 0) + (c.walk or 0)
        local mounted = (c.mount or 0) + (c.fly or 0)
        local yards = swum + onFoot + mounted
        local jumps = Count(c.jumps or 0, "jump")
        tiles[4]:Set("Distance", ui.Distance(yards),
            yards > 0 and format("%s  ·  %d%% foot", jumps, floor(onFoot / yards * 100 + 0.5)) or jumps)
        DrawStrip(recap)
        local sheet = recap.route and recap.route.sheet or false
        if memo.sheet ~= sheet then
            memo.sheet = sheet
            route:Set(sheet or nil)
        end
        DrawFeats(recap)
        local rows = {}
        local function Add(label, secs, color)
            if (secs or 0) >= 1 then rows[#rows + 1] = { label = label, value = secs, text = Duration(secs), color = color } end
        end
        Add("Swimming", c.swimTime, T.s2)
        Add("On foot", (c.footTime or 0) + (c.walkTime or 0), T.accent)
        Add("Mounted", (c.mountTime or 0) + (c.flyTime or 0), T.s3)
        Add("Flight paths", c.taxiTime, T.s4)
        Add("Standing still", c.stillTime, T.rest)
        travel:Set(rows)
        local fight = min(c.combat or 0, played)
        local calm = max(0, played - fight)
        combat:Set({ { label = "In combat", value = fight, color = T.accent },
            { label = "Out of combat", value = calm, color = T.rest } }, true)
        combatLine:SetText(format("In combat |cfff0f1f3%s|r  ·  Out |cfff0f1f3%s|r", Duration(fight), Duration(calm)))
        local n = 0
        local function Row(label, text)
            if n >= MORE_ROWS then return end
            n = n + 1
            more[n].label:SetText(label)
            more[n].value:SetText(text)
        end
        local later = type(recap.sold_later) == "table" and recap.sold_later or {}
        local sold = (tonumber(later.auction) or 0) + (tonumber(later.vendor) or 0)
        local held = tonumber(later.held) or 0
        if sold > 0 then Row("Sold later", Money(sold)) end
        if held > 0 then Row("Still unsold", Num(held)) end
        for i = 1, #MORE do
            local v = c[MORE[i][2]]
            if v and v > 0 then Row(MORE[i][1], Num(v)) end
        end
        for i = 1, MORE_ROWS do
            more[i].row:SetShown(i <= n)
            more[i].hair:SetShown(i < n)
        end
        startedAt = recap.start
        started:SetText(format("Started %s · %s", ns.DayTime(recap.start), Duration(played)))
    end

    local function Show(recap, none, live)
        drawn = recap
        local on = recap ~= nil
        for _, f in ipairs({ hero, grid, strip }) do f:SetShown(on) end
        for _, h in ipairs(headings) do h:SetShown(on) end
        empty:SetShown(not on)
        empty:SetText(none or "")
        ShowStarted(on)
        if not on then
            for i = 1, FEAT_ROWS do featRows[i]:Hide() end
            noFeats:Hide()
            travel:Hide()
            combat:Hide()
            combatLine:Hide()
            for i = 1, MORE_ROWS do more[i].row:Hide() end
            return
        end
        travel:Show()
        combat:Show()
        combatLine:Show()
        Draw(recap, live)
    end

    local combatView = CreateFrame("Frame", nil, page)
    combatView:SetPoint("TOPLEFT", 0, -TAB_ROW - 8)
    combatView:SetPoint("BOTTOMRIGHT")
    local noFights = Text(combatView, 14, T.muted)
    noFights:SetPoint("TOPLEFT", 0, 0)
    noFights:SetText("No fights recorded this session")
    local combatBody = CreateFrame("Frame", nil, combatView)
    combatBody:SetAllPoints()

    local countsBox = CreateFrame("Frame", nil, combatBody)
    countsBox:SetPoint("TOPLEFT")
    countsBox:SetSize(PAGE_W, KPI_H)
    local counts = {}
    for i, def in ipairs(COUNTS) do
        local cell = CreateFrame("Frame", nil, countsBox)
        cell:SetSize(COUNT_W, KPI_H)
        cell:SetPoint("TOPLEFT", (i - 1) * COUNT_W, 0)
        Fill(cell, T.bg, 1):SetAllPoints()
        if i < #COUNTS then Hair(cell, "RIGHT") end
        local label = Text(cell, 11.5, T.muted)
        label:SetPoint("TOPLEFT", 12, -10)
        label:SetWidth(COUNT_W - 20)
        label:SetText(def[1])
        local value = Text(cell, 26, T.fg, "LEFT", "display")
        value:SetPoint("TOPLEFT", 12, -26)
        counts[i] = { key = def[2], value = value }
    end
    Outline(countsBox)

    local lists = {}
    for i, def in ipairs({ { "d", "Damage spells" }, { "h", "Healing spells" } }) do
        local card = CreateFrame("Frame", nil, combatBody)
        card:SetPoint("TOPLEFT", LIST_X[i], -CARD_Y)
        card:SetSize(LIST_W, CARD_H)
        Fill(card, T.panel, 1):SetAllPoints()
        ui.Border(card, T.line)
        local head = Text(card, 19, T.fg, "LEFT", "display")
        head:SetPoint("TOPLEFT", CARD_PAD, -10)
        head:SetText(def[2])
        local bars = ui.Bars(card, LIST_W - 2 * CARD_PAD, LIST_ROWS, LIST_ROW)
        bars:SetPoint("TOPLEFT", CARD_PAD, -36)
        lists[i] = { meter = def[1], bars = bars }
    end

    local recordsBox = CreateFrame("Frame", nil, combatBody)
    recordsBox:SetPoint("TOPLEFT", 0, -RECORDS_Y)
    recordsBox:SetSize(PAGE_W, RECORDS_H)
    Fill(recordsBox, T.panel, 1):SetAllPoints()
    ui.Border(recordsBox, T.line)
    local recordsHead = Text(recordsBox, 19, T.fg, "LEFT", "display")
    recordsHead:SetPoint("TOPLEFT", CARD_PAD, -10)
    recordsHead:SetText("Best a second")
    local function Column(x, text)
        local t = Text(recordsBox, 12, T.muted, "RIGHT")
        t:SetPoint("TOPRIGHT", recordsBox, "TOPLEFT", x, -14)
        t:SetText(text)
    end
    Column(330, "This session")
    Column(460, "All time")
    local records = {}
    for i, def in ipairs({ { "d", "Damage" }, { "h", "Healing" } }) do
        local y = -(38 + (i - 1) * 22)
        local label = Text(recordsBox, 13, T.text)
        label:SetPoint("TOPLEFT", CARD_PAD, y)
        label:SetText(def[2])
        local mine = Text(recordsBox, 13, T.fg, "RIGHT", "strong")
        mine:SetPoint("TOPRIGHT", recordsBox, "TOPLEFT", 330, y)
        local ever = Text(recordsBox, 13, T.fg, "RIGHT", "strong")
        ever:SetPoint("TOPRIGHT", recordsBox, "TOPLEFT", 460, y)
        local dot = Diamond(recordsBox, 482, y - 4)
        local mark = Text(recordsBox, 12, T.accent)
        mark:SetPoint("TOPLEFT", 494, y)
        mark:SetText("New best")
        records[i] = { meter = def[1], mine = mine, ever = ever, dot = dot, mark = mark }
    end
    local seenCombat, seenVersion

    local function DrawCombat()
        local cf = ns.Coach.View()
        if cf == seenCombat and ns.Coach.version == seenVersion then return end
        seenCombat, seenVersion = cf, ns.Coach.version
        noFights:SetShown(cf == nil)
        combatBody:SetShown(cf ~= nil)
        if not cf then return end
        for _, l in ipairs(lists) do
            local items = {}
            for i, r in ipairs(ns.Coach.Rows(l.meter, LIST_ROWS)) do
                items[i] = { label = format("%s · %d%%", r.name, r.pct), value = r.amount, text = Num(r.amount) }
            end
            l.bars:Set(items)
        end
        for _, r in ipairs(records) do
            local mine, ever = cf.best[r.meter], ns.Coach.Best(r.meter)
            local has = type(mine) == "table" and type(mine[1]) == "number"
            r.mine:SetText(has and Num(floor(mine[1])) or "-")
            r.ever:SetText(ever and Num(floor(ever[1])) or "-")
            local fresh = has and mine[3] == true
            r.mark:SetShown(fresh)
            r.dot:SetShown(fresh)
        end
        for _, c in ipairs(counts) do c.value:SetText(Num(cf[c.key] or 0)) end
    end

    local earlier = CreateFrame("ScrollFrame", nil, page)
    earlier:SetPoint("TOPLEFT", 0, -TAB_ROW - 8)
    earlier:SetPoint("BOTTOMRIGHT")
    local child = CreateFrame("Frame", nil, earlier)
    child:SetSize(PAGE_W, 1)
    earlier:SetScrollChild(child)
    earlier:EnableMouseWheel(true)
    earlier:SetScript("OnMouseWheel", function(self, delta)
        local top = max(0, child:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(min(top, max(0, self:GetVerticalScroll() - delta * EARLIER_ROW * 3)))
    end)
    local noRows = Text(earlier, 14, T.muted)
    noRows:SetPoint("TOPLEFT", 0, 0)
    noRows:SetText("No sessions recorded yet.")
    local list, rows = {}, {}

    local function EarlierRow(i)
        local row = CreateFrame("Button", nil, child)
        row:SetHeight(EARLIER_ROW)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * EARLIER_ROW)
        row:SetPoint("TOPRIGHT", 0, -(i - 1) * EARLIER_ROW)
        local hover = ui.Fill(row, T.fg, 0.03)
        hover:SetAllPoints()
        hover:Hide()
        Hair(row, "BOTTOM")
        row.date = Text(row, 13, T.muted)
        row.date:SetPoint("LEFT", 0, 0)
        row.title = Text(row, 14, T.fg, "LEFT", "strong")
        row.title:SetPoint("LEFT", 110, 0)
        row.title:SetWidth(270)
        row.played = Text(row, 13, T.text, "RIGHT")
        row.played:SetPoint("LEFT", 390, 0)
        row.played:SetWidth(80)
        row.levels = Text(row, 13, T.text, "RIGHT")
        row.levels:SetPoint("LEFT", 480, 0)
        row.levels:SetWidth(90)
        row.kills = Text(row, 13, T.text, "RIGHT")
        row.kills:SetPoint("LEFT", 576, 0)
        row.kills:SetWidth(80)
        row:SetScript("OnEnter", function(self)
            if self.recap then hover:Show() end
            ns.ShowExact(self, self.at, false, "ANCHOR_BOTTOM")
        end)
        row:SetScript("OnLeave", function()
            hover:Hide()
            GameTooltip:Hide()
        end)
        row:SetScript("OnClick", function(self)
            if self.recap then page:Open("last", self.recap) end
        end)
        return row
    end

    local function RefreshEarlier()
        ns.Recap.Earlier(list)
        noRows:SetShown(#list == 0)
        for i = 1, #list do
            local r, row = list[i], rows[i]
            if not row then
                row = EarlierRow(i)
                rows[i] = row
            end
            row:Show()
            row.recap = ns.Recap.For(r.t)
            row:SetEnabled(row.recap ~= nil)
            row:SetAlpha(row.recap and 1 or 0.45)
            row.date:SetText(ns.Ago(r.t))
            row.at = r.t
            row.title:SetText((ns.Recap.RowTitle(r)))
            row.played:SetText(Duration(r.p or 0))
            row.levels:SetText(r.l0 == r.l1 and ("Level " .. (r.l0 or "?")) or format("%s to %s", r.l0 or "?", r.l1 or "?"))
            row.kills:SetText(format("%s kill%s", Num(r.k or 0), r.k == 1 and "" or "s"))
        end
        for i = #list + 1, #rows do rows[i]:Hide() end
        child:SetHeight(max(1, #list * EARLIER_ROW))
    end

    local log = CreateFrame("Frame", nil, page)
    log:SetPoint("TOPLEFT", 0, -TAB_ROW - 8)
    log:SetPoint("BOTTOMRIGHT")
    local logPage = ui.LivePage(log)

    function page:Open(key, recap)
        if not SESSION_TABS[key] then return end
        tab = key
        ForgetDrawn()
        tabs:Select(key, true)
        view:SetShown(key == "this" or key == "last")
        combatView:SetShown(key == "combat")
        earlier:SetShown(key == "earlier")
        log:SetShown(key == "log")
        ShowStarted(key == "this" or key == "last")
        if key == "combat" then
            seenCombat, seenVersion = nil, nil
            DrawCombat()
        elseif key == "last" then
            local r = recap or ns.Recap.Last()
            Show(r, "No earlier session recorded yet.")
        elseif key == "this" then
            drawn = nil
            self:Refresh()
        elseif key == "earlier" then
            RefreshEarlier()
        else
            logPage:Refresh()
        end
    end

    function page:Refresh()
        if tab == "this" then
            local recap = ns.Recap.View()
            if recap ~= drawn then Show(recap, "Not recording yet.", true) end
        elseif tab == "combat" then
            DrawCombat()
        elseif tab == "log" then
            logPage:Refresh()
        end
    end

    page:Open("this")
    return page
end
