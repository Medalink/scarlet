local _, ns = ...
local C_Timer = ns.Timer

local type, pcall = type, pcall
local GetTime = GetTime
local Plain = ns.Plain

local Reminders = {}
ns.Reminders = Reminders

local WELL_FED_XP = { 1243969, 1248406, 1248421, 1248422, 1248420, 1249519, 1249520, 1249521, 1249926, 1249927, 1249523,
    1248688, 1249907, 1319310 }
local BOOSTED_REST_LOCKOUT = 1229451
local CAMPFIRE_NEARBY = 1283391
local CAMP_TENT_ITEM = 279978
local CAMP_TOP_UP_BELOW_RESTED = 0.05

local FOOD_CONFIRM = 5
local FOOD_REPEAT = 600
local DEBOUNCE = 1
local QUIET_RETRY = 5

local FOOD_TEXT, FOOD_HINT = "No XP food buff", "Eat XP food for bonus kill XP"
local CAMP_TEXT, CAMP_HINT = "Camp tent top-up is ready", "Build a tent at a campfire"
local CARD_W, CARD_H = 236, 40

local frame = CreateFrame("Frame")
local H = {}

local foodActive, campActive = false, false
local auraEvents, bagEvents, restEvents = false, false, false
local foodGap, foodGen = false, 0
local campShown = false
local foodPending, campPending = false, false
local checkDue, quietWait = false, false
local card, cardFood, cardCamp = nil, false, false

local function AuraState(id)
    if C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() then return nil end
    local read = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    if type(read) ~= "function" then return nil end
    local ok, aura = pcall(read, id)
    if not ok or issecretvalue(aura) then return nil end
    return aura and "on" or "off"
end

local function FoodState()
    local unknown = false
    for i = 1, #WELL_FED_XP do
        local state = AuraState(WELL_FED_XP[i])
        if state == "on" then return "on" end
        if state == nil then unknown = true end
    end
    if unknown then return nil end
    return "off"
end

local function HaveTent()
    local count = C_Item and C_Item.GetItemCount
    if type(count) ~= "function" then return false end
    local ok, n = pcall(count, CAMP_TENT_ITEM)
    return ok and Plain(n) and type(n) == "number" and n > 0
end

local function TentOffCooldown()
    local read = C_Container and C_Container.GetItemCooldown or C_Item and C_Item.GetItemCooldown
    if type(read) ~= "function" then return true end
    local ok, start, duration = pcall(read, CAMP_TENT_ITEM)
    if not ok or not Plain(start) or not Plain(duration) or type(start) ~= "number" or type(duration) ~= "number" then
        return true
    end
    return start <= 0 or duration <= 0 or start + duration <= GetTime()
end

local function RestedLow()
    local rested, need = GetXPExhaustion(), UnitXPMax("player")
    if issecretvalue(rested) or not Plain(need) or type(need) ~= "number" or need <= 0 then return nil end
    if rested == nil then return true end
    if type(rested) ~= "number" then return nil end
    return rested / need < CAMP_TOP_UP_BELOW_RESTED
end

local function NearCamp()
    return (ns.AtCamp and ns.AtCamp()) or AuraState(CAMPFIRE_NEARBY) == "on"
end

local function Mode()
    local when = ns.opt and ns.opt.campWhen
    return (when == "near" or when == "tent") and when or "gone"
end

local function CampModeHolds()
    local mode = Mode()
    if mode == "near" then return NearCamp() end
    if mode == "tent" then return HaveTent() and TentOffCooldown() end
    return true
end

local function Dead()
    local v = UnitIsDeadOrGhost("player")
    return Plain(v) and v == true
end

local function Afk()
    local v = UnitIsAFK("player")
    return Plain(v) and v == true
end

local function SavePos(f)
    local x, top = f:GetCenter(), f:GetTop()
    if x and top and ns.opt then ns.opt.reminderPos = { x = x, top = top } end
end

local function Place(f)
    local pos = ns.opt and ns.opt.reminderPos
    if type(pos) == "table" and type(pos.x) == "number" and type(pos.top) == "number" then
        f:SetSize(CARD_W, CARD_H)
        f:ClearAllPoints()
        f:SetPoint("TOP", UIParent, "BOTTOMLEFT", pos.x, pos.top)
    else
        ns.Alerts.Beside(f, CARD_W, CARD_H)
    end
end

local function BuildCard()
    local ui = ns.UI
    local T = ui.T
    local f = CreateFrame("Button", "ScarletReminderCard", UIParent)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:RegisterForDrag("LeftButton")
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
    f:SetScript("OnDragStart", function(self)
        self.dragging = true
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self.dragging = false
        SavePos(self)
        Place(self)
    end)
    ns.Alerts.Closable(f)
    f:HookScript("OnHide", function(self)
        if self.dragging then
            self:StopMovingOrSizing()
            self.dragging = false
            SavePos(self)
        end
        cardFood, cardCamp = false, false
    end)
    f:Hide()
    return f
end

