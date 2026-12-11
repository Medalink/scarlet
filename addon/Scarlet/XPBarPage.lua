local _, ns = ...
local C_Timer = ns.Timer

local floor, max, min, pi = math.floor, math.max, math.min, math.pi
local ipairs = ipairs
local XPBar = ns.XPBar

local PAGE_TABS = {
    { key = "general", label = "General" },
    { key = "text", label = "Text" },
    { key = "layout", label = "Layout" },
    { key = "lines", label = "Lines" },
    { key = "reminders", label = "Reminders" },
}
local PREVIEW_BOX_H, TAB_H, SEG_W, BUTTON_ROW_H, GAP = 116, 28, 92, 30, 12
local PICK_W, PICK_ROW_H, PICK_ROWS = 260, 28, 8
local SAME_FONT = "Same as Scarlet"

local function FontPicker(page, body, y, ui, onChange)
    local T = ui.T
    local label = ui.Text(body, 14, T.fg)
    label:SetPoint("TOPLEFT", 0, y - 8)
    label:SetText("Font")

    local popup, scroll, child
    local rows = {}
    local Close, Open

    local button = ui.SecondaryButton(body, "", PICK_W, 28, function()
        if popup and popup:IsShown() then Close() else Open() end
    end)
    button:SetPoint("TOPRIGHT", 0, y)
    button.label:ClearAllPoints()
    button.label:SetPoint("LEFT", 10, 0)
    button.label:SetPoint("RIGHT", -26, 0)
    button.label:SetJustifyH("LEFT")
    button.label:SetWordWrap(false)
    for side = -1, 1, 2 do
        local arm = ui.Fill(button, T.muted, 1, "OVERLAY")
        arm:SetSize(7, 1)
        arm:SetRotation(side * pi / 4)
        arm:SetPoint("CENTER", button, "RIGHT", -14 + side * 2.5, 1)
    end

    local function Pick(font)
        XPBar.Opt().font = font or nil
        Close()
        onChange()
    end

    local function Row(i)
        local row = CreateFrame("Button", nil, child)
        row:SetHeight(PICK_ROW_H)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * PICK_ROW_H)
        row:SetPoint("TOPRIGHT", 0, -(i - 1) * PICK_ROW_H)
        local hover = ui.Fill(row, T.fg, 0.05)
        hover:SetAllPoints()
        hover:Hide()
        row.fill = ui.Fill(row, T.accent, 0.1)
        row.fill:SetAllPoints()
        row.marker = ui.Fill(row, T.accent, 1, "ARTWORK")
        row.marker:SetPoint("TOPLEFT")
        row.marker:SetPoint("BOTTOMLEFT")
        row.marker:SetWidth(2)
        row.text = row:CreateFontString(nil, "OVERLAY")
        row.text:SetPoint("LEFT", 12, 0)
        row.text:SetPoint("RIGHT", -8, 0)
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(false)
        row.text:SetTextColor(T.fg[1], T.fg[2], T.fg[3])
        row:SetScript("OnClick", function(self) Pick(self.font or nil) end)
        row:SetScript("OnEnter", function() hover:Show() end)
        row:SetScript("OnLeave", function() hover:Hide() end)
        return row
    end

    local function Build()
        popup = CreateFrame("Frame", nil, page)
        popup:SetFrameStrata("DIALOG")
        popup:SetClampedToScreen(true)
        popup:EnableMouse(true)
        popup:SetPoint("TOPRIGHT", button, "BOTTOMRIGHT", 0, -2)
        ui.Fill(popup, T.card):SetAllPoints()
        ui.Border(popup, T.line2)
        local catcher = CreateFrame("Button", nil, popup)
        catcher:SetAllPoints(UIParent)
        catcher:SetFrameLevel(max(0, popup:GetFrameLevel() - 1))
        catcher:SetScript("OnClick", function() Close() end)
        scroll, child = ui.Scroll(popup, PICK_ROW_H * 3)
        scroll:SetPoint("TOPLEFT", 1, -1)
        scroll:SetPoint("BOTTOMRIGHT", -1, 1)
        child:SetWidth(PICK_W - 2)
        popup:SetWidth(PICK_W)
        popup:Hide()
    end

    function Close()
        if popup then popup:Hide() end
    end

    function Open()
        if not popup then Build() end
        local list, paths = ui.FontList()
        local chosen = XPBar.Opt().font
        local count, at = #list + 1, 1
        for i = 1, count do
            local row = rows[i] or Row(i)
            rows[i] = row
            local name = list[i - 1]
            row.font = name or false
            ui.SetFont(row.text, name and paths[name] or ui.Face("body"), 14)
            row.text:SetText(name or SAME_FONT)
            local on = name == chosen
            if on then at = i end
            row.fill:SetShown(on)
            row.marker:SetShown(on)
            row:Show()
        end
        for i = count + 1, #rows do rows[i]:Hide() end
        child:SetHeight(count * PICK_ROW_H)
        popup:SetHeight(min(count, PICK_ROWS) * PICK_ROW_H + 2)
        scroll:SetVerticalScroll(min(max(0, count - PICK_ROWS) * PICK_ROW_H, max(0, (at - 3) * PICK_ROW_H)))
        popup:Show()
    end

    local function Refresh()
        local chosen = XPBar.Opt().font
        local _, paths = ui.FontList()
        ui.SetFont(button.label, chosen and paths[chosen] or ui.Face("body"), 13)
        button.label:SetText(chosen or SAME_FONT)
    end

    return { Refresh = Refresh, Close = Close }
