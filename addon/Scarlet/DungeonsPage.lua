local _, ns = ...

local floor, max, min, format, sort = math.floor, math.max, math.min, string.format, table.sort

local LIST_W, LIST_GAP, LIST_ROW = 176, 18, 40
local RW = 655 - LIST_W - LIST_GAP
local TABS_Y, BODY_Y, WHEEL_STEP = 36, 70, 62
local TILE_H, TILE_COLS, ROW, BAR_ROW = 76, 3, 28, 28
local MAX_CREATURES, MAX_LOOT, RETRY_TICKS = 18, 40, 20

local TABS = {
    { key = "overview", label = "Overview" },
    { key = "bosses", label = "Bosses" },
    { key = "creatures", label = "Creatures" },
    { key = "loot", label = "Loot" },
    { key = "map", label = "Map" },
}

local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if ok and ns.Plain(a) then return a end
    return nil
end

local function Norm(name)
    return type(name) == "string" and name:lower():gsub("%W", "") or ""
end

local function Levels(d)
    if d.minLevel == d.maxLevel then return tostring(d.minLevel) end
    return format("%d-%d", d.minLevel, d.maxLevel)
end

local function Plural(n, word, many)
    return format("%d %s", n, n == 1 and word or many or word .. "s")
end

local function Item(id)
    local api = _G.C_Item
    if not api then return nil end
    local name = Call(api.GetItemNameByID, id)
    if not name then Call(api.RequestLoadItemDataByID, id) end
    return name, Call(api.GetItemQualityByID, id), Call(api.GetItemIconByID, id)
end

