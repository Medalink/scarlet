local _, ns = ...

local type, pcall = type, pcall
local floor, format = math.floor, string.format
local Plain = ns.Plain

local Danger = {}
ns.Danger = Danger

local W, H, HOLD = 236, 40, 7
local TICK = 3
local GRID, SPAN = 20, 500
local SITE_CELL, LOCAL_CELL = 10, 2
local SITE_NPC, LOCAL_NPC = 25, 2

local chip
local ticker
local hotMaps = {}
local shownCells, shownNpcs = {}, {}
local dingLevel

local function Num(v)
    if Plain(v) and type(v) == "number" and v == v then return v end
end

local function Str(v)
    if Plain(v) and type(v) == "string" and v ~= "" then return v end
end

local function Threshold(fromSite, site, own)
    return fromSite and site or own
end

local function Bracket()
    return ns.WorldBracket(dingLevel or (_G.UnitLevel and _G.UnitLevel("player")))
end

local function Indoors()
    local ok, inside = pcall(_G.IsInInstance)
    return ok and Plain(inside) and inside and true or false
end

local function Blocked()
    return Indoors() or ns.Alerts.Quiet()
end

local function Enabled()
    return ns.opt and ns.opt.danger ~= false
end

local function HotCells(map)
    local cached = hotMaps[map]
    if cached ~= nil then return cached or nil end
    local bracket, _, fromSite = Bracket()
    local zones = bracket and type(bracket.zones) == "table" and bracket.zones
    local zone = zones and zones[map]
    local cells = type(zone) == "table" and zone.cells
    local hot = false
    if type(cells) == "table" then
        local min = Threshold(fromSite, SITE_CELL, LOCAL_CELL)
        for i = 1, #cells - 1, 2 do
            local cell, n = Num(cells[i]), Num(cells[i + 1])
            if cell and n and n >= min then
                hot = hot or {}
                hot[cell] = n
            end
        end
    end
    hotMaps[map] = hot
    return hot or nil
end

local function Build()
    local ui = ns.UI
    local T = ui.T
    local f = CreateFrame("Frame", "ScarletDangerChip", UIParent)
    f:SetFrameStrata("HIGH")
    ui.Fill(f, T.bg, 0.94):SetAllPoints()
    ui.Border(f, T.line2)
    local rail = ui.Fill(f, T.accentDeep, 1, "ARTWORK")
    rail:SetPoint("TOPLEFT", 1, -1)
    rail:SetPoint("BOTTOMLEFT", 1, 1)
    rail:SetWidth(3)
    f.head = ui.Text(f, 12, T.fg, "LEFT", "strong")
    f.head:SetPoint("TOPLEFT", 12, -6)
    f.head:SetPoint("RIGHT", -8, 0)
    f.line = ui.Text(f, 12, T.muted)
    f.line:SetPoint("TOPLEFT", 12, -21)
    f.line:SetPoint("RIGHT", -8, 0)
    ns.Alerts.Fade(f, HOLD - 1)
    ns.Alerts.Closable(f)
    f:Hide()
    return f
end

local function Show(head, line)
    chip = chip or Build()
    chip.head:SetText(head)
    chip.line:SetText(line or "")
    ns.Alerts.Beside(chip, W, H)
    ns.Alerts.Raise(chip)
end

--- Puts head and line on the chip. The deadly-places option does not gate it; the caller waits for a quiet moment.
function Danger.Notice(head, line)
    Show(head, line)
end

local function ZoneName(map)
    local info = _G.C_Map and _G.C_Map.GetMapInfo and _G.C_Map.GetMapInfo(map)
    return type(info) == "table" and Str(info.name) or nil
end

local function StopTicker()
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
end

local function CheckCell()
    if not Enabled() then return StopTicker() end
    local map, x, y = ns.MapPoint()
    if not map then return end
    local hot = HotCells(map)
    if not hot then return end
    local col, row = floor(x / SPAN), floor(y / SPAN)
    if col < 0 then col = 0 elseif col >= GRID then col = GRID - 1 end
    if row < 0 then row = 0 elseif row >= GRID then row = GRID - 1 end
    local cell = row * GRID + col
    local n = hot[cell]
    local key = map .. ":" .. cell
    if not n or shownCells[key] or Blocked() then return end
    local _, world, fromSite = Bracket()
    if not world then return end
    shownCells[key] = true
    local head
    if fromSite then
        head = format("%s %s here this week", ns.UI.Num(n), n == 1 and "death" or "deaths")
    else
        head = n == 1 and "You died here once" or format("You died here %d times", n)
    end
    Show(head, ZoneName(map))
end

local function Refresh()
    local map = Enabled() and not Indoors() and ns.MapPoint()
    if map and HotCells(map) then
        if not ticker then ticker = C_Timer.NewTicker(TICK, CheckCell) end
        CheckCell()
    else
        StopTicker()
    end
end

local function CheckTarget()
    if not Enabled() then return end
    local ok, exists = pcall(_G.UnitExists, "target")
    if not (ok and Plain(exists) and exists) then return end
    local okGuid, guid = pcall(_G.UnitGUID, "target")
    local npc = okGuid and ns.NpcID(guid)
    if type(npc) ~= "number" or shownNpcs[npc] then return end
    local text, n = ns.Tooltips.Deaths(npc)
    if not text then return end
    local _, world, fromSite = Bracket()
    if not world or n < Threshold(fromSite, SITE_NPC, LOCAL_NPC) or Blocked() then return end
    shownNpcs[npc] = true
    local name = Str(_G.UnitName("target"))
    Show(name or "Dangerous creature", text)
end

local H_ = {}

function H_.PLAYER_ENTERING_WORLD()
    dingLevel = nil
    hotMaps = {}
    Refresh()
end

function H_.ZONE_CHANGED_NEW_AREA() Refresh() end
function H_.ZONE_CHANGED() Refresh() end
function H_.ZONE_CHANGED_INDOORS() Refresh() end

function H_.PLAYER_LEVEL_UP(level)
    dingLevel = Num(level)
    hotMaps = {}
    Refresh()
end

function H_.PLAYER_TARGET_CHANGED() CheckTarget() end

ns.Listen(CreateFrame("Frame"), H_, "Danger")
