local _, ns = ...
local hooksecurefunc = ns.HookFor("SurveyMap")

local type, ipairs, pairs, floor, max, min, format = type, ipairs, pairs, math.floor, math.max, math.min, string.format
local pcall, tostring, sort = pcall, tostring, table.sort

local M = {}
ns.SurveyMap = M

local DEFAULT = {
    survey = false, topo = true, topoAlpha = 2, buildings = true, focus = false,
    brightness = 3, grid = false, labels = true, coords = true,
}

local TOPO_ALPHA = { 0.45, 0.85, 1 }
local BRIGHTNESS = { 0.55, 0.78, 1 }
local TOPO_NAMES = { { 1, "Subtle" }, { 2, "Normal" }, { 3, "Strong" } }
local BRIGHT_NAMES = { { 1, "Dark" }, { 2, "Dim" }, { 3, "Full" } }
local OUT_ALPHA = 0.65
local MAX_TILES = 32
local MAX_PLACES = 48
local STEP = 0.1
local GRID_ALPHA = 0.22
local UI_LEVEL = 9980
local POP_LEVEL = 9990
local MENU_ICON = "Interface\\AddOns\\Scarlet\\Media\\Icon"
local MAX_BUCKET = 240
local WORLD_SPAN, CONT_SPAN, CITY_SPAN = 0.8, 0.25, 0.042
local WORLD_ZOOM = 2.6
local VIEW_MARGIN, ZONE_SHARE, CITY_SHARE = 0.2, 0.14, 0.22

local STACK = {
    world = { "BACKGROUND", -3, "b" }, cont = { "BACKGROUND", -2, "b" }, zone = { "BACKGROUND", 0, "b" },
    host = { "BACKGROUND", 2, "b" }, city = { "BACKGROUND", 4, "b" }, out = { "BORDER", 0, "o" },
    topoZone = { "ARTWORK", 0, "t" }, topoHost = { "ARTWORK", 1, "t" }, topoCity = { "ARTWORK", 2, "t" },
    bldZone = { "ARTWORK", 3, "g" }, bldHost = { "ARTWORK", 4, "g" }, bldCity = { "ARTWORK", 5, "g" },
}

local PILL_W, CHIP_H, PEEK_W = 124, 28, 64
local POP_W, ROW_H = 330, 28
local COORD_W = 380


local function On(id)
    local t = ns.opt and ns.opt.map
    local v
    if type(t) == "table" then v = t[id] end
    if v == nil then return DEFAULT[id] end
    return v
end

local function Num(v) return type(v) == "number" and v or 0 end

function M.Available()
    local d = _G.ScarletMaps
    return type(d) == "table" and d.ver == 1 and type(d.root) == "string" and type(d.maps) == "table"
        and next(d.maps) ~= nil
end

local function Info(mapID)
    if not (mapID and M.Available()) then return end
    local m = _G.ScarletMaps.maps[mapID]
    if type(m) ~= "table" then return end
    if Num(m.w) <= 0 or Num(m.h) <= 0 or Num(m.cell) <= 0 or Num(m.cols) <= 0 or Num(m.rows) <= 0 then return end
    if m.cols * m.rows > MAX_TILES or Num(m.base) <= 0 then return end
    return m
end

local function OM()
    local api = _G.OpenMapAPI
    if type(api) ~= "table" or api.major ~= 1 or type(api.version) ~= "number" or api.version < 2 then return end
    if type(api.IsStitched) ~= "function" or type(api.WorldFromMap) ~= "function"
        or type(api.MapFromWorld) ~= "function" or type(api.ArtTopLevel) ~= "function" then
        return
    end
    return api
end

local function Stitched()
    local api = OM()
    if not api then return end
    local ok, v = pcall(api.IsStitched)
    if ok and v then return api end
end

local hooked, armed, peeking, menuRegistered = false, false, false, false

local function NewFrame(kind, parent)
    if parent and InCombatLockdown() then
        local f = CreateFrame(kind)
        f:SetParent(parent)
        return f
    end
    return CreateFrame(kind, nil, parent)
end

local function Active() return hooked and On("survey") == true end

function M.Enabled() return On("survey") == true end


local bar, pill, dot, peekBtn, pop, cbar, coordText
local art, ov
local popRows = {}
local overlayOn = false
local Apply

local function Layer(prefix, draw, sub) return { prefix = prefix, draw = draw, sub = sub, tex = {}, n = 0, cur = 0 } end
local baseL = Layer("b", "BACKGROUND", 0)
local outL = Layer("o", "BORDER", 0)
local topoL = Layer("t", "ARTWORK", 0)
local bldL = Layer("g", "ARTWORK", 1)
local blizzardLayers = { baseL, outL, topoL, bldL }
local stack = {}
for name, s in pairs(STACK) do stack[name] = Layer(s[3], s[1], s[2]) end
local sea


local function ArtLevel(map)
    local api = Stitched()
    if api then
        local okTop, top = pcall(api.ArtTopLevel)
        if okTop and type(top) == "number" then return top end
    end
    local fl = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
    if not fl then return end
    local ok, v = pcall(fl.GetValidFrameLevel, fl, "PIN_FRAME_LEVEL_MAP_EXPLORATION")
    if ok and type(v) == "number" then return v + 1 end
end

