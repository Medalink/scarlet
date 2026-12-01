local _, ns = ...

local type, pcall, pairs, ipairs, tonumber, tostring = type, pcall, pairs, ipairs, tonumber, tostring
local floor, max = math.floor, math.max
local format = string.format
local Plain = ns.Plain

local Farm = {}
ns.Farm = Farm

local WIDTH = 316
local TICK = 1
local RUN_GAP = 60
local MIN_RATE_SECONDS = 60
local ROW_H = 15
local HEAD_H, SIDE = 28, 12
local HEIGHT_PLAIN, HEIGHT_WATCH = 86, 140
local WATCH_Y, WATCH_H, WATCH_PAD = 84, 48, 8
local BAR_W = WIDTH - 2 * 10 - 2 * WATCH_PAD

local frame = CreateFrame("Frame")
local H = {}
local LAZY = { CHAT_MSG_LOOT = true, CHAT_MSG_MONEY = true }
local hud, ticker, run

local function Num(v)
    if Plain(v) and type(v) == "number" and v == v then return v end
end

local function Str(v)
    if Plain(v) and type(v) == "string" and v ~= "" then return v end
end

local function Opt()
    local o = ns.opt
    if type(o) ~= "table" then return {} end
    if type(o.farm) ~= "table" then o.farm = {} end
    return o.farm
end

local function Coin(copper)
    if ns.Tooltips and ns.Tooltips.Coin then return ns.Tooltips.Coin(copper) end
    return tostring(floor(copper))
end

--- The chance that one kill of creature npcID drops itemID: the drops over the corpses looted that the player's own
--- lines record. nil when the creature, the item or its looted count is not in `world` (ScarletWorld). An item outside
--- the creature's top 6 is unknown, never 0.
function Farm.Rate(npcID, itemID, world)
    world = world or _G.ScarletWorld
    local creatures = type(world) == "table" and world.creatures
    local c = type(creatures) == "table" and creatures[npcID]
    if type(c) ~= "table" then return nil end
    local looted = Num(c.looted)
    local items = c.items
    if not looted or looted <= 0 or type(items) ~= "table" then return nil end
    for i = 1, #items - 1, 2 do
        if items[i] == itemID then
            local drops = Num(items[i + 1])
            if not drops or drops <= 0 then return nil end
            local p = drops / looted
            if p > 1 then p = 1 end
            return p
        end
    end
    return nil
end

--- The chance of at least one drop in `kills` kills at a constant rate p.
function Farm.Chance(p, kills)
    return 1 - (1 - p) ^ kills
end

local function ResetWatch(w)
    w.kills, w.miss, w.known, w.unknown = 0, 1, 0, 0
end

local watch = { kills = 0, miss = 1, known = 0, unknown = 0, longest = 0 }
local requested = {}

--- Counts one kill of creature npcID against the watched item.
function Farm.WatchKill(npcID, itemID)
    watch.kills = watch.kills + 1
    local p = Farm.Rate(npcID, itemID)
    if p then
        watch.known = watch.known + 1
        watch.miss = watch.miss * (1 - p)
    else
        watch.unknown = watch.unknown + 1
    end
end

--- The watched item dropped: its dry run ends.
function Farm.WatchDrop()
    watch.longest = max(watch.longest, watch.kills - 1)
    ResetWatch(watch)
end

--- The odds text for the watch: "91% by now", "at least 91% by now" when some kills had no known rate, "rate unknown", or nil before a kill counts.
function Farm.WatchChance()
    if watch.kills == 0 then return nil end
    if watch.known == 0 then return "rate unknown" end
    local pct = (1 - watch.miss) * 100
    local text
    if pct >= 99.5 then
        text = ">99%"
    elseif pct < 1 then
        text = "<1%"
    else
        text = format("%d%%", floor(pct + 0.5))
    end
    return (watch.unknown > 0 and "at least " or "") .. text .. " by now"
end

function Farm.WatchState()
    return watch
end

local function ItemLabel(id)
    local items = type(_G.ScarletItems) == "table" and _G.ScarletItems.names
    local name = type(items) == "table" and Str(items[id])
    if name then return name end
    local get = _G.C_Item and _G.C_Item.GetItemNameByID
    if type(get) == "function" then
        local ok, v = pcall(get, id)
        if ok and Str(v) then return v end
    end
    local req = _G.C_Item and _G.C_Item.RequestLoadItemDataByID
    if type(req) == "function" and not requested[id] then
        requested[id] = true
        pcall(req, id)
    end
    return "Item " .. id
end

local function PrefixOf(key)
    local fmt = _G[key]
    local prefix = type(fmt) == "string" and fmt:match("^(.-)%%")
    if prefix and prefix ~= "" then return prefix end
end