function ns.DungeonsPage(parent, ui)
    local T, Text, Hair, Fill = ui.T, ui.Text, ui.Hair, ui.Fill
    local Duration, Num = ui.Duration, ui.Num
    local Dg = ns.Dg

    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()

    local entries, byId = {}, {}
    local selected, tab = nil, "overview"
    local listSig, lastSig, dirty = nil, nil, true
    local lootPending, lootTries = false, 0
    local Select

    local sep = Fill(page, T.line, nil, "ARTWORK")
    sep:SetPoint("TOPLEFT", LIST_W + LIST_GAP / 2, 0)
    sep:SetPoint("BOTTOMLEFT", LIST_W + LIST_GAP / 2, 0)
    sep:SetWidth(1)

    local listScroll, listChild = ui.Scroll(page, LIST_ROW * 2)
    listScroll:SetPoint("TOPLEFT")
    listScroll:SetPoint("BOTTOMLEFT")
    listScroll:SetWidth(LIST_W)
    listChild:SetWidth(LIST_W)
    local listTop = CreateFrame("Frame", nil, page)
    listTop:SetPoint("TOPLEFT")
    listTop:SetSize(LIST_W, 1)
    listTop:SetFrameLevel(listScroll:GetFrameLevel() + 10)
    Hair(listTop, "TOP", T.line2)

    local listRows = {}
    local function ListRow(i)
        local b = CreateFrame("Button", nil, listChild)
        b:SetHeight(LIST_ROW)
        b:SetPoint("TOPLEFT", 0, -(i - 1) * LIST_ROW)
        b:SetPoint("TOPRIGHT", 0, -(i - 1) * LIST_ROW)
        b.wash = Fill(b, T.accent, 0.1)
        b.wash:SetAllPoints()
        b.hover = Fill(b, T.fg, 0.04)
        b.hover:SetAllPoints()
        b.hover:Hide()
        b.marker = Fill(b, T.accent, 1, "ARTWORK")
        b.marker:SetPoint("TOPLEFT")
        b.marker:SetPoint("BOTTOMLEFT")
        b.marker:SetWidth(2)
        Hair(b, "BOTTOM")
        b.name = Text(b, 13, T.text)
        b.name:SetPoint("TOPLEFT", 12, -6)
        b.name:SetPoint("TOPRIGHT", -8, -6)
        b.nameOn = Text(b, 13, T.fg, "LEFT", "strong")
        b.nameOn:SetPoint("TOPLEFT", 12, -6)
        b.nameOn:SetPoint("TOPRIGHT", -8, -6)
        b.nameOn:Hide()
        b.sub = Text(b, 11.5, T.muted)
        b.sub:SetPoint("TOPLEFT", 12, -22)
        b.sub:SetPoint("TOPRIGHT", -8, -22)
        b:SetScript("OnClick", function(self) Select(self.id) end)
        b:SetScript("OnEnter", function(self) self.hover:Show() end)
        b:SetScript("OnLeave", function(self) self.hover:Hide() end)
        return b
    end

    local title = Text(page, 24, T.fg, "LEFT", "display")
    title:SetPoint("TOPLEFT", LIST_W + LIST_GAP, 2)
    title:SetWidth(RW - 200)
    local sub = Text(page, 12, T.muted, "RIGHT")
    sub:SetPoint("TOPRIGHT", 0, -10)
    sub:SetWidth(200)

    local scroll, child
    local tabs = ui.Tabs(page, TABS, function(key)
        tab = key
        lootTries = 0
        scroll:SetVerticalScroll(0)
        dirty = true
        page:Refresh()
    end)
    tabs:SetPoint("TOPLEFT", LIST_W + LIST_GAP, -TABS_Y)

    scroll, child = ui.Scroll(page, WHEEL_STEP)
    scroll:SetPoint("TOPLEFT", LIST_W + LIST_GAP, -BODY_Y)
    scroll:SetPoint("BOTTOMRIGHT")
    child:SetWidth(RW)

    local function Panel()
        local f = CreateFrame("Frame", nil, child)
        f:SetPoint("TOPLEFT")
        f:SetSize(RW, 1)
        return f
    end

    local function EmptyLine(owner, text)
        local line = Text(owner, 13, T.muted)
        line:SetPoint("TOPLEFT", 0, -6)
        line:SetText(text)
        line:Hide()
        return line
    end

    local overview = Panel()
    local ovEmpty = EmptyLine(overview, "No runs recorded here yet")
    local TW = floor(RW / TILE_COLS)
    local tiles = {}
    for i = 1, 6 do
        local tile = ui.Tile(overview, TW, TILE_H)
        tile:SetPoint("TOPLEFT", ((i - 1) % TILE_COLS) * TW, -floor((i - 1) / TILE_COLS) * TILE_H)
        if i % TILE_COLS == 0 then tile.rightHair:Hide() end
        if i > TILE_COLS then tile.bottomHair:Hide() end
        tiles[i] = tile
    end
    local tileEdge = CreateFrame("Frame", nil, overview)
    tileEdge:SetPoint("TOPLEFT")
    tileEdge:SetSize(TW * TILE_COLS, TILE_H * 2)
    tileEdge:SetFrameLevel(overview:GetFrameLevel() + 10)
    ui.Border(tileEdge, T.line)
    local recentHead = Text(overview, 16, T.fg, "LEFT", "display")
    recentHead:SetText("Recent runs")
    recentHead:SetPoint("TOPLEFT", 0, -(2 * TILE_H + 16))
    local recent = ui.Bars(overview, RW, Dg.RECENT, BAR_ROW)
    recent:SetPoint("TOPLEFT", 0, -(2 * TILE_H + 44))

    local function RenderOverview(entry, rec)
        local on = rec ~= nil and rec.runs > 0
        ovEmpty:SetShown(not on)
        recentHead:SetShown(on)
        recent:SetShown(on)
        for _, tile in ipairs(tiles) do tile:SetShown(on) end
        tileEdge:SetShown(on)
        if not on then return 30 end
        local needed = Dg.Needed(entry.id)
        local total = entry.data and #entry.data.bosses or 0
        local kinds, kills = 0, 0
        for _, b in pairs(rec.bosses or {}) do
            if b.kills > 0 then kinds = kinds + 1 end
            kills = kills + b.kills
        end
        local creatures, species = 0, 0
        for _, n in pairs(rec.npcs or {}) do
            creatures = creatures + n
            species = species + 1
        end
        tiles[1]:Set("Runs", Num(rec.runs), rec.last and ns.Ago(rec.last) or "")
        tiles[2]:Set("Time inside", Duration(rec.secs), Duration(rec.secs / rec.runs) .. " a run")
        tiles[3]:Set("Fastest run", rec.best and Duration(rec.best) or "None yet",
            needed and "with " .. Plural(needed, "boss", "bosses") .. " killed" or "")
        tiles[4]:Set("Bosses killed", total > 0 and format("%d of %d", kinds, total) or Num(kinds), Plural(kills, "kill"))
        tiles[5]:Set("Deaths", Num(rec.deaths), format("%.1f a run", rec.deaths / rec.runs))
        tiles[6]:Set("Creatures killed", Num(creatures), Plural(species, "kind"))
        local items = {}
        for i, run in ipairs(rec.recent or {}) do
            local done = needed and run.b >= needed
            local text = format("%s, %s", Duration(run.s), Plural(run.b, "boss", "bosses"))
            if run.d > 0 then text = text .. ", " .. Plural(run.d, "death") end
            local color = T.rest
            if done then color = rec.best and run.s == rec.best and T.up or T.accent end
            items[i] = { label = ns.DayTime(run.t), value = run.s, text = text, color = color }
        end
        recent:Set(items)
        return 2 * TILE_H + 44 + #items * BAR_ROW
    end

    local bosses = Panel()
    local bsEmpty = EmptyLine(bosses, "No bosses are listed for this instance")
    local bsHead = {}
    for _, col in ipairs({ { "Kills", -122, 50 }, { "Wipes", -66, 50 }, { "Best", 0, 62 } }) do
        local t = Text(bosses, 12, T.muted, "RIGHT")
        t:SetPoint("TOPRIGHT", col[2], 0)
        t:SetWidth(col[3])
        t:SetText(col[1])
        bsHead[#bsHead + 1] = t
    end
    local bossRows = ui.Pool(function()
        local r = CreateFrame("Frame", nil, bosses)
        r:SetHeight(ROW)
        Hair(r, "BOTTOM")
        r.num = Text(r, 12, T.muted, "RIGHT")
        r.num:SetPoint("LEFT")
        r.num:SetWidth(20)
        r.name = Text(r, 14, T.text)
        r.name:SetPoint("LEFT", 28, 0)
        r.name:SetPoint("RIGHT", -180, 0)
        r.kills = Text(r, 13, T.fg, "RIGHT")
        r.kills:SetPoint("RIGHT", -122, 0)
        r.kills:SetWidth(50)
        r.wipes = Text(r, 13, T.muted, "RIGHT")
        r.wipes:SetPoint("RIGHT", -66, 0)
        r.wipes:SetWidth(50)
        r.best = Text(r, 13, T.fg, "RIGHT")
        r.best:SetPoint("RIGHT")
        r.best:SetWidth(62)
        return r
    end)

    local function RenderBosses(entry, rec)
        bossRows.Reset()
        local found = {}
        for id, b in pairs(rec and rec.bosses or {}) do found[#found + 1] = { id = id, b = b, key = Norm(b.name) } end
        sort(found, function(a, b) return a.id < b.id end)
        local byKey = {}
        for _, f in ipairs(found) do
            if f.key ~= "" then byKey[f.key] = f end
        end
        local y = 22
        local function Row(number, name, b)
            local r = bossRows.Get()
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", bosses, "TOPLEFT", 0, -y)
            r:SetPoint("TOPRIGHT", bosses, "TOPRIGHT", 0, -y)
            r.num:SetText(number or "")
            r.name:SetText(name)
            local kills = b and b.kills or 0
            local c = kills > 0 and T.fg or T.text
            r.name:SetTextColor(c[1], c[2], c[3])
            r.kills:SetText(kills > 0 and Num(kills) or "-")
            r.wipes:SetText(b and b.wipes > 0 and Num(b.wipes) or "-")
            r.best:SetText(b and b.best and Duration(b.best) or "-")
            y = y + ROW
        end
        for n, name in ipairs(entry.data and entry.data.bosses or {}) do
            local f = byKey[Norm(name)]
            if f then f.used = true end
            Row(n, name, f and f.b)
        end
        for _, f in ipairs(found) do
            if not f.used then Row(nil, f.b.name or ("Encounter " .. f.id), f.b) end
        end
        bossRows.Finish()
        local any = y > 22
        bsEmpty:SetShown(not any)
        for _, t in ipairs(bsHead) do t:SetShown(any) end
        if not any then
            bsEmpty:ClearAllPoints()
            bsEmpty:SetPoint("TOPLEFT", 0, -6)
            return 30
        end
        return y
    end

    local creatures = Panel()
    local crEmpty = EmptyLine(creatures, "No kills recorded here yet")
    local crHead = Text(creatures, 13, T.muted)
    crHead:SetPoint("TOPLEFT", 0, -4)
    local crBars = ui.Bars(creatures, RW, MAX_CREATURES, BAR_ROW)
    crBars:SetPoint("TOPLEFT", 0, -30)
    local crMore = Text(creatures, 12, T.muted)

    local function RenderCreatures(_, rec)
        local list, total = {}, 0
        for id, n in pairs(rec and rec.npcs or {}) do
            list[#list + 1] = { id = id, n = n }
            total = total + n
        end
        sort(list, function(a, b)
            if a.n ~= b.n then return a.n > b.n end
            return a.id < b.id
        end)
        local any = #list > 0
        crEmpty:SetShown(not any)
        crHead:SetShown(any)
        crBars:SetShown(any)
        crMore:SetShown(false)
        if not any then return 30 end
        crHead:SetText(format("%s killed, %s", Plural(total, "creature"), Plural(#list, "kind")))
        local names = rec.nm or {}
        local items = {}
        for i = 1, min(#list, MAX_CREATURES) do
            items[i] = { label = names[list[i].id] or ("Creature " .. list[i].id), value = list[i].n }
        end
        crBars:Set(items)
        local y = 30 + #items * BAR_ROW
        if #list > #items then
            crMore:ClearAllPoints()
            crMore:SetPoint("TOPLEFT", 0, -(y + 4))
            crMore:SetText(format("and %s", Plural(#list - #items, "more kind")))
            crMore:Show()
            y = y + 24
        end
        return y
    end

    local loot = Panel()
    local ltEmpty = EmptyLine(loot, "No loot recorded here yet")
    local ltHead = Text(loot, 13, T.muted)
    ltHead:SetPoint("TOPLEFT", 0, -4)
    local ltMore = Text(loot, 12, T.muted)
    local lootRows = ui.Pool(function()
        local r = CreateFrame("Button", nil, loot)
        r:SetHeight(ROW - 2)
        Hair(r, "BOTTOM")
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(20, 20)
        r.icon:SetPoint("LEFT")
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.count = Text(r, 13, T.text, "RIGHT")
        r.count:SetPoint("RIGHT")
        r.count:SetWidth(60)
        r.name = Text(r, 13.5, T.fg)
        r.name:SetPoint("LEFT", 28, 0)
        r.name:SetPoint("RIGHT", -66, 0)
        r:SetScript("OnEnter", function(self)
            if not (GameTooltip and GameTooltip.SetItemByID) then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(self.id)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        return r
    end)

    local function RenderLoot(_, rec)
        lootRows.Reset()
        local list, total = {}, 0
        for id, n in pairs(rec and rec.loot or {}) do
            local name, quality, icon = Item(id)
            list[#list + 1] = { id = id, n = n, name = name, q = quality or 0, icon = icon }
            total = total + n
        end
        sort(list, function(a, b)
            if a.q ~= b.q then return a.q > b.q end
            if a.n ~= b.n then return a.n > b.n end
            return a.id < b.id
        end)
        local any = #list > 0
        ltEmpty:SetShown(not any)
        ltHead:SetShown(any)
        ltMore:SetShown(false)
        if not any then
            lootRows.Finish()
            lootPending = false
            return 30
        end
        ltHead:SetText(format("%s, %s seen on corpses and objects", Plural(#list, "item"), Num(total)))
        local colors = _G.ITEM_QUALITY_COLORS
        local pending = false
        local y = 30
        for i = 1, min(#list, MAX_LOOT) do
            local it = list[i]
            local r = lootRows.Get()
            r.id = it.id
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", loot, "TOPLEFT", 0, -y)
            r:SetPoint("TOPRIGHT", loot, "TOPRIGHT", 0, -y)
            r.icon:SetTexture(it.icon or 134400)
            r.name:SetText(it.name or ("Item " .. it.id))
            if not it.name then pending = true end
            local c = colors and colors[it.q]
            if type(c) == "table" and c.r then r.name:SetTextColor(c.r, c.g, c.b) else r.name:SetTextColor(T.fg[1], T.fg[2], T.fg[3]) end
            r.count:SetText(it.n > 1 and ("x" .. Num(it.n)) or "")
            y = y + ROW - 2
        end
        lootRows.Finish()
        lootPending = pending
        if #list > MAX_LOOT then
            ltMore:ClearAllPoints()
            ltMore:SetPoint("TOPLEFT", 0, -(y + 4))
            ltMore:SetText(format("and %s", Plural(#list - MAX_LOOT, "more item")))
            ltMore:Show()
            y = y + 24
        end
        return y
    end

    local map = ns.DungeonMap(child, ui, RW)
    map:SetPoint("TOPLEFT")
    map.OnHeight = function(h)
        if tab == "map" then child:SetHeight(max(1, h)) end
    end

    local PANELS = { overview = overview, bosses = bosses, creatures = creatures, loot = loot, map = map }
    local RENDER = { overview = RenderOverview, bosses = RenderBosses, creatures = RenderCreatures, loot = RenderLoot }

    local function Header(entry)
        title:SetText(entry.name)
        local d = entry.data
        if not d then
            sub:SetText("")
            return
        end
        local text = format("%s, level %s", d.raid and "Raid" or "Dungeon", Levels(d))
        if #d.bosses > 0 then text = text .. ", " .. Plural(#d.bosses, "boss", "bosses") end
        sub:SetText(text)
    end

    local function BuildList()
        local level = UnitLevel("player") or 0
        for i = #entries, 1, -1 do entries[i] = nil end
        for k in pairs(byId) do byId[k] = nil end
        for id, d in pairs(ns.DUNGEONS or {}) do entries[#entries + 1] = { id = id, data = d } end
        local known = {}
        for _, id in ipairs(Dg.Ids({})) do known[id] = true end
        for id in pairs(known) do
            if not (ns.DUNGEONS and ns.DUNGEONS[id]) then entries[#entries + 1] = { id = id } end
        end
        for _, e in ipairs(entries) do
            local rec = Dg.Get(e.id)
            e.rec = rec
            e.name = e.data and e.data.name or rec and rec.name or ("Instance " .. e.id)
            e.fits = e.data ~= nil and level >= e.data.minLevel and level <= e.data.maxLevel
            byId[e.id] = e
        end
        sort(entries, function(a, b)
            if a.fits ~= b.fits then return a.fits end
            local am, bm = a.data and a.data.minLevel or 999, b.data and b.data.minLevel or 999
            if am ~= bm then return am < bm end
            if a.name ~= b.name then return a.name < b.name end
            return a.id < b.id
        end)
        for i, e in ipairs(entries) do
            local row = listRows[i]
            if not row then
                row = ListRow(i)
                listRows[i] = row
            end
            row:Show()
            row.id = e.id
            row.name:SetText(e.name)
            row.nameOn:SetText(e.name)
            local parts = {}
            if e.data then parts[#parts + 1] = "Levels " .. Levels(e.data) end
            if e.rec and e.rec.runs > 0 then parts[#parts + 1] = Plural(e.rec.runs, "run") end
            row.sub:SetText(table.concat(parts, ", "))
        end
        for i = #entries + 1, #listRows do listRows[i]:Hide() end
        listChild:SetHeight(max(1, #entries * LIST_ROW))
        if not byId[selected] then selected = entries[1] and entries[1].id end
    end

    local function MarkRows()
        for i, e in ipairs(entries) do
            local row = listRows[i]
            local on = e.id == selected
            row.wash:SetShown(on)
            row.marker:SetShown(on)
            row.name:SetShown(not on)
            row.nameOn:SetShown(on)
        end
    end

    function Select(id)
        if id == selected then return end
        selected = id
        lootTries = 0
        scroll:SetVerticalScroll(0)
        dirty = true
        page:Refresh()
    end

    function page:Refresh()
        local sig = format("%d:%d", UnitLevel("player") or 0, Dg.version)
        if sig ~= listSig then
            listSig = sig
            lootTries = 0
            BuildList()
            dirty = true
        end
        local entry = byId[selected]
        if not entry then return end
        local rec = Dg.Get(selected)
        entry.rec = rec
        local drawSig = format("%d:%s:%d:%d", selected, tab, Dg.version, tab == "overview" and rec and floor(rec.secs) or 0)
        if lootPending and tab == "loot" and lootTries < RETRY_TICKS then
            lootTries = lootTries + 1
            dirty = true
        end
        if not dirty and drawSig == lastSig then return end
        dirty = false
        lastSig = drawSig
        MarkRows()
        Header(entry)
        tabs:Select(tab, true)
        for key, panel in pairs(PANELS) do panel:SetShown(key == tab) end
        local height
        if tab == "map" then
            height = map:Set(selected, entry.data, rec)
        else
            height = RENDER[tab](entry, rec)
        end
        child:SetHeight(max(1, height))
    end

    page:SetScript("OnShow", function()
        scroll:SetVerticalScroll(0)
        dirty = true
    end)
    return page
end
