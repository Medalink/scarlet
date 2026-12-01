local _, ns = ...

local type, pcall, pairs, ipairs, tonumber = type, pcall, pairs, ipairs, tonumber
local floor, abs = math.floor, math.abs
local format, concat = string.format, table.concat
local sort = table.sort
local Plain = ns.Plain

local T = {}
ns.Tooltips = T

local DIM_R, DIM_G, DIM_B = 0.62, 0.62, 0.64
local MAX_HOLDERS = 4
local MAX_DROPS = 3
local MAX_MAKERS = 2

local function Num(v)
    if Plain(v) and type(v) == "number" and v == v then return v end
end

local function Str(v)
    if Plain(v) and type(v) == "string" and v ~= "" then return v end
end

local function Table(v)
    if Plain(v) and type(v) == "table" then return v end
end

local function Count(t, id)
    local v = type(t) == "table" and t[id]
    return type(v) == "number" and v or 0
end

local function Thousands(n)
    local s = tostring(n)
    local sign, digits = s:match("^(-?)(%d+)$")
    if not digits then return s end
    return sign .. digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
end

--- Copper as "1g 20s", "45s" or "3c"; a negative amount keeps its sign.
function T.Coin(copper)
    local neg = copper < 0
    copper = floor(abs(copper) + 0.5)
    local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
    local text
    if g > 0 then
        text = s > 0 and (Thousands(g) .. "g " .. s .. "s") or (Thousands(g) .. "g")
    elseif s > 0 then
        text = c > 0 and (s .. "s " .. c .. "c") or (s .. "s")
    else
        text = c .. "c"
    end
    return neg and ("-" .. text) or text
end
local Coin = T.Coin

--- The community bracket a level falls in, the whole ScarletWorld table, and whether the bracket's counts are the
--- website's (the file is `from = "site"` and the bracket is not marked `from = "local"`), or nil when either is missing.
function ns.WorldBracket(level)
    local world = Table(_G.ScarletWorld)
    level = Num(level)
    if not (world and level and Table(world.brackets)) then return nil end
    local bracket = Table(world.brackets[floor(level / 10) * 10])
    if bracket then return bracket, world, world.from == "site" and bracket.from ~= "local" end
end

local function Dim(tooltip, text)
    tooltip:AddLine(text, DIM_R, DIM_G, DIM_B)
end

local function ItemName(id)
    local items = Table(_G.ScarletItems)
    local names = items and Table(items.names)
    local name = names and Str(names[id])
    if name then return name end
    local get = _G.C_Item and _G.C_Item.GetItemNameByID
    if type(get) ~= "function" then return nil end
    local ok, v = pcall(get, id)
    return ok and Str(v) or nil
end

local function SpellName(id)
    local api = _G.C_Spell
    local get = (api and api.GetSpellName) or _G.GetSpellInfo
    if type(get) ~= "function" then return nil end
    local ok, v = pcall(get, id)
    return ok and Str(v) or nil
end

