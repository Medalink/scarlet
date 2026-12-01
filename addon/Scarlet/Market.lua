local _, ns = ...

local type, pcall, tostring = type, pcall, tostring
local floor, min = math.floor, math.min
local Emit, Plain = ns.Emit, ns.Plain

local LINES_PER_SESSION = 600
local BROWSE_LINES_PER_SESSION = 300
local REPEAT_SECONDS = 15 * 60
local ROWS_PER_EVENT = 50
local PRICE_CAP = 2000

local H = {}
local lastWritten = {}
local prices = {}
local priceCount = nil
local written, browseWritten = 0, 0

local function RecordPrice(itemID, price)
    if type(itemID) ~= "number" or type(price) ~= "number" or price <= 0 then return end
    prices[itemID] = price
    local db = ns.db
    if type(db) ~= "table" then return end
    local store = db.prices
    if type(store) ~= "table" then
        store = {}
        db.prices = store
        priceCount = 0
    elseif priceCount == nil then
        local n = 0
        for _ in pairs(store) do n = n + 1 end
        priceCount = n
    end
    if store[itemID] == nil then
        if priceCount >= PRICE_CAP then
            store[next(store)] = nil
        else
            priceCount = priceCount + 1
        end
    end
    store[itemID] = price
end

function ns.MarketPrice(itemID)
    if not Plain(itemID) or type(itemID) ~= "number" then return nil end
    local p = prices[itemID]
    if type(p) == "number" then return p end
    local store = ns.db and ns.db.prices
    if type(store) == "table" then
        p = store[itemID]
        if type(p) == "number" then return p end
    end
    return nil
end

local function Num(v)
    if Plain(v) and type(v) == "number" and v == v then return v end
end

local function Copper(v)
    v = Num(v)
    if v and v >= 0 then return floor(v) end
end