end

--- The "XP bar" settings page: a live preview, then General, Text, Layout, Lines and Reminders.
function ns.XPBarPage(parent, ui)
    local T = ui.T
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints()

    local previewBox = CreateFrame("Frame", nil, page)
    previewBox:SetPoint("TOPLEFT")
    previewBox:SetPoint("TOPRIGHT")
    previewBox:SetHeight(PREVIEW_BOX_H)
    ui.Fill(previewBox, T.panel):SetAllPoints()
    ui.Border(previewBox, T.line2)
    local previewRoot = CreateFrame("Frame", nil, previewBox)
    previewRoot:SetPoint("TOPLEFT", 1, -1)
    previewRoot:SetPoint("BOTTOMRIGHT", -1, 1)
    if previewRoot.SetClipsChildren then previewRoot:SetClipsChildren(true) end
    local stage = CreateFrame("Frame", nil, previewRoot)
    stage:SetSize(1, 1)
    stage:SetPoint("CENTER", previewRoot, "CENTER")
    local view = XPBar.NewView(stage)
    view.frame:SetPoint("CENTER", previewRoot, "CENTER")

    local tabTop = -(PREVIEW_BOX_H + GAP)
    local segBox = CreateFrame("Frame", nil, page)
    segBox:SetSize(SEG_W * #PAGE_TABS, TAB_H)
    segBox:SetPoint("TOPLEFT", 0, tabTop)
    ui.Border(segBox, T.line2)

    local tabButtons, tabBodies = {}, {}
    local selected = "general"
    local RefreshPage
    local pinnedByPage = false

    for i, def in ipairs(PAGE_TABS) do
        local b = CreateFrame("Button", nil, segBox)
        b:SetSize(SEG_W, TAB_H)
        b:SetPoint("TOPLEFT", (i - 1) * SEG_W, 0)
        local wash = ui.Fill(b, T.accent, 0.14)
        wash:SetAllPoints()
        wash:Hide()
        if i > 1 then
            local edge = ui.Fill(b, T.line2, nil, "ARTWORK")
            edge:SetPoint("TOPLEFT")
            edge:SetPoint("BOTTOMLEFT")
            edge:SetWidth(1)
        end
        local text = ui.Text(b, 14, T.text, "CENTER")
        text:SetPoint("CENTER")
        text:SetText(def.label)
        b.key, b.text, b.underline = def.key, text, wash
        b:SetScript("OnEnter", function(self)
            if self.key ~= selected then self.text:SetTextColor(T.fg[1], T.fg[2], T.fg[3]) end
        end)
        b:SetScript("OnLeave", function(self)
            if self.key ~= selected then self.text:SetTextColor(T.text[1], T.text[2], T.text[3]) end
        end)
        b:SetScript("OnClick", function(self)
            selected = self.key
            RefreshPage()
        end)
        tabButtons[#tabButtons + 1] = b
        local body = CreateFrame("Frame", nil, page)
        body:SetPoint("TOPLEFT", 0, tabTop - TAB_H - GAP)
        body:SetPoint("BOTTOMRIGHT", 0, BUTTON_ROW_H + GAP)
        tabBodies[def.key] = body
    end

    local refreshers = {}

    local function Changed()
        XPBar.Changed()
        RefreshPage()
    end

    local function Segment(body, y, label, options, key)
        refreshers[#refreshers + 1] = ui.Segmented(body, y, label, options,
            function() return XPBar.Opt()[key] end, function(v) XPBar.Opt()[key] = v end, Changed)
    end

    local function Step(body, y, label, key, fmt)
        local lim = XPBar.LIMITS[key]
        refreshers[#refreshers + 1] = ui.StepRow(body, y, label, lim[1], lim[2],
            function() return XPBar.Opt()[key] end, function(v) XPBar.Opt()[key] = v end, fmt, Changed, lim[3])
    end

    local function Switch(body, y, label, get, set)
        local row = ui.Toggle(body, y, label, get, function(v)
            set(v)
            Changed()
        end)
        refreshers[#refreshers + 1] = function() row:Refresh() end
    end

    local general = tabBodies.general
    Switch(general, 0, "Show XP bar", function() return XPBar.Opt().enabled end,
        function(v) XPBar.Opt().enabled = v end)
    Switch(general, -44, "Lock position", function() return XPBar.Opt().locked end,
        function(v) XPBar.Opt().locked = v end)
    Segment(general, -96, "Open details on", { { "click", "Click" }, { "hover", "Hover" } }, "open")
    Segment(general, -140, "Pace", { { "quarter", "15m" }, { "hour", "Hour" }, { "session", "Session" } }, "pace")

    local text = tabBodies.text
    local picker = FontPicker(page, text, 0, ui, Changed)
    Step(text, -38, "Font size", "fontSize", "%d px")
    Segment(text, -78, "Outline", { { "none", "None" }, { "outline", "Thin" }, { "thick", "Thick" } }, "outline")
    Segment(text, -118, "Shadow", { { "none", "None" }, { "soft", "Soft" }, { "heavy", "Heavy" } }, "shadow")

    local layout = tabBodies.layout
    Step(layout, 0, "Width", "width", "%d")
    Step(layout, -34, "Bar height", "barHeight", "%d px")
    Step(layout, -68, "Scale", "scale", "%d%%")
    Step(layout, -102, "Background", "background", "%d%%")
    Segment(layout, -140, "Ticks", { { 0, "None" }, { 4, "4" }, { 10, "10" } }, "ticks")

    local previewBtn = ui.Button(page, "Show on screen", 148, function()
        XPBar.SetPreview(not XPBar.Previewing())
        pinnedByPage = XPBar.Previewing()
        RefreshPage()
    end)
    previewBtn:SetPoint("BOTTOMLEFT", 0, 0)
    local resetBtn = ui.SecondaryButton(page, "Reset position", 124, BUTTON_ROW_H, function()
        XPBar.ResetPosition()
    end)
    resetBtn:SetPoint("LEFT", previewBtn, "RIGHT", 8, 0)

    local lines = tabBodies.lines
    Switch(lines, -44, "Session line", function() return XPBar.Opt().lines.top end,
        function(v) XPBar.Opt().lines.top = v end)
    Switch(lines, 0, "Pace line", function() return XPBar.Opt().lines.bottom end,
        function(v) XPBar.Opt().lines.bottom = v end)

    local reminders = tabBodies.reminders
    local opt = ns.opt
    Switch(reminders, 0, "Remind me when I have no XP food buff", function() return opt.remindFood == true end,
        function(v) opt.remindFood = v end)
    Switch(reminders, -44, "Remind me when the camp tent's rested top-up is ready", function() return opt.remindCamp == true end,
        function(v) opt.remindCamp = v end)
    local campWhen = CreateFrame("Frame", nil, reminders)
    campWhen:SetAllPoints()
    refreshers[#refreshers + 1] = ui.Segmented(campWhen, -96, "Show the camp reminder",
        { { "gone", "Anywhere" }, { "near", "Near camp" }, { "tent", "Tent ready" } },
        function() return opt.campWhen end, function(v) opt.campWhen = v end, Changed)
    refreshers[#refreshers + 1] = function() campWhen:SetShown(opt.remindCamp == true) end

    local function RefreshPreview()
        local m = XPBar.PreviewModel()
        if not m then return end
        local opt = XPBar.Opt()
        local boxW = previewRoot:GetWidth()
        if not boxW or boxW <= 0 then boxW = 620 end
        local room = PREVIEW_BOX_H - 2 - 16
        local s = opt.scale / 100
        for _ = 1, 2 do
            view:Apply(m, opt, min(opt.width, floor((boxW - 24) / s)))
            local h = view.frame:GetHeight()
            if h * s <= room then break end
            s = room / h
        end
        stage:SetScale(s)
    end

    local ticker

    RefreshPage = function()
        if not XPBar.Previewing() then pinnedByPage = false end
        for _, b in ipairs(tabButtons) do
            local on = b.key == selected
            ui.SetFont(b.text, ui.Face(on and "strong" or "body"), 14)
            local c = on and T.fg or T.text
            b.text:SetTextColor(c[1], c[2], c[3])
            b.underline:SetShown(on)
            tabBodies[b.key]:SetShown(on)
        end
        for i = 1, #refreshers do refreshers[i]() end
        picker.Refresh()
        previewBtn.label:SetText(XPBar.Previewing() and "Done" or "Show on screen")
        RefreshPreview()
        if not ticker and page:IsVisible() then
            ticker = C_Timer.NewTicker(1, ns.Perf.Fn("XPBarPage:Preview", RefreshPreview))
        end
    end

    previewBox:SetScript("OnSizeChanged", function()
        if page:IsVisible() then RefreshPreview() end
    end)

    page:SetScript("OnHide", function()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
        picker.Close()
        if pinnedByPage and XPBar.Previewing() then XPBar.SetPreview(false) end
        pinnedByPage = false
    end)

    page.Refresh = RefreshPage
    return page
end