function M.TopLevel(map)
    if not (map and Active()) then return end
    return ArtLevel(map)
end


local function PlaceRect(L, info, mapID, mask, ox, oy, sx, sy, W, H, vx0, vy0, vx1, vy1, shade, alpha)
    if not (type(mask) == "number" and mask > 0) then return end
    local cols, rows, cell, w, h = info.cols, info.rows, info.cell, info.w, info.h
    local root = _G.ScarletMaps.root
    for row = 0, rows - 1 do
        for col = 0, cols - 1 do
            if floor(mask / 2 ^ (row * cols + col)) % 2 == 1 then
                local tw = (col == cols - 1) and (w - col * cell) or cell
                local th = (row == rows - 1) and (h - row * cell) or cell
                local tx0, ty0 = ox + col * cell / w * sx, oy + row * cell / h * sy
                local tx1, ty1 = ox + (col * cell + tw) / w * sx, oy + (row * cell + th) / h * sy
                if tx1 >= vx0 and tx0 <= vx1 and ty1 >= vy0 and ty0 <= vy1 and L.cur < MAX_BUCKET then
                    local n = L.cur + 1
                    L.cur = n
                    local t = L.tex[n]
                    if not t then
                        t = art:CreateTexture(nil, L.draw, nil, L.sub)
                        L.tex[n] = t
                    end
                    local path = root .. mapID .. "\\" .. L.prefix .. "_" .. col .. "_" .. row
                    if t.path ~= path then
                        t:SetTexture(path, "CLAMP", "CLAMP", "TRILINEAR")
                        t:SetTexCoord(0, tw / cell, 0, th / cell)
                        t.path = path
                    end
                    local px, py, pw, ph = tx0 * W, -(ty0 * H), (tx1 - tx0) * W, (ty1 - ty0) * H
                    if t.px ~= px or t.py ~= py or t.pw ~= pw or t.ph ~= ph then
                        t:ClearAllPoints()
                        t:SetPoint("TOPLEFT", art, "TOPLEFT", px, py)
                        t:SetSize(pw, ph)
                        t.px, t.py, t.pw, t.ph = px, py, pw, ph
                    end
                    if t.shade ~= shade then
                        t:SetVertexColor(shade, shade, shade, 1)
                        t.shade = shade
                    end
                    if t.alpha ~= alpha then
                        t:SetAlpha(alpha)
                        t.alpha = alpha
                    end
                    t:Show()
                end
            end
        end
    end
end

local function Settle(L)
    for i = L.cur + 1, L.n do L.tex[i]:Hide() end
    L.n = L.cur
    L.cur = 0
end

local function ClearAll(layers)
    for _, L in pairs(layers) do
        L.cur = 0
        Settle(L)
    end
end

local function ResetAll(layers)
    for _, L in pairs(layers) do L.cur = 0 end
end

local function DrawBlizzard(info, mapID, W, H)
    if sea then sea:Hide() end
    ClearAll(stack)
    ResetAll(blizzardLayers)
    local topoAlpha = TOPO_ALPHA[On("topoAlpha")] or TOPO_ALPHA[2]
    local function Put(L, mask, shade, alpha)
        PlaceRect(L, info, mapID, mask, 0, 0, 1, 1, W, H, -1, -1, 2, 2, shade, alpha)
        Settle(L)
    end
    Put(baseL, info.base, BRIGHTNESS[On("brightness")] or BRIGHTNESS[3], 1)
    Put(outL, On("focus") == true and info.out or 0, 1, OUT_ALPHA)
    Put(topoL, On("topo") == true and info.topo or 0, 1, topoAlpha)
    Put(bldL, On("buildings") == true and info.bld or 0, 1, 1)
end

local aff, affHost = {}, nil
local worldList, contList, zoneList, cityList = {}, {}, {}, {}
local kindOf, indoor = {}, {}
local classified = false
local dApi, dHost, dW, dH, dvx0, dvy0, dvx1, dvy1