local function Call(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, v = pcall(fn, ...)
    if ok and Plain(v) then return v end
end

local function MarketRow(itemID)
    local m = _G.ScarletMarket
    local items = type(m) == "table" and m.items
    local row = type(items) == "table" and items[itemID]
    if type(row) == "table" then return row end
end

local function Positive(v)
    v = Num(v)
    if v and v > 0 then return floor(v) end
end

local function OwnVendorPrice(itemID)
    local get = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
    if type(get) ~= "function" then return nil end
    local r = { pcall(get, itemID) }
    if not r[1] then return nil end
    if Plain(r[2]) and type(r[2]) == "table" then return Positive(r[2].sellPrice) end
    return Positive(r[12])
end

--- What a vendor pays for one item, in copper: the price this client reports, else the one the website knows. nil when
--- neither is known.
function ns.VendorPrice(itemID)
    itemID = Num(itemID)
    if not itemID then return nil end
    local own = OwnVendorPrice(itemID)
    if own then return own end
    local row = MarketRow(itemID)
    return row and Positive(row[3]) or nil
end

--- The value of one item in copper and where it came from, or nil when nothing prices it. The order is the app's:
--- the market value (`"market"`), the vendor sell price the website knows (`"site-vendor"`), the last auction price
--- this client saw (`"seen"`), then the vendor price the client reports (`"vendor"`).
function ns.ItemValue(itemID)
    itemID = Num(itemID)
    if not itemID then return nil end
    local row = MarketRow(itemID)
    if row then
        local p = Positive(row[1])
        if p then return p, "market" end
        p = Positive(row[3])
        if p then return p, "site-vendor" end
    end
    local seen = Positive(ns.MarketPrice(itemID))
    if seen then return seen, "seen" end
    local own = OwnVendorPrice(itemID)
    if own then return own, "vendor" end
    return nil
end

--- Units of an item sold a day across the markets, or nil when the website does not know (`sold` is `-1` or absent).
function ns.ItemSold(itemID)
    local row = MarketRow(Num(itemID))
    local sold = row and Num(row[2])
    if sold and sold >= 0 then return sold / 10 end
    return nil
end

--- What one reagent costs to buy, in copper, and from where: the lower of the market value (`"market"`) and the
--- lowest vendor ask (`"vendor"`), either only when it is above 0. nil when neither is known.
function ns.ReagentCost(itemID)
    local row = MarketRow(Num(itemID))
    if not row then return nil end
    local market, vendor = Positive(row[1]), Positive(row[4])
    if market and (not vendor or market <= vendor) then return market, "market" end
    if vendor then return vendor, "vendor" end
    return nil
end

--- The profit of one craft of an item a character knows how to make, in copper: what the items it makes are worth
--- less its reagents. Returns the profit, the reagent cost and the recipe entry (`n`, `r`, `by`), or nil when the
--- recipe is unknown, any reagent has no cost, or the output has no value; a missing figure is never counted as 0.
function ns.CraftProfit(outputItemID)
    outputItemID = Num(outputItemID)
    local m = _G.ScarletMarket
    local recipes = type(m) == "table" and m.recipes
    local recipe = outputItemID and type(recipes) == "table" and recipes[outputItemID]
    if type(recipe) ~= "table" or type(recipe.r) ~= "table" then return nil end
    local made = Positive(recipe.n) or 1
    local list = recipe.r
    if #list < 2 or #list % 2 ~= 0 then return nil end
    local cost = 0
    for i = 1, #list - 1, 2 do
        local count = Positive(list[i + 1])
        local each = count and ns.ReagentCost(list[i])
        if not each then return nil end
        cost = cost + each * count
    end
    local value = ns.ItemValue(outputItemID)
    if not value then return nil end
    return value * made - cost, cost, recipe
end

local function Write(kind, itemID, price, quantity, listings, itemLevel, suffix)
    RecordPrice(itemID, price)
    if written >= LINES_PER_SESSION then return end
    local browse = kind == "b"
    if browse and browseWritten >= BROWSE_LINES_PER_SESSION then return end
    local key = kind .. ":" .. itemID .. ":" .. tostring(itemLevel) .. ":" .. tostring(suffix)
    local now = GetTime()
    local last = lastWritten[key]
    if last and now - last < REPEAT_SECONDS then return end
    lastWritten[key] = now
    written = written + 1
    if browse then browseWritten = browseWritten + 1 end
    ns.ItemName(itemID)
    Emit("AQ", kind, itemID, price, quantity, listings, itemLevel, suffix)
end

local function KeyParts(itemKey)
    if not Plain(itemKey) or type(itemKey) ~= "table" then return end
    local itemID = Num(itemKey.itemID)
    if not itemID or itemID <= 0 then return end
    local level, suffix = Num(itemKey.itemLevel), Num(itemKey.itemSuffix)
    return itemID, level and level > 0 and level or "", suffix and suffix > 0 and suffix or ""
end

function H.COMMODITY_SEARCH_RESULTS_UPDATED(itemID)
    local AH = C_AuctionHouse
    itemID = Num(itemID)
    if not AH or not itemID then return end
    local count = Num(Call(AH.GetNumCommoditySearchResults, itemID))
    if not count or count < 1 then return end
    local first = Call(AH.GetCommoditySearchResultInfo, itemID, 1)
    if type(first) ~= "table" then return end
    local price = Copper(first.unitPrice)
    if not price then return end
    Write("c", itemID, price, Num(Call(AH.GetCommoditySearchResultsQuantity, itemID)) or "", count, "", "")
end

function H.ITEM_SEARCH_RESULTS_UPDATED(itemKey)
    local AH = C_AuctionHouse
    local itemID, level, suffix = KeyParts(itemKey)
    if not AH or not itemID then return end
    local count = Num(Call(AH.GetNumItemSearchResults, itemKey))
    if not count or count < 1 then return end
    local lowest, items = nil, 0
    for i = 1, min(count, ROWS_PER_EVENT) do
        local row = Call(AH.GetItemSearchResultInfo, itemKey, i)
        if type(row) == "table" then
            local buyout = Copper(row.buyoutAmount)
            if buyout and buyout > 0 then
                if not lowest or buyout < lowest then lowest = buyout end
                items = items + (Num(row.quantity) or 1)
            end
        end
    end
    if not lowest then return end
    Write("i", itemID, lowest, items, count, level, suffix)
end

function H.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
    local AH = C_AuctionHouse
    if not AH then return end
    local rows = Call(AH.GetBrowseResults)
    if type(rows) ~= "table" then return end
    for i = 1, min(#rows, ROWS_PER_EVENT) do
        local row = rows[i]
        if Plain(row) and type(row) == "table" then
            local itemID, level, suffix = KeyParts(row.itemKey)
            local price = Copper(row.minPrice)
            if itemID and price then
                Write("b", itemID, price, Num(row.totalQuantity) or "", "", level, suffix)
            end
        end
    end
end

ns.Listen(CreateFrame("Frame"), H, "Market")
