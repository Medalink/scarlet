-- UI.lua: the Scarlet window. Built on first open, refreshed only while shown.
local _, ns = ...
local C_Timer = ns.Timer

local floor, format, max = math.floor, string.format, math.max

-- The palette of the Scarlet site: a dark survey sheet. Hairlines are white at low alpha
-- (the fourth value); scarlet marks the current page, recorded data and the main action.
local T = {
    win = { 0x10 / 255, 0x10 / 255, 0x12 / 255 },
    bg = { 0x14 / 255, 0x14 / 255, 0x16 / 255 },
    panel = { 0x1b / 255, 0x1b / 255, 0x1f / 255 },
    card = { 0x23 / 255, 0x23 / 255, 0x28 / 255 },
    hover = { 0x17 / 255, 0x17 / 255, 0x1a / 255 },
    up = { 0x43 / 255, 0xb5 / 255, 0x81 / 255 },
    dn = { 0xf0 / 255, 0xa2 / 255, 0x3b / 255 },
    line = { 1, 1, 1, 0.07 },
    line2 = { 1, 1, 1, 0.13 },
    fg = { 0xf0 / 255, 0xf1 / 255, 0xf3 / 255 },
    text = { 0xcd / 255, 0xce / 255, 0xd4 / 255 },
    muted = { 0x8a / 255, 0x8a / 255, 0x93 / 255 },
    grey = { 1, 1, 1, 0.1 },
    accent = { 0xff / 255, 0x2d / 255, 0x55 / 255 },
    accentSoft = { 0xff / 255, 0x6b / 255, 0x8e / 255 },
    accentDeep = { 0xc0 / 255, 0x10 / 255, 0x2e / 255 },
    ink = { 0x14 / 255, 0x14 / 255, 0x16 / 255 },
    dim = { 0x6e / 255, 0x6e / 255, 0x7a / 255 },
    rest = { 0x54 / 255, 0x54 / 255, 0x5d / 255 },
    copper = { 0xc5 / 255, 0x8a / 255, 0x63 / 255 },
    silver = { 0xc3 / 255, 0xc7 / 255, 0xcf / 255 },
    gold = { 0xd9 / 255, 0xb2 / 255, 0x5f / 255 },
    s2 = { 0x2f / 255, 0x9e / 255, 0xc4 / 255 },
    s3 = { 0x98 / 255, 0x72 / 255, 0x1c / 255 },
    s4 = { 0x9a / 255, 0x7d / 255, 0xf2 / 255 },
}

local WHITE = "Interface\\Buttons\\WHITE8X8"
local W, H = 880, 560
local HEADER_H, SIDEBAR_W, NAV_H, PAD = 44, 176, 30, 24
local TITLE_H = 46 -- page title and the gap under it; the Character page has none
local STRIDE_YARDS = 2.5      -- running stride
local WALK_STRIDE_YARDS = 1.4 -- walking stride
local REFRESH_SECONDS = 0.5

local window, pages, navButtons, current, refreshTicker
local settingsTab, settingsSubs = "general", {}

-- Fonts ------------------------------------------------------------------------
-- The choices are Sofia Sans (bundled in Media, the default), the game's own fonts and
-- every font other addons registered with LibSharedMedia (EllesmereUI and SharedMedia
-- bring Expressway and more). opt.font holds a name; nil means Sofia Sans.

local MEDIA = "Interface\\AddOns\\Scarlet\\Media\\"
local FACES = {
    display = MEDIA .. "SofiaSansExtraCondensed-ExtraBold.ttf",
    body = MEDIA .. "SofiaSans-Regular.ttf",
    strong = MEDIA .. "SofiaSans-SemiBold.ttf",
    mono = MEDIA .. "MartianMono.ttf",
}
local BUILTIN_FONTS = {
    { "Sofia Sans", FACES.body },
    { "Arial Narrow", "Fonts\\ARIALN.TTF" },
    { "Friz Quadrata", "Fonts\\FRIZQT__.TTF" },
    { "Morpheus", "Fonts\\MORPHEUS.TTF" },
    { "Skurri", "Fonts\\SKURRI.TTF" },
}
local DEFAULT_FONT, FALLBACK_FONT = "Sofia Sans", "Arial Narrow"
local WIDE_DISPLAY_SCALE = 0.86
local fontList, fontPaths = {}, {}
local broken = {} -- file -> true for a font this client draws nothing with (see CheckFonts)
local followers = {} -- font string -> { size, role }, for every string that follows the chosen font

local function SharedMedia()
    local stub = _G.LibStub
    return stub and stub("LibSharedMedia-3.0", true)
end

local function FileKey(path)
    return (path:lower():gsub("/", "\\"))
end

