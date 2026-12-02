local _, ns = ...

local floor, max, format = math.floor, math.max, string.format

local PIC_W, PIC_H, GRID_W, GRID_H, CELL = 1002, 668, 4, 3, 256
local OPENMAP_ART = "Interface\\AddOns\\OpenMap\\Media\\Textures\\Forever\\"
local ART = { drawn = OPENMAP_ART .. "MapDungeonDrawn\\", minimap = OPENMAP_ART .. "MapDungeonMinimap\\" }
local PICK_H, PICK_GAP, ROW_H, HEAD_H, NOTE_H = 22, 6, 24, 28, 22
local PIN = 17
local SHADE, TINT = 0.34, 0.62

local function OpenMapLoaded()
    return C_AddOns.IsAddOnLoaded("OpenMap") and true or false
end

local function Drawable(fl)
    return fl.kind == "blizzard" or (ART[fl.kind] ~= nil and OpenMapLoaded())
end

local function Source(fl, i)
    local tile = fl.tiles[i]
    if tile == nil then return nil end
    if fl.kind == "blizzard" then return tile end
    return ART[fl.kind] .. tile
end

--- The Map tab, width wide. :Set(id, data, record) draws it and returns its height; OnHeight(h) is called when a click
--- on the floor picker changes it.
function ns.DungeonMap(parent, ui, width)
    local T, Text, Fill, Dot, Border = ui.T, ui.Text, ui.Fill, ui.Dot, ui.Border
    local PH = floor(width * PIC_H / PIC_W + 0.5)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetSize(width, 1)

    local id, data, rec
    local chosen = {}

    local pic = CreateFrame("Frame", nil, panel)
    pic:SetSize(width, PH)
    Fill(pic, T.bg, 1, "BACKGROUND"):SetAllPoints()
    local scale = width / PIC_W
    local tiles = {}
    for i = 1, GRID_W * GRID_H do
        local col, row = (i - 1) % GRID_W, floor((i - 1) / GRID_W)
        local t = pic:CreateTexture(nil, "ARTWORK")
        t.right = col == GRID_W - 1 and (PIC_W - col * CELL) / CELL or 1
        t.bottom = row == GRID_H - 1 and (PIC_H - row * CELL) / CELL or 1
        t:SetPoint("TOPLEFT", pic, "TOPLEFT", col * CELL * scale, -row * CELL * scale)
        t:SetSize(CELL * t.right * scale, CELL * t.bottom * scale)
        t:SetDesaturated(true)
        t:SetVertexColor(TINT, TINT, TINT + 0.04)
        tiles[i] = t
    end
    local shade = Fill(pic, T.win, SHADE, "ARTWORK", 1)
    shade:SetAllPoints()
    local edge = CreateFrame("Frame", nil, pic)
    edge:SetAllPoints()
    Border(edge, T.line2)

    local pins = ui.Pool(function()
        local f = CreateFrame("Frame", nil, pic)
        f:SetSize(PIN, PIN)
        f:EnableMouse(true)
        local ring = Dot(f, T.fg, 1, "ARTWORK")
        ring:SetSize(PIN + 3, PIN + 3)
        ring:SetPoint("CENTER")
        local fill = Dot(f, T.accent, 1, "OVERLAY")
        fill:SetAllPoints()
        f.num = Text(f, 11, T.ink, "CENTER", "strong")
        f.num:SetPoint("CENTER", 0, 0)
        f:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.name or "")
            GameTooltip:Show()
        end)
        f:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        return f
    end)

    local picks = ui.Pool(function()
        local b = CreateFrame("Button", nil, panel)
        b:SetHeight(PICK_H)
        b.bg = Fill(b, T.fg, 0.07, "BACKGROUND")
        b.bg:SetAllPoints()
        b.line = Fill(b, T.accent, 1, "ARTWORK")
        b.line:SetPoint("BOTTOMLEFT")
        b.line:SetPoint("BOTTOMRIGHT")
        b.line:SetHeight(2)
        b.text = Text(b, 13, T.muted, "CENTER", "strong")
        b.text:SetPoint("CENTER")
        b:SetScript("OnClick", function(self)
            chosen[id] = self.index
            panel:Layout()
            if panel.OnHeight then panel.OnHeight(panel.height) end
        end)
        return b
    end)

    local noPic = Text(panel, 13, T.muted)

    local head = Text(panel, 16, T.fg, "LEFT", "display")
    head:SetText("Bosses")
    local rows = ui.Pool(function()
        local r = CreateFrame("Frame", nil, panel)
        r:SetHeight(ROW_H)
        ui.Hair(r, "BOTTOM")
        local ring = Dot(r, T.accent, 1, "ARTWORK")
        ring:SetSize(PIN, PIN)
        ring:SetPoint("LEFT")
        r.num = Text(r, 11, T.ink, "CENTER", "strong")
        r.num:SetPoint("CENTER", ring, "CENTER")
        r.where = Text(r, 12, T.muted, "RIGHT")
        r.where:SetPoint("RIGHT")
        r.where:SetWidth(150)
        r.kills = Text(r, 12, T.fg, "RIGHT")
        r.kills:SetPoint("RIGHT", -160, 0)
        r.kills:SetWidth(70)
        r.name = Text(r, 13, T.text)
        r.name:SetPoint("LEFT", PIN + 10, 0)
        r.name:SetPoint("RIGHT", -240, 0)
        return r
    end)

    function panel:Layout()
        local floors = data and data.floors or {}
        local usable = {}
        for i, fl in ipairs(floors) do
            if Drawable(fl) then usable[#usable + 1] = i end
        end
        local current = chosen[id]
        local known
        for _, i in ipairs(usable) do
            if i == current then known = true end
        end
        if not known then current = usable[1] end
        chosen[id] = current
        local fl = current and floors[current]

        local y, x = 0, 0
        picks.Reset()
        if #usable > 1 then
            for _, i in ipairs(usable) do
                local b = picks.Get()
                b.index = i
                b.text:SetText(floors[i].name or ("Floor " .. i))
                local w = max(44, (b.text:GetStringWidth() or 40) + 20)
                b:SetWidth(w)
                if x > 0 and x + w > width then
                    x = 0
                    y = y + PICK_H + PICK_GAP
                end
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -y)
                x = x + w + PICK_GAP
                local on = i == current
                b.line:SetShown(on)
                b.bg:SetVertexColor(T.fg[1], T.fg[2], T.fg[3], on and 0.16 or 0.07)
                local c = on and T.fg or T.muted
                b.text:SetTextColor(c[1], c[2], c[3])
            end
            y = y + PICK_H + 10
        end
        picks.Finish()

        pins.Reset()
        pic:SetShown(fl ~= nil)
        noPic:SetShown(fl == nil)
        if fl then
            pic:ClearAllPoints()
            pic:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -y)
            for i, t in ipairs(tiles) do
                local src = Source(fl, i)
                t:SetShown(src ~= nil)
                if src ~= nil then
                    t:SetTexture(src)
                    t:SetTexCoord(0, t.right, 0, t.bottom)
                end
            end
            for _, p in ipairs(data.pins or {}) do
                if p[2] == current then
                    local pin = pins.Get()
                    pin:ClearAllPoints()
                    pin:SetPoint("CENTER", pic, "TOPLEFT", p[3] * width, -p[4] * PH)
                    pin.num:SetText(p[1])
                    local boss = data.bosses[p[1]]
                    pin.name = boss and boss.name
                end
            end
            y = y + PH + 8
        else
            noPic:ClearAllPoints()
            noPic:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -y)
            noPic:SetText(#floors > 0 and "Floor pictures for this instance need OpenMap" or "No floor map for this instance")
            y = y + NOTE_H
        end
        pins.Finish()

        rows.Reset()
        local bosses = data and data.bosses or {}
        head:SetShown(#bosses > 0)
        if #bosses > 0 then
            head:ClearAllPoints()
            head:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -y)
            y = y + HEAD_H
            local where = {}
            for _, p in ipairs(data.pins or {}) do where[p[1]] = floors[p[2]] and (floors[p[2]].name or ("Floor " .. p[2])) end
            for n, boss in ipairs(bosses) do
                local r = rows.Get()
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -y)
                r:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, -y)
                r.num:SetText(n)
                r.name:SetText(boss.name)
                r.where:SetText(where[n] or "")
                local b = ns.Dg.BossRecord(rec, boss)
                local kills = b and b.kills or 0
                r.kills:SetText(kills > 0 and format("%d kill%s", kills, kills == 1 and "" or "s") or "")
                y = y + ROW_H
            end
        end
        rows.Finish()

        panel.height = y
        panel:SetHeight(max(1, y))
    end

    function panel:Set(dungeonId, dungeon, record)
        id, data, rec = dungeonId, dungeon, record
        self:Layout()
        return self.height
    end

    return panel
end