local function ShowCard()
    if not (cardFood or cardCamp) then
        if card then card:Hide() end
        return
    end
    local head, line
    if cardFood then head, line = FOOD_TEXT, FOOD_HINT end
    if cardCamp then
        if head then line = CAMP_TEXT else head, line = CAMP_TEXT, CAMP_HINT end
    end
    card = card or BuildCard()
    card.head:SetText(head)
    card.line:SetText(line)
    if not card:IsShown() then Place(card) end
    card:Show()
end

local function Clear(food, camp)
    if not card or not card:IsShown() then return end
    if food then cardFood = false end
    if camp then cardCamp = false end
    ShowCard()
end

local function Flush()
    if not (foodPending or campPending) then return end
    if InCombatLockdown() then return ns.Defer("Reminders:Flush", Flush) end
    if ns.Alerts.Quiet() or Dead() then
        if not quietWait then
            quietWait = true
            C_Timer.After(QUIET_RETRY, function()
                quietWait = false
                Flush()
            end)
        end
        return
    end
    cardFood = cardFood or foodPending
    cardCamp = cardCamp or campPending
    foodPending, campPending = false, false
    ShowCard()
end

local function ConfirmFood(gen)
    if gen ~= foodGen or not foodGap or not foodActive or not ns.Cap.Levelling() then return end
    local food = FoodState()
    if food == "on" then
        foodGap = false
        Clear(true, false)
        return
    end
    if food ~= "off" then
        if InCombatLockdown() then return ns.Defer("Reminders:ConfirmFood", function() ConfirmFood(gen) end) end
        C_Timer.After(FOOD_CONFIRM, function() ConfirmFood(gen) end)
        return
    end
    C_Timer.After(FOOD_REPEAT, function() ConfirmFood(gen) end)
    if Afk() then return end
    foodPending = true
    Flush()
end

local function Check()
    if not (foodActive or campActive) or not ns.Cap.Levelling() then return end
    local unknown = false
    if foodActive then
        local food = FoodState()
        if food == "on" then
            foodGap, foodPending = false, false
            Clear(true, false)
        elseif food == "off" then
            if not foodGap then
                foodGap = true
                foodGen = foodGen + 1
                local gen = foodGen
                C_Timer.After(FOOD_CONFIRM, function() ConfirmFood(gen) end)
            end
        else
            unknown = true
        end
    end
    if campActive then
        local rest = AuraState(BOOSTED_REST_LOCKOUT)
        if rest == "on" then
            campShown, campPending = false, false
            Clear(false, true)
        elseif rest == "off" then
            local low = RestedLow()
            if low == false then
                campShown, campPending = false, false
                Clear(false, true)
            elseif low and not campShown and CampModeHolds() then
                campShown, campPending = true, true
            elseif low == nil then
                unknown = true
            end
        else
            unknown = true
        end
    end
    if unknown and InCombatLockdown() then ns.Defer("Reminders:Check", Check) end
    Flush()
end

local function Schedule()
    if checkDue then return end
    checkDue = true
    C_Timer.After(DEBOUNCE, function()
        checkDue = false
        Check()
    end)
end

function H.UNIT_AURA() Schedule() end
function H.BAG_UPDATE_DELAYED() Schedule() end
function H.UPDATE_EXHAUSTION() Schedule() end

ns.Listen(frame, H, "Reminders", { UNIT_AURA = true, BAG_UPDATE_DELAYED = true, UPDATE_EXHAUSTION = true })

--- Starts or stops each reminder to match the options and whether the character is levelling.
--- Events are registered only while a reminder is on.
function Reminders.Apply()
    local opt = ns.opt
    if not opt then return end
    local levelling = ns.Cap.Levelling()
    local wantFood = levelling and opt.remindFood == true
    local wantCamp = levelling and opt.remindCamp == true
    local started = false
    if wantFood and not foodActive then
        foodGap, foodPending, started = false, false, true
    elseif not wantFood then
        foodGap, foodPending = false, false
        Clear(true, false)
    end
    if wantCamp and not campActive then
        campShown, campPending, started = false, false, true
    elseif not wantCamp then
        campPending = false
        Clear(false, true)
    end
    foodActive, campActive = wantFood, wantCamp
    local wantAura = wantFood or wantCamp
    if wantAura ~= auraEvents then
        auraEvents = wantAura
        if wantAura then frame:RegisterUnitEvent("UNIT_AURA", "player") else frame:UnregisterEvent("UNIT_AURA") end
    end
    if wantCamp ~= restEvents then
        restEvents = wantCamp
        if wantCamp then frame:RegisterEvent("UPDATE_EXHAUSTION") else frame:UnregisterEvent("UPDATE_EXHAUSTION") end
    end
    local wantBag = wantCamp and Mode() == "tent"
    if wantBag ~= bagEvents then
        bagEvents = wantBag
        if wantBag then
            frame:RegisterEvent("BAG_UPDATE_DELAYED")
            started = true
        else
            frame:UnregisterEvent("BAG_UPDATE_DELAYED")
        end
    end
    if started then Schedule() end
end

ns.Cap.OnChange(function() Reminders.Apply() end)