local function Classify(api)
    wipe(worldList)
    wipe(contList)
    wipe(zoneList)
    wipe(cityList)
    wipe(kindOf)
    wipe(indoor)
    local C = _G.C_Map
    local Kinds = _G.Enum and _G.Enum.UIMapType
    for id in pairs(_G.ScarletMaps.maps) do
        local info = Info(id)
        local u0 = info and api.WorldFromMap(id, 0, 0)
        local u1 = u0 and api.WorldFromMap(id, 1, 1)
        if u0 and u1 then
            local span = u1 - u0
            local ok, mi
            if C then ok, mi = pcall(C.GetMapInfo, id) end
            local mt = ok and ns.Plain(mi) and type(mi) == "table" and mi.mapType
            if (Kinds and mt == Kinds.World) or span >= WORLD_SPAN then
                worldList[#worldList + 1], kindOf[id] = id, "world"
            elseif (Kinds and mt == Kinds.Continent) or span >= CONT_SPAN then
                contList[#contList + 1], kindOf[id] = id, "cont"
            elseif span >= CITY_SPAN then
                zoneList[#zoneList + 1], kindOf[id] = id, "zone"
            else
                cityList[#cityList + 1], kindOf[id] = id, "city"
                indoor[id] = Num(info.topo) == 0
            end
        end
    end
    sort(worldList)
    sort(contList)
    sort(zoneList)
    sort(cityList)
    classified = #worldList + #contList + #zoneList + #cityList > 0
end

local function StitchAffine(id)
    local a = aff[id]
    if a ~= nil then return a end
    a = false
    local u0, v0 = dApi.WorldFromMap(id, 0, 0)
    local u1, v1 = dApi.WorldFromMap(id, 1, 1)
    if u0 and v0 and u1 and v1 then
        local x0, y0 = dApi.MapFromWorld(dHost, u0, v0)
        local x1, y1 = dApi.MapFromWorld(dHost, u1, v1)
        if x0 and y0 and x1 and y1 and x1 > x0 and y1 > y0 then a = { x0, y0, x1 - x0, y1 - y0 } end
    end
    aff[id] = a
    return a
end

local function InView(a)
    return a[1] + a[3] >= dvx0 and a[1] <= dvx1 and a[2] + a[4] >= dvy0 and a[2] <= dvy1
end

local function PutMap(name, id, field, shade, alpha)
    local a = StitchAffine(id)
    local info = a and Info(id)
    if not (info and InView(a)) then return end
    PlaceRect(stack[name], info, id, info[field], a[1], a[2], a[3], a[4], dW, dH, dvx0, dvy0, dvx1, dvy1, shade, alpha)
end

local function PutList(name, list, field, shade, alpha, skipHost)
    for i = 1, #list do
        local id = list[i]
        if not (skipHost and id == dHost) then PutMap(name, id, field, shade, alpha) end
    end
end

local function ViewZoom(api)
    if type(api.GetView) ~= "function" then return 1 end
    local ok, _, _, zoom = pcall(api.GetView)
    if ok and type(zoom) == "number" then return zoom end
    return 1
end

local function ZoneShown(id, a, viewWidth)
    if not InView(a) then return false end
    return id == dHost or a[3] >= viewWidth * ZONE_SHARE
end

local function CityShown(id, a, viewWidth)
    if not InView(a) then return false end
    if id == dHost then return true end
    return not indoor[id] and a[3] >= viewWidth * CITY_SHARE
end

local function DrawStitched(map, api, canvas, mapID, W, H)
    if not classified then Classify(api) end
    if mapID ~= affHost then
        wipe(aff)
        affHost = mapID
    end
    dApi, dHost, dW, dH = api, mapID, W, H
    if not StitchAffine(mapID) then return false end
    local vx0, vy0, vx1, vy1 = ns.Map.ViewOf(map, canvas, W, H)
    if not vx0 then vx0, vy0, vx1, vy1 = 0, 0, 1, 1 end
    local mx, my = (vx1 - vx0) * VIEW_MARGIN, (vy1 - vy0) * VIEW_MARGIN
    dvx0, dvy0, dvx1, dvy1 = vx0 - mx, vy0 - my, vx1 + mx, vy1 + my
    ClearAll(blizzardLayers)
    ResetAll(stack)
    local shade = BRIGHTNESS[On("brightness")] or BRIGHTNESS[3]
    if not sea then sea = art:CreateTexture(nil, "BACKGROUND", nil, -5) end
    sea:SetColorTexture(5 / 255 * shade, 12 / 255 * shade, 19 / 255 * shade, 1)
    sea:ClearAllPoints()
    sea:SetPoint("TOPLEFT", art, "TOPLEFT", dvx0 * W, -(dvy0 * H))
    sea:SetPoint("BOTTOMRIGHT", art, "TOPLEFT", dvx1 * W, -(dvy1 * H))
    sea:Show()

    local zoom = ViewZoom(api)
    local topoOn = On("topo") == true
    local bldOn = On("buildings") == true
    local topoAlpha = TOPO_ALPHA[On("topoAlpha")] or TOPO_ALPHA[2]
    local hostIsZone = kindOf[mapID] == "zone"
    local viewWidth = dvx1 - dvx0

    if zoom < WORLD_ZOOM then PutList("world", worldList, "base", shade, 1) end
    PutList("cont", contList, "base", shade, 1)
    for i = 1, #zoneList do
        local id = zoneList[i]
        if id ~= mapID then
            local a = StitchAffine(id)
            if a and ZoneShown(id, a, viewWidth) then
                PutMap("zone", id, "base", shade, 1)
                if topoOn then PutMap("topoZone", id, "topo", 1, topoAlpha) end
                if bldOn then PutMap("bldZone", id, "bld", 1, 1) end
            end
        end
    end
    if hostIsZone then
        PutMap("host", mapID, "base", shade, 1)
        if topoOn then PutMap("topoHost", mapID, "topo", 1, topoAlpha) end
        if bldOn then PutMap("bldHost", mapID, "bld", 1, 1) end
    end
    for i = 1, #cityList do
        local id = cityList[i]
        local a = StitchAffine(id)
        if a and CityShown(id, a, viewWidth) then
            PutMap("city", id, "base", shade, 1)
            if topoOn then PutMap("topoCity", id, "topo", 1, topoAlpha) end
            if bldOn then PutMap("bldCity", id, "bld", 1, 1) end
        end
    end
    if On("focus") == true then PutMap("out", mapID, "out", 1, OUT_ALPHA) end
    for _, L in pairs(stack) do Settle(L) end
    return true
end


local gridLines, gridLabels = {}, {}
local placeFs = {}
local pName, pX, pY, pKind = {}, {}, {}, {}
local nPlaces, placesMap = 0, nil
local seen = {}
local bx0, by0, bx1, by1 = {}, {}, {}, {}
local sigS, sigL, sigT = 0, 0, 0

local function BuildGrid()
    local T = ns.UI.T
    for i = 1, 18 do
        local ln = ov:CreateLine(nil, "OVERLAY")
        ln:SetThickness(1)
        ln:SetColorTexture(1, 1, 1, GRID_ALPHA)
        gridLines[i] = ln
        local fs = ns.UI.Text(ov, 14, T.muted, "CENTER")
        fs:SetText(tostring((i - 1) % 9 * 10 + 10))
        gridLabels[i] = fs
    end
end

local function LayoutGrid(show, PW, PH, X0, Y0, X1, Y1)
    if not show then
        for i = 1, #gridLines do
            gridLines[i]:Hide()
            gridLabels[i]:Hide()
        end
        return
    end
    if #gridLines == 0 then BuildGrid() end
    local gx0, gx1, gy0, gy1 = max(X0, 0), min(X1, PW), max(Y0, 0), min(Y1, PH)
    for i = 1, 9 do
        local x, y = PW * i / 10, PH * i / 10
        local v, h = gridLines[i], gridLines[9 + i]
        v:SetStartPoint("TOPLEFT", ov, x, 0)
        v:SetEndPoint("TOPLEFT", ov, x, -PH)
        h:SetStartPoint("TOPLEFT", ov, 0, -y)
        h:SetEndPoint("TOPLEFT", ov, PW, -y)
        v:Show()
        h:Show()
        local top, left = gridLabels[i], gridLabels[9 + i]
        top:ClearAllPoints()
        top:SetPoint("TOP", ov, "TOPLEFT", x, -(gy0 + 2))
        top:SetShown(x >= gx0 and x <= gx1)
        left:ClearAllPoints()
        left:SetPoint("LEFT", ov, "TOPLEFT", gx0 + 3, -y)
        left:SetShown(y >= gy0 and y <= gy1)
    end
end

local function AddPlace(name, x, y, kind)
    if nPlaces >= MAX_PLACES then return end
    if not (ns.Plain(name) and type(name) == "string" and name ~= "") then return end
    if not (ns.Plain(x) and ns.Plain(y) and type(x) == "number" and type(y) == "number") then return end
    if seen[name] then return end
    seen[name] = true
    nPlaces = nPlaces + 1
    pName[nPlaces], pX[nPlaces], pY[nPlaces], pKind[nPlaces] = name, x, y, kind
end

local function PointOf(info)
    local p = info and info.position
    if not (ns.Plain(p) and type(p) == "table" and p.GetXY) then return end
    return p:GetXY()
end

local function GatherPlaces(mapID)
    nPlaces, placesMap = 0, mapID
    wipe(seen)
    local C = _G.C_Map
    local ok, mi = pcall(C.GetMapInfo, mapID)
    local Kinds = _G.Enum and _G.Enum.UIMapType
    if ok and ns.Plain(mi) and type(mi) == "table" and Kinds and mi.mapType == Kinds.Continent then
        local okk, kids = pcall(C.GetMapChildrenInfo, mapID, Kinds.Zone, false)
        if okk and type(kids) == "table" then
            for i = 1, #kids do
                local kid = kids[i]
                if type(kid) == "table" and ns.Plain(kid.mapID) then
                    local okr, l, r, t, b = pcall(C.GetMapRectOnMap, kid.mapID, mapID)
                    if okr and type(l) == "number" and type(r) == "number" and type(t) == "number" and type(b) == "number" then
                        AddPlace(kid.name, (l + r) / 2, (t + b) / 2, 1)
                    end
                end
            end
        end
        return
    end
    local poi = _G.C_AreaPoiInfo
    if poi then
        local okp, ids = pcall(poi.GetAreaPOIForMap, mapID)
        if okp and type(ids) == "table" then
            for i = 1, #ids do
                local oki, pi = pcall(poi.GetAreaPOIInfo, mapID, ids[i])
                if oki and ns.Plain(pi) and type(pi) == "table" then
                    local x, y = PointOf(pi)
                    AddPlace(pi.name, x, y, 2)
                end
            end
        end
    end
    local taxi = _G.C_TaxiMap
    if taxi then
        local okt, nodes = pcall(taxi.GetTaxiNodesForMap, mapID)
        if okt and type(nodes) == "table" then
            for i = 1, #nodes do
                local node = nodes[i]
                if ns.Plain(node) and type(node) == "table" and not node.isUndiscovered then
                    local x, y = PointOf(node)
                    local name = ns.Plain(node.name) and type(node.name) == "string" and (node.name:match("^([^,]+)") or node.name)
                    AddPlace(name, x, y, 3)
                end
            end
        end
    end
end

local function LayoutPlaces(show, mapID, PW, PH, X0, Y0, X1, Y1)
    if not show then
        for i = 1, #placeFs do placeFs[i]:Hide() end
        return
    end
    if placesMap ~= mapID then GatherPlaces(mapID) end
    local T = ns.UI.T
    local kindColor = { T.fg, T.silver, T.gold }
    local placed = 0
    for i = 1, nPlaces do
        local fs = placeFs[i]
        if not fs then
            fs = ns.UI.Text(ov, 14, T.fg, "CENTER", "strong")
            fs:SetShadowColor(0, 0, 0, 1)
            fs:SetShadowOffset(1, -1)
            placeFs[i] = fs
        end
        local cx, cy = pX[i] * PW, pY[i] * PH
        local fit = cx >= X0 and cx <= X1 and cy >= Y0 and cy <= Y1
        if fit then
            if fs.name ~= pName[i] then
                fs:SetText(pName[i])
                fs.name = pName[i]
            end
            local hw, hh = fs:GetStringWidth() / 2 + 2, fs:GetStringHeight() / 2 + 1
            local a0, b0, a1, b1 = cx - hw, cy - hh, cx + hw, cy + hh
            for j = 1, placed do
                if a0 < bx1[j] and a1 > bx0[j] and b0 < by1[j] and b1 > by0[j] then
                    fit = false
                    break
                end
            end
            if fit then
                placed = placed + 1
                bx0[placed], by0[placed], bx1[placed], by1[placed] = a0, b0, a1, b1
                local c = kindColor[pKind[i]] or T.fg
                fs:SetTextColor(c[1], c[2], c[3])
                fs:ClearAllPoints()
                fs:SetPoint("CENTER", ov, "TOPLEFT", cx, -cy)
                fs:Show()
            end
        end
        if not fit then fs:Hide() end
    end
    for i = nPlaces + 1, #placeFs do placeFs[i]:Hide() end
end

local function LayoutOverlay(map)
    local canvas = map:GetCanvas()
    local W, H = canvas:GetWidth(), canvas:GetHeight()
    local scale = map.GetCanvasScale and map:GetCanvasScale() or 1
    if not (W and H and W > 0 and H > 0 and scale and scale > 0) then return end
    ov:SetScale(1 / scale)
    ov:ClearAllPoints()
    ov:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, 0)
    local PW, PH = W * scale, H * scale
    local vx0, vy0, vx1, vy1 = ns.Map.ViewOf(map, canvas, W, H)
    if not vx0 then vx0, vy0, vx1, vy1 = 0, 0, 1, 1 end
    local X0, Y0, X1, Y1 = vx0 * PW, vy0 * PH, vx1 * PW, vy1 * PH
    LayoutGrid(On("grid") == true, PW, PH, X0, Y0, X1, Y1)
    LayoutPlaces(On("labels") == true, map:GetMapID(), PW, PH, X0, Y0, X1, Y1)
    sigS = scale
    sigL, sigT = canvas:GetLeft() or 0, canvas:GetTop() or 0
end

local function Moved(map)
    local canvas = map:GetCanvas()
    local s = map.GetCanvasScale and map:GetCanvasScale() or 1
    local l, t = canvas:GetLeft() or 0, canvas:GetTop() or 0
    return s ~= sigS or l ~= sigL or t ~= sigT
end


local lastP1, lastP2, lastC1, lastC2 = -2, -2, -2, -2

local function PlayerTenths(mapID)
    local ok, pos = pcall(_G.C_Map.GetPlayerMapPosition, mapID, "player")
    if not (ok and ns.Plain(pos) and type(pos) == "table" and pos.GetXY) then return -1, -1 end
    local x, y = pos:GetXY()
    if not (ns.Plain(x) and ns.Plain(y) and type(x) == "number" and type(y) == "number") then return -1, -1 end
    return floor(x * 1000 + 0.5), floor(y * 1000 + 0.5)
end

local function CursorTenths(map)
    local canvas = map:GetCanvas()
    local sc = map.ScrollContainer
    if sc and sc.IsMouseOver and not sc:IsMouseOver() then return -1, -1 end
    local W, H = canvas:GetWidth(), canvas:GetHeight()
    local l, t, s = canvas:GetLeft(), canvas:GetTop(), canvas:GetEffectiveScale()
    if not (l and t and s and s > 0 and W and H and W > 0 and H > 0) then return -1, -1 end
    local cx, cy = GetCursorPosition()
    local x, y = (cx / s - l) / W, (t - cy / s) / H
    if x < 0 or x > 1 or y < 0 or y > 1 then return -1, -1 end
    return floor(x * 1000 + 0.5), floor(y * 1000 + 0.5)
end

local function Pair(x, y)
    if x < 0 then return "--" end
    return format("%.1f, %.1f", x / 10, y / 10)
end

local function UpdateCoords(map)
    local mapID = map:GetMapID()
    if not (cbar and mapID) then return end
    local p1, p2 = PlayerTenths(mapID)
    local c1, c2 = CursorTenths(map)
    if p1 == lastP1 and p2 == lastP2 and c1 == lastC1 and c2 == lastC2 then return end
    lastP1, lastP2, lastC1, lastC2 = p1, p2, c1, c2
    coordText:SetText("Player " .. Pair(p1, p2) .. "    Cursor " .. Pair(c1, c2))
end

local function BuildCoords(map)
    local UI = ns.UI
    local sc = map.ScrollContainer or map
    cbar = NewFrame("Frame", map)
    cbar:SetSize(COORD_W, 26)
    cbar:SetPoint("BOTTOMLEFT", sc, "BOTTOMLEFT", 8, 8)
    cbar:SetFrameLevel(UI_LEVEL)
    UI.Fill(cbar, UI.T.bg, 0.92):SetAllPoints()
    UI.Border(cbar, UI.T.line2)
    coordText = UI.Text(cbar, 14, UI.T.fg, "LEFT")
    coordText:SetPoint("LEFT", 10, 0)
end


local driver, tickFn
local running, acc = false, 0

local function StopDriver()
    if not running then return end
    running = false
    driver:SetScript("OnUpdate", nil)
end

local function TickWork()
    local map = _G.WorldMapFrame
    if not (map and map:IsShown()) then return StopDriver() end
    if cbar and cbar:IsShown() then UpdateCoords(map) end
    if overlayOn and Moved(map) then LayoutOverlay(map) end
end

local function Tick(_, elapsed)
    acc = acc + elapsed
    if acc < STEP then return end
    acc = 0
    local ok, err = pcall(TickWork)
    if not ok then
        M.error = err
        StopDriver()
    end
end

local function StartDriver()
    if running then return end
    running, acc = true, 0
    if not driver then driver = CreateFrame("Frame") end
    if not tickFn then tickFn = ns.Perf.Fn("SurveyMap:Coords", Tick) end
    driver:SetScript("OnUpdate", tickFn)
end


local function HideArt()
    if art then art:Hide() end
    overlayOn = false
end

local function Retire()
    HideArt()
    if cbar then cbar:Hide() end
    StopDriver()
end

local function BuildArt(canvas)
    art = NewFrame("Frame", canvas)
    art:EnableMouse(false)
    ov = NewFrame("Frame", art)
    ov:SetSize(1, 1)
    ov:EnableMouse(false)
end

local function Draw(map)
    local canvas = map:GetCanvas()
    local mapID = map:GetMapID()
    local api = Stitched()
    local info = not api and Info(mapID)
    local W, H = canvas:GetWidth(), canvas:GetHeight()
    local coords = On("coords") == true and not api
    if not cbar and coords then BuildCoords(map) end
    if cbar then cbar:SetShown(coords) end
    local drawn = false
    if not peeking and mapID and (api or info) and W and H and W > 0 and H > 0 then
        if not art then BuildArt(canvas) end
        if art:GetParent() ~= canvas then art:SetParent(canvas) end
        art:ClearAllPoints()
        art:SetAllPoints(canvas)
        local level = ArtLevel(map) or (canvas:GetFrameLevel() + 1)
        if level > 9980 then level = 9980 end
        art:SetFrameLevel(level)
        ov:SetFrameLevel(level)
        if api then
            drawn = DrawStitched(map, api, canvas, mapID, W, H)
        else
            DrawBlizzard(info, mapID, W, H)
            drawn = true
        end
    end
    if not drawn then
        HideArt()
    else
        art:Show()
        overlayOn = On("grid") == true or On("labels") == true
        ov:SetShown(overlayOn)
        if overlayOn then
            LayoutOverlay(map)
        else
            LayoutGrid(false)
            LayoutPlaces(false)
        end
    end
    if coords then lastP1 = -2 end
    if coords or overlayOn then StartDriver() else StopDriver() end
end


local function Set(id, v)
    if not ns.opt then return end
    if type(ns.opt.map) ~= "table" then ns.opt.map = {} end
    ns.opt.map[id] = v
    Apply()
    if ns.Map and ns.Map.Refresh then ns.Map.Refresh() end
    local api = OM()
    if api and type(api.RefreshMenuToggles) == "function" then pcall(api.RefreshMenuToggles) end
end

function M.SetEnabled(v) Set("survey", v and true or false) end

local function HasLayer(field)
    local map = _G.WorldMapFrame
    local info = map and Info(map:GetMapID())
    return info ~= nil and Num(info[field]) > 0
end

local function NameOf(values, v)
    for _, e in ipairs(values) do
        if e[1] == v then return e[2] end
    end
    return values[1][2]
end

local function Step(key, values)
    local cur, at = On(key), 0
    for i, e in ipairs(values) do
        if e[1] == cur then at = i end
    end
    Set(key, values[at % #values + 1][1])
end

local function Flag(label, key, need)
    return { kind = "toggle", label = label, need = need,
        get = function() return On(key) == true end,
        set = function(v) Set(key, v) end }
end

local function MapLayer(label, id, other)
    return { kind = "toggle", label = label,
        get = function() return ns.Map.Shown(id) and ns.Map.On("blizzard") end,
        set = function(v)
            if v and not ns.Map.On("blizzard") then
                if not ns.opt then return end
                if type(ns.opt.map) ~= "table" then ns.opt.map = {} end
                ns.opt.map[other] = false
                ns.opt.map.blizzard = true
            end
            ns.Map.SetLayer(id, v)
        end }
end

local ROWS = {
    Flag("Scarlet dark map", "survey"),
    { kind = "head", label = "Map layers" },
    { kind = "toggle", label = "Topology contours", need = "topo",
        get = function() return On("topo") == true end, set = function(v) Set("topo", v) end,
        key = "topoAlpha", values = TOPO_NAMES },
    Flag("Buildings and props", "buildings", "bld"),
    Flag("Dim neighbouring zones", "focus", "out"),
    { kind = "cycle", label = "Brightness", key = "brightness", values = BRIGHT_NAMES },
    { kind = "head", label = "Overlays" },
    Flag("Coordinate grid", "grid"),
    Flag("Place names", "labels"),
    Flag("Coordinates bar", "coords"),
    MapLayer("Walked trail", "trail", "deaths"),
    MapLayer("Death places", "deaths", "trail"),
}

local function RefreshPop()
    if not (pop and pop:IsShown()) then return end
    for i, def in ipairs(ROWS) do
        local r = popRows[i]
        if def.kind == "toggle" then
            local avail = not def.need or HasLayer(def.need)
            r.tick:SetShown(def.get() and true or false)
            r:SetAlpha(avail and 1 or 0.45)
            r.label:SetText(avail and def.label or (def.label .. " (unavailable)"))
            if r.cb then
                r.cb:SetShown(avail)
                r.cb.text:SetText(NameOf(def.values, On(def.key)))
            end
        elseif def.kind == "cycle" then
            r.value:SetText(NameOf(def.values, On(def.key)))
        end
    end
end

local function HoverFill(row)
    local h = ns.UI.Fill(row, ns.UI.T.fg, 0.04)
    h:SetAllPoints()
    h:Hide()
    row:SetScript("OnEnter", function() h:Show() end)
    row:SetScript("OnLeave", function() h:Hide() end)
end

local function BuildToggleRow(def, y)
    local UI = ns.UI
    local T = UI.T
    local row = CreateFrame("Button", nil, pop)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 6, y)
    row:SetPoint("TOPRIGHT", -6, y)
    HoverFill(row)
    row.label = UI.Text(row, 14, T.fg)
    row.label:SetPoint("LEFT", 6, 0)
    row.label:SetWordWrap(false)
    local box = UI.Fill(row, T.grey, 1, "ARTWORK")
    box:SetSize(16, 16)
    box:SetPoint("RIGHT", -6, 0)
    row.tick = UI.Fill(row, T.accent, 1, "OVERLAY")
    row.tick:SetSize(8, 8)
    row.tick:SetPoint("CENTER", box, "CENTER")
    row:SetScript("OnClick", function()
        def.set(not def.get())
        RefreshPop()
    end)
    if def.values then
        local cb = CreateFrame("Button", nil, row)
        cb:SetSize(62, ROW_H - 4)
        cb:SetPoint("RIGHT", -32, 0)
        cb.text = UI.Text(cb, 14, T.accent, "RIGHT", "strong")
        cb.text:SetPoint("RIGHT")
        cb:SetScript("OnClick", function() Step(def.key, def.values) end)
        row.cb = cb
        row.label:SetPoint("RIGHT", cb, "LEFT", -6, 0)
    else
        row.label:SetPoint("RIGHT", box, "LEFT", -8, 0)
    end
    return row
end

local function BuildCycleRow(def, y)
    local UI = ns.UI
    local T = UI.T
    local row = CreateFrame("Button", nil, pop)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 6, y)
    row:SetPoint("TOPRIGHT", -6, y)
    HoverFill(row)
    row.label = UI.Text(row, 14, T.fg)
    row.label:SetPoint("LEFT", 6, 0)
    row.label:SetText(def.label)
    row.value = UI.Text(row, 14, T.accent, "RIGHT", "strong")
    row.value:SetPoint("RIGHT", -8, 0)
    row:SetScript("OnClick", function() Step(def.key, def.values) end)
    return row
end

local function BuildPop()
    local UI = ns.UI
    local T = UI.T
    pop = CreateFrame("Frame", nil, bar)
    pop:SetWidth(POP_W)
    pop:SetPoint("TOPLEFT", pill, "BOTTOMLEFT", 0, -4)
    pop:EnableMouse(true)
    pop:SetFrameLevel(POP_LEVEL)
    UI.Fill(pop, T.bg, 0.96):SetAllPoints()
    UI.Border(pop, T.line2)
    local y = -8
    for i, def in ipairs(ROWS) do
        if def.kind == "head" then
            local fs = UI.Text(pop, 14, T.muted, "LEFT", "strong")
            fs:SetPoint("TOPLEFT", 12, y - 6)
            fs:SetText(def.label)
            popRows[i] = fs
            y = y - 28
        else
            popRows[i] = def.kind == "toggle" and BuildToggleRow(def, y) or BuildCycleRow(def, y)
            y = y - ROW_H
        end
    end
    pop:SetHeight(-y + 8)
    pop:Hide()
end

local function TogglePop()
    if pop and pop:IsShown() then
        pop:Hide()
        return
    end
    if not pop then BuildPop() end
    pop:Show()
    RefreshPop()
end


local function Chip(parent, label, w)
    local UI = ns.UI
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, CHIP_H)
    UI.Fill(b, UI.T.bg, 0.92):SetAllPoints()
    UI.Border(b, UI.T.line2)
    local hover = UI.Fill(b, UI.T.fg, 0.06, "ARTWORK")
    hover:SetAllPoints()
    hover:Hide()
    b.label = UI.Text(b, 14, UI.T.fg, "CENTER", "strong")
    b.label:SetPoint("CENTER")
    b.label:SetText(label)
    b:SetScript("OnEnter", function() hover:Show() end)
    b:SetScript("OnLeave", function() hover:Hide() end)
    return b
end

local function EndPeek()
    if not peeking then return end
    peeking = false
    Apply()
end

local function BuildBar(map)
    local UI = ns.UI
    local sc = map.ScrollContainer or map
    bar = NewFrame("Frame", map)
    bar:SetSize(PILL_W, CHIP_H)
    bar:SetPoint("TOPLEFT", sc, "TOPLEFT", 8, -8)
    bar:SetFrameLevel(UI_LEVEL)
    pill = Chip(bar, "Scarlet Map", PILL_W)
    pill:SetPoint("TOPLEFT")
    pill:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    dot = UI.Dot(pill, UI.T.accent, 1, "OVERLAY")
    dot:SetSize(8, 8)
    dot:SetPoint("LEFT", 10, 0)
    pill.label:ClearAllPoints()
    pill.label:SetPoint("LEFT", 26, 0)
    pill:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            Set("survey", On("survey") ~= true)
        else
            TogglePop()
        end
    end)
    peekBtn = Chip(bar, "Peek", PEEK_W)
    peekBtn:SetPoint("LEFT", pill, "RIGHT", 6, 0)
    peekBtn:HookScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if not tip then return end
        tip:SetOwner(self, "ANCHOR_BOTTOM")
        tip:SetText("Hold to peek at Blizzard's map")
        tip:Show()
    end)
    peekBtn:HookScript("OnLeave", function()
        if _G.GameTooltip then _G.GameTooltip:Hide() end
    end)
    peekBtn:SetScript("OnMouseDown", function()
        peeking = true
        Apply()
    end)
    peekBtn:SetScript("OnMouseUp", EndPeek)
    peekBtn:SetScript("OnHide", EndPeek)