local function ListFonts()
    wipe(fontList)
    wipe(fontPaths)
    local seen = {}
    local function Add(name, path)
        if type(name) ~= "string" or type(path) ~= "string" or fontPaths[name] then return end
        local file = FileKey(path)
        if seen[file] or broken[file] then return end
        seen[file] = true
        fontPaths[name] = path
        fontList[#fontList + 1] = name
    end
    for _, f in ipairs(BUILTIN_FONTS) do Add(f[1], f[2]) end
    local lsm = SharedMedia()
    if lsm then
        for name, path in pairs(lsm:HashTable("font")) do Add(name, path) end
    end
    table.sort(fontList, function(a, b) return a:lower() < b:lower() end)
    return fontList
end

-- The chosen name and its file. A chosen font that is not registered (its
-- addon is off) falls back without forgetting the choice.
local function ChosenFont()
    if not next(fontPaths) then ListFonts() end
    local name = ns.opt and ns.opt.font
    if not (name and fontPaths[name]) then
        name = fontPaths[DEFAULT_FONT] and DEFAULT_FONT or FALLBACK_FONT
    end
    return name, fontPaths[name]
end

-- SetFont fails on a file the client cannot load; the string then takes the
-- game's normal font so SetText never runs on a string without one.
local function SetFontSafe(fs, path, size)
    if not (path and fs:SetFont(path, size, "")) then
        fs:SetFont((GameFontNormal:GetFont()), size, "")
    end
end

-- The file a role draws with: Sofia Sans picks its own face per role.
local function FacePath(role)
    if role == "mono" and not broken[FileKey(FACES.mono)] then return FACES.mono end
    local name, path = ChosenFont()
    if name == DEFAULT_FONT then return FACES[role] or path end
    return path
end

-- Display sizes are set for the extra condensed face; a wider font gets them smaller so
-- a big number does not clip.
local function FaceSize(role, size)
    if role == "display" and ChosenFont() ~= DEFAULT_FONT then return max(size >= 18 and 16 or 12, floor(size * WIDE_DISPLAY_SCALE + 0.5)) end
    return size
end

local function ApplyFont()
    for fs, def in pairs(followers) do SetFontSafe(fs, FacePath(def[2]), FaceSize(def[2], def[1])) end
    if ns.Gather and ns.Gather.OnFontChanged then ns.Gather.OnFontChanged() end
    if ns.XPBar and ns.XPBar.OnFontChanged then ns.XPBar.OnFontChanged() end
end

local function Relist()
    ListFonts()
    ApplyFont()
    if window and window:IsShown() and current == "settings" and settingsTab == "fonts" then
        settingsSubs.fonts:Refresh()
    end
end

-- An addon can register a font whose file this client does not have (LibSharedMedia lists
-- the retail CJK fonts). SetFont still takes it and the text draws nothing, so a font that
-- measures no width twice, a second apart, leaves the list; a chosen one falls back.
local probe, checking
local function Draws(path)
    if not probe then
        probe = UIParent:CreateFontString(nil, "BACKGROUND")
        probe:SetAlpha(0)
    end
    if not probe:SetFont(path, 16, "") then return false end
    probe:SetText("Scarlet 0123")
    return probe:GetStringWidth() > 0
end

local function CheckFonts()
    if checking then return end
    local suspect = {}
    for _, name in ipairs(fontList) do
        local path = fontPaths[name]
        if not Draws(path) then suspect[#suspect + 1] = path end
    end
    if #suspect == 0 then return end
    checking = true
    C_Timer.After(1, function()
        checking = nil
        local dropped
        for _, path in ipairs(suspect) do
            if not Draws(path) then
                broken[FileKey(path)] = true
                dropped = true
            end
        end
        if dropped then Relist() end
    end)
end

-- Fonts registered after login (an addon loaded on demand) join the list.
local fontRelist
local function WatchFonts()
    ListFonts()
    CheckFonts()
    local lsm = SharedMedia()
    if not lsm or ns.fontWatch then return end
    ns.fontWatch = true
    lsm.RegisterCallback(ns, "LibSharedMedia_Registered", function(_, mediatype)
        if mediatype ~= "font" or fontRelist then return end
        fontRelist = true
        C_Timer.After(0.5, function()
            fontRelist = nil
            Relist()
            CheckFonts()
        end)
    end)
end

-- Primitives -------------------------------------------------------------------

local function Fill(parent, color, alpha, layer, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(WHITE)
    t:SetVertexColor(color[1], color[2], color[3], alpha or color[4] or 1)
    return t
end

local CRESTS = MEDIA .. "Crests.tga"

local DOT_UV = {}
do
    local kit = ns.CrestKit
    local piece = kit.scopes.account.shield
    local cell, box = kit.cell[piece] - 1, kit.pieces[piece].box
    local columns, rows, units = kit.atlas.columns, kit.atlas.rows, kit.box
    local col, row = cell % columns, floor(cell / columns)
    DOT_UV[1], DOT_UV[2] = (col + box[1] / units) / columns, (col + box[3] / units) / columns
    DOT_UV[3], DOT_UV[4] = (row + box[2] / units) / rows, (row + box[4] / units) / rows
end

local function Dot(parent, color, alpha, layer, sub)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(CRESTS)
    t:SetTexCoord(DOT_UV[1], DOT_UV[2], DOT_UV[3], DOT_UV[4])
    t:SetVertexColor(color[1], color[2], color[3], alpha or color[4] or 1)
    return t
end

local MARK = MEDIA .. "Mark.tga"

local function MarkTexture(parent, size, color, layer, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
    t:SetTexture(MARK)
    t:SetSize(size, size)
    t:SetVertexColor(color[1], color[2], color[3], 1)
    return t
end

-- A one-pixel line along one edge of f ("TOP", "BOTTOM", "LEFT" or "RIGHT").
local function Hair(f, edge, color, layer)
    local t = Fill(f, color or T.line, nil, layer or "ARTWORK")
    if edge == "TOP" or edge == "BOTTOM" then
        t:SetPoint(edge .. "LEFT")
        t:SetPoint(edge .. "RIGHT")
        t:SetHeight(1)
    else
        t:SetPoint("TOP" .. edge)
        t:SetPoint("BOTTOM" .. edge)
        t:SetWidth(1)
    end
    return t
end

local function Border(f, color, alpha)
    local edges = {}
    local function Edge(a1, a2, w, h)
        local t = Fill(f, color, alpha, "BORDER")
        t:SetPoint(a1)
        t:SetPoint(a2)
        if w then t:SetWidth(w) else t:SetHeight(h) end
        edges[#edges + 1] = t
    end
    Edge("TOPLEFT", "TOPRIGHT", nil, 1)
    Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
    Edge("TOPLEFT", "BOTTOMLEFT", 1)
    Edge("TOPRIGHT", "BOTTOMRIGHT", 1)
    return edges
end

local function Text(parent, size, color, justify, role)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    role = role or "body"
    SetFontSafe(fs, FacePath(role), FaceSize(role, size))
    followers[fs] = { size, role }
    fs:SetTextColor(color[1], color[2], color[3])
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

-- Formatting -------------------------------------------------------------------

local function Num(n)
    n = floor(n + 0.5)
    local s = tostring(n)
    local left, digits = s:match("^(-?)(%d+)$")
    if not digits then return s end
    return left .. digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
end

local function Money(copper)
    copper = floor(copper)
    local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
    if g > 0 then return format("%s|cffd9b25fg|r %d|cffc3c7cfs|r", Num(g), s) end
    if s > 0 then return format("%d|cffc3c7cfs|r %d|cffc58a63c|r", s, c) end
    return format("%d|cffc58a63c|r", c)
end

local function Duration(secs)
    secs = floor(secs)
    local h, m = floor(secs / 3600), floor(secs / 60) % 60
    if h > 0 then return format("%dh %dm", h, m) end
    if m > 0 then return format("%dm %ds", m, secs % 60) end
    return format("%ds", secs)
end

local function Distance(yards)
    if yards < 880 then return Num(yards) .. " yd" end
    return format("%.1f mi", yards / 1760)
end

-- What Overview.lua draws with.
ns.UI = { T = T, Fill = Fill, Dot = Dot, Border = Border, Hair = Hair, Text = Text, Num = Num, Money = Money,
    Duration = Duration, Distance = Distance, SetFont = SetFontSafe, Face = FacePath }

--- The font names to choose from, sorted, and the file of each name.
function ns.UI.FontList()
    if not next(fontPaths) then ListFonts() end
    return fontList, fontPaths
end

--- The file and the size factor that a role draws with in the font called name. A nil name, or one that is not
--- registered, follows the chosen font. Sofia Sans keeps its own face for each role.
function ns.UI.FaceOf(name, role)
    if not next(fontPaths) then ListFonts() end
    if not (name and fontPaths[name]) then return FacePath(role), FaceSize(role, 100) / 100 end
    if role == "mono" and not broken[FileKey(FACES.mono)] then return FACES.mono, 1 end
    if name == DEFAULT_FONT then return FACES[role] or fontPaths[name], 1 end
    return fontPaths[name], role == "display" and WIDE_DISPLAY_SCALE or 1
end

local CARDS = {
    { "Kills", function(s) return Num(s.kills) end },
    { "Killing blows", function(s) return Num(s.blows) end },
    { "Casts", function(s) return Num(s.casts) end },
    { "Steps", function(s) return Num(s.foot / STRIDE_YARDS + s.walk / WALK_STRIDE_YARDS) end },
    { "Distance", function(s) return Distance(s.foot + s.walk + s.mount + s.swim + s.fly) end },
    { "Jumps", function(s) return Num(s.jumps) end },
    { "Deaths", function(s) return Num(s.deaths) end },
    { "Time in combat", function(s) return Duration(s.combat) end },
    { "Dungeons", function(s) return Num(s.dungeons) end },
    { "Bosses", function(s) return Num(s.bosses) end },
    { "Quests", function(s) return Num(s.quests) end },
    { "Items looted", function(s) return Num(s.loot) end },
    { "Experience", function(s) return Num(s.xp) end },
    { "Gold earned", function(s) return Money(s.earned) end },
    { "Gold spent", function(s) return Money(s.spent) end },
    { "Time recorded", function(s) return Duration(s.tracked) end },
    { "Camps", function(s) return Num(s.camps) end },
    { "Time at camp", function(s) return Duration(s.camptime) end },
    { "Buffs gained", function(s) return Num(s.buffs) end },
    { "Items sold", function(s) return Num(s.sold) end },
}

local TIME_CARDS = {
    { "Running", function(s) return Duration(s.footTime) end },
    { "Walking", function(s) return Duration(s.walkTime) end },
    { "Mounted", function(s) return Duration(s.mountTime) end },
    { "Standing still", function(s) return Duration(s.stillTime) end },
    { "Swimming", function(s) return Duration(s.swimTime) end },
    { "Flying", function(s) return Duration(s.flyTime) end },
    { "Flight paths", function(s) return Duration(s.taxiTime) end },
    { "At camp", function(s) return Duration(s.camptime) end },
    { "In combat", function(s) return Duration(s.combat) end },
    { "Out of combat", function(s) return Duration(max(0, s.tracked - s.combat)) end },
    { "Rested", function(s) return Duration(s.restedTime) end },
    { "Not rested", function(s) return Duration(s.unrestedTime) end },
    { "AFK", function(s) return Duration(s.afkTime) end },
    { "Casting", function(s) return Duration(s.castTime) end },
    { "Solo", function(s) return Duration(s.soloTime) end },
    { "In a group", function(s) return Duration(s.groupTime) end },
}

local MORE_CARDS = {
    { "Damage done", function(s) return Num(s.damage) end },
    { "Healing done", function(s) return Num(s.healing) end },
    { "Damage taken", function(s) return Num(s.damageTaken) end },
    { "Interrupts", function(s) return Num(s.interrupts) end },
    { "Duels won", function(s) return Num(s.duelsWon) end },
    { "Duels lost", function(s) return Num(s.duelsLost) end },
    { "Honorable kills", function(s) return Num(s.honorKills) end },
    { "Flagged for PvP", function(s) return Duration(s.pvpTime) end },
    { "Places discovered", function(s) return Num(s.discoveries) end },
    { "Rested bonus XP", function(s) return Num(s.restedXP) end },
    { "Spells learned", function(s) return Num(s.spellsLearned + s.recipes) end },
    { "Quests abandoned", function(s) return Num(s.abandoned) end },
    { "NPCs talked to", function(s) return Num(s.npcTalks) end },
    { "Repairs", function(s) return Money(s.repairs) end },
    { "Time underwater", function(s) return Duration(s.breathTime) end },
    { "Screenshots", function(s) return Num(s.screenshots) end },
}

local PEOPLE_CARDS = {
    { "Players grouped with", function(s) return Num(s.mateCount or 0) end },
    { "In a group", function(s) return Duration(s.groupTime) end },
    { "Solo", function(s) return Duration(s.soloTime) end },
    { "Emotes", function(s) return Num(s.emotes) end },
    { "Said \"lol\"", function(s) return Num(s.saidLol) end },
    { "Said \"rip\"", function(s) return Num(s.saidRip) end },
}

local WORDS = {
    S = "session", ES = "end", Z = "zone", SZ = "subzone", P = "path", W = "moved", T = "flight", C = "cast", K = "kill",
    N = "name", D = "died", R = "released", U = "revived", F = "combat", E = "encounter", B = "boss",
    L = "level", X = "xp", M = "money", O = "loot", Q = "quest", G = "gear", SK = "skill", RP = "rep",
    AC = "achieve", LG = "combatlog", A = "aura", CP = "camp", RS = "resting", I = "item",
    SN = "spell", IN = "itemname", CH = "channel", CI = "interrupted", AFK = "afk", RX = "rested",
    GP = "group", GM = "member", WD = "said", EM = "emote", DM = "meter", DS = "meterspell", DP = "meterparty",
    DL = "deathspot", RZ = "rezoffer", SH = "spirithealer", DU = "duelask", DW = "duel", EX = "discover",
    XR = "restedxp", MT = "timer", DB = "durability", RE = "repair", NI = "npc", QN = "questname",
    LS = "learned", LR = "recipe", TL = "talents", HB = "hearth", HK = "hk", HN = "honor", PV = "pvp",
    PT = "pet", SS = "screenshot", PN = "pin", TP = "played", RL = "roll", ST = "stats", GR = "rules", RU = "rulesignals",
    DR = "deathhit", CU = "currency", CN = "currencyname", CR = "crafted", CC = "cc", NC = "collected",
}

-- Stats views ------------------------------------------------------------------

local liveStats, openTimers = {}, {}
-- history: add the digest's totals for what the addon did not record itself (before it was installed);
-- liveStats.history is then that table, nil otherwise.
local function Snapshot(src, addSession, history)
    for _, k in ipairs(ns.STAT_KEYS) do liveStats[k] = src[k] or 0 end
    liveStats.history = history and ns.History(ns.charKey) or nil
    if liveStats.history then
        for k, v in pairs(liveStats.history) do liveStats[k] = liveStats[k] + v end
    end
    if ns.sessionG and addSession then liveStats.tracked = liveStats.tracked + GetTime() - ns.sessionG end
    if addSession and ns.OpenTimers then
        for k, secs in pairs(ns.OpenTimers(openTimers)) do liveStats[k] = (liveStats[k] or 0) + secs end
    end
    local n = 0
    if ns.char and ns.char.mates then
        for name in pairs(ns.char.mates) do
            if not ns.IsOwnChar(name) then n = n + 1 end
        end
    end
    liveStats.mateCount = n
    return liveStats
end

-- The Stats cards the digest's history fills; the rest count from the install.
local FULL_HISTORY = { Kills = true, Deaths = true, Dungeons = true, Bosses = true, Quests = true,
    ["Items looted"] = true, Experience = true, ["Gold earned"] = true, ["Gold spent"] = true,
    ["Time recorded"] = true }

ns.UI.Snapshot = Snapshot
ns.UI.FullHistory = FULL_HISTORY
ns.UI.Cards = { CARDS, TIME_CARDS, MORE_CARDS, PEOPLE_CARDS }

-- Log lines as the companion reads them: the event word in scarlet, the fields after it.
local function LivePage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local well = CreateFrame("Frame", nil, page)
    well:SetAllPoints()
    Fill(well, T.win, 1, "BACKGROUND"):SetAllPoints()
    Border(well, T.line2)
    local rows, lines = {}, {}
    local ROW_H, WELL_PAD = 20, 12
    local count = floor((H - HEADER_H - PAD * 2 - TITLE_H - WELL_PAD * 2) / ROW_H)
    for i = 1, count do
        local word = Text(well, 11, T.accent, "LEFT", "mono")
        word:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD - (i - 1) * ROW_H)
        word:SetWidth(96)
        local rest = Text(well, 11, T.text, "LEFT", "mono")
        rest:SetPoint("LEFT", word, "RIGHT", 8, 0)
        rest:SetPoint("RIGHT", well, "RIGHT", -WELL_PAD, 0)
        rows[i] = { word = word, rest = rest }
    end
    local empty = Text(well, 14, T.muted)
    empty:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
    empty:SetText("Nothing recorded yet this session.")
    function page:Refresh()
        ns.LiveLines(lines)
        empty:SetShown(#lines == 0)
        for i = 1, count do
            local line = lines[i]
            local row = rows[i]
            if line then
                local code, rest = line:match("^%d+\t([^\t]+)\t?(.*)$")
                row.word:SetText(WORDS[code] or code or "")
                row.rest:SetText((rest or ""):gsub("\t", "   "), nil)
            else
                row.word:SetText("")
                row.rest:SetText("")
            end
        end
    end
    return page
end

ns.UI.LivePage = LivePage

local function Toggle(parent, y, label, get, set)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(44)
    row:SetPoint("TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", 0, y)
    local hover = Fill(row, T.fg, 0.03)
    hover:SetAllPoints()
    hover:Hide()
    Hair(row, "BOTTOM")
    local text = Text(row, 14, T.fg)
    text:SetPoint("LEFT", 0, 0)
    text:SetText(label)
    local track = CreateFrame("Frame", nil, row)
    track:SetSize(32, 16)
    track:SetPoint("RIGHT", -2, 0)
    local trackFill = ns.UI.Pill(track, 32, 16, T.grey, nil, "BACKGROUND")
    trackFill:SetPoint("CENTER")
    local knob = Dot(track, T.muted, 1, "ARTWORK")
    knob:SetSize(10, 10)
    function row:Refresh()
        local on = get()
        local c, k = on and T.accent or T.grey, on and T.ink or T.muted
        trackFill:SetVertexColor(c[1], c[2], c[3], on and 1 or c[4])
        knob:SetVertexColor(k[1], k[2], k[3], 1)
        knob:ClearAllPoints()
        knob:SetPoint(on and "RIGHT" or "LEFT", on and -3 or 3, 0)
    end
    row:SetScript("OnClick", function(self)
        set(not get())
        self:Refresh()
        ns.RefreshStatus()
    end)
    row:SetScript("OnEnter", function() hover:Show() end)
    row:SetScript("OnLeave", function() hover:Hide() end)
    return row
end

-- The main action: scarlet with dark text, like the site's button.
local function Button(parent, label, width, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 30)
    Fill(b, T.accent):SetAllPoints()
    local sheen = Fill(b, T.accentSoft, 1, "BORDER")
    sheen:SetAllPoints()
    sheen:Hide()
    local text = Text(b, 14, T.ink, "CENTER", "strong")
    text:SetPoint("CENTER")
    text:SetText(label)
    b.label = text
    b:SetScript("OnEnter", function() sheen:Show() end)
    b:SetScript("OnLeave", function() sheen:Hide() end)
    b:SetScript("OnClick", onClick)
    return b
end

local function Cycle(parent, y, label, values, get, set)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(44)
    row:SetPoint("TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", 0, y)
    local hover = Fill(row, T.fg, 0.03)
    hover:SetAllPoints()
    hover:Hide()
    Hair(row, "BOTTOM")
    local text = Text(row, 14, T.fg)
    text:SetPoint("LEFT", 0, 0)
    text:SetText(label)
    local value = Text(row, 13, T.accent, "RIGHT", "strong")
    value:SetPoint("RIGHT", -2, 0)
    function row:Refresh()
        local current = get()
        for _, v in ipairs(values) do
            if v[1] == current then value:SetText(v[2]) return end
        end
        value:SetText(values[1][2])
    end
    row:SetScript("OnClick", function(self)
        local current, at = get(), 0
        for i, v in ipairs(values) do
            if v[1] == current then at = i end
        end
        set(values[at % #values + 1][1])
        self:Refresh()
    end)
    row:SetScript("OnEnter", function() hover:Show() end)
    row:SetScript("OnLeave", function() hover:Hide() end)
    return row
end

ns.UI.Toggle = Toggle
ns.UI.Button = Button

local function SettingsPage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local opt = ns.opt
    local left = CreateFrame("Frame", nil, page)
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    left:SetWidth(300)
    local right = CreateFrame("Frame", nil, page)
    right:SetPoint("TOPLEFT", 316, 0)
    right:SetPoint("BOTTOMRIGHT")
    local alerts = {
        { "all", "Toasts and nudges" }, { "toasts", "Toasts only" }, { "off", "Off" },
    }
    local sharing = {
        { "loot", "Loot sources" }, { "squad", "Loot, runs, feats" }, { "guild", "Plus guild feats" }, { "off", "Off" },
    }
    local toggles = {
        Toggle(left, 0, "Record movement path", function() return opt.path end, function(v) opt.path = v end),
        Toggle(left, -44, "Turn on advanced combat logging at login", function() return opt.combatLog end,
            function(v) opt.combatLog = v end),
        Toggle(left, -88, "Show login message", function() return opt.chat end, function(v) opt.chat = v end),
        Toggle(left, -132, "Pause recording", function() return opt.paused end,
            function(v) ns.Dg.Pause(v) opt.paused = v ns.SplitHUD.Apply() end),
        Toggle(left, -176, "Show recording icon", function() return opt.icon ~= false end,
            function(v) opt.icon = v end),
        Toggle(left, -220, "Take screenshots at key moments", function() return opt.shots end,
            function(v) opt.shots = v end),
        Toggle(left, -264, "Draw on the world map", function() return not ns.Map or ns.Map.Drawing() end,
            function(v) if ns.Map then ns.Map.SetDraw(v) end end),
        Cycle(left, -308, "Share with Scarlet users", sharing, function()
            if opt.shareLoot == false then return "off" end
            if opt.shareSquad ~= true then return "loot" end
            return opt.shareGuild == true and "guild" or "squad"
        end, function(v)
            opt.shareLoot = v ~= "off"
            opt.shareSquad = v == "squad" or v == "guild"
            opt.shareGuild = v == "guild"
            if ns.ShareApply then ns.ShareApply() end
        end),
        Toggle(right, 0, "Show the session summary at inns and at logout", function() return opt.summary ~= false end,
            function(v) opt.summary = v; ns.XPData.OptionsChanged() end),
        Cycle(right, -44, "Feat alerts", alerts, function() return opt.featAlerts or "off" end,
            function(v) opt.featAlerts = v end),
        Toggle(right, -88, "Play a sound with a feat toast", function() return opt.featSound ~= false end,
            function(v) opt.featSound = v end),
        Toggle(right, -132, "Animate feats", function() return opt.featAnim ~= false end,
            function(v) opt.featAnim = v end),
        Toggle(right, -176, "Show market and kill lines in tooltips", function() return opt.tooltips ~= false end,
            function(v) opt.tooltips = v; ns.XPData.OptionsChanged() end),
        Toggle(right, -220, "Warn about deadly places and creatures", function() return opt.danger ~= false end,
            function(v) opt.danger = v; ns.XPData.OptionsChanged() end),
        Toggle(right, -264, "Show death places on the world map", function() return not ns.Map or ns.Map.Shown("deaths") end,
            function(v) if ns.Map then ns.Map.SetLayer("deaths", v) end end),
        Toggle(right, -308, "Offer to sort full bags", function() return opt.triage ~= false end,
            function(v) opt.triage = v end),
    }
    if ns.SurveyMap and ns.SurveyMap.Available() then
        toggles[#toggles + 1] = Toggle(right, -352, "Use Scarlet dark world map", ns.SurveyMap.Enabled,
            ns.SurveyMap.SetEnabled)
    end
    local save = Button(left, "Save chunk now", 150, function()
        SlashCmdList.SCARLET("save")
        ns.RefreshStatus()
    end)
    save:SetPoint("TOPLEFT", 0, -356)
    function page:Refresh()
        for i = 1, #toggles do toggles[i]:Refresh() end
    end
    return page
end

local function PanelsPage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local opt = ns.opt
    local left = CreateFrame("Frame", nil, page)
    left:SetPoint("TOPLEFT")
    left:SetPoint("BOTTOMLEFT")
    left:SetWidth(300)
    local right = CreateFrame("Frame", nil, page)
    right:SetPoint("TOPLEFT", 316, 0)
    right:SetPoint("BOTTOMRIGHT")
    local toggles = {
        Toggle(left, 0, "Show the dungeon split timer", function() return opt.splitHud ~= false end,
            function(v) opt.splitHud = v ns.SplitHUD.Apply() end),
        Toggle(left, -44, "Show a death autopsy while dead", function() return opt.autopsy ~= false end,
            function(v) opt.autopsy = v ns.Autopsy.Apply() end),
        Toggle(right, 0, "Warn about oils, durability and interrupts", function() return opt.leaks == true end,
            function(v) opt.leaks = v end),
    }
    function page:Refresh()
        for i = 1, #toggles do toggles[i]:Refresh() end
    end
    return page
end

-- One row per integration in Addons.lua: the addon's name, whether it is installed and loaded, the
-- toggle, and the lines it has written in all (kept across sessions in ScarletAddonsDB.totals). An addon that is not installed is greyed out.
local ADDON_ROW_H = 44

local function AddonsPage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local registry = ns.Addons.REGISTRY
    local rows, data = {}, {}
    for i, e in ipairs(registry) do
        local key = e.key
        local row = Toggle(page, -(i - 1) * ADDON_ROW_H, e.label, function() return ns.Addons.IsOn(key) end,
            function(v) ns.Addons.SetOn(key, v) end)
        row.status = Text(row, 13, T.muted, "RIGHT")
        row.status:SetPoint("RIGHT", -230, 0)
        row.status:SetWidth(170)
        row.count = Text(row, 22, T.fg, "RIGHT", "display")
        row.count:SetPoint("RIGHT", -60, 0)
        row.count:SetWidth(90)
        rows[i] = row
    end
    function page:Refresh()
        ns.Addons.Rows(data)
        for i, row in ipairs(rows) do
            local d = data[i]
            row:Refresh()
            row.status:SetText(d.loaded and "Loaded" or d.installed and "Installed, not loaded" or "Not installed")
            row.count:SetText(Num(d.lines))
            row:SetAlpha(d.installed and 1 or 0.4)
            row:SetEnabled(d.installed)
        end
    end
    return page
end

-- Each font's name is drawn in that font; the chosen one is marked like the nav.
local FONT_ROW_H, FONT_SIZE = 34, 16

local function FontsPage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local scroll = CreateFrame("ScrollFrame", nil, page)
    scroll:SetAllPoints()
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(1, 1)
    scroll:SetScrollChild(child)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local top = max(0, child:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(math.min(top, max(0, self:GetVerticalScroll() - delta * FONT_ROW_H * 3)))
    end)
    scroll:SetScript("OnSizeChanged", function(_, w) child:SetWidth(w) end)

    local rows = {}
    local function Row(i)
        local row = CreateFrame("Button", nil, child)
        row:SetHeight(FONT_ROW_H)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * FONT_ROW_H)
        row:SetPoint("TOPRIGHT", 0, -(i - 1) * FONT_ROW_H)
        local hover = Fill(row, T.fg, 0.03)
        hover:SetAllPoints()
        hover:Hide()
        row.fill = Fill(row, T.accent, 0.1)
        row.fill:SetAllPoints()
        row.marker = Fill(row, T.accent, 1, "ARTWORK")
        row.marker:SetPoint("TOPLEFT")
        row.marker:SetPoint("BOTTOMLEFT")
        row.marker:SetWidth(2)
        Hair(row, "BOTTOM")
        row.label = row:CreateFontString(nil, "OVERLAY")
        row.label:SetPoint("LEFT", 14, 0)
        row.label:SetPoint("RIGHT", -12, 0)
        row.label:SetJustifyH("LEFT")
        row.label:SetWordWrap(false)
        row.label:SetTextColor(T.fg[1], T.fg[2], T.fg[3])
        row:SetScript("OnClick", function(self)
            ns.opt.font = self.font
            ApplyFont()
            page:Mark()
        end)
        row:SetScript("OnEnter", function() hover:Show() end)
        row:SetScript("OnLeave", function() hover:Hide() end)
        return row
    end

    -- Highlight only; a click must not re-set every row's font.
    function page:Mark()
        local chosen = ChosenFont()
        for i = 1, #fontList do
            local row = rows[i]
            if row then
                row.fill:SetShown(row.font == chosen)
                row.marker:SetShown(row.font == chosen)
            end
        end
    end

    function page:Refresh()
        child:SetWidth(scroll:GetWidth())
        local list = ListFonts()
        for i, name in ipairs(list) do
            local row = rows[i] or Row(i)
            rows[i] = row
            if row.font ~= name then
                row.font = name
                SetFontSafe(row.label, fontPaths[name], FONT_SIZE)
                row.label:SetText(name)
            end
            row:Show()
        end
        for i = #list + 1, #rows do rows[i]:Hide() end
        child:SetHeight(max(1, #list * FONT_ROW_H))
        self:Mark()
    end
    return page
end

-- Window -------------------------------------------------------------------------

local SETTINGS_TABS = {
    { key = "general", label = "General" },
    { key = "panels", label = "Panels" },
    { key = "website", label = "Website" },
    { key = "loothud", label = "Loot HUD" },
    { key = "xpbar", label = "XP bar" },
    { key = "addons", label = "Addons" },
    { key = "fonts", label = "Fonts" },
}

local TAB_BUILDERS = {
    general = SettingsPage,
    panels = PanelsPage,
    website = function(body) return ns.WebsitePage(body, ns.UI) end,
    loothud = function(body) return ns.Gather.Page(body, ns.UI) end,
    xpbar = function(body) return ns.XPBarPage(body, ns.UI) end,
    addons = AddonsPage,
    fonts = FontsPage,
}

local LIVE_TABS = { website = true, addons = true }

local function SettingsTabs(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()
    local body = CreateFrame("Frame", nil, page)
    body:SetPoint("TOPLEFT", 0, -40)
    body:SetPoint("BOTTOMRIGHT")
    local tabs = ns.UI.Tabs(page, SETTINGS_TABS, function(key) page:Open(key) end)
    tabs:SetPoint("TOPLEFT")
    function page:Open(key)
        if not TAB_BUILDERS[key] then return end
        settingsTab = key
        tabs:Select(key, true)
        if not settingsSubs[key] then settingsSubs[key] = TAB_BUILDERS[key](body) end
        for k, sub in pairs(settingsSubs) do sub:SetShown(k == key) end
        settingsSubs[key]:Refresh()
    end
    function page:Refresh()
        self:Open(settingsTab)
    end
    return page
end

local NAV = {
    { key = "recap", label = "Session", group = "Play" },
    { key = "feats", label = "Feats" },
    { key = "dungeons", label = "Dungeons" },
    { key = "overview", label = "Character", group = "Character" },
    { key = "stats", label = "Stats" },
    { key = "characters", label = "Characters", group = "Account" },
    { key = "items", label = "Items" },
    { key = "settings", label = "Settings", group = "System" },
}
local NAV_TOP, GROUP_H, GROUP_GAP = 8, 22, 8

local BUILDERS = {
    recap = function(body) return ns.SessionPage(body, ns.UI) end,
    overview = function(body) return ns.OverviewPage(body, ns.UI) end,
    characters = function(body) return ns.CharactersPage(body, ns.UI) end,
    items = function(body) return ns.ItemsPage(body, ns.UI) end,
    stats = function(body) return ns.StatsPage(body, ns.UI) end,
    feats = function(body) return ns.FeatsPage(body, ns.UI) end,
    dungeons = function(body) return ns.DungeonsPage(body, ns.UI) end,
    settings = SettingsTabs,
}

local function Show(key)
    if not pages[key] then pages[key] = BUILDERS[key](window.body) end
    current = key
    for k, page in pairs(pages) do page:SetShown(k == key) end
    for _, b in ipairs(navButtons) do b:SetActive(b.key == key) end
    -- The Character page opens on the character's name; the others open on their title.
    local home = key == "overview" or key == "recap" or key == "feats" or key == "characters"
    window.pageTitle:SetShown(not home)
    local title = navButtons[key].label
    if ns.char and key == "stats" and not ns.History(ns.charKey) then
        title = title .. ", since install"
    end
    window.pageTitle:SetText(title)
    window.body:ClearAllPoints()
    window.body:SetPoint("TOPLEFT", 0, home and 0 or -TITLE_H)
    window.body:SetPoint("BOTTOMRIGHT")
    pages[key]:Refresh()
end

-- The current page carries a scarlet marker and a faint scarlet wash, as in the site's drawing.
local function NavButton(parent, y, def)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(NAV_H)
    b:SetPoint("TOPLEFT", 0, -y)
    b:SetPoint("TOPRIGHT", -1, -y)
    b.key, b.label = def.key, def.label
    local fill = Fill(b, T.accent, 0.11)
    fill:SetAllPoints()
    local hover = Fill(b, T.fg, 0.04)
    hover:SetAllPoints()
    hover:Hide()
    local marker = Fill(b, T.accent, 1, "ARTWORK")
    marker:SetPoint("TOPLEFT")
    marker:SetPoint("BOTTOMLEFT")
    marker:SetWidth(2)
    local bar = Fill(b, T.line2, nil, "ARTWORK")
    bar:SetPoint("TOPLEFT")
    bar:SetPoint("BOTTOMLEFT")
    bar:SetWidth(2)
    bar:Hide()
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(14, 14)
    icon:SetPoint("LEFT", 14, 0)
    ns.UI.SetNavIcon(icon, def.key)
    local strong = Text(b, 14, T.fg, "LEFT", "strong")
    strong:SetPoint("LEFT", 36, 0)
    strong:SetText(def.label)
    local off = Text(b, 14, T.text)
    off:SetPoint("LEFT", 36, 0)
    off:SetText(def.label)
    local active, hovered
    local function Paint()
        fill:SetShown(active)
        marker:SetShown(active)
        bar:SetShown(hovered and not active)
        hover:SetShown(hovered and not active)
        strong:SetShown(active)
        off:SetShown(not active)
        if active then
            icon:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 1)
        elseif hovered then
            icon:SetVertexColor(T.fg[1], T.fg[2], T.fg[3], 0.9)
            off:SetTextColor(T.fg[1], T.fg[2], T.fg[3])
        else
            icon:SetVertexColor(T.text[1], T.text[2], T.text[3], 0.65)
            off:SetTextColor(T.text[1], T.text[2], T.text[3])
        end
    end
    function b:SetActive(on)
        active = on
        Paint()
    end
    b:SetScript("OnClick", function() Show(def.key) end)
    b:SetScript("OnEnter", function() hovered = true Paint() end)
    b:SetScript("OnLeave", function() hovered = false Paint() end)
    return b
end

-- Closes target, the main window by default.
local function CloseButton(parent, target)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(28, 28)
    local hover = Fill(b, { 0xe8 / 255, 0x11 / 255, 0x23 / 255 }, 1, "BACKGROUND")
    hover:SetAllPoints()
    hover:Hide()
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(14, 14)
    icon:SetPoint("CENTER")
    ns.UI.SetNavIcon(icon, "close")
    icon:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
    b:SetScript("OnEnter", function()
        hover:Show()
        icon:SetVertexColor(1, 1, 1, 1)
    end)
    b:SetScript("OnLeave", function()
        hover:Hide()
        icon:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
    end)
    b:SetScript("OnClick", function()
        local frame = target or window
        frame:Hide()
    end)
    return b
end

ns.UI.CloseButton = CloseButton

local function HeaderButton(parent, w, h)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.fill = Fill(b, T.panel, 1, "BACKGROUND")
    b.fill:SetAllPoints()
    b.edges = Border(b, T.line2)
    function b:Style(fill, fillAlpha, edge, edgeAlpha)
        self.fill:SetVertexColor(fill[1], fill[2], fill[3], fillAlpha)
        self.edge = edge
        self.edgeAlpha = edgeAlpha
        for _, t in ipairs(self.edges) do t:SetVertexColor(edge[1], edge[2], edge[3], edgeAlpha) end
    end
    b:SetScript("OnEnter", function(self)
        for _, t in ipairs(self.edges) do t:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1) end
    end)
    b:SetScript("OnLeave", function(self)
        local e = self.edge or T.line2
        for _, t in ipairs(self.edges) do t:SetVertexColor(e[1], e[2], e[3], self.edgeAlpha or e[4] or 1) end
    end)
    return b
end

local RefreshIcon, footShown, statusShown

local function PlayerLine()
    local name = ns.charKey and ns.charKey:match("^[^-]+") or ""
    local level, class = UnitLevel("player"), select(2, UnitClass("player"))
    level = ns.Plain(level) and type(level) == "number" and level or nil
    class = ns.Plain(class) and type(class) == "string" and class or nil
    local color = class and _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[class]
    if color then return name, level, color.r, color.g, color.b end
    return name, level, T.muted[1], T.muted[2], T.muted[3]
end

local function RefreshPlayer()
    local pill = window.player
    local name, level, r, g, b = PlayerLine()
    local key = name .. "\t" .. (level or "")
    if pill.key == key then return end
    pill.key = key
    pill.dot:SetVertexColor(r, g, b, 1)
    pill.name:SetText(name)
    pill.level:SetText(level and tostring(level) or "")
    local levelW = level and pill.level:GetStringWidth() + 7 or 0
    pill:SetWidth(10 + 7 + 7 + pill.name:GetStringWidth() + levelW + 10)
end

function ns.RefreshStatus()
    if RefreshIcon then RefreshIcon() end
    if not window then return end
    local paused = ns.opt.paused == true
    if statusShown ~= paused then
        statusShown = paused
        local pill = window.rec
        if paused then
            pill:Style(T.panel, 1, T.line2, T.line2[4])
            pill.dot:SetVertexColor(T.dim[1], T.dim[2], T.dim[3], 1)
            pill.pulse:Stop()
            pill.dot:SetAlpha(1)
            pill.label:SetTextColor(T.muted[1], T.muted[2], T.muted[3])
        else
            pill:Style(T.accent, 0.12, T.accent, 0.36)
            pill.dot:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 1)
            pill.pulse:Play()
            pill.label:SetTextColor(T.fg[1], T.fg[2], T.fg[3])
        end
        pill.label:SetText(paused and "Paused" or "Recording")
        pill:SetWidth(10 + 6 + 7 + pill.label:GetStringWidth() + 12)
        local c = paused and T.dim or T.accent
        window.webDot:SetVertexColor(c[1], c[2], c[3], 1)
    end
    RefreshPlayer()
    local n, bytes = ns.StoredChunks()
    window.store:SetText(format("%d chunks  %.1f KB\n%d lines pending", n, bytes / 1024, ns.Pending()))
    local foot = ns.Web and ns.Web.Foot() or ""
    if foot ~= footShown then
        footShown = foot
        window.web:SetText(foot)
    end
end

--- Shows text in a short banner at the window's bottom right for two seconds.
function ns.UI.Flash(text)
    local f = window and window.flash
    if not f then return end
    f.text:SetText(text)
    f:SetWidth(f.text:GetStringWidth() + 34)
    f.fade:Stop()
    f:SetAlpha(1)
    f:Show()
    f.fade:Play()
end

local function Build()
    window = CreateFrame("Frame", "ScarletWindow", UIParent)
    window:SetSize(W, H)
    window:SetPoint("CENTER")
    window:SetFrameStrata("HIGH")
    window:SetToplevel(true)
    window:SetClampedToScreen(true)
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    tinsert(UISpecialFrames, "ScarletWindow")

    local shadow = Fill(window, { 0, 0, 0 }, 0.5, "BACKGROUND", -8)
    shadow:SetPoint("TOPLEFT", -6, 6)
    shadow:SetPoint("BOTTOMRIGHT", 6, -6)
    Fill(window, T.bg, 0.98):SetAllPoints()
    Border(window, T.line2)

    local header = CreateFrame("Frame", nil, window)
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(HEADER_H)
    Fill(header, T.bg, 1, "BACKGROUND"):SetAllPoints()
    Hair(header, "BOTTOM")

    local mark = MarkTexture(header, 20, T.accent)
    mark:SetPoint("LEFT", 18, 0)
    local title = Text(header, 25, T.fg, "LEFT", "display")
    title:SetPoint("LEFT", mark, "RIGHT", 8, 0)
    title:SetText(ns.TitleLabel())
    local version = Text(header, 10.5, T.muted, "LEFT", "mono")
    version:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 8, 4)
    version:SetText("v" .. ns.VERSION)

    local close = CloseButton(header)
    close:SetPoint("RIGHT", -10, 0)

    local pin = HeaderButton(header, 28, 28)
    pin:Style(T.card, 0, T.line2, 0)
    local pinIcon = pin:CreateTexture(nil, "ARTWORK")
    pinIcon:SetSize(14, 14)
    pinIcon:SetPoint("CENTER")
    ns.UI.SetNavIcon(pinIcon, "pin")
    pinIcon:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
    pin:SetPoint("RIGHT", close, "LEFT", -6, 0)
    pin:SetScript("OnEnter", function()
        pin:Style(T.card, 1, T.line2, 1)
        pinIcon:SetVertexColor(T.fg[1], T.fg[2], T.fg[3], 1)
    end)
    pin:SetScript("OnLeave", function()
        pin:Style(T.card, 0, T.line2, 0)
        pinIcon:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
    end)
    pin:SetScript("OnClick", function()
        if ns.opt.paused then
            ns.UI.Flash("Recording is paused")
            return
        end
        ns.Pin("")
        ns.UI.Flash("Pinned this moment")
    end)

    local rec = HeaderButton(header, 90, 26)
    rec:SetPoint("RIGHT", pin, "LEFT", -8, 0)
    rec.dot = Dot(rec, T.accent, 1, "ARTWORK")
    rec.dot:SetSize(6, 6)
    rec.dot:SetPoint("LEFT", 10, 0)
    rec.label = Text(rec, 12, T.fg, "LEFT", "strong")
    rec.label:SetPoint("LEFT", rec.dot, "RIGHT", 7, 0)
    local pulse = rec.dot:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.35)
    fade:SetDuration(1.4)
    fade:SetSmoothing("IN_OUT")
    rec.pulse = pulse
    rec:SetScript("OnClick", function()
        local paused = not ns.opt.paused
        ns.Dg.Pause(paused)
        ns.opt.paused = paused
        ns.SplitHUD.Apply()
        ns.RefreshStatus()
        if current == "settings" and pages.settings then pages.settings:Refresh() end
        ns.UI.Flash(paused and "Recording paused" or "Recording resumed")
    end)
    window.rec = rec

    local player = HeaderButton(header, 120, 26)
    player:SetPoint("RIGHT", rec, "LEFT", -8, 0)
    player:Style(T.panel, 1, T.line2, T.line2[4])
    player.dot = Dot(player, T.muted, 1, "ARTWORK")
    player.dot:SetSize(7, 7)
    player.dot:SetPoint("LEFT", 10, 0)
    player.name = Text(player, 12, T.fg, "LEFT", "strong")
    player.name:SetPoint("LEFT", player.dot, "RIGHT", 7, 0)
    player.level = Text(player, 12, T.muted)
    player.level:SetPoint("LEFT", player.name, "RIGHT", 7, 0)
    player:SetScript("OnClick", function() Show("overview") end)
    window.player = player

    local sidebar = CreateFrame("Frame", nil, window)
    sidebar:SetPoint("TOPLEFT", 1, -HEADER_H - 1)
    sidebar:SetPoint("BOTTOMLEFT", 1, 1)
    sidebar:SetWidth(SIDEBAR_W)
    Fill(sidebar, T.win, 1, "BACKGROUND"):SetAllPoints()
    Hair(sidebar, "RIGHT")
    window.store = Text(sidebar, 11.5, T.muted)
    window.store:SetPoint("BOTTOMLEFT", 16, 14)
    window.store:SetWordWrap(true)
    window.store:SetJustifyV("BOTTOM")
    local footRule = Fill(sidebar, T.line, nil, "ARTWORK")
    footRule:SetPoint("BOTTOMLEFT", 0, 78)
    footRule:SetPoint("BOTTOMRIGHT", 0, 78)
    footRule:SetHeight(1)
    local web = CreateFrame("Button", nil, sidebar)
    web:SetHeight(18)
    web:SetPoint("BOTTOMLEFT", 16, 52)
    web:SetPoint("BOTTOMRIGHT", -12, 52)
    window.webDot = Dot(web, T.accent, 1, "ARTWORK")
    window.webDot:SetSize(6, 6)
    window.webDot:SetPoint("LEFT")
    window.web = Text(web, 12, T.muted)
    window.web:SetPoint("LEFT", 12, 0)
    web:SetScript("OnClick", function() ns.UI.OpenSettings("website") end)
    web:SetScript("OnEnter", function() window.web:SetTextColor(T.fg[1], T.fg[2], T.fg[3]) end)
    web:SetScript("OnLeave", function() window.web:SetTextColor(T.muted[1], T.muted[2], T.muted[3]) end)

    local content = CreateFrame("Frame", nil, window)
    content:SetPoint("TOPLEFT", SIDEBAR_W + 1 + PAD, -HEADER_H - PAD)
    content:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    window.pageTitle = Text(content, 30, T.fg, "LEFT", "display")
    window.pageTitle:SetPoint("TOPLEFT", 0, 2)
    local body = CreateFrame("Frame", nil, content)
    window.body = body
    body:SetPoint("TOPLEFT", 0, -TITLE_H)
    body:SetPoint("BOTTOMRIGHT")

    pages = {}
    navButtons = {}
    local navY = NAV_TOP
    for i, def in ipairs(NAV) do
        if def.group then
            if i > 1 then navY = navY + GROUP_GAP end
            local label = Text(sidebar, 9.5, T.dim, "LEFT", "mono")
            label:SetPoint("TOPLEFT", 16, -navY - 6)
            label:SetText(def.group:upper())
            navY = navY + GROUP_H
        end
        local b = NavButton(sidebar, navY, def)
        navY = navY + NAV_H
        navButtons[i] = b
        navButtons[def.key] = b
    end

    local flash = CreateFrame("Frame", nil, window)
    flash:SetSize(160, 32)
    flash:SetPoint("BOTTOMRIGHT", -16, 16)
    flash:SetFrameLevel(window:GetFrameLevel() + 30)
    Fill(flash, T.card, 0.97, "BACKGROUND"):SetAllPoints()
    Border(flash, T.line2)
    local flashRail = Fill(flash, T.accent, 1, "ARTWORK")
    flashRail:SetPoint("TOPLEFT", 1, -1)
    flashRail:SetPoint("BOTTOMLEFT", 1, 1)
    flashRail:SetWidth(3)
    flash.text = Text(flash, 12, T.fg, "LEFT", "strong")
    flash.text:SetPoint("LEFT", 14, 0)
    flash.fade = flash:CreateAnimationGroup()
    local flashAlpha = flash.fade:CreateAnimation("Alpha")
    flashAlpha:SetFromAlpha(1)
    flashAlpha:SetToAlpha(0)
    flashAlpha:SetStartDelay(2)
    flashAlpha:SetDuration(0.4)
    flash.fade:SetScript("OnFinished", function() flash:Hide() end)
    flash:Hide()
    window.flash = flash

    window:SetScript("OnShow", function()
        statusShown = nil
        ns.RefreshStatus()
        if not refreshTicker then
            refreshTicker = C_Timer.NewTicker(REFRESH_SECONDS, ns.Perf.Fn("UI:Refresh", function()
                if current == "settings" then
                    if LIVE_TABS[settingsTab] then settingsSubs[settingsTab]:Refresh() end
                else
                    pages[current]:Refresh()
                end
                ns.RefreshStatus()
            end))
        end
    end)
    window:SetScript("OnHide", function()
        if refreshTicker then refreshTicker:Cancel(); refreshTicker = nil end
    end)
    window:Hide()
    Show("recap")
end

function ns.Toggle()
    if not window then Build() end
    if not window:IsShown() and current ~= "recap" then Show("recap") end
    window:SetShown(not window:IsShown())
end

-- Recording icon ----------------------------------------------------------------------
-- A small mark shown while Scarlet records. Click opens the window, left-drag moves
-- it; opt.iconPos keeps where it was dropped, opt.icon false hides it.

local icon

-- Saved from the icon's center, so the anchor StopMovingOrSizing leaves (UIParent or
-- the minimap it started beside) does not matter.
local function SaveIconPos()
    local x, y = icon:GetCenter()
    if not x then return end
    local s = icon:GetEffectiveScale() / UIParent:GetEffectiveScale()
    ns.opt.iconPos = { "CENTER", "BOTTOMLEFT", floor(x * s + 0.5), floor(y * s + 0.5) }
end

local function PlaceIcon()
    icon:ClearAllPoints()
    local pos = ns.opt.iconPos
    if type(pos) == "table" and pos[1] then
        icon:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    elseif Minimap then
        icon:SetPoint("TOPRIGHT", Minimap, "TOPLEFT", -8, 0)
    else
        icon:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -20)
    end
end

local function BuildIcon()
    icon = CreateFrame("Button", nil, UIParent)
    icon:SetFrameStrata("MEDIUM")
    icon:SetClampedToScreen(true)
    icon:SetMovable(true)
    icon:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    icon:RegisterForDrag("LeftButton")
    Fill(icon, T.bg, 0.94):SetAllPoints()
    Border(icon, T.line2)
    local bar = Fill(icon, T.accent, 1, "ARTWORK")
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("BOTTOMLEFT", 1, 1)
    bar:SetWidth(2)
    local mark = MarkTexture(icon, 14, T.accent)
    local dot = Dot(icon, T.accent, 1, "ARTWORK")
    dot:SetSize(6, 6)
    local label = Text(icon, 11.5, T.fg, "LEFT", "strong")
    label:SetText("REC")
    local function Pulser(target)
        local group = target:CreateAnimationGroup()
        group:SetLooping("BOUNCE")
        local fade = group:CreateAnimation("Alpha")
        fade:SetFromAlpha(1)
        fade:SetToAlpha(0.35)
        fade:SetDuration(1.4)
        fade:SetSmoothing("IN_OUT")
        return group
    end
    local dotPulse, markPulse = Pulser(dot), Pulser(mark)
    local hover = Fill(icon, T.fg, 0.08, "HIGHLIGHT")
    hover:SetAllPoints()

    local function Layout()
        local compact = ns.opt.iconCompact == true
        icon:SetSize(compact and 28 or 70, compact and 28 or 26)
        mark:ClearAllPoints()
        dot:SetShown(not compact)
        label:SetShown(not compact)
        bar:SetShown(not compact)
        if compact then
            mark:SetPoint("CENTER")
        else
            mark:SetPoint("LEFT", 9, 0)
            dot:SetPoint("LEFT", mark, "RIGHT", 6, 0)
            label:SetPoint("LEFT", dot, "RIGHT", 6, 0)
        end
        dotPulse:Stop()
        markPulse:Stop()
        dot:SetAlpha(1)
        mark:SetAlpha(1)
        if icon:IsShown() then (compact and markPulse or dotPulse):Play() end
    end

    -- A drag ends with a mouse-up over the icon; that release is not a click.
    local dragged = false
    icon:SetScript("OnDragStart", function(self)
        dragged = true
        GameTooltip:Hide()
        self:StartMoving()
    end)
    icon:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveIconPos()
        C_Timer.After(0, function() dragged = false end)
    end)
    icon:SetScript("OnClick", function(_, button)
        if dragged then return end
        if button == "RightButton" then
            ns.opt.iconCompact = not (ns.opt.iconCompact == true)
            Layout()
            SaveIconPos()
            PlaceIcon()
        else
            ns.Toggle()
        end
    end)
    icon:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(ns.TitleLabel())
        local n = ns.StoredChunks()
        GameTooltip:AddLine(format("Recording, %d chunks stored", n), T.muted[1], T.muted[2], T.muted[3])
        GameTooltip:AddLine("Right-click to resize", T.dim[1], T.dim[2], T.dim[3])
        GameTooltip:Show()
    end)
    icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
    icon:SetScript("OnShow", function() (ns.opt.iconCompact == true and markPulse or dotPulse):Play() end)
    icon:SetScript("OnHide", function()
        dotPulse:Stop()
        markPulse:Stop()
    end)
    Layout()
    PlaceIcon()
    icon:Hide()