local LOOT_PREFIXES, MONEY_PREFIXES = {}, {}
for _, key in ipairs({ "LOOT_ITEM_SELF", "LOOT_ITEM_SELF_MULTIPLE" }) do
    LOOT_PREFIXES[#LOOT_PREFIXES + 1] = PrefixOf(key)
end
for _, key in ipairs({ "YOU_LOOT_MONEY", "LOOT_MONEY_SPLIT" }) do
    MONEY_PREFIXES[#MONEY_PREFIXES + 1] = PrefixOf(key)
end

local function Escaped(word)
    word = word:match("^%s*(.-)%s*$")
    if word == "" then return nil end
    return "(%d[%d,%.]*)%s*" .. word:gsub("%p", "%%%0")
end

local function CoinPatterns(key, fallback)
    local fmt = _G[key]
    if type(fmt) ~= "string" then fmt = fallback end
    local word = fmt:gsub("|T.-|t", ""):gsub("%%[ds]%s*", "")
    local head, one, many, tail = word:match("^(.-)|4([^:;]*):([^;]*);(.*)$")
    if not head then return { Escaped(word) } end
    return { Escaped(head .. many .. tail), Escaped(head .. one .. tail) }
end

local UNITS = { { CoinPatterns("GOLD_AMOUNT", "%d Gold"), 10000 }, { CoinPatterns("SILVER_AMOUNT", "%d Silver"), 100 },
    { CoinPatterns("COPPER_AMOUNT", "%d Copper"), 1 } }

--- Copper in a loot-money message, nil when it is not one of yours. A guild bank's "(... deposited)" part is left out.
function Farm.MoneyIn(text)
    if not Plain(text) or type(text) ~= "string" then return nil end
    local rest
    for i = 1, #MONEY_PREFIXES do
        local prefix = MONEY_PREFIXES[i]
        if prefix and text:sub(1, #prefix) == prefix then
            rest = text:sub(#prefix + 1)
            break
        end
    end
    if not rest then return nil end
    rest = rest:match("^[^%(]*")
    local total = 0
    for i = 1, #UNITS do
        local patterns, digits = UNITS[i][1], nil
        for j = 1, #patterns do
            digits = digits or rest:match(patterns[j])
        end
        local n = digits and tonumber((digits:gsub("%D", "")))
        if n then total = total + n * UNITS[i][2] end
    end
    if total > 0 then return total end
end

--- The item ID and count of an own-loot message ("You receive loot"), nil for anything else: bought, mailed and crafted
--- items print other messages.
function Farm.LootIn(text)
    if not Plain(text) or type(text) ~= "string" then return nil end
    for i = 1, #LOOT_PREFIXES do
        local prefix = LOOT_PREFIXES[i]
        if prefix and text:sub(1, #prefix) == prefix then
            local id = tonumber(text:match("|Hitem:(%d+)"))
            if not id then return nil end
            return id, tonumber(text:match("|h|rx(%d+)")) or 1
        end
    end
end

local function NewRun()
    local now = GetTime()
    return { start = now, coin = 0, items = {}, kills = 0, gathers = 0,
        killRun = 0, killAt = nil, gatherRun = 0, gatherAt = nil }
end

local function Bump(r, countKey, runKey, atKey)
    local now = GetTime()
    r[countKey] = r[countKey] + 1
    local last = r[atKey]
    r[runKey] = (last and now - last <= RUN_GAP) and r[runKey] + 1 or 1
    r[atKey] = now
end

local function Streak(r, runKey, atKey)
    local last = r[atKey]
    if last and GetTime() - last <= RUN_GAP then return r[runKey] end
    return 0
end

--- The run's totals: copper from coin and from item values, how many looted items have no value, and seconds.
function Farm.Totals()
    if not run then return 0, 0, 0 end
    local value, unpriced = 0, 0
    for id, n in pairs(run.items) do
        local v = ns.ItemValue and ns.ItemValue(id)
        if v then value = value + v * n else unpriced = unpriced + 1 end
    end
    return run.coin + value, unpriced, GetTime() - run.start
end

local function Plural(n, one, many)
    return format("%d %s", n, n == 1 and one or many)
end

local function Counts(r)
    local kills, gathers = Streak(r, "killRun", "killAt"), Streak(r, "gatherRun", "gatherAt")
    local text = Plural(r.kills, "kill", "kills")
    if kills >= 2 then text = text .. format(" · streak %d", kills) end
    text = text .. "   " .. Plural(r.gathers, "gather", "gathers")
    if gathers >= 2 then text = text .. format(" · streak %d", gathers) end
    return text
end

local function Refresh()
    if not (hud and run and hud:IsShown()) then return end
    local total, unpriced, secs = Farm.Totals()
    hud.rate:SetText(secs >= MIN_RATE_SECONDS and (Coin(total * 3600 / secs) .. " /h") or "-- /h")
    hud.total:SetText(Coin(total))
    local ui = ns.UI
    hud.l2:SetText(Counts(run) .. (unpriced > 0 and format("   %d unpriced", unpriced) or ""))
    local id = Opt().watch
    if id then
        hud.watchName:SetText("Watch: " .. ItemLabel(id))
        hud.watchOdds:SetText(Farm.WatchChance() or "")
        local frac = watch.known > 0 and (1 - watch.miss) or 0
        hud.watchBar:SetWidth(max(0.01, BAR_W * frac))
        hud.watchSub:SetText(format("%d since drop · longest %d", watch.kills, watch.longest))
        hud.watchBox:Show()
    else
        hud.watchBox:Hide()
    end
    hud.time:SetText(ui.Duration(secs))
    hud:SetHeight(id and HEIGHT_WATCH or HEIGHT_PLAIN)
end

local function Dirty()
    if hud and hud:IsShown() then Refresh() end
end

local function SavePoint(f)
    local point, _, rel, x, y = f:GetPoint()
    local o = Opt()
    o.point, o.rel, o.x, o.y = point, rel, floor(x + 0.5), floor(y + 0.5)
end

local function Tool(parent, label, w, onClick)
    local ui = ns.UI
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, ROW_H)
    local t = ui.Text(b, 11, ui.T.muted, "CENTER")
    t:SetAllPoints()
    t:SetText(label)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function() t:SetTextColor(ui.T.fg[1], ui.T.fg[2], ui.T.fg[3]) end)
    b:SetScript("OnLeave", function() t:SetTextColor(ui.T.muted[1], ui.T.muted[2], ui.T.muted[3]) end)
    return b
end

local function Build()
    local ui = ns.UI
    local T = ui.T
    local f = CreateFrame("Frame", "ScarletFarmHUD", UIParent)
    f:SetFrameStrata("MEDIUM")
    f:SetSize(WIDTH, HEIGHT_PLAIN)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    ui.Fill(f, T.bg, 0.94):SetAllPoints()
    ui.Border(f, T.line2)
    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(HEAD_H - 1)
    ui.Fill(head, T.panel, 1, "BACKGROUND"):SetAllPoints()
    ui.Hair(head, "BOTTOM")
    f.title = ui.Text(head, 18, T.fg, "LEFT", "display")
    f.title:SetPoint("LEFT", SIDE - 1, 0)
    f.title:SetText("Farm & Loot")
    f.close = CreateFrame("Button", nil, head)
    f.close:SetSize(20, 20)
    f.close:SetPoint("RIGHT", -3, 0)
    local icon = f.close:CreateTexture(nil, "ARTWORK")
    icon:SetSize(11, 11)
    icon:SetPoint("CENTER")
    ui.SetNavIcon(icon, "close")
    icon:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1)
    f.close:SetScript("OnClick", function() Farm.SetOn(false) end)
    f.close:SetScript("OnEnter", function() icon:SetVertexColor(T.fg[1], T.fg[2], T.fg[3], 1) end)
    f.close:SetScript("OnLeave", function() icon:SetVertexColor(T.muted[1], T.muted[2], T.muted[3], 1) end)
    f.reset = Tool(head, "Reset", 40, function() Farm.Reset() end)
    f.reset:SetPoint("RIGHT", f.close, "LEFT", -2, 0)
    f.time = ui.Text(head, 10.5, T.muted, "RIGHT", "mono")
    f.time:SetPoint("RIGHT", f.reset, "LEFT", -6, 0)
    f.title:SetPoint("RIGHT", f.time, "LEFT", -6, 0)
    f.total = ui.Text(f, 12, T.up, "RIGHT", "strong")
    f.total:SetPoint("TOPRIGHT", -SIDE, -42)
    f.rate = ui.Text(f, 26, T.fg, "LEFT", "display")
    f.rate:SetPoint("TOPLEFT", SIDE, -34)
    f.rate:SetPoint("RIGHT", f.total, "LEFT", -8, 0)
    f.l2 = ui.Text(f, 11.5, T.text)
    f.l2:SetPoint("TOPLEFT", SIDE, -64)
    f.l2:SetPoint("RIGHT", -SIDE, 0)
    local box = CreateFrame("Frame", nil, f)
    box:SetPoint("TOPLEFT", 10, -WATCH_Y)
    box:SetPoint("TOPRIGHT", -10, -WATCH_Y)
    box:SetHeight(WATCH_H)
    ui.Fill(box, T.win, 1, "BACKGROUND"):SetAllPoints()
    ui.Border(box, T.line)
    f.watchBox = box
    f.watchOdds = ui.Text(box, 10, T.accentSoft, "RIGHT", "mono")
    f.watchOdds:SetPoint("TOPRIGHT", -WATCH_PAD, -7)
    f.watchName = ui.Text(box, 11.5, T.fg, "LEFT", "strong")
    f.watchName:SetPoint("TOPLEFT", WATCH_PAD, -7)
    f.watchName:SetPoint("RIGHT", f.watchOdds, "LEFT", -6, 0)
    local track = ui.Fill(box, T.line2, nil, "ARTWORK")
    track:SetPoint("TOPLEFT", WATCH_PAD, -24)
    track:SetSize(BAR_W, 3)
    f.watchBar = ui.Fill(box, T.accent, 1, "ARTWORK", 1)
    f.watchBar:SetPoint("TOPLEFT", WATCH_PAD, -24)
    f.watchBar:SetSize(0.01, 3)
    f.watchSub = ui.Text(box, 10.5, T.muted)
    f.watchSub:SetPoint("TOPLEFT", WATCH_PAD, -31)
    f.watchSub:SetPoint("RIGHT", -WATCH_PAD, 0)
    box:Hide()
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePoint(self)
    end)
    f:SetScript("OnShow", function()
        if not ticker then ticker = C_Timer.NewTicker(TICK, Refresh) end
        Refresh()
    end)
    f:SetScript("OnHide", function()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
    end)
    f:Hide()
    return f
end

local function Place(f)
    local o = Opt()
    f:ClearAllPoints()
    if o.point and Num(o.x) and Num(o.y) then
        f:SetPoint(o.point, UIParent, o.rel or o.point, o.x, o.y)
    else
        f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -140)
    end