end

local function UpdateBar(map, shown)
    local visible = shown and not Stitched()
    if not bar then
        if not visible then return end
        BuildBar(map)
    end
    bar:SetShown(visible)
    dot:SetShown(On("survey") == true)
    peekBtn:SetShown(visible and On("survey") == true)
    if pop and (not visible) then pop:Hide() end
    RefreshPop()
end

local function Arm()
    if armed then return end
    local api = OM()
    if not api or type(api.RegisterCallback) ~= "function" then return end
    armed = true
    pcall(api.RegisterCallback, M, "OpenMap_StitchedChanged", "OnStitched")
    pcall(api.RegisterCallback, M, "OpenMap_ViewChanged", "OnView")
end

local MENU = {
    { "survey", "Scarlet dark map", "brightness", BRIGHT_NAMES, "Change brightness" },
    { "topo", "Topology contours", "topoAlpha", TOPO_NAMES, "Change contour strength" },
    { "buildings", "Buildings and props" },
    { "focus", "Dim neighbouring zones" },
    { "grid", "Coordinate grid" },
    { "labels", "Place names" },
}

local function RegisterMenu()
    if menuRegistered or not M.Available() then return end
    local api = OM()
    if not api or type(api.RegisterMenuToggle) ~= "function" then return end
    for _, row in ipairs(MENU) do
        local id, stepKey, stepNames = row[1], row[3], row[4]
        local spec = {
            id = id, label = row[2], tab = "show", section = "Scarlet", icon = MENU_ICON,
            get = function() return On(id) == true end,
            set = function(v) Set(id, v and true or false) end,
        }
        if api.version >= 5 then
            if stepKey then
                spec.onRightClick = function() Step(stepKey, stepNames) end
                spec.rightClickTip = row[5]
            end
            if id ~= "survey" then
                spec.grey = function() return On("survey") ~= true end
            end
        end
        if not pcall(api.RegisterMenuToggle, "Scarlet", spec) then return end
    end
    menuRegistered = true