end

RefreshIcon = function()
    if not icon then return end
    icon:SetShown(ns.opt.icon ~= false and not ns.opt.paused)
end

function ns.UI.RecordingIcon()
    return icon
end

function ns.UI.WindowOpen()
    return window ~= nil and window:IsShown()
end

function ns.UI.Open(key, tab)
    if not window then Build() end
    window:Show()
    Show(key)
    if tab and pages[key].Open then pages[key]:Open(tab) end
end

function ns.UI.OpenSettings(tab)
    ns.UI.Open("settings")
    pages.settings:Open(tab)
end

-- Login toast -------------------------------------------------------------------------

local function Toast(last)
    local f = CreateFrame("Frame", "ScarletLoginToast", UIParent)
    f:SetSize(last and 340 or 300, last and 48 or 54)
    f:SetPoint("TOP", 0, -140)
    f:SetFrameStrata("HIGH")
    Fill(f, T.card, 0.97):SetAllPoints()
    Border(f, T.line2)
    local rail = Fill(f, T.accent, 1, "ARTWORK")
    rail:SetPoint("TOPLEFT", 1, -1)
    rail:SetPoint("BOTTOMLEFT", 1, 1)
    rail:SetWidth(3)
    MarkTexture(f, 18, T.accent):SetPoint("LEFT", 14, 0)
    if last then
        local line = Text(f, 14, T.fg, "LEFT", "strong")
        line:SetPoint("TOPLEFT", 42, -10)
        line:SetText(last)
        local sub = Text(f, 12, T.muted)
        sub:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -5)
        sub:SetText("Scarlet is recording · /scarlet opens the window")
    else
        local title = Text(f, 22, T.fg, "LEFT", "display")
        title:SetPoint("TOPLEFT", 42, -9)
        title:SetText("Scarlet is recording")
        local sub = Text(f, 13, T.muted)
        sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -5)
        sub:SetText("v" .. ns.VERSION .. "   /scarlet opens the window")
    end
    local fade = f:CreateAnimationGroup()
    local alpha = fade:CreateAnimation("Alpha")
    alpha:SetFromAlpha(1)
    alpha:SetToAlpha(0)
    alpha:SetStartDelay(6)
    alpha:SetDuration(1.2)
    fade:SetScript("OnFinished", function() f:Hide() end)
    f.fade = fade
    ns.Alerts.Closable(f)
    fade:Play()