end

local function Listening(on)
    for event in pairs(LAZY) do
        if on then
            pcall(frame.RegisterEvent, frame, event)
        else
            pcall(frame.UnregisterEvent, frame, event)
        end
    end
end

local function Start()
    if run then return end
    run = NewRun()
    ResetWatch(watch)
    watch.longest = 0
    hud = hud or Build()
    Place(hud)
    Listening(true)
    hud:Show()
end

local function Stop()
    if not run then return end
    run = nil
    Listening(false)
    if hud then hud:Hide() end
end

function Farm.Shown()
    return run ~= nil
end

function Farm.SetOn(on)
    Opt().on = on and true or false
    if on then Start() else Stop() end
end

function Farm.Reset()
    if not run then return end
    run = NewRun()
    ResetWatch(watch)
    watch.longest = 0
    Dirty()
end

--- Pins itemID for the drop watch, or clears the watch with nil.
function Farm.Watch(itemID)
    local o = Opt()
    o.watch = itemID
    ResetWatch(watch)
    watch.longest = 0
    Dirty()
end

function Farm.Kill(npcID, by)
    if not run or type(npcID) ~= "number" or (by ~= 1 and by ~= 2) then return end
    Bump(run, "kills", "killRun", "killAt")
    local id = Opt().watch
    if id then Farm.WatchKill(npcID, id) end
    Dirty()
