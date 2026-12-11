local _, ns = ...
local C_Timer = ns.Timer

local type, pcall, pairs, tostring = type, pcall, pairs, tostring
local format = string.format
local sort = table.sort
local Plain = ns.Plain

local Triage = {}
ns.Triage = Triage

local CUSTOM_ID = 270000
local FREE_AT, REARM_AT = 2, 5
local AUCTION_FACTOR = 1.5
local ITEM_WEAPON, ITEM_ARMOR, ITEM_QUEST = 2, 4, 12
local W, ROW_H, MAX_ROWS, HEAD_H, FOOT_H = 480, 20, 12, 34, 22
local CHIP_W, CHIP_H, HOLD = 236, 30, 25

local H = {}
local frame = CreateFrame("Frame")
local chip, drawer
local mode, lastFree
local armed, pending = true, false
local classOf = {}
local reagentsFor, reagentSet

local function Num(v)
    if Plain(v) and type(v) == "number" and v == v then return v end
end

local function Str(v)
    if Plain(v) and type(v) == "string" and v ~= "" then return v end
end

local function Call(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, v = pcall(fn, ...)
    if ok and Plain(v) then return v end
end

local function Enabled()
    return ns.opt and ns.opt.triage ~= false
end

local function Quiet()
    return ns.Alerts and ns.Alerts.Quiet()
end

local function Coin(copper)
    if not copper or copper <= 0 then return "-" end
    return ns.Tooltips.Coin(copper)
end

local function ItemClass(id)
    local c = classOf[id]
    if c ~= nil then return c or nil end
    local api = _G.C_Item
    local r = api and type(api.GetItemInfoInstant) == "function" and { pcall(api.GetItemInfoInstant, id) }
    c = r and r[1] and Num(r[7]) or false
    classOf[id] = c
    return c or nil
end

local function Reagents()
    local m = _G.ScarletMarket
    local recipes = type(m) == "table" and m.recipes
    if reagentsFor ~= recipes then
        reagentsFor, reagentSet = recipes, {}
        if type(recipes) == "table" then
            for _, recipe in pairs(recipes) do
                local list = type(recipe) == "table" and recipe.r
                if type(list) == "table" then
                    for i = 1, #list - 1, 2 do
                        if type(list[i]) == "number" then reagentSet[list[i]] = true end
                    end
                end
            end
        end
    end
    return reagentSet
end

--- What to do with one bag slot: `it` is { id, count, bound, quality, classID }. Returns the tag (`"keep"`, `"auction"`,
--- `"vendor"` or nil), the vendor and market price of one item in copper (0 when unknown), and what the slot is worth:
--- the market price when the tag is auction, the vendor price when it is vendor, else the best value the addon knows, times the count.
--- A market price is the website's market value or an auction price this client saw, never a vendor price. An item the
--- website has no sales figure for (`sold` unknown) is never told to go to a vendor on that account.
function Triage.Judge(it, reagents)
    local id = it.id
    local vendor = ns.VendorPrice(id) or 0
    local value, source = ns.ItemValue(id)
    local market = not it.bound and (source == "market" or source == "seen") and value or 0
    local sold = ns.ItemSold(id)
    local gear = it.classID == ITEM_WEAPON or it.classID == ITEM_ARMOR
    local tag
    if id > CUSTOM_ID or it.classID == ITEM_QUEST or (reagents and reagents[id])
        or (it.bound and gear and vendor == 0 and market == 0) then
        tag = "keep"
    elseif not it.bound and market > 0 and sold and sold >= 1 and market >= vendor * AUCTION_FACTOR then
        tag = "auction"
    elseif vendor > 0 and ((market > 0 and vendor >= market) or sold == 0 or it.quality == 0) then
        tag = "vendor"
    end
    local each = (tag == "auction" and market) or (tag == "vendor" and vendor) or (not it.bound and value) or vendor
    return tag, vendor, market, each * it.count
end

local function Entry(it, reagents)
    local tag, vendor, market, total = Triage.Judge(it, reagents)
    return { id = it.id, count = it.count, link = it.link, tag = tag, vendor = vendor, market = market, total = total }
end

--- The rows to show for the slots in `items`. `"bags"`: every slot, worth least first, the ones to keep last.
--- `"auction"`: the items tagged auction, counts summed, worth most first.
function Triage.Rank(items, how)
    local reagents = Reagents()
    local out = {}
    if how == "auction" then
        local byID = {}
        for i = 1, #items do
            local e = Entry(items[i], reagents)
            if e.tag == "auction" then
                local seen = byID[e.id]
                if seen then
                    seen.count = seen.count + e.count
                    seen.total = seen.total + e.total
                else
                    byID[e.id] = e
                    out[#out + 1] = e
                end
            end
        end
        sort(out, function(a, b)
            if a.total ~= b.total then return a.total > b.total end
            return a.id < b.id
        end)
        return out
    end
    for i = 1, #items do out[#out + 1] = Entry(items[i], reagents) end
    sort(out, function(a, b)
        local ka, kb = a.tag == "keep", b.tag == "keep"
        if ka ~= kb then return kb end
        local ua, ub = not a.tag and a.total == 0, not b.tag and b.total == 0
        if ua ~= ub then return ub end
        if a.total ~= b.total then return a.total < b.total end
        return a.id < b.id
    end)
    return out
end

--- Every filled slot in the bags as { id, count, bound, quality, classID, link }.
function Triage.Scan()
    local CONT = _G.C_Container
    local items = {}
    if not CONT then return items end
    for bag = 0, _G.NUM_BAG_SLOTS or 4 do
        local n = Num(Call(CONT.GetContainerNumSlots, bag)) or 0
        for slot = 1, n do
            local info = Call(CONT.GetContainerItemInfo, bag, slot)
            local id = type(info) == "table" and Num(info.itemID)
            if id then
                items[#items + 1] = { id = id, count = Num(info.stackCount) or 1, link = Str(info.hyperlink),
                    bound = Plain(info.isBound) and info.isBound == true, quality = Num(info.quality),
                    classID = ItemClass(id) }
            end
        end
    end
    return items
end

local function Credit()
    local m = _G.ScarletMarket
    local credit = type(m) == "table" and m.credit
    return type(credit) == "table" and Str(credit.name) or nil
end

local function Colour(fs, c)
    fs:SetTextColor(c[1], c[2], c[3])
end

local function BuildRow(parent, i)
    local ui = ns.UI
    local T = ui.T
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -(HEAD_H + (i - 1) * ROW_H))
    row:SetPoint("RIGHT")
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 8, 0)
    row.name = ui.Text(row, 12, T.text)
    row.name:SetPoint("LEFT", 30, 0)
    row.name:SetWidth(150)
    row.count = ui.Text(row, 12, T.muted, "RIGHT")
    row.count:SetPoint("LEFT", 184, 0)
    row.count:SetWidth(34)
    row.price = ui.Text(row, 12, T.muted)
    row.price:SetPoint("LEFT", 226, 0)
    row.price:SetWidth(190)
    row.tag = ui.Text(row, 12, T.muted, "RIGHT", "strong")
    row.tag:SetPoint("RIGHT", -10, 0)
    row.tag:SetWidth(50)
    row:SetScript("OnEnter", function(self)
        if not self.link then return end
        pcall(function()
            _G.GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            _G.GameTooltip:SetHyperlink(self.link)
            _G.GameTooltip:Show()
        end)
    end)
    row:SetScript("OnLeave", function() pcall(function() _G.GameTooltip:Hide() end) end)
    return row
