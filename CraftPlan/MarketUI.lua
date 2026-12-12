--[[----------------------------------------------------------------------------
CraftPlan - market window.

The main panel answers "what does the shortfall cost".  This window answers the
next two questions: which reagent is responsible, and how far from normal is it?
It is deliberately a companion, not a replacement: the reagent rows in the main
panel still buy, and the Prices button still scans.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local MarketUI = {}
ns.MarketUI = MarketUI

local WIDTH = 470
local HEADER_HEIGHT = 186
local ROW_HEIGHT = 42
local MAX_ROWS = 8
local FOOTER_HEIGHT = 62

-- "When to buy" block, under the reagent rows.
local TIMING_GAP = 12
local TIMING_HEAD = 20
local TIMING_VERDICT = 30
local TIMING_CHART = 58
local TIMING_HINT = 26
local TIMING_PAD = 8
local TIMING_WIDTH = 444
local TIMING_BAR_AREA = 44
local TIMING_BAR_BASE = 12

local timingSection, timingHeader, timingTitle, timingChevron
local timingVerdict, timingVerdictShort, timingHint, timingChart, timingMessage
local timingBaseline, timingTypical, timingHighlight
local timingTabs = {}
local timingGroups = { hours = {}, weekdays = {}, trend = {} }
local timingLabels = { hours = {}, weekdays = {}, trend = {} }

local frame
local title, subtitle, deltaChip, costText, normalText, summaryText, adviceText
local labels = {}
local rows = {}
local statusText, scanButton, auctionButton, legendButton, profitButton
local wash, rule

local COLOR_RED = { 0.98, 0.42, 0.38 }
local COLOR_GREEN = { 0.42, 0.91, 0.55 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_DIM = { 0.58, 0.58, 0.62 }
local COLOR_TEXT = { 1, 0.92, 0.78 }
local COLOR_CYAN = { 0.45, 0.86, 1.0 }

local function Font(parent, template, point, x, y, width, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", template)
    fs:SetPoint(point, x, y)
    if width then fs:SetWidth(width) end
    if justify then fs:SetJustifyH(justify) end
    return fs
end

local function SetColor(fontString, color)
    if fontString and color then
        fontString:SetTextColor(color[1], color[2], color[3])
    end
end

local function SavePosition()
    if not frame then return end
    local left, top = frame:GetLeft(), frame:GetTop()
    if left and top then
        ns:DB().marketPoint = { x = left, y = top }
    end
end

local function Place()
    if not frame then return end
    frame:ClearAllPoints()

    local saved = ns:DB().marketPoint
    if saved and saved.x and saved.y then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
        return
    end

    local anchor = _G.CraftPlanFrame
    if anchor and anchor:IsShown() then
        -- Above and to the left of the plan, which is where the auction house
        -- usually leaves room.
        frame:SetPoint("BOTTOMRIGHT", anchor, "TOPLEFT", 0, 6)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", -300, 20)
    end
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function CreateRow(index)
    local row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 10, -HEADER_HEIGHT - (index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", -10, -HEADER_HEIGHT - (index - 1) * ROW_HEIGHT)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()

    row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local hover = row:GetHighlightTexture()
    if hover then
        hover:SetAllPoints()
        hover:SetVertexColor(1, 0.88, 0.6, 0.08)
    end

    row.iconBorder = row:CreateTexture(nil, "BACKGROUND")
    row.iconBorder:SetSize(24, 24)
    row.iconBorder:SetPoint("TOPLEFT", 0, -4)
    row.iconBorder:SetColorTexture(0, 0, 0, 0.55)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("CENTER", row.iconBorder, "CENTER", 0, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.name = Font(row, "GameFontHighlightSmall", "TOPLEFT", 30, -8, 118, "LEFT")
    row.detail = Font(row, "GameFontHighlightSmall", "TOPLEFT", 30, -23, 150, "LEFT")
    SetColor(row.detail, COLOR_DIM)

    row.need = Font(row, "GameFontHighlightSmall", "TOPLEFT", 158, -8, 34, "RIGHT")
    row.cost = Font(row, "GameFontHighlightSmall", "TOPLEFT", 198, -8, 72, "RIGHT")
    row.avg = Font(row, "GameFontHighlightSmall", "TOPLEFT", 274, -8, 58, "RIGHT")
    row.normal = Font(row, "GameFontHighlightSmall", "TOPLEFT", 336, -8, 58, "RIGHT")
    row.delta = Font(row, "GameFontHighlightSmall", "TOPLEFT", 398, -8, 46, "RIGHT")

    row.shareBar = row:CreateTexture(nil, "ARTWORK")
    row.shareBar:SetPoint("BOTTOMLEFT", 30, 2)
    row.shareBar:SetHeight(3)

    row:SetScript("OnClick", function(self)
        local data = self.data
        if not data or not data.itemID then return end
        if not (ns.MarketUI and ns.MarketUI.SearchOne) then return end
        ns.MarketUI:SearchOne(data)
    end)

    row:SetScript("OnEnter", function(self)
        local data = self.data
        if not data then return end

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local shown = false
        if GameTooltip.SetItemByID then
            shown = pcall(GameTooltip.SetItemByID, GameTooltip, data.itemID)
        end
        if not shown then
            GameTooltip:AddLine(data.name or "Reagent", 1, 1, 1)
        end

        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Required", tostring(data.need or 0),
            0.8, 0.8, 0.8, 1, 1, 1)
        if data.entry then
            GameTooltip:AddDoubleLine("In bags", tostring(data.entry.have or 0),
                0.8, 0.8, 0.8, 0.85, 0.85, 0.85)
            if (data.entry.inMail or 0) > 0 then
                GameTooltip:AddDoubleLine("In the mail / on the way",
                    tostring(data.entry.inMail), 0.8, 0.8, 0.8,
                    COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
            end
        end
        GameTooltip:AddDoubleLine("Still short", tostring(data.missing or 0),
            0.8, 0.8, 0.8, COLOR_RED[1], COLOR_RED[2], COLOR_RED[3])

        ns.Market:AddTooltipLines(GameTooltip, data)

        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click: search this reagent in Auctionator", 0.55, 0.9, 1)
        GameTooltip:Show()
    end)

    row:SetScript("OnLeave", function() GameTooltip:Hide() end)

    row:Hide()
    rows[index] = row
    return row
end

--------------------------------------------------------------------------------
-- When to buy
--
-- One chart at a time, so the window stays small: the hour of day, the
-- weekday, or the plan's cost over the last market days.  Bars are buttons, so
-- each one can explain itself; the "typical" line and the recommended window
-- sit behind them.
--------------------------------------------------------------------------------

local HOUR_PITCH = TIMING_WIDTH / 24
local DAY_PITCH = TIMING_WIDTH / 7

local function RatioColor(ratio)
    if not ratio then return COLOR_DIM end
    if ratio <= 0.985 then return COLOR_GREEN end
    if ratio >= 1.015 then return COLOR_RED end
    return COLOR_AMBER
end

local function ChartLabel(parent, text, x, width, justify)
    local fs = Font(parent, "GameFontNormalSmall", "BOTTOMLEFT", x, 0, width, justify)
    fs:SetText(text)
    SetColor(fs, COLOR_DIM)
    return fs
end

local function TipLine(text, color)
    return { text = text, r = color[1], g = color[2], b = color[3] }
end

local function Bar(parent, width, x)
    local bar = CreateFrame("Button", nil, parent)
    bar:SetSize(width, 1)
    bar:SetPoint("BOTTOMLEFT", x, TIMING_BAR_BASE)
    bar.fill = bar:CreateTexture(nil, "ARTWORK")
    bar.fill:SetAllPoints()
    bar.fill:SetColorTexture(0.3, 0.3, 0.3, 0.6)
    bar:SetScript("OnEnter", function(self)
        local tip = self.tip
        if not tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(tip.title or "", 1, 1, 1)
        for _, line in ipairs(tip.lines or {}) do
            GameTooltip:AddLine(line.text, line.r or 0.8, line.g or 0.8,
                line.b or 0.8, true)
        end
        GameTooltip:Show()
    end)
    bar:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bar:Hide()
    return bar
end

local function SetBar(bar, height, color, alpha)
    bar:SetHeight(math.max(2, height))
    bar.fill:SetColorTexture(color[1], color[2], color[3], alpha or 0.85)
end

--------------------------------------------------------------------------------
-- Frame
--------------------------------------------------------------------------------

function MarketUI:Create()
    if frame then return frame end

    frame = CreateFrame("Frame", "CraftPlanMarketFrame", UIParent, "ButtonFrameTemplate")
    frame:SetSize(WIDTH, 420)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(220)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:Hide()

    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, frame)
    end
    if frame.SetTitle then
        pcall(frame.SetTitle, frame, "Craft Plan - Market")
    elseif frame.TitleText then
        frame.TitleText:SetText("Craft Plan - Market")
    end

    local close = ns:AddCloseButton(frame)
    if close then
        close:SetFrameStrata("TOOLTIP")
        close:SetFrameLevel(500)
    end

    wash = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    wash:SetPoint("TOPLEFT", 6, -26)
    wash:SetPoint("BOTTOMRIGHT", -6, 6)
    wash:SetColorTexture(0.03, 0.03, 0.05, 0.62)

    rule = frame:CreateTexture(nil, "ARTWORK")
    rule:SetPoint("TOPLEFT", 10, -56)
    rule:SetPoint("TOPRIGHT", -10, -56)
    rule:SetHeight(1)
    rule:SetColorTexture(0.55, 0.51, 0.44, 0.35)

    local dragArea = frame.TitleContainer or frame
    dragArea:EnableMouse(true)
    dragArea:RegisterForDrag("LeftButton")
    dragArea:SetScript("OnDragStart", function() frame:StartMoving() end)
    dragArea:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    title = Font(frame, "GameFontNormalLarge", "TOPLEFT", 12, -30, 300, "LEFT")
    subtitle = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -48, 330, "LEFT")
    SetColor(subtitle, COLOR_DIM)

    deltaChip = Font(frame, "GameFontNormalLarge", "TOPRIGHT", -14, -30, 120, "RIGHT")

    costText = Font(frame, "GameFontNormalLarge", "TOPLEFT", 12, -66, 160, "LEFT")
    normalText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -88, 440, "LEFT")
    SetColor(normalText, COLOR_DIM)

    summaryText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -106, 444, "LEFT")
    summaryText:SetWordWrap(true)
    summaryText:SetHeight(22)
    SetColor(summaryText, COLOR_TEXT)

    adviceText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -130, 444, "LEFT")
    adviceText:SetWordWrap(true)
    adviceText:SetHeight(40)

    -- Column labels, aligned with the row columns below.  Rows start at x=10,
    -- so every label is shifted by the same inset as the row's own columns.
    local function Label(text, x, width, justify)
        local fs = Font(frame, "GameFontNormalSmall", "TOPLEFT", x + 10, -174, width, justify)
        fs:SetText(text)
        SetColor(fs, COLOR_DIM)
        labels[#labels + 1] = fs
        return fs
    end
    Label("REAGENT", 30, 118, "LEFT")
    Label("BUY", 158, 34, "RIGHT")
    Label("COST", 198, 72, "RIGHT")
    Label("AVG", 274, 58, "RIGHT")
    Label("NORMAL", 336, 58, "RIGHT")
    Label("DIFF", 398, 46, "RIGHT")

    for index = 1, MAX_ROWS do CreateRow(index) end

    statusText = Font(frame, "GameFontHighlightSmall", "BOTTOMLEFT", 12, 34, 300, "LEFT")
    SetColor(statusText, COLOR_DIM)

    scanButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    scanButton:SetSize(104, 22)
    scanButton:SetPoint("BOTTOMLEFT", 10, 8)
    scanButton:SetText("Scan market")
    scanButton:SetScript("OnClick", function() MarketUI:Scan() end)

    auctionButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    auctionButton:SetSize(142, 22)
    auctionButton:SetPoint("LEFT", scanButton, "RIGHT", 6, 0)
    auctionButton:SetText("Auctionator search")
    auctionButton:SetScript("OnClick", function() MarketUI:SearchAll() end)

    legendButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    legendButton:SetSize(60, 22)
    legendButton:SetPoint("LEFT", auctionButton, "RIGHT", 6, 0)
    legendButton:SetText("Legend")
    legendButton:SetScript("OnClick", function()
        if ns.Market and ns.Market.Legend then ns.Market:Legend() end
    end)

    profitButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    profitButton:SetSize(60, 22)
    profitButton:SetPoint("LEFT", legendButton, "RIGHT", 6, 0)
    profitButton:SetText("Profit")
    profitButton:SetScript("OnClick", function()
        if ns.ProfitUI then ns.ProfitUI:Toggle() end
    end)

    local closeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    closeButton:SetSize(60, 22)
    closeButton:SetPoint("BOTTOMRIGHT", -10, 8)
    closeButton:SetText("Close")
    closeButton:SetScript("OnClick", function() frame:Hide() end)

    self:CreateTiming()

    if type(UISpecialFrames) == "table" then
        for _, name in ipairs(UISpecialFrames) do
            if name == "CraftPlanMarketFrame" then return frame end
        end
        UISpecialFrames[#UISpecialFrames + 1] = "CraftPlanMarketFrame"
    end

    return frame
end

--- The fold-away "when to buy" block under the reagent rows.
function MarketUI:CreateTiming()
    timingSection = CreateFrame("Frame", nil, frame)
    timingSection:SetPoint("TOPLEFT", 10, -200)
    timingSection:SetPoint("TOPRIGHT", -10, -200)
    timingSection:SetHeight(TIMING_HEAD)

    timingSection.bg = timingSection:CreateTexture(nil, "BACKGROUND")
    timingSection.bg:SetAllPoints()
    timingSection.bg:SetColorTexture(0.05, 0.045, 0.04, 0.55)

    timingSection.topRule = timingSection:CreateTexture(nil, "ARTWORK")
    timingSection.topRule:SetPoint("TOPLEFT", 0, 0)
    timingSection.topRule:SetPoint("TOPRIGHT", 0, 0)
    timingSection.topRule:SetHeight(1)
    timingSection.topRule:SetColorTexture(0.55, 0.51, 0.44, 0.28)

    timingHeader = CreateFrame("Button", nil, timingSection)
    timingHeader:SetPoint("TOPLEFT", 0, 0)
    timingHeader:SetPoint("TOPRIGHT", 0, 0)
    timingHeader:SetHeight(TIMING_HEAD)
    timingHeader:SetScript("OnClick", function() MarketUI:ToggleTiming() end)
    timingHeader:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("When to buy", 1, 1, 1)
        GameTooltip:AddLine("The best hours and weekdays from the prices CraftPlan", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("has scanned. Click to fold this section away.", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    timingHeader:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- The header row is only TIMING_HEAD tall, and the section grows under it:
    -- anchor to the top edge, not to the section's vertical centre.
    timingTitle = Font(timingSection, "GameFontNormalSmall", "TOPLEFT", 4, -4, 90, "LEFT")
    timingTitle:SetText("WHEN TO BUY")
    SetColor(timingTitle, COLOR_TEXT)

    timingChevron = Font(timingSection, "GameFontNormalSmall", "TOPRIGHT", -3, -4, 12, "RIGHT")
    timingChevron:SetText("-")
    SetColor(timingChevron, COLOR_DIM)

    timingVerdictShort = Font(timingSection, "GameFontHighlightSmall", "TOPLEFT", 92, -4, 330, "LEFT")
    timingVerdictShort:SetText("")
    SetColor(timingVerdictShort, COLOR_DIM)
    timingVerdictShort:Hide()

    timingVerdict = Font(timingSection, "GameFontHighlightSmall", "TOPLEFT", 4,
        -TIMING_HEAD, 440, "LEFT")
    timingVerdict:SetWordWrap(true)
    timingVerdict:SetHeight(TIMING_VERDICT)
    timingVerdict:SetText("")

    timingChart = CreateFrame("Frame", nil, timingSection)
    timingChart:SetPoint("TOPLEFT", 3, -(TIMING_HEAD + TIMING_VERDICT))
    timingChart:SetSize(TIMING_WIDTH, TIMING_CHART)

    timingBaseline = timingChart:CreateTexture(nil, "BACKGROUND")
    timingBaseline:SetPoint("BOTTOMLEFT", 0, TIMING_BAR_BASE - 1)
    timingBaseline:SetWidth(TIMING_WIDTH)
    timingBaseline:SetHeight(1)
    timingBaseline:SetColorTexture(0.5, 0.47, 0.42, 0.22)

    timingTypical = timingChart:CreateTexture(nil, "BACKGROUND")
    timingTypical:SetWidth(TIMING_WIDTH)
    timingTypical:SetHeight(1)
    timingTypical:SetColorTexture(0.75, 0.72, 0.62, 0.35)
    timingTypical:Hide()

    timingHighlight = timingChart:CreateTexture(nil, "BACKGROUND")
    timingHighlight:SetColorTexture(0.35, 0.62, 0.90, 0.14)
    timingHighlight:Hide()

    timingMessage = Font(timingChart, "GameFontHighlightSmall", "CENTER", 0, 6, 400, "CENTER")
    timingMessage:SetWordWrap(true)
    timingMessage:SetHeight(34)
    SetColor(timingMessage, COLOR_DIM)
    timingMessage:Hide()

    local dayShort = (ns.Market and ns.Market.DAY_SHORT)
        or { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

    -- Hours: one narrow column each, Sunday-first weekdays below, and the trend
    -- columns are laid out again on every paint because its day count varies.
    for hour = 0, 23 do
        local x = hour * HOUR_PITCH + (HOUR_PITCH - 13) / 2
        timingGroups.hours[hour + 1] = Bar(timingChart, 13, x)
    end
    for weekday = 1, 7 do
        local x = (weekday - 1) * DAY_PITCH
        timingGroups.weekdays[weekday] = Bar(timingChart, 44, x + (DAY_PITCH - 44) / 2)
        timingLabels.weekdays[weekday] = ChartLabel(timingChart, dayShort[weekday] or "?",
            x, DAY_PITCH, "CENTER")
    end
    for _, hour in ipairs({ 0, 6, 12, 18, 23 }) do
        local x = hour * HOUR_PITCH
        timingLabels.hours[#timingLabels.hours + 1] = ChartLabel(timingChart,
            ("%02d"):format(hour), math.max(0, x - 16), 32, "CENTER")
    end
    for index = 1, 14 do
        timingGroups.trend[index] = Bar(timingChart, 22,
            (index - 1) * (TIMING_WIDTH / 14))
    end
    timingLabels.trend.from = ChartLabel(timingChart, "", 0, 110, "LEFT")
    timingLabels.trend.to = ChartLabel(timingChart, "", TIMING_WIDTH - 130, 130, "RIGHT")

    -- Small tabs, right-aligned in the header row.
    local defs = {
        { key = "hours", label = "Hours", width = 44 },
        { key = "days", label = "Days", width = 40 },
        { key = "trend", label = "Trend", width = 44 },
    }
    local offset = -18
    for index = #defs, 1, -1 do
        local def = defs[index]
        local tab = CreateFrame("Button", nil, timingSection)
        tab:SetSize(def.width, 15)
        tab:SetPoint("TOPRIGHT", timingSection, "TOPRIGHT", offset, -3)
        offset = offset - def.width - 4
        tab.bg = tab:CreateTexture(nil, "BACKGROUND")
        tab.bg:SetAllPoints()
        tab.bg:SetColorTexture(0.12, 0.11, 0.09, 0.85)
        tab.label = Font(tab, "GameFontNormalSmall", "CENTER", 0, 0, def.width, "CENTER")
        tab.label:SetText(def.label)
        tab:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
        local highlight = tab:GetHighlightTexture()
        if highlight then
            highlight:SetAllPoints()
            highlight:SetVertexColor(1, 0.94, 0.78, 0.10)
        end
        tab:SetScript("OnClick", function() MarketUI:SetTimingTab(def.key) end)
        tab:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if def.key == "hours" then
                GameTooltip:AddLine("Cheapest hours of the day", 1, 1, 1)
                GameTooltip:AddLine("Prices grouped by the hour you scanned them.", 0.8, 0.8, 0.8)
            elseif def.key == "days" then
                GameTooltip:AddLine("Cheapest weekday", 1, 1, 1)
                GameTooltip:AddLine("The same scans grouped by day of the week.", 0.8, 0.8, 0.8)
            else
                GameTooltip:AddLine("Plan cost by market day", 1, 1, 1)
                GameTooltip:AddLine("What this plan's materials would have cost on", 0.8, 0.8, 0.8)
                GameTooltip:AddLine("each of the last days, from the daily means.", 0.8, 0.8, 0.8)
            end
            GameTooltip:Show()
        end)
        tab:SetScript("OnLeave", function() GameTooltip:Hide() end)
        timingTabs[def.key] = tab
    end

    timingHint = Font(timingSection, "GameFontHighlightSmall", "TOPLEFT", 4,
        -(TIMING_HEAD + TIMING_VERDICT + TIMING_CHART), 440, "LEFT")
    timingHint:SetWordWrap(true)
    timingHint:SetHeight(TIMING_HINT)
    SetColor(timingHint, COLOR_DIM)

    timingSection:Hide()
end

--- "03:00-06:00" and "6% below usual" for the chart tooltips.
local function EffectText(ratio)
    if type(ratio) ~= "number" then return "no data" end
    local percent = math.floor(math.abs(ratio - 1) * 100 + 0.5)
    if percent < 1 then return "about the usual price" end
    if ratio < 1 then return ("%d%% below usual"):format(percent) end
    return ("%d%% above usual"):format(percent)
end

function MarketUI:TimingTab()
    local tab = ns:DB().marketTimingTab
    if tab ~= "hours" and tab ~= "days" and tab ~= "trend" then
        -- Follow the payoff: the hour chart only becomes the default once it
        -- has a window worth naming.  Until then the daily trend is the view
        -- that actually has something to show.
        local best = self.timing and self.timing.best
        local graded = best and (best.grade == "rough" or best.grade == "fair"
            or best.grade == "good")
        tab = graded and "hours" or "trend"
    end
    return tab
end

function MarketUI:SetTimingTab(key)
    ns:DB().marketTimingTab = key
    self:PaintTimingTabs()
    if self.timing then self:PaintChart(self.timing) end
end

function MarketUI:ToggleTiming()
    local db = ns:DB()
    db.marketTimingOpen = not (db.marketTimingOpen ~= false)
    self:Refresh()
end

function MarketUI:PaintTimingTabs()
    local active = self:TimingTab()
    for key, tab in pairs(timingTabs) do
        if key == active then
            tab.bg:SetColorTexture(0.30, 0.46, 0.60, 0.95)
            tab.label:SetTextColor(1, 0.98, 0.90)
        else
            tab.bg:SetColorTexture(0.12, 0.11, 0.09, 0.85)
            tab.label:SetTextColor(0.70, 0.68, 0.62)
        end
    end
end

--- Show the block below the rows, and return the height it took.
-- The basket comes from the bill, not only from the shortfall: a plan whose
-- materials are already held still has a "when is this cheapest" answer.
function MarketUI:PaintTiming(analysis, bill, shownRows, open)
    local timing = ns.Market:Timing(analysis, bill)
    self.timing = timing

    local worth = (timing.samples or 0) > 0 or (timing.cost or 0) > 0
        or #(timing.trend or {}) > 0
    if not worth then
        timingSection:Hide()
        return 0
    end

    timingSection:ClearAllPoints()
    local top = -HEADER_HEIGHT - math.max(shownRows or 1, 1) * ROW_HEIGHT - TIMING_GAP
    timingSection:SetPoint("TOPLEFT", 10, top)
    timingSection:SetPoint("TOPRIGHT", -10, top)

    timingVerdict:SetText(timing.verdict or "")
    SetColor(timingVerdict, timing.verdictColor or COLOR_DIM)
    timingVerdictShort:SetText(timing.short or "")
    timingHint:SetText(timing.hint or "")

    local height
    if open then
        height = TIMING_HEAD + TIMING_VERDICT + TIMING_CHART + TIMING_HINT + TIMING_PAD
        timingChevron:SetText("-")
        timingVerdict:Show()
        timingVerdictShort:Hide()
        timingHint:Show()
        timingChart:Show()
        for _, tab in pairs(timingTabs) do tab:Show() end
        self:PaintTimingTabs()
        self:PaintChart(timing)
    else
        height = TIMING_HEAD
        timingChevron:SetText("+")
        timingVerdict:Hide()
        timingVerdictShort:Show()
        timingHint:Hide()
        timingChart:Hide()
        for _, tab in pairs(timingTabs) do tab:Hide() end
    end

    timingSection:SetHeight(height)
    timingSection:Show()
    return height
end

function MarketUI:HideChartPieces()
    for _, group in pairs(timingGroups) do
        for _, bar in ipairs(group) do bar:Hide() end
    end
    for _, group in pairs(timingLabels) do
        for _, label in pairs(group) do
            if type(label) == "table" and label.Hide then label:Hide() end
        end
    end
    timingMessage:Hide()
    timingTypical:Hide()
    timingHighlight:Hide()
    timingBaseline:Show()
end

function MarketUI:PaintChart(timing)
    self:HideChartPieces()
    local tab = self:TimingTab()
    if tab == "hours" then
        self:PaintHours(timing)
    elseif tab == "days" then
        self:PaintDays(timing)
    else
        self:PaintTrend(timing)
    end
end

local function BarScale(values)
    local low, high = 1, 1
    for _, value in ipairs(values) do
        if value < low then low = value end
        if value > high then high = value end
    end
    local pad = math.max((high - low) * 0.25, 0.01)
    low, high = low - pad, high + pad
    if high - low <= 0 then high = low + 0.02 end
    return low, high
end

function MarketUI:PaintHours(timing)
    local cells = timing.hours or {}
    local values, measured = {}, 0
    for hour = 0, 23 do
        local cell = cells[hour]
        if cell and cell.ratio then
            measured = measured + 1
            values[#values + 1] = cell.ratio
        end
    end
    if measured == 0 then
        timingMessage:SetText("No timed scans yet.\nThe next scan starts the hourly history.")
        timingMessage:Show()
        timingHint:SetText("Hourly advice needs a few scans at different hours; the Trend tab already has the daily prices.")
        return
    end

    local low, high = BarScale(values)
    local function Height(ratio)
        return math.floor((ratio - low) / (high - low) * TIMING_BAR_AREA + 0.5)
    end

    for hour = 0, 23 do
        local bar = timingGroups.hours[hour + 1]
        local cell = cells[hour]
        if cell and cell.ratio then
            local color = RatioColor(cell.ratio)
            SetBar(bar, Height(cell.ratio), color)
            bar.tip = {
                title = ("%02d:00-%02d:00"):format(hour, (hour + 1) % 24),
                lines = {
                    TipLine(EffectText(cell.ratio), color),
                    TipLine(("%d scan%s over %d day%s"):format(cell.scans or 0,
                        (cell.scans or 0) == 1 and "" or "s", cell.days or 0,
                        (cell.days or 0) == 1 and "" or "s"), COLOR_DIM),
                    TipLine(("%d of %d reagents covered"):format(cell.items or 0,
                        timing.totalItems or 0), COLOR_DIM),
                },
            }
        else
            SetBar(bar, 2, { 0.20, 0.19, 0.18 }, 0.55)
            bar.tip = nil
        end
        bar:Show()
    end

    timingTypical:ClearAllPoints()
    timingTypical:SetPoint("BOTTOMLEFT", 0, TIMING_BAR_BASE + Height(1))
    timingTypical:SetWidth(TIMING_WIDTH)
    timingTypical:SetHeight(1)
    timingTypical:Show()

    local best = timing.best
    if best then
        timingHighlight:ClearAllPoints()
        timingHighlight:SetPoint("BOTTOMLEFT", best.start * HOUR_PITCH + 1,
            TIMING_BAR_BASE - 1)
        timingHighlight:SetSize(math.max(2, best.length * HOUR_PITCH - 2),
            TIMING_BAR_AREA + 2)
        timingHighlight:Show()
    end

    for _, label in ipairs(timingLabels.hours) do label:Show() end
    timingHint:SetText(timing.hint or "")
end

function MarketUI:PaintDays(timing)
    local cells = timing.weekdays or {}
    local values, measured = {}, 0
    for weekday = 1, 7 do
        local cell = cells[weekday]
        if cell and cell.ratio then
            measured = measured + 1
            values[#values + 1] = cell.ratio
        end
    end
    if measured == 0 then
        timingMessage:SetText("No timed scans yet.\nWeekdays fill in as you scan on different days.")
        timingMessage:Show()
        timingHint:SetText("A weekday pattern needs at least a week of timed scans.")
        return
    end

    local low, high = BarScale(values)
    local function Height(ratio)
        return math.floor((ratio - low) / (high - low) * TIMING_BAR_AREA + 0.5)
    end
    local dayLong = (ns.Market and ns.Market.DAY_LONG)
        or { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }

    for weekday = 1, 7 do
        local bar = timingGroups.weekdays[weekday]
        local cell = cells[weekday]
        if cell and cell.ratio then
            local color = RatioColor(cell.ratio)
            SetBar(bar, Height(cell.ratio), color)
            bar.tip = {
                title = dayLong[weekday] or "?",
                lines = {
                    TipLine(EffectText(cell.ratio), color),
                    TipLine(("%d scan%s over %d day%s"):format(cell.scans or 0,
                        (cell.scans or 0) == 1 and "" or "s", cell.days or 0,
                        (cell.days or 0) == 1 and "" or "s"), COLOR_DIM),
                },
            }
        else
            SetBar(bar, 2, { 0.20, 0.19, 0.18 }, 0.55)
            bar.tip = nil
        end
        bar:Show()
        timingLabels.weekdays[weekday]:Show()
    end

    timingTypical:ClearAllPoints()
    timingTypical:SetPoint("BOTTOMLEFT", 0, TIMING_BAR_BASE + Height(1))
    timingTypical:SetWidth(TIMING_WIDTH)
    timingTypical:SetHeight(1)
    timingTypical:Show()

    local best = timing.bestDay
    if best and best.grade ~= "none" and best.grade ~= "unclear" then
        timingHighlight:ClearAllPoints()
        timingHighlight:SetPoint("BOTTOMLEFT", (best.weekday - 1) * DAY_PITCH + 3,
            TIMING_BAR_BASE - 1)
        timingHighlight:SetSize(DAY_PITCH - 6, TIMING_BAR_AREA + 2)
        timingHighlight:Show()
    end

    timingHint:SetText(("%d of 7 weekdays measured; %d scan%s over %d day%s."):format(
        measured, timing.samples, timing.samples == 1 and "" or "s",
        timing.days, timing.days == 1 and "" or "s"))
end

function MarketUI:PaintTrend(timing)
    local points = timing.trend or {}
    if #points == 0 then
        timingMessage:SetText("No daily prices yet.\nScan this plan at the auction house to build the trend.")
        timingMessage:Show()
        timingHint:SetText("The trend reads the daily means that also power the normal price.")
        return
    end

    local low, high = points[1].cost, points[1].cost
    for _, point in ipairs(points) do
        if point.cost < low then low = point.cost end
        if point.cost > high then high = point.cost end
    end
    local pad = math.max((high - low) * 0.2, 1)
    low, high = low - pad, high + pad
    if high - low <= 0 then high = low + 1 end

    local pitch = TIMING_WIDTH / math.max(1, #points)
    local width = math.max(6, pitch - 8)
    for index = 1, #points do
        local bar = timingGroups.trend[index]
        local point = points[index]
        local height = math.floor((point.cost - low) / (high - low)
            * TIMING_BAR_AREA + 0.5)
        local color = COLOR_AMBER
        if timing.trendMedian then
            if point.cost < timing.trendMedian then color = COLOR_GREEN
            elseif point.cost > timing.trendMedian then color = COLOR_RED end
        end
        bar:ClearAllPoints()
        bar:SetPoint("BOTTOMLEFT", (index - 1) * pitch + (pitch - width) / 2,
            TIMING_BAR_BASE)
        bar:SetWidth(width)
        SetBar(bar, height, color, 0.8)
        local lines = {
            TipLine(("plan cost %s"):format(ns.Market:Money(point.cost)), COLOR_TEXT),
        }
        if timing.trendMedian and timing.trendMedian > 0 then
            lines[#lines + 1] = TipLine(EffectText(point.cost / timing.trendMedian)
                .. " than the median day", COLOR_DIM)
        end
        lines[#lines + 1] = TipLine(("%d%% of the bill priced"):format(
            math.floor((point.coverage or 0) * 100 + 0.5)), COLOR_DIM)
        bar.tip = { title = ns.Market.DayLabel(point.day), lines = lines }
        bar:Show()
    end

    if timing.trendMedian then
        local y = TIMING_BAR_BASE + math.floor((timing.trendMedian - low)
            / (high - low) * TIMING_BAR_AREA + 0.5)
        timingTypical:ClearAllPoints()
        timingTypical:SetPoint("BOTTOMLEFT", 0, y)
        timingTypical:SetWidth(TIMING_WIDTH)
        timingTypical:SetHeight(1)
        timingTypical:Show()
    end

    if timing.trendBest then
        for index, point in ipairs(points) do
            if point == timing.trendBest then
                timingHighlight:ClearAllPoints()
                timingHighlight:SetPoint("BOTTOMLEFT", (index - 1) * pitch + 1,
                    TIMING_BAR_BASE - 1)
                timingHighlight:SetSize(math.max(2, pitch - 2), TIMING_BAR_AREA + 2)
                timingHighlight:Show()
                break
            end
        end
    end

    timingLabels.trend.from:SetText(ns.Market.DayLabel(points[1].day))
    timingLabels.trend.to:SetText(#points > 1
        and ns.Market.DayLabel(points[#points].day) or "")
    timingLabels.trend.from:Show()
    timingLabels.trend.to:Show()

    local hint = ("%d market day%s, %s to %s"):format(#points,
        #points == 1 and "" or "s", ns.Market:Money(points[1].cost),
        ns.Market:Money(points[#points].cost))
    if timing.trendChange then
        hint = hint .. (" (%s)"):format(ns.Market:DeltaText(timing.trendChange))
    end
    hint = hint .. (", cheapest %s"):format(ns.Market.DayLabel(timing.trendBest.day))
    timingHint:SetText(hint)
end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

function MarketUI:Status(text, color)
    if statusText then
        statusText:SetText(text or "")
        SetColor(statusText, color or COLOR_DIM)
    end
end

function MarketUI:Refresh()
    if not frame or not frame:IsShown() then return end

    local bill = ns.Bill:Build(ns:SelectedRecipeID(), ns:Quantity())
    local analysis = ns.Market:Analyze(bill)
    self.bill = bill
    self.analysis = analysis

    if not bill then
        title:SetText("No recipe selected")
        SetColor(title, COLOR_DIM)
        subtitle:SetText("Open your profession window and pick a recipe.")
        deltaChip:SetText("")
        costText:SetText("--")
        normalText:SetText("")
        summaryText:SetText("")
        adviceText:SetText("")
        for index = 1, MAX_ROWS do rows[index]:Hide() end
        if timingSection then timingSection:Hide() end
        scanButton:Disable()
        auctionButton:Disable()
        statusText:SetText("")
        frame:SetHeight(HEADER_HEIGHT + ROW_HEIGHT + FOOTER_HEIGHT)
        return
    end

    -- Header -----------------------------------------------------------------
    title:SetText(bill.name or "Craft plan")
    SetColor(title, COLOR_TEXT)

    subtitle:SetText(("x%d  -  makes %d  -  %d reagent%s"):format(
        bill.crafts or 1, bill.outputCount or 0, #bill.entries,
        #bill.entries == 1 and "" or "s"))

    if analysis.priced > 0 then
        costText:SetText(ns.Market:Money(analysis.cost))
        SetColor(costText, COLOR_TEXT)
    else
        costText:SetText("--")
        SetColor(costText, COLOR_DIM)
    end

    if analysis.delta then
        deltaChip:SetText(ns.Market:DeltaText(analysis.delta))
        SetColor(deltaChip, ns.Market:DeltaColor(analysis.delta))
        local comparison = "about the same"
        if analysis.delta > 0.0001 then
            comparison = "you are paying more"
        elseif analysis.delta < -0.0001 then
            comparison = "you are paying less"
        end
        normalText:SetText(("normal %s for the same quantity  -  %s"):format(
            ns.Market:Money(analysis.normalCost), comparison))
    elseif analysis.priced > 0 then
        deltaChip:SetText("")
        normalText:SetText(analysis.hasHistory
            and "normal is still building for some reagents - keep scanning"
            or "no normal price yet - keep scanning")
    else
        deltaChip:SetText("")
        normalText:SetText("")
    end

    summaryText:SetText(ns.Market:Summary(analysis) or "")
    local advice = ns.Market:Advice(analysis)
    if analysis.missingCount == 0 then
        -- The summary already says there is nothing to buy; the advice line
        -- would repeat it word for word and hide why the timing block is here.
        advice = "Nothing to buy today - WHEN TO BUY still shows when this basket is cheapest."
    end
    adviceText:SetText(advice or "")
    if analysis.lowballCount > 0 or analysis.partialCount > 0
        or analysis.cappedCount > 0 then
        SetColor(adviceText, COLOR_AMBER)
    else
        SetColor(adviceText, COLOR_DIM)
    end

    -- Rows -------------------------------------------------------------------
    local entries = {}
    for _, entry in ipairs(analysis.entries) do
        entries[#entries + 1] = entry
    end
    table.sort(entries, function(left, right)
        local leftCost = left.cost or -1
        local rightCost = right.cost or -1
        if leftCost == rightCost then return (left.name or "") < (right.name or "") end
        return leftCost > rightCost
    end)

    local shown = 0
    for index = 1, MAX_ROWS do
        local data = entries[index]
        local row = rows[index]
        if data then
            row.data = data
            row.icon:SetTexture(ns:ItemIcon(data.itemID))
            row.name:SetText(data.name or ns:ItemName(data.itemID))
            SetColor(row.name, data.cost and COLOR_TEXT or COLOR_DIM)

            local detail
            if data.cost then
                detail = data.vendor and (data.estimated and "vendor estimate" or "vendor")
                    or ("%d listed"):format(data.depth or 0)
                if data.capped then
                    detail = detail .. " - scan capped"
                elseif data.lowball then
                    detail = detail .. " - teaser"
                elseif data.partial then
                    detail = detail .. " - short"
                end
                if data.alternatives then detail = detail .. " - alt" end
            else
                detail = "no price"
            end
            row.detail:SetText(detail)
            SetColor(row.detail, (data.lowball or data.capped) and COLOR_AMBER or COLOR_DIM)

            row.need:SetText(tostring(data.missing or 0))
            row.cost:SetText(data.cost and (((data.partial or data.capped) and "~" or "")
                .. ns.Market:Money(data.cost)) or "-")
            row.avg:SetText(data.avg and ns.Market:Money(data.avg) or "-")
            row.normal:SetText(data.ref and not data.capped
                and ns.Market:Money(data.ref) or "-")

            if data.capped then
                row.delta:SetText("capped")
                SetColor(row.delta, COLOR_AMBER)
            elseif data.delta then
                local text = ns.Market:DeltaText(data.delta, data.refSource ~= "history")
                if data.thin then text = text .. " !" end
                row.delta:SetText(text)
                SetColor(row.delta, ns.Market:DeltaColor(data.delta))
            elseif data.lowball then
                row.delta:SetText("thin")
                SetColor(row.delta, COLOR_AMBER)
            else
                row.delta:SetText("")
            end

            if data.share and data.share > 0 then
                row.shareBar:Show()
                row.shareBar:SetWidth(math.max(1, 118 * math.min(1, data.share)))
                local color = data.capped and COLOR_AMBER
                    or ns.Market:DeltaColor(data.delta)
                row.shareBar:SetColorTexture(color[1], color[2], color[3], 0.55)
            else
                row.shareBar:Hide()
            end

            if index % 2 == 0 then
                row.bg:SetColorTexture(0.35, 0.33, 0.30, 0.06)
            else
                row.bg:SetColorTexture(0.35, 0.33, 0.30, 0.0)
            end

            row:Show()
            shown = shown + 1
        else
            row.data = nil
            row:Hide()
        end
    end

    -- When to buy -----------------------------------------------------------
    -- The basket is the bill's requirement, so this is shown even when every
    -- reagent is already held (the "next batch" question is still a fair one).
    local timingHeight = 0
    if bill and bill.entries and #bill.entries > 0 then
        local block = self:PaintTiming(analysis, bill, shown,
            ns:DB().marketTimingOpen ~= false)
        if block > 0 then timingHeight = TIMING_GAP + block end
    elseif timingSection then
        timingSection:Hide()
    end

    -- Footer -----------------------------------------------------------------
    local ahOpen = ns.Auction and ns.Auction:IsOpen()
    if ns.Price and ns.Price.scanning then
        scanButton:SetText("Scanning...")
        scanButton:Disable()
    else
        scanButton:SetText("Scan market")
        if ahOpen then scanButton:Enable() else scanButton:Disable() end
    end

    if ns.Market:Auctionator() then
        if ahOpen then auctionButton:Enable() else auctionButton:Disable() end
    else
        auctionButton:Disable()
    end

    local status = {}
    if analysis.missingCount == 0 then
        status[#status + 1] = "everything held - nothing to buy"
    elseif analysis.priced > 0 then
        status[#status + 1] = ("priced %d of %d"):format(analysis.priced, analysis.missingCount)
        local oldest
        for _, data in ipairs(analysis.entries) do
            if data.age and (not oldest or data.age > oldest) then oldest = data.age end
        end
        if oldest then
            status[#status + 1] = ("oldest %s ago"):format(ns:AgeText(oldest))
        end
    else
        status[#status + 1] = "press Scan market"
    end
    status[#status + 1] = ns.Market:Auctionator() and "Auctionator ready" or "Auctionator not found"
    self:Status(table.concat(status, "  -  "),
        analysis.lowballCount > 0 and COLOR_AMBER or COLOR_DIM)

    frame:SetHeight(HEADER_HEIGHT + math.max(shown, 1) * ROW_HEIGHT
        + timingHeight + FOOTER_HEIGHT)
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

function MarketUI:Scan()
    if not self.bill then
        self:Refresh()
    end
    if not self.bill then return end
    ns.Market:ScanBill(self.bill, true, false)
    self:Status("Scanning the auction house...", COLOR_AMBER)
end

function MarketUI:SearchAll()
    if not self.bill then self:Refresh() end
    if not self.bill then return end
    local terms = ns.Market:Terms(self.bill)
    local ok, reason = ns.Market:SearchAuctionator(terms)
    if ok then
        self:Status(("Auctionator: searching %d reagent%s"):format(
            #terms, #terms == 1 and "" or "s"), COLOR_CYAN)
    else
        self:Status("Auctionator: " .. tostring(reason), COLOR_RED)
    end
end

function MarketUI:SearchOne(data)
    if not data or not data.itemID then return end
    local terms = {}
    if data.entry and type(data.entry.itemIDs) == "table" and #data.entry.itemIDs > 1 then
        -- An interchangeable slot is searched by every item it accepts.
        for _, itemID in ipairs(data.entry.itemIDs) do
            terms[#terms + 1] = ns:ItemName(itemID)
        end
    else
        terms[1] = data.name
    end
    local ok, reason = ns.Market:SearchAuctionator(terms, true)
    if ok then
        self:Status(("Auctionator: searching %s"):format(data.name), COLOR_CYAN)
    else
        self:Status("Auctionator: " .. tostring(reason), COLOR_RED)
    end
end

--------------------------------------------------------------------------------
-- Show / hide
--------------------------------------------------------------------------------

function MarketUI:Toggle()
    self:Create()
    if frame:IsShown() then
        frame:Hide()
        return
    end
    Place()
    frame:Show()
    self:Refresh()
end

function MarketUI:Close()
    if frame then frame:Hide() end
end

function MarketUI:IsShown()
    return frame ~= nil and frame:IsShown()
end