end

function ns.OnLogin()
    WatchFonts()
    BuildIcon()
    RefreshIcon()
    if ns.Gather and ns.Gather.Init then ns.Gather.Init(ns.UI) end
    if ns.XPData then ns.XPData.ApplyOptions() end
    if ns.XPBar then ns.XPBar.Init() end
    if ns.FeatToast then ns.FeatToast.Login() end
    if ns.opt.chat then
        ns.Print((ns.opt.paused and "is paused" or "is recording") .. ". |cffff6b8e/scarlet|r opens the window.")
    end
end

--- The first entering of the world, once a reload has been told apart: the "Last session" line and toast are left
--- out when the session carried on, the news toast shows on every load.
function ns.OnEnter(resumed)
    local last = not resumed and ns.opt.chat and ns.Summary and ns.Summary.LoginLine()
    local news = ns.db.seenVersion ~= ns.VERSION
    ns.db.seenVersion = ns.VERSION
    if news or last then Toast(last or nil) end
end

-- Profile report ----------------------------------------------------------------------
-- /scarlet perf report: the report as plain text in a read-only box with all of it selected,
-- so Ctrl+C copies it in one go (chat lines cannot be copied). Escape or the close mark hides it.

local PERF_W, PERF_H, PERF_LINE = 700, 480, 15
local PERF_EDIT_W = PERF_W - 2 * PAD - 2
local perfWin