end

local function BuildDrawer()
    local ui = ns.UI
    local T = ui.T
    local f = CreateFrame("Frame", "ScarletTriageDrawer", UIParent)
    f:SetFrameStrata("HIGH")
    f:SetSize(W, HEAD_H + MAX_ROWS * ROW_H + FOOT_H)
    f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -260, -60)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    ui.Fill(f, T.bg, 0.96):SetAllPoints()
    ui.Border(f, T.line2)
    local rail = ui.Fill(f, T.accentDeep, 1, "ARTWORK")
    rail:SetPoint("TOPLEFT", 1, -1)
    rail:SetPoint("BOTTOMLEFT", 1, 1)
    rail:SetWidth(3)
    f.title = ui.Text(f, 13, T.fg, "LEFT", "strong")
    f.title:SetPoint("TOPLEFT", 12, -9)
    f.title:SetPoint("RIGHT", -30, 0)
    local close = CreateFrame("Button", nil, f)
    close:SetSize(20, 20)
    close:SetPoint("TOPRIGHT", -6, -6)
    local x = ui.Text(close, 12, T.muted, "CENTER")
    x:SetAllPoints()
    x:SetText("x")
    close:SetScript("OnClick", function() f:Hide() end)
    f.rows = {}
    for i = 1, MAX_ROWS do f.rows[i] = BuildRow(f, i) end
    f.more = ui.Text(f, 11, T.muted)
    f.more:SetPoint("BOTTOMLEFT", 12, 6)
    f.credit = ui.Text(f, 11, T.muted, "RIGHT")
    f.credit:SetPoint("BOTTOMRIGHT", -10, 6)
    tinsert(UISpecialFrames, "ScarletTriageDrawer")
    f:Hide()
    return f
end

local TAG_COLOUR = { auction = "gold", vendor = "silver", keep = "s2" }