local function ValueLine(id)
    local value, source = ns.ItemValue(id)
    local sold = ns.ItemSold(id)
    local parts = {}
    if source == "market" then
        parts[#parts + 1] = "Market " .. Coin(value)
    elseif source == "seen" then
        parts[#parts + 1] = "Auction " .. Coin(value)
    end
    if sold then
        if sold >= 1 then
            parts[#parts + 1] = format("%d/day", floor(sold + 0.5))
        else
            local vendor = ns.VendorPrice(id)
            local market = (source == "market" or source == "seen") and value or 0
            local text = sold > 0 and format("%.1f/day", sold) or "0/day"
            if vendor and vendor >= market then text = text .. " · vendor it" end
            parts[#parts + 1] = text
        end
    end
    if #parts == 0 then return nil end
    if source == "market" or sold then
        local market = Table(_G.ScarletMarket)
        local credit = market and Table(market.credit)
        local name = credit and Str(credit.name)
        if name then parts[#parts + 1] = name end
    end
    return concat(parts, " · ")
end

local function CraftLine(id)
    local profit, _, recipe = ns.CraftProfit(id)
    if not profit then return nil end
    local text = "Craft profit " .. Coin(profit)
    local by = Table(recipe.by)
    if by and #by > 0 then
        local names = {}
        for i = 1, MAX_MAKERS do
            if by[i] then names[#names + 1] = ns.DisplayName(by[i]) end
        end
        text = text .. " · " .. concat(names, ", ")
        if #by > MAX_MAKERS then text = text .. " +" .. (#by - MAX_MAKERS) end
    end
    return text
end

local function LiveBags(id)
    local get = _G.C_Item and _G.C_Item.GetItemCount
    if type(get) ~= "function" then return 0 end
    local ok, n = pcall(get, id, false)
    return ok and Num(n) or 0
end

local function HoldingParts(bags, bank, mail)
    local parts = {}
    if bags > 0 then parts[#parts + 1] = bags .. " in bags" end
    if bank > 0 then parts[#parts + 1] = bank .. " in bank" end
    if mail > 0 then parts[#parts + 1] = mail .. " in mail" end
    return concat(parts, ", ")
end

local function HolderLines(id)
    local items = Table(_G.ScarletItems)
    local stored = items and Table(items.chars) or {}
    local me = ns.charKey
    local rows = {}
    local seen = {}
    local function Add(key)
        seen[key] = true
        local c = Table(stored[key]) or {}
        local bags = key == me and LiveBags(id) or Count(c.b, id)
        local bank, mail = Count(c.k, id), Count(c.m, id)
        local total = bags + bank + mail
        if total > 0 then
            rows[#rows + 1] = { key = key, total = total, text = HoldingParts(bags, bank, mail) }
        end
    end
    for key in pairs(stored) do
        if type(key) == "string" then Add(key) end
    end
    if me and not seen[me] then Add(me) end
    sort(rows, function(a, b)
        if (a.key == me) ~= (b.key == me) then return a.key == me end
        if a.total ~= b.total then return a.total > b.total end
        return a.key < b.key
    end)
    local lines = {}
    for i = 1, math.min(#rows, MAX_HOLDERS) do
        local r = rows[i]
        lines[#lines + 1] = (r.key == me and "You" or ns.DisplayName(r.key)) .. ": " .. r.text
    end
    if #rows > MAX_HOLDERS then lines[#lines + 1] = "+" .. (#rows - MAX_HOLDERS) .. " more characters" end
    return lines
end

local function ItemLines(tooltip, id)
    local line = ValueLine(id)
    if line then Dim(tooltip, line) end
    line = CraftLine(id)
    if line then Dim(tooltip, line) end
    local holders = HolderLines(id)
    for i = 1, #holders do Dim(tooltip, holders[i]) end
end

local function Times(n)
    if n == 1 then return "once" end
    if n == 2 then return "twice" end
    return n .. " times"
end

local function KillsLine(npc)
    local world = Table(_G.ScarletWorld)
    local creatures = world and Table(world.creatures)
    local c = creatures and Table(creatures[npc])
    local kills = c and Num(c.k)
    if not kills or kills < 1 then return nil end
    local text = "You killed " .. kills
    local drops = Table(c.items)
    if drops then
        local names = {}
        for i = 1, math.min(#drops, MAX_DROPS * 2 - 1), 2 do
            local id = Num(drops[i])
            local name = id and ItemName(id)
            if name then names[#names + 1] = name end
        end
        if #names > 0 then text = text .. " · drops " .. concat(names, ", ") end
    end
    return text
end

--- How often a creature killed players of the logged-in character's level bracket, as text and the count, or nil when
--- the bracket has no row for it. The text says "this week" only for website data.
function T.Deaths(npc)
    local level = _G.UnitLevel and _G.UnitLevel("player")
    local bracket, world, site = ns.WorldBracket(level)
    local npcs = bracket and Table(bracket.npcs)
    local row = npcs and Table(npcs[npc])
    local n = row and Num(row.n)
    if not n or n < 1 then return nil end
    local text
    if site then
        local days = Num(world.days)
        local span = (not days or days == 7) and "this week" or format("in %d days", days)
        text = format("Killed %s %s %s", Thousands(n), n == 1 and "player" or "players", span)
    else
        text = "Killed you " .. Times(n)
    end
    local spell = Num(row.spell)
    local name = spell and spell > 0 and SpellName(spell)
    if name then text = text .. " · " .. name end
    return text, n
end

local function UnitLines(tooltip, guid)
    local npc = ns.NpcID(guid)
    if type(npc) ~= "number" then return end
    local line = KillsLine(npc)
    if line then Dim(tooltip, line) end
    line = T.Deaths(npc)
    if line then Dim(tooltip, line) end
end

local function Wanted(tooltip)
    return ns.opt and ns.opt.tooltips ~= false and (tooltip == _G.GameTooltip or tooltip == _G.ItemRefTooltip)
end

local function ItemIDOf(tooltip, data)
    local d = Table(data)
    local id = d and Num(d.id)
    if id then return id end
    if type(tooltip.GetItem) ~= "function" then return nil end
    local ok, _, link = pcall(tooltip.GetItem, tooltip)
    link = ok and Str(link)
    return link and tonumber(link:match("item:(%d+)")) or nil
end

local function GuidOf(tooltip, data)
    local d = Table(data)
    local guid = d and Str(d.guid)
    if guid then return guid end
    if type(tooltip.GetUnit) ~= "function" then return nil end
    local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
    unit = ok and Str(unit)
    if not unit then return nil end
    local okGuid, g = pcall(_G.UnitGUID, unit)
    return okGuid and Str(g) or nil
end

local function OnItem(tooltip, data)
    if not Wanted(tooltip) then return end
    local id = ItemIDOf(tooltip, data)
    if not id then return end
    local ok, err = pcall(ItemLines, tooltip, id)
    if not ok then T.error = err end
end

local function OnUnit(tooltip, data)
    if not Wanted(tooltip) then return end
    local guid = GuidOf(tooltip, data)
    if not guid then return end
    local ok, err = pcall(UnitLines, tooltip, guid)
    if not ok then T.error = err end
end

local function HookScripts(handler, script)
    local added = setmetatable({}, { __mode = "k" })
    for _, tip in ipairs({ _G.GameTooltip, _G.ItemRefTooltip }) do
        if type(tip) == "table" and type(tip.HasScript) == "function" and type(tip.HookScript) == "function" then
            local okHas, has = pcall(tip.HasScript, tip, script)
            if okHas and has then
                pcall(tip.HookScript, tip, script, function(self)
                    if added[self] then return end
                    added[self] = true
                    handler(self, nil)
                    pcall(self.Show, self)
                end)
                pcall(tip.HookScript, tip, "OnTooltipCleared", function(self) added[self] = nil end)
            end
        end
    end
end

local function Install(kind, script, handler)
    local processor = _G.TooltipDataProcessor
    local types = _G.Enum and _G.Enum.TooltipDataType
    local dataType = type(types) == "table" and types[kind]
    if type(processor) == "table" and type(processor.AddTooltipPostCall) == "function" and dataType then
        if pcall(processor.AddTooltipPostCall, dataType, handler) then return end
    end
    HookScripts(handler, script)
end

Install("Item", "OnTooltipSetItem", OnItem)
Install("Unit", "OnTooltipSetUnit", OnUnit)