local function BuildPerfWindow()
    local f = CreateFrame("Frame", "ScarletPerfReport", UIParent)
    f:SetSize(PERF_W, PERF_H)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    tinsert(UISpecialFrames, "ScarletPerfReport")

    local shadow = Fill(f, { 0, 0, 0 }, 0.5, "BACKGROUND", -8)
    shadow:SetPoint("TOPLEFT", -6, 6)
    shadow:SetPoint("BOTTOMRIGHT", 6, -6)
    Fill(f, T.bg, 0.98):SetAllPoints()
    Border(f, T.line2)

    local header = CreateFrame("Frame", nil, f)
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(HEADER_H)
    Hair(header, "BOTTOM")
    local mark = MarkTexture(header, 20, T.accent)
    mark:SetPoint("LEFT", 18, 0)
    local title = Text(header, 25, T.fg, "LEFT", "display")
    title:SetPoint("LEFT", mark, "RIGHT", 8, 0)
    title:SetText("Profile report")
    CloseButton(header, f):SetPoint("RIGHT", -10, 0)

    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", PAD, -HEADER_H - 14)
    scroll:SetPoint("BOTTOMRIGHT", -PAD, 14)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local top = max(0, f.edit:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(math.min(top, max(0, self:GetVerticalScroll() - delta * PERF_LINE * 4)))
    end)

    -- Font and width first: a multi-line box wraps and sizes itself from them when text arrives.
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    SetFontSafe(edit, FacePath("body"), 13)
    edit:SetTextColor(T.text[1], T.text[2], T.text[3])
    edit:SetWidth(PERF_EDIT_W)
    edit:SetMaxLetters(200000)
    scroll:SetScrollChild(edit)
    f.edit, f.scroll = edit, scroll

    edit:SetScript("OnEscapePressed", function() f:Hide() end)
    edit:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    -- Read-only: whatever is typed or pasted is put back, with everything selected again.
    edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput and f.text and self:GetText() ~= f.text then
            self:SetText(f.text)
            self:HighlightText()
        end
    end)
    f:SetScript("OnHide", function() edit:ClearFocus() end)
    f:Hide()
    return f