local function Render()
    if not (drawer and mode) then return end
    local T = ns.UI.T
    local list = Triage.Rank(Triage.Scan(), mode)
    if mode == "auction" then
        drawer.title:SetText("Worth auctioning in your bags")
    else
        local free = lastFree or Num(Call(_G.C_Container and _G.C_Container.CalculateTotalNumberOfFreeBagSlots))
        drawer.title:SetText(free and format("Bags: %d free", free) or "Bags")
    end
    local usedMarket = false
    for i = 1, MAX_ROWS do
        local row, e = drawer.rows[i], list[i]
        if e then
            row.link = e.link
            local icon = Call(_G.C_Item and _G.C_Item.GetItemIconByID, e.id)
            if icon then row.icon:SetTexture(icon) end
            row.name:SetText(e.link or ("Item " .. e.id))
            row.count:SetText(tostring(e.count))
            local text = format("vendor %s  market %s", Coin(e.vendor), Coin(e.market))
            if mode == "auction" then text = text .. format("  total %s", Coin(e.total)) end
            row.price:SetText(text)
            row.tag:SetText(e.tag or "")
            Colour(row.tag, T[TAG_COLOUR[e.tag] or "muted"])
            if e.market > 0 then usedMarket = true end
            row:Show()
        else
            row.link = nil
            row:Hide()
        end
    end
    drawer.more:SetText(#list > MAX_ROWS and format("+%d more", #list - MAX_ROWS) or "")
    drawer.credit:SetText(usedMarket and Credit() or "")
end

function Triage.Open(how)
    if not Enabled() then return end
    drawer = drawer or BuildDrawer()
    mode = how
    drawer:ClearAllPoints()
    local host = how == "auction" and ((_G.AuctionHouseFrame and _G.AuctionHouseFrame:IsShown() and _G.AuctionHouseFrame)
        or (_G.AuctionFrame and _G.AuctionFrame:IsShown() and _G.AuctionFrame)
        or (_G.MailFrame and _G.MailFrame:IsShown() and _G.MailFrame))
    if host then
        drawer:SetPoint("TOPLEFT", host, "TOPRIGHT", 8, 0)
    else
        drawer:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -260, -60)
    end
    Render()
    drawer:Show()
end

local function BuildChip()
    local ui = ns.UI
    local T = ui.T
    local f = CreateFrame("Button", "ScarletTriageChip", UIParent)
    f:SetFrameStrata("HIGH")
    ui.Fill(f, T.bg, 0.94):SetAllPoints()
    ui.Border(f, T.line2)
    local rail = ui.Fill(f, T.accentDeep, 1, "ARTWORK")
    rail:SetPoint("TOPLEFT", 1, -1)
    rail:SetPoint("BOTTOMLEFT", 1, 1)
    rail:SetWidth(3)
    f.text = ui.Text(f, 12, T.fg, "LEFT", "strong")
    f.text:SetPoint("LEFT", 12, 0)
    f.text:SetPoint("RIGHT", -8, 0)
    ns.Alerts.Fade(f, HOLD - 1)
    ns.Alerts.Closable(f)
    f:SetScript("OnClick", function(self)
        ns.Alerts.Dismiss(self)
        Triage.Open(self.mode)
    end)
    f:Hide()
    return f
end

local function ShowChip(how, text)
    chip = chip or BuildChip()
    chip.mode = how
    chip.text:SetText(text)
    ns.Alerts.Beside(chip, CHIP_W, CHIP_H)
    ns.Alerts.Raise(chip)
end

local function Offering()
    return (chip and chip:IsShown()) or (drawer and drawer:IsShown())
end

local function OfferAgain()
    if pending and lastFree then Triage.Space(lastFree) end
end

local function OfferAfterCombat()
    if pending then C_Timer.After(1, OfferAgain) end
end

--- Called with the free slot count at every bag change (Economy's BagSpace, the one that writes BG lines) and the BG
--- reason when it has one. Offers the drawer once when the bags are full or have 2 slots free, and again after they
--- have had 5 free; an item that did not fit (`w`) offers it again.
function Triage.Space(free, reason)
    lastFree = free
    if not Enabled() then return end
    if free >= REARM_AT then
        armed, pending = true, false
        return
    end
    local overflow = reason == "w"
    if free > FREE_AT and not overflow then return end
    if not (armed or overflow) or Offering() then return end
    if Quiet() then
        pending = true
        ns.Defer("Triage:bags", OfferAfterCombat)
        return
    end
    armed, pending = false, false
    ShowChip("bags", free == 0 and "Bags are full" or format("Bags: %d free", free))
end

local function Visit()
    if not Enabled() or Quiet() then return end
    local list = Triage.Rank(Triage.Scan(), "auction")
    if #list == 0 then return end
    if chip and chip.mode == "bags" and chip:IsShown() then armed = true end
    ShowChip("auction", format("%d %s worth auctioning", #list, #list == 1 and "item" or "items"))
end

local function Left()
    if mode == "auction" and drawer then drawer:Hide() end
    if chip and chip.mode == "auction" then ns.Alerts.Dismiss(chip) end
end

function H.MAIL_SHOW() Visit() end
function H.AUCTION_HOUSE_SHOW() Visit() end
function H.MAIL_CLOSED() Left() end
function H.AUCTION_HOUSE_CLOSED() Left() end

function H.BAG_UPDATE_DELAYED()
    if drawer and drawer:IsShown() then Render() end
end

ns.Listen(frame, H, "Triage")