end

function Farm.Gather()
    if not run then return end
    Bump(run, "gathers", "gatherRun", "gatherAt")
    Dirty()
end

function H.CHAT_MSG_LOOT(text)
    if not run then return end
    local id, count = Farm.LootIn(text)
    if not id then return end
    run.items[id] = (run.items[id] or 0) + count
    if id == Opt().watch then Farm.WatchDrop() end
    Dirty()
end

function H.CHAT_MSG_MONEY(text)
    if not run then return end
    local copper = Farm.MoneyIn(text)
    if not copper then return end
    run.coin = run.coin + copper
    Dirty()
end

function H.PLAYER_ENTERING_WORLD()
    if Opt().on and not run then Start() end
end

ns.Listen(frame, H, "Farm", LAZY)

function Farm.Command(raw)
    local sub, tail = (raw or ""):match("^%s*%S+%s*(%S*)%s*(.-)%s*$")
    sub = (sub or ""):lower()
    if sub == "" then
        Farm.SetOn(not run)
        ns.Print(run and "farm mode on." or "farm mode off.")
    elseif sub == "on" or sub == "off" then
        Farm.SetOn(sub == "on")
        ns.Print(run and "farm mode on." or "farm mode off.")
    elseif sub == "reset" then
        Farm.Reset()
        ns.Print(run and "farm run reset." or "farm mode is off.")
    elseif sub == "watch" then
        if tail == "" then
            Farm.Watch(nil)
            ns.Print("no longer watching an item.")
            return
        end
        local id = tonumber(tail:match("item:(%d+)")) or tonumber(tail:match("^%d+$"))
        if not id then
            ns.Print("/scarlet farm watch needs an item link or an item ID.")
            return
        end
        Farm.Watch(id)
        ns.Print(format("watching %s.%s", ItemLabel(id), run and "" or " Turn farm mode on with /scarlet farm."))
    else
        ns.Print("/scarlet farm, /scarlet farm reset, /scarlet farm watch <item>.")
    end
end