end

Apply = function()
    local map = _G.WorldMapFrame
    if not (hooked and map) then return end
    Arm()
    local shown = map:IsShown()
    UpdateBar(map, shown)
    if not (shown and Active()) then
        Retire()
        return
    end
    local ok, err = pcall(Draw, map)
    if not ok then
        M.error = err
        Retire()
        if ns.Print then ns.Print("the survey map stopped: " .. tostring(err)) end
    end
end
M.Apply = Apply


function M:OnStitched()
    wipe(aff)
    affHost = nil
    Apply()
end

function M:OnView()
    if Active() and Stitched() then Apply() end
end

local function OnShow() Apply() end

local function OnHide()
    peeking = false
    Retire()
    if pop then pop:Hide() end
end

local function OnMapChanged()
    if hooked then Apply() end
end

local function Hook()
    local map = _G.WorldMapFrame
    if hooked or not map or not M.Available() then return end
    hooked = true
    map:HookScript("OnShow", OnShow)
    map:HookScript("OnHide", OnHide)
    if type(map.OnMapChanged) == "function" then hooksecurefunc(map, "OnMapChanged", OnMapChanged) end
    Arm()
    if map:IsShown() then Apply() end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", ns.Perf.Events("SurveyMap", function(self, event, name)
    if event == "ADDON_LOADED" then
        if name == "Blizzard_WorldMap" then Hook() end
        if name == "OpenMap" then
            RegisterMenu()
            if hooked then Arm() end
        end
        return
    end
    if not M.Available() then
        self:UnregisterAllEvents()
        return
    end
    RegisterMenu()
    Hook()
    if hooked and armed and menuRegistered then self:UnregisterAllEvents() end
end))
