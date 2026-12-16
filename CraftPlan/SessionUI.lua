--[[----------------------------------------------------------------------------
CraftPlan - the session window.

Two tabs, one frame:

    THIS VISIT  what has been paid at the auction house since the first
                purchase, and what the plan on screen is expected to pay back
    HISTORY     the visits that have already closed, newest first

The visit tab is the answer to "I bought enough for 45 crafts - what did it cost
and what will it make", so it leads with three numbers and then the purchases
that make up the first one.  The history tab is a ledger, not a chart: a row per
visit, with the numbers frozen at the close.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local SessionUI = {}
ns.SessionUI = SessionUI

local WIDTH = 440
local TAB_TOP = -28
local TAB_H = 20
local RULE_TOP = -52
local ROW_PAD = 10
local ROW_H = 18
local VISIT_HEAD = 186
local HISTORY_HEAD = 110
local VISIT_ROWS = 8
local HISTORY_ROWS = 9
local FOOTER_H = 56
local EMPTY_H = 200

local COLOR_RED = { 0.98, 0.42, 0.38 }
local COLOR_GREEN = { 0.42, 0.91, 0.55 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_CYAN = { 0.45, 0.86, 1.0 }
local COLOR_DIM = { 0.58, 0.58, 0.62 }
local COLOR_TEXT = { 1, 0.92, 0.78 }

local frame, rule
local tabs = {}
local visitGroup, historyGroup
local visitName, visitMult, visitSub
local visitLabels = {}
local visitValues = {}
local visitNotes = {}
local visitSection, visitHeaders = nil, {}
local historySummary, historySub
local historyLabels = {}
local statusText, scanButton, clearButton, closeButton
local visitRows, historyRows = {}, {}

local view

local function Font(parent, template, point, x, y, width, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", template)
    fs:SetPoint(point, x, y)
    if width then fs:SetWidth(width) end
    if justify then fs:SetJustifyH(justify) end
    fs:SetWordWrap(false)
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
        ns:DB().sessionPoint = { x = left, y = top }
    end
end

local function Place()
    if not frame then return end
    frame:ClearAllPoints()
    local saved = ns:DB().sessionPoint
    if saved and saved.x and saved.y then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
        return
    end

    local anchor = _G.CraftPlanFrame
    if anchor and anchor:IsShown() then
        -- Under the plan, so it does not cover the Market and Profit windows
        -- that already sit above it.
        frame:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", -220, -40)
    end
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

--- A row of text cells, with an item icon on the left when one is given.
-- Cells are { x, width, template, justify }, measured from the row's left edge.
local function CreateRow(parent, index, top, cells, store)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", ROW_PAD, top - (index - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", -ROW_PAD, top - (index - 1) * ROW_H)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(0.35, 0.33, 0.30, 0)

    row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local hover = row:GetHighlightTexture()
    if hover then
        hover:SetAllPoints()
        hover:SetVertexColor(1, 0.88, 0.6, 0.08)
    end

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 1, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.icon:Hide()

    row.text = {}
    for cellIndex, cell in ipairs(cells) do
        local fs = row:CreateFontString(nil, "OVERLAY",
            cell[3] or "GameFontHighlightSmall")
        fs:SetPoint("LEFT", cell[1], 0)
        fs:SetWidth(cell[2])
        fs:SetJustifyH(cell[4] or "LEFT")
        fs:SetWordWrap(false)
        row.text[cellIndex] = fs
    end

    row:SetScript("OnEnter", function(self)
        if not self.tooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        for _, line in ipairs(self.tooltip) do
            GameTooltip:AddLine(line.text, line.r or 0.85, line.g or 0.85,
                line.b or 0.85, true)
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)

    row:Hide()
    store[#store + 1] = row
    return row
end

local function Tip(text, color)
    color = color or COLOR_DIM
    return { text = text, r = color[1], g = color[2], b = color[3] }
end

local function Money(value)
    return (ns.Session and ns.Session.Money) and ns.Session.Money(value)
        or tostring(math.floor(tonumber(value) or 0)) .. "c"
end

--- The six RGB digits a "|cff" escape needs.
local function Hex(color)
    return ("%02x%02x%02x"):format(
        math.floor(color[1] * 255 + 0.5),
        math.floor(color[2] * 255 + 0.5),
        math.floor(color[3] * 255 + 0.5))
end

local function CutPercent(projection)
    return ((projection and projection.cut) or 0) * 100
end

local function Signed(value, color)
    local sign = value >= 0 and "+" or "-"
    return sign .. Money(math.abs(value)), color or (value >= 0 and COLOR_GREEN or COLOR_RED)
end

--------------------------------------------------------------------------------
-- Frame
--------------------------------------------------------------------------------

function SessionUI:Create()
    if frame then return frame end

    frame = CreateFrame("Frame", "CraftPlanSessionFrame", UIParent, "ButtonFrameTemplate")
    frame:SetSize(WIDTH, 400)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(230)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:Hide()

    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, frame)
    end
    if frame.SetTitle then
        pcall(frame.SetTitle, frame, "Craft Plan - Session")
    elseif frame.TitleText then
        frame.TitleText:SetText("Craft Plan - Session")
    end

    local close = ns:AddCloseButton(frame)
    if close then
        close:SetFrameStrata("TOOLTIP")
        close:SetFrameLevel(500)
        close:SetScript("OnClick", function() SessionUI:Close() end)
    end

    local wash = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    wash:SetPoint("TOPLEFT", 6, -26)
    wash:SetPoint("BOTTOMRIGHT", -6, 6)
    wash:SetColorTexture(0.03, 0.03, 0.05, 0.62)

    rule = frame:CreateTexture(nil, "ARTWORK")
    rule:SetPoint("TOPLEFT", 10, RULE_TOP)
    rule:SetPoint("TOPRIGHT", -10, RULE_TOP)
    rule:SetHeight(1)
    rule:SetColorTexture(0.55, 0.51, 0.44, 0.28)

    local dragArea = frame.TitleContainer or frame
    dragArea:EnableMouse(true)
    dragArea:RegisterForDrag("LeftButton")
    dragArea:SetScript("OnDragStart", function() frame:StartMoving() end)
    dragArea:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    -- Tabs -------------------------------------------------------------------
    local defs = {
        { key = "visit", label = "This visit", width = 80 },
        { key = "history", label = "History", width = 66 },
    }
    local offset = 12
    for _, def in ipairs(defs) do
        local tab = CreateFrame("Button", nil, frame)
        tab:SetSize(def.width, TAB_H)
        tab:SetPoint("TOPLEFT", offset, TAB_TOP)
        offset = offset + def.width + 4

        tab.bg = tab:CreateTexture(nil, "BACKGROUND")
        tab.bg:SetAllPoints()
        tab.bg:SetColorTexture(0.12, 0.11, 0.09, 0.85)
        tab.label = Font(tab, "GameFontNormalSmall", "CENTER", 0, 0, def.width - 6, "CENTER")
        tab.label:SetText(def.label)
        tab:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
        local highlight = tab:GetHighlightTexture()
        if highlight then
            highlight:SetAllPoints()
            highlight:SetVertexColor(1, 0.94, 0.78, 0.10)
        end
        tab:SetScript("OnClick", function() SessionUI:SetTab(def.key) end)
        tab:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if def.key == "visit" then
                GameTooltip:AddLine("This visit", 1, 1, 1)
                GameTooltip:AddLine("What has been paid at the auction house since the", 0.8, 0.8, 0.8)
                GameTooltip:AddLine("first purchase, and what the plan returns.", 0.8, 0.8, 0.8)
            else
                GameTooltip:AddLine("Previous visits", 1, 1, 1)
                GameTooltip:AddLine("Every closed auction-house visit, with its spend and", 0.8, 0.8, 0.8)
                GameTooltip:AddLine("the return it was expected to make.", 0.8, 0.8, 0.8)
            end
            GameTooltip:Show()
        end)
        tab:SetScript("OnLeave", function() GameTooltip:Hide() end)
        tabs[def.key] = tab
    end

    -- THIS VISIT -------------------------------------------------------------
    visitGroup = CreateFrame("Frame", nil, frame)
    visitGroup:SetPoint("TOPLEFT", 0, 0)
    visitGroup:SetSize(WIDTH, 400)

    visitName = Font(visitGroup, "GameFontNormalLarge", "TOPLEFT", 14, -60, 300, "LEFT")
    visitMult = Font(visitGroup, "GameFontNormalLarge", "TOPRIGHT", -14, -60, 100, "RIGHT")
    SetColor(visitMult, COLOR_TEXT)

    visitSub = Font(visitGroup, "GameFontHighlightSmall", "TOPLEFT", 14, -78, 410, "LEFT")
    SetColor(visitSub, COLOR_DIM)

    local rows = {
        { key = "spent", label = "CRAFT COST" },
        { key = "receive", label = "WILL RECEIVE" },
        { key = "profit", label = "NET PROFIT" },
    }
    for index, def in ipairs(rows) do
        local y = -100 - (index - 1) * 18
        local label = Font(visitGroup, "GameFontNormalSmall", "TOPLEFT", 14, y, 100, "LEFT")
        label:SetText(def.label)
        SetColor(label, COLOR_DIM)
        visitLabels[index] = label

        visitValues[index] = Font(visitGroup, "GameFontHighlight", "TOPLEFT", 118, y - 1, 180, "LEFT")
        visitNotes[index] = Font(visitGroup, "GameFontHighlightSmall", "TOPRIGHT", -14, y, 130, "RIGHT")
        SetColor(visitNotes[index], COLOR_DIM)
    end

    -- One hit area for the three numbers: they are read together, and the
    -- explanation belongs to all of them.
    local numbersHit = CreateFrame("Button", nil, visitGroup)
    numbersHit:SetPoint("TOPLEFT", 10, -94)
    numbersHit:SetSize(424, 56)
    numbersHit:SetScript("OnEnter", function(self)
        if not view then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("This visit", 1, 1, 1)
        if view.name then
            GameTooltip:AddLine(view.name, COLOR_TEXT[1], COLOR_TEXT[2], COLOR_TEXT[3])
        end
        for _, line in ipairs(ns.Session:TooltipLines(view)) do
            GameTooltip:AddLine(line, 0.85, 0.85, 0.85, true)
        end
        GameTooltip:Show()
    end)
    numbersHit:SetScript("OnLeave", function() GameTooltip:Hide() end)

    visitSection = Font(visitGroup, "GameFontNormalSmall", "TOPLEFT", 14, -158, 240, "LEFT")
    visitSection:SetText("BOUGHT THIS VISIT")
    SetColor(visitSection, COLOR_TEXT)

    local visitColumns = {
        { "REAGENT", 24, 210, nil, "LEFT" },
        { "QTY", 240, 60, nil, "RIGHT" },
        { "PAID", 310, 100, nil, "RIGHT" },
    }
    for _, column in ipairs(visitColumns) do
        local label = Font(visitGroup, "GameFontNormalSmall", "TOPLEFT",
            column[2] + ROW_PAD, -172, column[3], column[5])
        label:SetText(column[1])
        SetColor(label, COLOR_DIM)
        visitHeaders[#visitHeaders + 1] = label
    end

    local cells = {
        { 24, 210, "GameFontHighlightSmall", "LEFT" },
        { 240, 60, "GameFontHighlightSmall", "RIGHT" },
        { 310, 100, "GameFontHighlightSmall", "RIGHT" },
    }
    for index = 1, VISIT_ROWS do
        CreateRow(visitGroup, index, -VISIT_HEAD, cells, visitRows)
    end

    -- HISTORY ---------------------------------------------------------------
    historyGroup = CreateFrame("Frame", nil, frame)
    historyGroup:SetPoint("TOPLEFT", 0, 0)
    historyGroup:SetSize(WIDTH, 400)

    historySummary = Font(historyGroup, "GameFontNormal", "TOPLEFT", 14, -60, 414, "LEFT")
    historySub = Font(historyGroup, "GameFontHighlightSmall", "TOPLEFT", 14, -78, 414, "LEFT")
    SetColor(historySub, COLOR_DIM)

    local historyColumns = {
        { "WHEN", 4, 52, "LEFT" },
        { "RECIPE", 60, 113, "LEFT" },
        { "CRAFTS", 175, 49, "RIGHT" },
        { "COST", 226, 60, "RIGHT" },
        { "RETURN", 288, 62, "RIGHT" },
        { "PROFIT", 352, 65, "RIGHT" },
    }
    for _, column in ipairs(historyColumns) do
        local label = Font(historyGroup, "GameFontNormalSmall", "TOPLEFT",
            column[2] + ROW_PAD, -96, column[3], column[4])
        label:SetText(column[1])
        SetColor(label, COLOR_DIM)
        historyLabels[#historyLabels + 1] = label
    end

    local historyCells = {
        { 4, 52, "GameFontHighlightSmall", "LEFT" },
        { 60, 113, "GameFontHighlightSmall", "LEFT" },
        { 175, 49, "GameFontHighlightSmall", "RIGHT" },
        { 226, 60, "GameFontHighlightSmall", "RIGHT" },
        { 288, 62, "GameFontHighlightSmall", "RIGHT" },
        { 352, 65, "GameFontHighlightSmall", "RIGHT" },
    }
    for index = 1, HISTORY_ROWS do
        CreateRow(historyGroup, index, -HISTORY_HEAD, historyCells, historyRows)
    end

    -- Footer -----------------------------------------------------------------
    statusText = Font(frame, "GameFontHighlightSmall", "BOTTOMLEFT", 12, 34, 300, "LEFT")
    SetColor(statusText, COLOR_DIM)

    scanButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    scanButton:SetSize(100, 22)
    scanButton:SetPoint("BOTTOMLEFT", 10, 8)
    scanButton:SetText("Scan prices")
    scanButton:SetScript("OnClick", function() SessionUI:ScanPrices() end)
    scanButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Scan the auction house", 1, 1, 1)
        GameTooltip:AddLine("Prices the reagents, the crafted item and its", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("disenchant materials, so the return is current.", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    scanButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    clearButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    clearButton:SetSize(100, 22)
    clearButton:SetPoint("BOTTOMLEFT", 10, 8)
    clearButton:SetText("Clear history")
    clearButton:SetScript("OnClick", function()
        ns.Session:ClearHistory()
        SessionUI:Refresh()
    end)
    clearButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Clear the session history", 1, 1, 1)
        GameTooltip:AddLine("Forgets every filed visit. The visit in progress", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("and the plan are not touched.", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    clearButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
    clearButton:Hide()

    closeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    closeButton:SetSize(60, 22)
    closeButton:SetPoint("BOTTOMRIGHT", -10, 8)
    closeButton:SetText("Close")
    closeButton:SetScript("OnClick", function() SessionUI:Close() end)

    -- The visit tab is the one that is useful while the auction house is open.
    self:PaintTabs()

    if type(UISpecialFrames) == "table" then
        for _, name in ipairs(UISpecialFrames) do
            if name == "CraftPlanSessionFrame" then return frame end
        end
        UISpecialFrames[#UISpecialFrames + 1] = "CraftPlanSessionFrame"
    end

    return frame
end

--------------------------------------------------------------------------------
-- Tabs
--------------------------------------------------------------------------------

function SessionUI:Tab()
    local tab = ns:DB().sessionTab
    if tab ~= "visit" and tab ~= "history" then
        -- A player who has just bought something wants the visit; someone with
        -- nothing in progress wants the ledger.
        tab = ns.Session:Active() and "visit" or "history"
    end
    return tab
end

function SessionUI:SetTab(key)
    ns:DB().sessionTab = key
    self:PaintTabs()
    self:Refresh()
end

function SessionUI:PaintTabs()
    local active = self:Tab()
    for key, tab in pairs(tabs) do
        if key == active then
            tab.bg:SetColorTexture(0.30, 0.46, 0.60, 0.95)
            tab.label:SetTextColor(1, 0.98, 0.90)
        else
            tab.bg:SetColorTexture(0.12, 0.11, 0.09, 0.85)
            tab.label:SetTextColor(0.70, 0.68, 0.62)
        end
    end
end

--------------------------------------------------------------------------------
-- This visit
--------------------------------------------------------------------------------

function SessionUI:Status(text, color)
    if statusText then
        statusText:SetText(text or "")
        SetColor(statusText, color or COLOR_DIM)
    end
end

local function HideRows(list)
    for _, row in ipairs(list) do
        row.tooltip = nil
        row:Hide()
    end
end

function SessionUI:PaintVisit()
    local visit = ns.Session:Current()
    view = visit

    if not visit then
        visitName:SetText("Nothing bought yet")
        SetColor(visitName, COLOR_DIM)
        visitMult:SetText("")
        visitSub:SetText("Your first purchase at the auction house starts the visit.")
        SetColor(visitSub, COLOR_DIM)
        for index = 1, 3 do
            visitValues[index]:SetText("--")
            SetColor(visitValues[index], COLOR_DIM)
            visitNotes[index]:SetText("")
        end
        visitSection:Hide()
        for _, label in ipairs(visitHeaders) do label:Hide() end
        HideRows(visitRows)
        self:Status("Buy a reagent and the spend is booked here.", COLOR_DIM)
        scanButton:Show()
        scanButton:Disable()
        clearButton:Hide()
        frame:SetHeight(EMPTY_H)
        return
    end

    visitName:SetText(visit.name or "No plan selected")
    SetColor(visitName, visit.name and COLOR_TEXT or COLOR_DIM)
    visitMult:SetText(visit.bill and ("x%d"):format(visit.bill.crafts) or "")

    local sub = ("Started %s  -  %s ago  -  %d purchase%s"):format(
        ns.Session.ClockText(visit.startedAt), ns:AgeText(visit.duration),
        visit.count, visit.count == 1 and "" or "s")
    if not visit.matches then
        sub = sub .. "  -  plan changed since the first purchase"
    end
    local batch = visit.projection and visit.projection.crafts or visit.batch
    if visit.bill and batch == 0 then
        sub = sub .. "  -  not enough bought for one craft yet"
    elseif visit.bill and batch and batch < visit.bill.crafts then
        sub = sub .. ("  -  bought for %d of %d crafts"):format(batch, visit.bill.crafts)
    end
    visitSub:SetText(sub)

    -- SPENT
    visitValues[1]:SetText(ns.Session:CostText(visit))
    SetColor(visitValues[1], COLOR_TEXT)
    local note = visit.count == 1 and "1 purchase" or ("%d purchases"):format(visit.count)
    if visit.cost then note = "AH paid " .. ns.Session:SpentText(visit) end
    if visit.unpriced > 0 then
        note = note .. ("  -  %d unpriced"):format(visit.unpriced)
    end
    visitNotes[1]:SetText(note)
    SetColor(visitNotes[1], (visit.unpriced or 0) > 0 and COLOR_AMBER or COLOR_DIM)

    -- WILL RECEIVE
    local projection = visit.projection
    if projection then
        visitValues[2]:SetText((projection.uncertain and "~" or "") .. Money(projection.receive))
        SetColor(visitValues[2], COLOR_CYAN)
        visitNotes[2]:SetText(("%s, %g%% cut"):format(
            projection.route == "disenchant" and "disenchant" or "sell",
            CutPercent(projection)))
        SetColor(visitNotes[2], projection.uncertain and COLOR_AMBER or COLOR_DIM)
    else
        visitValues[2]:SetText("--")
        SetColor(visitValues[2], COLOR_DIM)
        if not visit.bill then
            visitNotes[2]:SetText("no plan")
        elseif visit.matches == false then
            visitNotes[2]:SetText("recipe changed")
        elseif visit.batch == 0 then
            visitNotes[2]:SetText("not enough for a craft")
        else
            visitNotes[2]:SetText("no price yet - scan")
        end
        SetColor(visitNotes[2], COLOR_DIM)
    end

    -- CASH PROFIT
    if visit.profit then
        local text, color = Signed(visit.profit)
        visitValues[3]:SetText(text)
        SetColor(visitValues[3], color)
        visitNotes[3]:SetText("return minus craft cost")
    else
        visitValues[3]:SetText("--")
        SetColor(visitValues[3], COLOR_DIM)
        visitNotes[3]:SetText("")
    end

    -- Purchases -------------------------------------------------------------
    visitSection:Show()
    for _, label in ipairs(visitHeaders) do label:Show() end
    local list = ns.Session:Purchases(visit)
    local shown = 0
    for index = 1, VISIT_ROWS do
        local line = list[index]
        local row = visitRows[index]
        if line then
            row.icon:SetTexture(ns:ItemIcon(line.itemID))
            row.icon:Show()
            row.text[1]:SetText(ns:ItemName(line.itemID))
            SetColor(row.text[1], COLOR_TEXT)
            row.text[2]:SetText(("x%d"):format(line.quantity))
            SetColor(row.text[2], COLOR_DIM)
            if line.copper then
                row.text[3]:SetText((line.estimate and "~" or "") .. Money(line.copper))
                SetColor(row.text[3], line.estimate and COLOR_AMBER or COLOR_TEXT)
            else
                row.text[3]:SetText("?")
                SetColor(row.text[3], COLOR_AMBER)
            end

            row.tooltip = {
                Tip(ns:ItemName(line.itemID), COLOR_TEXT),
            }
            row.tooltip[#row.tooltip + 1] = Tip(("Quantity  x%d"):format(line.quantity))
            row.tooltip[#row.tooltip + 1] = Tip(("Paid      %s"):format(
                line.copper and Money(line.copper) or "price unknown"))
            if line.copper and line.quantity > 0 then
                row.tooltip[#row.tooltip + 1] = Tip(("Unit      %s"):format(
                    Money(line.copper / line.quantity)))
            end
            row.tooltip[#row.tooltip + 1] = Tip(("At        %s"):format(
                ns.Session.ClockText(line.at)))
            if line.estimate then
                row.tooltip[#row.tooltip + 1] = Tip(
                    "Estimated from the price book - the purchase carried no quote.", COLOR_AMBER)
            end

            if index % 2 == 0 then
                row.bg:SetColorTexture(0.35, 0.33, 0.30, 0.06)
            else
                row.bg:SetColorTexture(0.35, 0.33, 0.30, 0)
            end
            row:Show()
            shown = shown + 1
        else
            row.tooltip = nil
            row:Hide()
        end
    end

    local hidden = #list - shown
    if hidden > 0 then
        visitSection:SetText(("BOUGHT THIS VISIT  -  %d more"):format(hidden))
    else
        visitSection:SetText("BOUGHT THIS VISIT")
    end

    if ns.Price and ns.Price.scanning then
        self:Status("Scanning prices...", COLOR_AMBER)
    elseif (visit.unpriced or 0) > 0 then
        self:Status("Some purchases had no quote; their price is an estimate.", COLOR_AMBER)
    else
        self:Status("Closed visits are filed in History.", COLOR_DIM)
    end

    scanButton:Show()
    if ns.Auction and ns.Auction:IsOpen() and visit.bill then
        scanButton:Enable()
    else
        scanButton:Disable()
    end
    clearButton:Hide()

    frame:SetHeight(VISIT_HEAD + math.max(shown, 1) * ROW_H + FOOTER_H)
end

--------------------------------------------------------------------------------
-- History
--------------------------------------------------------------------------------

local function HistoryTooltip(entry)
    local lines = {}
    local when = ns.Session.WhenText(entry.endedAt)
    lines[#lines + 1] = Tip(("Visit %s"):format(when), COLOR_TEXT)
    if entry.name then
        lines[#lines + 1] = Tip(entry.name, COLOR_TEXT)
    else
        lines[#lines + 1] = Tip("No plan was selected", COLOR_DIM)
    end
    if entry.crafts then
        if entry.planCrafts and entry.planCrafts ~= entry.crafts then
            lines[#lines + 1] = Tip(("%d of the plan's %d crafts  -  %d items"):format(
                entry.crafts, entry.planCrafts, entry.outputCount or 0))
        else
            lines[#lines + 1] = Tip(("%d crafts  -  %d items"):format(
                entry.crafts, entry.outputCount or 0))
        end
    end
    lines[#lines + 1] = Tip(("AH paid    %s"):format(ns.Session:SpentText(entry)))
    local cost = ns.Session:Cost(entry)
    if entry.cost then
        for _, line in ipairs(entry.cost.supplies) do
            local value = (line.paid or 0) + line.copper * (1 - (line.bought or 0) / line.quantity)
            lines[#lines + 1] = Tip(("Vendor   %dx %s  %s%s"):format(line.quantity,
                ns:ItemName(line.itemID), line.bought == line.quantity and "" or "~", Money(value)))
        end
        lines[#lines + 1] = Tip("Craft cost    " .. ns.Session:CostText(entry))
    elseif not entry.accountingVersion then
        lines[#lines + 1] = Tip("Older visit. Only AH payments were recorded.", COLOR_AMBER)
        if entry.receive and (entry.unpriced or 0) == 0 then
            lines[#lines + 1] = Tip("Cash after AH payment    " .. Signed(entry.receive - entry.spend))
        end
    end
    if entry.reason == "reload" then
        lines[#lines + 1] = Tip("Ended by a UI reload", COLOR_AMBER)
    end
    if entry.unpriced and entry.unpriced > 0 then
        lines[#lines + 1] = Tip(("         %d purchase%s unpriced"):format(
            entry.unpriced, entry.unpriced == 1 and "" or "s"), COLOR_AMBER)
    end
    if entry.receive then
        lines[#lines + 1] = Tip(("Returns  %s%s"):format(
            entry.uncertain and "~" or "", Money(entry.receive)))
        if entry.gross then
            lines[#lines + 1] = Tip(("         %s before the %g%% cut"):format(
                Money(entry.gross), (entry.cut or 0) * 100))
        end
        if cost then
            local profit = entry.receive - cost
            lines[#lines + 1] = Tip(("Net profit    %s%s%s"):format(
                profit >= 0 and "+" or "-", Money(math.abs(profit)),
                cost > 0 and (" (%.2f%% ROI)"):format(100 * profit / cost) or ""),
                profit >= 0 and COLOR_GREEN or COLOR_RED)
        end
    else
        lines[#lines + 1] = Tip("Returns  unknown", COLOR_AMBER)
    end
    if entry.materials and not entry.cost then
        lines[#lines + 1] = Tip(("Materials %s at that visit's prices"):format(
            Money(entry.materials)))
    end
    if entry.purchases and #entry.purchases > 0 then
        lines[#lines + 1] = Tip(" ")
        lines[#lines + 1] = Tip("Purchases", COLOR_TEXT)
        for index, line in ipairs(entry.purchases) do
            if index > 6 then break end
            lines[#lines + 1] = Tip(("  %dx %s  %s"):format(line.quantity,
                ns:ItemName(line.itemID),
                line.copper and ((line.estimate and "~" or "") .. ns:Money(line.copper)) or "?"))
            if line.planned then
                lines[#lines + 1] = Tip("  Scan estimate " .. ns:Money(line.planned))
            end
        end
        local more = (entry.more or 0) + math.max(0, #entry.purchases - 6)
        if more > 0 then lines[#lines + 1] = Tip(("  and %d more"):format(more)) end
    end
    return lines
end

function SessionUI:PaintHistory()
    view = nil
    local history = ns.Session:History()
    local totals = ns.Session:HistoryTotals()

    if totals.count == 0 then
        historySummary:SetText("No previous visits")
        SetColor(historySummary, COLOR_DIM)
        historySub:SetText("Close the auction house and this visit is filed here.")
        SetColor(historySub, COLOR_DIM)
        HideRows(historyRows)
        for _, label in ipairs(historyLabels) do label:Hide() end
        self:Status("History is kept for 120 days, 40 visits.", COLOR_DIM)
        scanButton:Hide()
        clearButton:Hide()
        frame:SetHeight(EMPTY_H)
        return
    end

    local words = ("%d visit%s"):format(totals.count, totals.count == 1 and "" or "s")
    local cashColor = totals.profit >= 0 and COLOR_GREEN or COLOR_RED
    historySummary:SetText(("%s  -  cost %s  -  return %s  -  |cff%s%s%s|r"):format(
        words, Money(totals.spend), Money(totals.receive), Hex(cashColor),
        totals.profit >= 0 and "+" or "-", Money(math.abs(totals.profit))))
    SetColor(historySummary, COLOR_TEXT)
    historySub:SetText(("%d of %d visits priced  -  newest first"):format(
        totals.priced, totals.count))
    SetColor(historySub, COLOR_DIM)

    for _, label in ipairs(historyLabels) do label:Show() end

    local count = #history
    local shown = 0
    for index = 1, HISTORY_ROWS do
        local entry = history[count - index + 1]
        local row = historyRows[index]
        if entry then
            local data = entry
            -- The first purchase stands in for the visit when no plan was open.
            local icon = entry.outputItemID
                or (entry.purchases and entry.purchases[1] and entry.purchases[1].itemID)
            if icon then
                row.icon:SetTexture(ns:ItemIcon(icon))
                row.icon:Show()
            else
                row.icon:Hide()
            end

            row.text[1]:SetText(ns.Session.WhenText(entry.endedAt))
            SetColor(row.text[1], COLOR_DIM)

            local name = entry.name or "No plan"
            local label = name
            if #label > 30 then label = label:sub(1, 29) .. "." end
            row.text[2]:SetText(label)
            SetColor(row.text[2], entry.name and COLOR_TEXT or COLOR_DIM)

            if entry.crafts and entry.planCrafts and entry.planCrafts ~= entry.crafts then
                row.text[3]:SetText(("%d/%d"):format(entry.crafts, entry.planCrafts))
            else
                row.text[3]:SetText(entry.crafts and tostring(entry.crafts) or "-")
            end
            SetColor(row.text[3], COLOR_DIM)

            local cost = ns.Session:Cost(entry)
            row.text[4]:SetText(ns.Session:CostText(entry))
            SetColor(row.text[4], COLOR_TEXT)

            if entry.receive then
                row.text[5]:SetText((entry.uncertain and "~" or "") .. Money(entry.receive))
                SetColor(row.text[5], COLOR_CYAN)
                if not cost then
                    row.text[6]:SetText("?")
                    SetColor(row.text[6], COLOR_AMBER)
                else
                    local text, color = Signed(entry.receive - cost)
                    row.text[6]:SetText(text)
                    SetColor(row.text[6], color)
                end
            else
                row.text[5]:SetText("-")
                SetColor(row.text[5], COLOR_DIM)
                row.text[6]:SetText("-")
                SetColor(row.text[6], COLOR_DIM)
            end

            row.tooltip = HistoryTooltip(data)

            if index % 2 == 0 then
                row.bg:SetColorTexture(0.35, 0.33, 0.30, 0.06)
            else
                row.bg:SetColorTexture(0.35, 0.33, 0.30, 0)
            end
            row:Show()
            shown = shown + 1
        else
            row.tooltip = nil
            row:Hide()
        end
    end

    local oldest = history[1]
    local hidden = count - shown
    local status
    if hidden > 0 then
        status = ("%d older visit%s not shown - kept for 120 days"):format(
            hidden, hidden == 1 and "" or "s")
    elseif oldest and oldest.endedAt then
        status = ("Oldest visit %s  -  history is kept for 120 days"):format(
            ns.Session.WhenText(oldest.endedAt))
    else
        status = "History is kept for 120 days"
    end
    self:Status(status, COLOR_DIM)

    scanButton:Hide()
    clearButton:Show()
    frame:SetHeight(HISTORY_HEAD + math.max(shown, 1) * ROW_H + FOOTER_H)
end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

function SessionUI:Refresh()
    if not frame or not frame:IsShown() then return end

    local tab = self:Tab()
    self:PaintTabs()
    if tab == "history" then
        visitGroup:Hide()
        historyGroup:Show()
        self:PaintHistory()
    else
        historyGroup:Hide()
        visitGroup:Show()
        self:PaintVisit()
    end
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

function SessionUI:ScanPrices()
    local bill = ns.Session:Bill()
    if not bill then
        self:Status("Pick a recipe first.", COLOR_AMBER)
        return
    end
    if not (ns.Auction and ns.Auction:IsOpen()) then
        self:Status("Open the auction house first - prices come from it.", COLOR_AMBER)
        return
    end
    if ns.Market and ns.Market.ScanBill then
        ns.Market:ScanBill(bill, true, false)
        self:Status("Scanning prices...", COLOR_AMBER)
        return
    end
    if ns.UI and ns.UI.ScanPrices then ns.UI:ScanPrices(true, false) end
end

--------------------------------------------------------------------------------
-- Show / hide
--------------------------------------------------------------------------------

function SessionUI:Close()
    if frame then frame:Hide() end
    GameTooltip:Hide()
end

function SessionUI:Toggle(tab)
    self:Create()
    if frame:IsShown() and not tab then
        self:Close()
        return
    end
    if tab then ns:DB().sessionTab = tab end
    -- A new frame has no anchor until Place restores the saved position.
    Place()
    frame:Show()
    self:Refresh()
end

function SessionUI:IsShown()
    return frame ~= nil and frame:IsShown()
end