end

function ns.ShowReport(text)
    if not perfWin then perfWin = BuildPerfWindow() end
    local edit = perfWin.edit
    perfWin.text = text
    edit:SetText(text)
    -- The box sizes itself from its text in the client; this is the fallback, counting wrapped lines.
    local lines = 0
    for line in (text .. "\n"):gmatch("(.-)\n") do lines = lines + max(1, math.ceil(#line / 85)) end
    edit:SetHeight(max(perfWin.scroll:GetHeight(), (lines + 2) * PERF_LINE))
    perfWin.scroll:SetVerticalScroll(0)
    perfWin:Show()
    edit:SetFocus()
    edit:HighlightText()
    -- The client can drop the selection on the next frame; select again then.
    C_Timer.After(0, function() edit:HighlightText() end)
end

local LIVE_W, LIVE_ROW, LIVE_PAD, LIVE_TOP = 380, 24, 16, 3
local LIVE_STATS = { "Ran", "Scarlet time per second", "Calls timed", "Game-measured time per frame",
    "Memory (change since start)" }
local live, liveTicker
local liveSummary = {}

local function SaveLivePos()
    local x, y = live:GetCenter()
    if not x then return end
    local s = live:GetEffectiveScale() / UIParent:GetEffectiveScale()
    ns.opt.perfPos = { "CENTER", "BOTTOMLEFT", floor(x * s + 0.5), floor(y * s + 0.5) }
end

local function PlaceLive()
    live:ClearAllPoints()
    local pos = ns.opt.perfPos
    if type(pos) == "table" and pos[1] then
        live:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        live:SetPoint("LEFT", UIParent, "LEFT", 24, 80)
    end
end

local function LiveRow(parent, y)
    local label = Text(parent, 14, T.muted, "LEFT")
    label:SetPoint("TOPLEFT", LIVE_PAD, y)
    local value = Text(parent, 16, T.fg, "RIGHT")
    value:SetPoint("TOPRIGHT", -LIVE_PAD, y - 1)
    return label, value
end

local function NameRow(parent, y)
    local name = Text(parent, 16, T.text, "LEFT")
    name:SetPoint("TOPLEFT", LIVE_PAD, y)
    name:SetWidth(LIVE_W - 2 * LIVE_PAD - 90)
    local value = Text(parent, 16, T.fg, "RIGHT")
    value:SetPoint("TOPRIGHT", -LIVE_PAD, y)
    return name, value
end

local function Section(parent, y, label)
    local line = Fill(parent, T.line, nil, "ARTWORK")
    line:SetPoint("TOPLEFT", LIVE_PAD, y)
    line:SetPoint("TOPRIGHT", -LIVE_PAD, y)
    line:SetHeight(1)
    local text = Text(parent, 14, T.muted, "LEFT")
    text:SetPoint("TOPLEFT", LIVE_PAD, y - 8)
    text:SetText(label)
end

local function Ms(v)
    if v >= 100 then return format("%.0f ms", v) end
    if v >= 10 then return format("%.1f ms", v) end
    return format("%.2f ms", v)
end

local function RefreshLive()
    local s = ns.Perf.Summary(liveSummary)
    if not s then return end
    local v = live.values
    v[1]:SetText(Duration(s.seconds))
    live.labels[1]:SetText(s.on and "Running for" or "Stopped after")
    v[2]:SetText(Ms(s.seconds > 0 and s.ms / s.seconds or 0))
    v[3]:SetText(Num(s.calls))
    v[4]:SetText(s.frameMs and Ms(s.frameMs) or "not reported")
    if s.kb and s.startKB then
        v[5]:SetText(format("%s KB (%+.0f)", Num(s.kb), s.kb - s.startKB))
    else
        v[5]:SetText("not reported")
    end
    local spike = s.spike
    live.slowName:SetText(spike and spike.name or "none yet")
    live.slowMs:SetText(spike and Ms(spike.dt) or "")
    for i = 1, LIVE_TOP do
        local row = s.top[i]
        live.topNames[i]:SetText(row and row.name or "")
        live.topMs[i]:SetText(row and Ms(row.total) or "")
    end
    live.toggle.label:SetText(s.on and "Stop" or "Start")
end

local function StopLiveTicker()
    if liveTicker then
        liveTicker:Cancel()
        liveTicker = nil
    end
end

local function SyncLive()
    if not live then return end
    if live:IsShown() and ns.Perf.on then
        if not liveTicker then liveTicker = C_Timer.NewTicker(1, ns.Guard(RefreshLive)) end
    else
        StopLiveTicker()
    end
    if live:IsShown() then RefreshLive() end
end

local function LiveToggle()
    local perf = ns.Perf
    if perf.on then
        perf.Stop()
    elseif not perf.Start() then
        ns.Print("this client has no debugprofilestop, so profiling is not possible.")
    end
    SyncLive()
end

local function BuildLive()
    local f = CreateFrame("Frame", "ScarletPerfLive", UIParent)
    live = f
    f:SetFrameStrata("MEDIUM")
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveLivePos()
        PlaceLive()
    end)
    Fill(f, T.bg, 0.96):SetAllPoints()
    Border(f, T.line2)

    local header = CreateFrame("Frame", nil, f)
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(40)
    Hair(header, "BOTTOM")
    local mark = MarkTexture(header, 16, T.accent)
    mark:SetPoint("LEFT", LIVE_PAD - 1, 0)
    local title = Text(header, 18, T.fg, "LEFT", "display")
    title:SetPoint("LEFT", mark, "RIGHT", 8, 0)
    title:SetText("Scarlet profile")
    CloseButton(header, f):SetPoint("RIGHT", -6, 0)

    local y = -40 - 12
    f.labels, f.values = {}, {}
    for i, name in ipairs(LIVE_STATS) do
        f.labels[i], f.values[i] = LiveRow(f, y)
        f.labels[i]:SetText(name)
        y = y - LIVE_ROW
    end
    y = y - 6
    Section(f, y, "Slowest call")
    y = y - 32
    f.slowName, f.slowMs = NameRow(f, y)
    y = y - LIVE_ROW - 6
    Section(f, y, "Most time")
    y = y - 32
    f.topNames, f.topMs = {}, {}
    for i = 1, LIVE_TOP do
        f.topNames[i], f.topMs[i] = NameRow(f, y)
        y = y - LIVE_ROW
    end
    y = y - 10

    local copy = Button(f, "Copy report", 150, function()
        local text = ns.Perf.Report()
        if text then ns.ShowReport(text) end
    end)
    copy:SetPoint("TOPLEFT", LIVE_PAD, y)
    f.toggle = Button(f, "Stop", 100, LiveToggle)
    f.toggle:SetPoint("TOPRIGHT", -LIVE_PAD, y)
    f:SetSize(LIVE_W, -y + 30 + LIVE_PAD)

    f:SetScript("OnShow", SyncLive)
    f:SetScript("OnHide", StopLiveTicker)
    f:Hide()
    PlaceLive()
end

--- Shows the live profile popup, building it the first time.
function ns.UI.ShowPerfLive()
    if not live then BuildLive() end
    live:Show()
    SyncLive()
end

--- True while the live profile popup is on screen.
function ns.UI.PerfLiveShown()
    return live ~= nil and live:IsShown()
end

-- Commands ----------------------------------------------------------------------------

function Scarlet_OnCompartmentClick()
    ns.Toggle()
end

local function Perf(arg)
    local perf = ns.Perf
    if arg == "report" then
        local text = perf.Report()
        if not text then
            ns.Print("nothing measured yet. |cffff6b8e/scarlet perf|r starts profiling.")
            return
        end
        ns.ShowReport(text)
        ns.Print("the report is selected. Ctrl+C copies it.")
    elseif perf.on and not ns.UI.PerfLiveShown() then
        ns.UI.ShowPerfLive()
    elseif perf.on then
        perf.Stop()
        ns.UI.ShowPerfLive()
        ns.Print(format("stopped profiling after %.0f s. |cffff6b8e/scarlet perf report|r shows the numbers.",
            perf.Seconds() or 0))
    elseif perf.Start() then
        ns.UI.ShowPerfLive()
        ns.Print("profiling every handler. |cffff6b8e/scarlet perf|r again stops.")
    else
        ns.Print("this client has no debugprofilestop, so profiling is not possible.")
    end
end

local PAGE_WORDS = { session = "recap", character = "overview", overview = "overview", stats = "stats",
    characters = "characters", items = "items", settings = "settings" }

SLASH_SCARLET1, SLASH_SCARLET2 = "/scarlet", "/scar"
SlashCmdList.SCARLET = function(msg)
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(%S*)")
    local rest = (msg or ""):lower():match("^%s*%S*%s*(.-)%s*$")
    if cmd == "feats" then
        if ns.Feats then ns.Feats.Command(rest) end
    elseif cmd == "perf" then
        Perf(arg)
    elseif cmd == "pause" then
        ns.Dg.Pause(not ns.opt.paused)
        ns.opt.paused = not ns.opt.paused
        ns.SplitHUD.Apply()
        ns.Print(ns.opt.paused and "paused." or "recording.")
        ns.RefreshStatus()
    elseif cmd == "save" then
        ns.Seal()
        ns.Print("saved the current chunk. It reaches disk on /reload or logout.")
    elseif cmd == "status" then
        local n, bytes = ns.StoredChunks()
        ns.Print(format("%d chunks stored (%.1f KB), %d lines pending, %s.", n, bytes / 1024, ns.Pending(),
            ns.opt.paused and "paused" or "recording"))
    elseif cmd == "pin" then
        local note = ns.Pin((msg or ""):match("^%s*%S+%s*(.-)%s*$"))
        ns.Print(note ~= "" and format("pinned: %s", note) or "pinned this moment.")
    elseif cmd == "sheet" then
        ns.UI.ToggleSheet()
    elseif PAGE_WORDS[cmd] then
        ns.UI.Open(PAGE_WORDS[cmd], arg ~= "" and arg or nil)
    elseif cmd == "bags" then
        if ns.Triage and ns.opt and ns.opt.triage == false then
            ns.Print("the bag list is off in settings.")
        elseif ns.Triage then
            ns.Triage.Open("bags")
        else
            ns.Print("the bag list loads after a full client restart.")
        end
    elseif cmd == "xp" then
        if ns.XPBar then ns.XPBar.Command(arg) end
    elseif cmd == "gather" then
        if ns.Gather then
            if arg == "reset" then
                ns.Gather.ResetLayout()
                ns.Print("Loot HUD layout reset.")
            elseif arg == "clear" then
                ns.Gather.ResetSession()
                ns.Print("gathering session cleared.")
            else
                ns.Gather.TogglePreview()
            end
        end
    else
        ns.Toggle()
    end
end
