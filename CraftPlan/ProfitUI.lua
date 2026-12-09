--[[----------------------------------------------------------------------------
CraftPlan - profit window.

A plain reading of the two ways to cash out a batch:

    sell the crafted item, or disenchant it and sell the materials.

Both use the current base posting prices after the auction house cut. Materials
are valued across the reagent listings. Cash includes any required stack buyout.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local ProfitUI = {}
ns.ProfitUI = ProfitUI

local WIDTH = 440
local HEADER_H = 212
local ROW_H = 20
local MAX_ROWS = 7
local FOOTER_H = 58

local frame
local itemName, subText, costText, cutText
local sellNetText, sellProfitText, sellNoteText
local deNetText, deProfitText, deSourceText
local bestCraftsText, ceilingText, bestText, noteText, statusText
local ceilingCheck, ceilingGoldBox, ceilingSilverBox, ceilingHit
local rows = {}
local scanButton, marketButton, useBestButton

local COLOR_RED = { 0.98, 0.42, 0.38 }
local COLOR_GREEN = { 0.42, 0.91, 0.55 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_CYAN = { 0.45, 0.86, 1.0 }
local COLOR_DIM = { 0.58, 0.58, 0.62 }
local COLOR_TEXT = { 1, 0.92, 0.78 }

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
        ns:DB().profitPoint = { x = left, y = top }
    end
end

local function Place()
    if not frame then return end
    frame:ClearAllPoints()
    local saved = ns:DB().profitPoint
    if saved and saved.x and saved.y then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
        return
    end
    local anchor = _G.CraftPlanFrame
    if anchor and anchor:IsShown() then
        frame:SetPoint("BOTTOMRIGHT", anchor, "TOPLEFT", 0, 6)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", -200, 20)
    end
end

local function CreateRow(index)
    local row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 10, -HEADER_H - (index - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", -10, -HEADER_H - (index - 1) * ROW_H)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()

    row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local hover = row:GetHighlightTexture()
    if hover then
        hover:SetAllPoints()
        hover:SetVertexColor(1, 0.88, 0.6, 0.08)
    end

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 2, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.name = Font(row, "GameFontHighlightSmall", "LEFT", 24, 0, 120, "LEFT")
    row.chance = Font(row, "GameFontHighlightSmall", "LEFT", 148, 0, 48, "RIGHT")
    row.per = Font(row, "GameFontHighlightSmall", "LEFT", 200, 0, 44, "RIGHT")
    row.qty = Font(row, "GameFontHighlightSmall", "LEFT", 248, 0, 44, "RIGHT")
    row.value = Font(row, "GameFontHighlightSmall", "LEFT", 300, 0, 58, "RIGHT")
    row.unit = Font(row, "GameFontHighlightSmall", "LEFT", 362, 0, 58, "RIGHT")

    row:SetScript("OnEnter", function(self)
        local data = self.data
        if not data then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if not pcall(GameTooltip.SetItemByID, GameTooltip, data.itemID) then
            GameTooltip:AddLine(ns:ItemName(data.itemID), 1, 1, 1)
        end
        GameTooltip:AddLine(" ")
        if data.chance then
            GameTooltip:AddDoubleLine("Table chance",
                ("%.1f%%"):format(data.chance), 0.8, 0.8, 0.8, 0.85, 0.85, 0.85)
        end
        if data.qtyMin and data.qtyMax then
            GameTooltip:AddDoubleLine("Table range",
                ("%d-%d"):format(data.qtyMin, data.qtyMax),
                0.8, 0.8, 0.8, 0.85, 0.85, 0.85)
        end
        if data.splits and #data.splits > 1 then
            GameTooltip:AddLine("Quantity odds", 0.8, 0.8, 0.8)
            for _, split in ipairs(data.splits) do
                GameTooltip:AddDoubleLine(("  x%d"):format(split.qty),
                    ("%.1f%%"):format(split.chance), 0.78, 0.78, 0.78,
                    0.75, 0.75, 0.75)
            end
        end
        GameTooltip:AddDoubleLine("Per disenchant",
            ("%.2f"):format(data.perItem or 0), 0.8, 0.8, 0.8, 0.85, 0.85, 0.85)
        GameTooltip:AddDoubleLine("For the batch",
            ("%.1f"):format(data.quantity or 0), 0.8, 0.8, 0.8, 0.85, 0.85, 0.85)
        if data.unit then
            GameTooltip:AddDoubleLine("Unit value", ns.Market:Money(data.unit),
                0.8, 0.8, 0.8, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
        end
        if data.value then
            GameTooltip:AddDoubleLine("Batch value", ns.Market:Money(data.value),
                0.8, 0.8, 0.8, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
            GameTooltip:AddDoubleLine("After cut",
                ns.Market:Money(data.value * (1 - ns.Profit:GetCut())),
                0.8, 0.8, 0.8, 0.85, 0.85, 0.85)
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)

    row:Hide()
    rows[index] = row
    return row
end

function ProfitUI:Create()
    if frame then return frame end

    frame = CreateFrame("Frame", "CraftPlanProfitFrame", UIParent, "ButtonFrameTemplate")
    frame:SetSize(WIDTH, 400)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(225)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:Hide()

    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, frame)
    end
    if frame.SetTitle then
        pcall(frame.SetTitle, frame, "Craft Plan - Profit")
    elseif frame.TitleText then
        frame.TitleText:SetText("Craft Plan - Profit")
    end
    local close = ns:AddCloseButton(frame)
    if close then
        close:SetFrameStrata("TOOLTIP")
        close:SetFrameLevel(500)
    end

    local wash = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    wash:SetPoint("TOPLEFT", 6, -26)
    wash:SetPoint("BOTTOMRIGHT", -6, 6)
    wash:SetColorTexture(0.03, 0.03, 0.05, 0.62)

    local dragArea = frame.TitleContainer or frame
    dragArea:EnableMouse(true)
    dragArea:RegisterForDrag("LeftButton")
    dragArea:SetScript("OnDragStart", function() frame:StartMoving() end)
    dragArea:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    itemName = Font(frame, "GameFontNormalLarge", "TOPLEFT", 12, -30, 300, "LEFT")
    subText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -48, 330, "LEFT")
    SetColor(subText, COLOR_DIM)

    cutText = Font(frame, "GameFontHighlightSmall", "TOPRIGHT", -14, -48, 100, "RIGHT")
    SetColor(cutText, COLOR_DIM)

    costText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -68, 410, "LEFT")
    SetColor(costText, COLOR_TEXT)

    -- SELL -------------------------------------------------------------------
    local sellLabel = Font(frame, "GameFontNormalSmall", "TOPLEFT", 12, -86, 80, "LEFT")
    sellLabel:SetText("SELL")
    SetColor(sellLabel, COLOR_CYAN)

    sellNetText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 52, -86, 230, "LEFT")
    sellProfitText = Font(frame, "GameFontHighlightSmall", "TOPRIGHT", -12, -86, 140, "RIGHT")
    sellNoteText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 52, -100, 360, "LEFT")
    SetColor(sellNoteText, COLOR_DIM)

    -- DISENCHANT -------------------------------------------------------------
    local deLabel = Font(frame, "GameFontNormalSmall", "TOPLEFT", 12, -118, 90, "LEFT")
    deLabel:SetText("DISENCHANT")
    SetColor(deLabel, COLOR_CYAN)

    deNetText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 90, -118, 190, "LEFT")
    deProfitText = Font(frame, "GameFontHighlightSmall", "TOPRIGHT", -12, -118, 140, "RIGHT")
    deSourceText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 52, -132, 360, "LEFT")
    SetColor(deSourceText, COLOR_DIM)

    -- The answer to "how many should I craft?" sits above the material table.
    bestCraftsText = Font(frame, "GameFontNormal", "TOPLEFT", 12, -150, 410, "LEFT")
    bestCraftsText:SetText("")

    local bestCraftsHit = CreateFrame("Button", nil, frame)
    bestCraftsHit:SetPoint("TOPLEFT", 12, -150)
    bestCraftsHit:SetSize(410, 15)
    bestCraftsHit:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Best batch at current prices", 1, 1, 1)
        local best = ProfitUI.bestCrafts
        if best then
            GameTooltip:AddLine(("The optimizer recommends %d crafts for %s%s."):format(
                best.crafts,
                best.profit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(best.profit))), 0.85, 0.85, 0.85, true)
            if best.materialCap then
                GameTooltip:AddLine(("Listed and held reagents support %d crafts."):format(
                    best.materialCap), 0.75, 0.75, 0.75, true)
            end
            if best.materialPartial then
                GameTooltip:AddLine("Held inputs beyond the visible listings use the last reagent price.",
                    0.95, 0.75, 0.35, true)
            end
            if best.crafts >= (best.panelCap or 999) then
                GameTooltip:AddLine("The panel caps the plan at 999 crafts.",
                    0.85, 0.65, 0.35, true)
            end
            if best.scanCapped then
                GameTooltip:AddLine("The scan stopped before the end of some listings; the supply cap may be higher.",
                    0.85, 0.65, 0.35, true)
            end
            if best.stale and best.oldestAge then
                GameTooltip:AddLine(("Prices are %s old; scan again."):format(
                    ns:AgeText(best.oldestAge)), 0.95, 0.65, 0.35, true)
            end
            if best.cashCost then
                GameTooltip:AddLine(("Missing materials cost %s."):format(
                    ns.Market:Money(best.cashCost)), 0.75, 0.75, 0.75, true)
            end
            if best.gold then
                GameTooltip:AddLine(("You have %s."):format(
                    ns.Market:Money(best.gold)), 0.75, 0.75, 0.75, true)
            end
            if best.unrestricted then
                local limit = best.cappedBy == "ceiling" and "your ceiling" or "your gold"
                GameTooltip:AddLine(("Best overall would be %d crafts, but it needs %s; showing the best within %s."):format(
                    best.unrestricted.crafts, ns.Market:Money(best.unrestricted.cashCost), limit),
                    0.95, 0.75, 0.35, true)
            end
            GameTooltip:AddLine("Click to use this craft count.", 0.55, 0.9, 1)
        else
            GameTooltip:AddLine(ProfitUI.bestReason or "Not enough prices yet.",
                0.7, 0.7, 0.7, true)
        end
        GameTooltip:Show()
    end)
    bestCraftsHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bestCraftsHit:SetScript("OnClick", function()
        if ProfitUI.bestCrafts then
            ns:SetQuantity(ProfitUI.bestCrafts.crafts)
        end
    end)

    -- Spend ceiling ------------------------------------------------------------
    -- Optional: enter a gold/silver cap, and the window also offers the largest
    -- batch that spends the most of it without going over.
    ceilingText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -166, 410, "LEFT")
    ceilingText:SetText("SPEND CEILING: off")
    SetColor(ceilingText, COLOR_DIM)

    ceilingHit = CreateFrame("Button", nil, frame)
    ceilingHit:SetPoint("TOPLEFT", 12, -166)
    ceilingHit:SetSize(410, 14)
    ceilingHit:SetScript("OnEnter", function(self)
        local batch = ProfitUI.spendCrafts
        if not batch then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Most for your ceiling", 1, 1, 1)
        GameTooltip:AddLine(("The largest batch whose missing materials cost no more than %s."):format(
            ns.Market:Money(ns:DB().ceilingCopper or 0)), 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine(("Use %d crafts: %s%s %s, cash %s."):format(
            batch.crafts, batch.route == "disenchant" and "DE" or "Sell",
            batch.profit >= 0 and "+" or "-", ns.Market:Money(math.abs(batch.profit)),
            ns.Market:Money(batch.cashCost)), 0.85, 0.85, 0.85, true)
        if batch.profit < 0 then
            GameTooltip:AddLine("That batch loses money; the profit best still fits the ceiling.",
                0.95, 0.75, 0.35, true)
        end
        GameTooltip:AddLine("Click to set the plan to this craft count.", 0.55, 0.9, 1)
        GameTooltip:Show()
    end)
    ceilingHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    ceilingHit:SetScript("OnClick", function()
        if ProfitUI.spendCrafts then
            ns:SetQuantity(ProfitUI.spendCrafts.crafts)
        end
    end)
    ceilingHit:Hide()

    ceilingCheck = CreateFrame("Button", nil, frame)
    ceilingCheck:SetSize(86, 16)
    ceilingCheck:SetPoint("TOPLEFT", 12, -181)

    local ceilingEdge = ceilingCheck:CreateTexture(nil, "ARTWORK")
    ceilingEdge:SetSize(14, 14)
    ceilingEdge:SetPoint("LEFT", 0, 0)
    ceilingEdge:SetColorTexture(0.55, 0.51, 0.44, 0.95)
    local ceilingFill = ceilingCheck:CreateTexture(nil, "ARTWORK", nil, 1)
    ceilingFill:SetSize(12, 12)
    ceilingFill:SetPoint("CENTER", ceilingEdge, "CENTER", 0, 0)
    ceilingFill:SetColorTexture(0.05, 0.05, 0.07, 1)
    ceilingCheck.tick = ceilingCheck:CreateTexture(nil, "OVERLAY")
    ceilingCheck.tick:SetSize(14, 14)
    ceilingCheck.tick:SetPoint("CENTER", ceilingEdge, "CENTER", 0, 0)
    ceilingCheck.tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    ceilingCheck.label = Font(ceilingCheck, "GameFontHighlightSmall", "LEFT", 20, 0, 66, "LEFT")
    ceilingCheck.label:SetText("Ceiling")
    ceilingCheck:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local ceilingHover = ceilingCheck:GetHighlightTexture()
    if ceilingHover then
        ceilingHover:SetAllPoints()
        ceilingHover:SetVertexColor(1, 0.88, 0.6, 0.10)
    end
    ceilingCheck:SetScript("OnClick", function()
        local db = ns:DB()
        db.ceilingOn = not db.ceilingOn
        if db.ceilingOn and (tonumber(db.ceilingCopper) or 0) <= 0 then
            db.ceilingCopper = ns.Profit:PlayerGold() or 0
        end
        ProfitUI:Refresh()
    end)
    ceilingCheck:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Spend ceiling", 1, 1, 1)
        GameTooltip:AddLine("Cap the batch at a gold amount. The profit best stays", 0.85, 0.85, 0.85)
        GameTooltip:AddLine("under it, and the line above offers the largest batch", 0.85, 0.85, 0.85)
        GameTooltip:AddLine("that fits, even when a bigger one would earn less.", 0.85, 0.85, 0.85)
        GameTooltip:Show()
    end)
    ceilingCheck:SetScript("OnLeave", function() GameTooltip:Hide() end)

    ceilingGoldBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    ceilingGoldBox:SetSize(52, 20)
    ceilingGoldBox:SetPoint("TOPLEFT", 104, -180)
    ceilingGoldBox:SetAutoFocus(false)
    ceilingGoldBox:SetNumeric(true)
    ceilingGoldBox:SetMaxLetters(7)
    ceilingGoldBox:SetJustifyH("RIGHT")

    local ceilingGoldLabel = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 158, -182, 12, "LEFT")
    ceilingGoldLabel:SetText("g")
    SetColor(ceilingGoldLabel, COLOR_DIM)

    ceilingSilverBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    ceilingSilverBox:SetSize(36, 20)
    ceilingSilverBox:SetPoint("TOPLEFT", 174, -180)
    ceilingSilverBox:SetAutoFocus(false)
    ceilingSilverBox:SetNumeric(true)
    ceilingSilverBox:SetMaxLetters(2)
    ceilingSilverBox:SetJustifyH("RIGHT")

    local ceilingSilverLabel = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 212, -182, 12, "LEFT")
    ceilingSilverLabel:SetText("s")
    SetColor(ceilingSilverLabel, COLOR_DIM)

    local function CommitCeiling()
        local gold = math.max(0, math.floor(tonumber(ceilingGoldBox:GetText()) or 0))
        local silver = math.max(0, math.min(99,
            math.floor(tonumber(ceilingSilverBox:GetText()) or 0)))
        local copper = gold * 10000 + silver * 100
        if (tonumber(ns:DB().ceilingCopper) or 0) ~= copper then
            ns:DB().ceilingCopper = copper
            ProfitUI:Refresh()
        end
    end
    for _, box in ipairs({ ceilingGoldBox, ceilingSilverBox }) do
        box:SetScript("OnEnterPressed", function(self)
            CommitCeiling()
            self:ClearFocus()
        end)
        box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        box:SetScript("OnEditFocusLost", CommitCeiling)
        box:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Spend ceiling", 1, 1, 1)
            GameTooltip:AddLine("Gold and silver you will not go over for this batch.", 0.85, 0.85, 0.85)
            GameTooltip:Show()
        end)
        box:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    -- Disenchant materials table ---------------------------------------------
    local function Label(text, x, width, justify)
        local fs = Font(frame, "GameFontNormalSmall", "TOPLEFT", x, -201, width, justify)
        fs:SetText(text)
        SetColor(fs, COLOR_DIM)
    end
    Label("MATERIAL", 24, 120, "LEFT")
    Label("CHANCE", 148, 48, "RIGHT")
    Label("PER DE", 200, 44, "RIGHT")
    Label("BATCH", 248, 44, "RIGHT")
    Label("VALUE", 300, 58, "RIGHT")
    Label("UNIT", 362, 58, "RIGHT")

    for index = 1, MAX_ROWS do CreateRow(index) end

    bestText = Font(frame, "GameFontNormalLarge", "TOPLEFT", 12, -HEADER_H - MAX_ROWS * ROW_H - 22, 410, "LEFT")
    noteText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -HEADER_H - MAX_ROWS * ROW_H - 40, 410, "LEFT")
    noteText:SetWordWrap(true)
    noteText:SetHeight(60)
    SetColor(noteText, COLOR_DIM)

    statusText = Font(frame, "GameFontHighlightSmall", "BOTTOMLEFT", 12, 32, 300, "LEFT")
    SetColor(statusText, COLOR_DIM)

    scanButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    scanButton:SetSize(100, 22)
    scanButton:SetPoint("BOTTOMLEFT", 10, 7)
    scanButton:SetText("Scan prices")
    scanButton:SetScript("OnClick", function()
        if ns.Market and ns.Market.ScanBill and ProfitUI.bill then
            ns.Market:ScanBill(ProfitUI.bill, true, false)
        elseif ns.UI and ns.UI.ScanPrices then
            ns.UI:ScanPrices(true, false)
        end
    end)

    marketButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    marketButton:SetSize(90, 22)
    marketButton:SetPoint("LEFT", scanButton, "RIGHT", 6, 0)
    marketButton:SetText("Market")
    marketButton:SetScript("OnClick", function()
        if ns.MarketUI then ns.MarketUI:Toggle() end
    end)

    useBestButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    useBestButton:SetSize(96, 22)
    useBestButton:SetPoint("LEFT", marketButton, "RIGHT", 6, 0)
    useBestButton:SetText("Use best")
    useBestButton:SetScript("OnClick", function()
        if ProfitUI.bestCrafts then
            ns:SetQuantity(ProfitUI.bestCrafts.crafts)
        end
    end)
    useBestButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Use the best craft count", 1, 1, 1)
        if ProfitUI.bestCrafts then
            GameTooltip:AddLine(("Set the plan to %d crafts."):format(
                ProfitUI.bestCrafts.crafts), 0.8, 0.8, 0.8)
        else
            GameTooltip:AddLine(ProfitUI.bestReason or "Not enough prices yet.",
                0.7, 0.7, 0.7, true)
        end
        GameTooltip:Show()
    end)
    useBestButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local closeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    closeButton:SetSize(60, 22)
    closeButton:SetPoint("BOTTOMRIGHT", -10, 7)
    closeButton:SetText("Close")
    closeButton:SetScript("OnClick", function() frame:Hide() end)

    if type(UISpecialFrames) == "table" then
        for _, name in ipairs(UISpecialFrames) do
            if name == "CraftPlanProfitFrame" then return frame end
        end
        UISpecialFrames[#UISpecialFrames + 1] = "CraftPlanProfitFrame"
    end

    return frame
end

function ProfitUI:Status(text, color)
    if statusText then
        statusText:SetText(text or "")
        SetColor(statusText, color or COLOR_DIM)
    end
end

--- Whether a batch's figure is an estimate rather than a solid number.
local function BatchUncertain(batch)
    if not batch then return false end
    local uncertain = batch.stale or batch.materialPartial
    if batch.route == "disenchant" then
        if batch.deSource == "item" then
            -- The item-specific result is exact.
        elseif batch.deSource == "measured" then
            uncertain = uncertain or (batch.deSamples or 0) < 10
        else
            uncertain = true
        end
    end
    return uncertain and true or false
end

function ProfitUI:Refresh()
    if not frame or not frame:IsShown() then return end

    local bill = ns.Bill:Build(ns:SelectedRecipeID(), ns:Quantity())
    local analysis = ns.Profit:Analyze(bill)
    self.bill = bill
    self.analysis = analysis

    if not bill then
        itemName:SetText("No recipe selected")
        SetColor(itemName, COLOR_DIM)
        subText:SetText("Open your profession window and pick a recipe.")
        cutText:SetText("")
        costText:SetText("")
        sellNetText:SetText("")
        sellProfitText:SetText("")
        sellNoteText:SetText("")
        deNetText:SetText("")
        deProfitText:SetText("")
        deSourceText:SetText("")
        bestText:SetText("")
        noteText:SetText("")
        statusText:SetText("")
        bestCraftsText:SetText("")
        ceilingText:SetText("SPEND CEILING: off")
        SetColor(ceilingText, COLOR_DIM)
        ceilingHit:Hide()
        ceilingCheck:Disable()
        ceilingCheck.tick:Hide()
        ceilingGoldBox:Disable()
        ceilingSilverBox:Disable()
        self.bestCrafts = nil
        self.bestReason = nil
        self.spendCrafts = nil
        useBestButton:SetText("Use best")
        useBestButton:Disable()
        for index = 1, MAX_ROWS do rows[index]:Hide() end
        scanButton:Disable()
        marketButton:Disable()
        frame:SetHeight(HEADER_H + 120 + FOOTER_H)
        return
    end

    local bestCrafts, bestReason
    local db = ns:DB()
    local ceilingOn = db.ceilingOn and (tonumber(db.ceilingCopper) or 0) > 0
    local ceiling = ceilingOn and (tonumber(db.ceilingCopper) or 0) or nil
    local spend, spendReason
    if ns.Price and ns.Price.scanning then
        bestReason = "scanning - best batch will update"
    else
        bestCrafts, bestReason, _, spend, spendReason =
            ns.Profit:BestCrafts(bill, nil, ceiling)
    end
    self.bestCrafts = bestCrafts
    self.bestReason = bestReason
    self.spendCrafts = ceilingOn and spend or nil

    -- Ceiling controls --------------------------------------------------------
    ceilingCheck:Enable()
    if ceilingOn then ceilingCheck.tick:Show() else ceilingCheck.tick:Hide() end
    if ceilingOn then
        ceilingGoldBox:Enable()
        ceilingSilverBox:Enable()
    else
        ceilingGoldBox:Disable()
        ceilingSilverBox:Disable()
    end
    local ceilingCopper = tonumber(db.ceilingCopper) or 0
    if not ceilingGoldBox:HasFocus() then
        ceilingGoldBox:SetText(tostring(math.floor(ceilingCopper / 10000)))
    end
    if not ceilingSilverBox:HasFocus() then
        ceilingSilverBox:SetText(("%02d"):format(math.floor((ceilingCopper % 10000) / 100)))
    end

    if not ceilingOn then
        ceilingText:SetText("SPEND CEILING: off  -  tick to cap the batch")
        SetColor(ceilingText, COLOR_DIM)
        ceilingHit:Hide()
    elseif spend then
        local mark = BatchUncertain(spend) and "~" or ""
        local route = spend.route == "disenchant" and "DE " or "Sell "
        local sign = spend.profit >= 0 and "+" or "-"
        ceilingText:SetText(("SPEND CEILING %s: %d crafts - %s%s %s%s  (uses %s)"):format(
            ns.Market:Money(ceilingCopper), spend.crafts, route, mark, sign,
            ns.Market:Money(math.abs(spend.profit)), ns.Market:Money(spend.cashCost)))
        SetColor(ceilingText, spend.profit >= 0 and COLOR_GREEN or COLOR_RED)
        ceilingHit:Show()
    else
        ceilingText:SetText(("SPEND CEILING %s: %s"):format(
            ns.Market:Money(ceilingCopper),
            (ns.Price and ns.Price.scanning) and "scanning - will update"
                or (spendReason or "no batch fits")))
        SetColor(ceilingText, COLOR_AMBER)
        ceilingHit:Hide()
    end

    if bestCrafts then
        local route = bestCrafts.route == "disenchant" and "DE" or "Sell"
        local sign = bestCrafts.profit >= 0 and "+" or "-"
        local mark = BatchUncertain(bestCrafts) and "~" or ""
        local cap = ""
        if bestCrafts.crafts >= (bestCrafts.panelCap or 999) then
            cap = " (max)"
        elseif bestCrafts.unrestricted and bestCrafts.affordableCap
            and bestCrafts.crafts >= bestCrafts.affordableCap then
            cap = bestCrafts.cappedBy == "ceiling" and " (ceiling)" or " (gold)"
        elseif bestCrafts.materialCap and bestCrafts.crafts >= bestCrafts.materialCap then
            cap = (bestCrafts.marketCap and bestCrafts.crafts >= bestCrafts.marketCap)
                and " (all listed)" or " (stock)"
        end
        local noun = bestCrafts.crafts == 1 and "craft" or "crafts"
        bestCraftsText:SetText(("BEST BATCH: %d %s%s  -  %s%s %s%s"):format(
            bestCrafts.crafts, noun, cap, mark, route, sign,
            ns.Market:Money(math.abs(bestCrafts.profit))))
        SetColor(bestCraftsText, bestCrafts.profit >= 0 and COLOR_GREEN or COLOR_RED)
        useBestButton:SetText(("Use %d"):format(bestCrafts.crafts))
        useBestButton:Enable()
    else
        bestCraftsText:SetText("BEST BATCH: " .. (bestReason or "not enough prices"))
        SetColor(bestCraftsText, COLOR_AMBER)
        useBestButton:SetText("Use best")
        useBestButton:Disable()
    end

    itemName:SetText(bill.name or "Craft plan")
    SetColor(itemName, COLOR_TEXT)
    subText:SetText(("x%d  -  makes %d  -  %d reagent%s"):format(
        bill.crafts or 1, bill.outputCount or 0, #bill.entries,
        #bill.entries == 1 and "" or "s"))
    cutText:SetText(("%d%% AH cut"):format(math.floor(analysis.cut * 100 + 0.5)))

    local perCraft = (analysis.crafts or 0) > 0
        and analysis.fullCost / analysis.crafts or 0
    costText:SetText(("Materials %s (%s each)  -  cash now %s"):format(
        ns.Market:Money(analysis.fullCost), ns.Market:Money(perCraft),
        ns.Market:Money(analysis.cashCost)))

    -- Sell -------------------------------------------------------------------
    if analysis.sell then
        sellNetText:SetText(("market %s  -  net %s"):format(
            ns.Market:Money(analysis.sellGross), ns.Market:Money(analysis.sellNet)))
        if analysis.sellProfit then
            local text = ("%s%s  (%d%%)"):format(
                analysis.sellProfit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(analysis.sellProfit)),
                math.floor((analysis.sellMargin or 0) * 100 + 0.5))
            sellProfitText:SetText(text)
            SetColor(sellProfitText, analysis.sellProfit >= 0 and COLOR_GREEN or COLOR_RED)
        else
            sellProfitText:SetText("profit ?")
            SetColor(sellProfitText, COLOR_DIM)
        end
        sellNoteText:SetText(("Posting price %s each"):format(ns.Market:Money(analysis.sell.unit)))
        SetColor(sellNoteText, COLOR_DIM)
    else
        sellNetText:SetText("no price for the crafted item")
        sellProfitText:SetText("")
        sellNoteText:SetText("")
        SetColor(sellNoteText, COLOR_DIM)
    end

    -- Disenchant -------------------------------------------------------------
    if analysis.deNet then
        deNetText:SetText(("mats %s  -  net %s"):format(
            ns.Market:Money(analysis.deGross), ns.Market:Money(analysis.deNet)))
        if analysis.deProfit then
            local text = ("%s%s  (%d%%)"):format(
                analysis.deProfit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(analysis.deProfit)),
                math.floor((analysis.deMargin or 0) * 100 + 0.5))
            deProfitText:SetText(text)
            SetColor(deProfitText, analysis.deProfit >= 0 and COLOR_GREEN or COLOR_RED)
        else
            deProfitText:SetText("profit ?")
            SetColor(deProfitText, COLOR_DIM)
        end
        local est = analysis.disenchant
        local source = "bracket estimate"
        if est and est.source == "measured" then
            source = ("measured, %d cast%s"):format(est.samples, est.samples == 1 and "" or "s")
        elseif est and est.source == "item" then
            source = "item-specific"
        elseif est and est.source == "legacy" then
            source = "old rough table"
        end
        local bracket = est and est.bracket
        local qualityName = est and est.info and ({
            [2] = "green", [3] = "blue", [4] = "epic",
        })[est.info.quality]
        local kind
        if est and est.info then
            if est.info.classID == 2 then kind = "weapon"
            elseif est.info.classID == 4 then kind = "armor" end
        end
        if qualityName and kind then
            source = source .. ("  -  %s %s"):format(qualityName, kind)
        end
        if bracket then
            if bracket.min == bracket.max then
                source = source .. ("  -  iLvl %d"):format(bracket.min)
            else
                source = source .. ("  -  iLvl %d-%d"):format(bracket.min, bracket.max)
            end
        elseif est and est.info then
            source = source .. ("  -  iLvl %d"):format(est.info.itemLevel)
        end
        deSourceText:SetText(source)
        if est and (est.source == "table" or est.source == "legacy") then
            SetColor(deSourceText, COLOR_AMBER)
        else
            SetColor(deSourceText, COLOR_DIM)
        end
    elseif analysis.deReason then
        deNetText:SetText("no disenchant estimate")
        deProfitText:SetText("")
        deSourceText:SetText(analysis.deReason)
        SetColor(deSourceText, COLOR_DIM)
    else
        deNetText:SetText("no disenchant data")
        deProfitText:SetText("")
        deSourceText:SetText("")
    end

    -- Rows -------------------------------------------------------------------
    local list = analysis.deRows or {}
    local shown = 0
    for index = 1, MAX_ROWS do
        local data = list[index]
        local row = rows[index]
        if data then
            row.data = data
            row.icon:SetTexture(ns:ItemIcon(data.itemID))
            row.name:SetText(ns:ItemName(data.itemID))
            row.chance:SetText(data.chance and ("%.1f%%"):format(data.chance) or "measured")
            row.per:SetText(("%.2f"):format(data.perItem or 0))
            row.qty:SetText(("%.1f"):format(data.quantity or 0))
            row.value:SetText(data.value and ns.Market:Money(data.value) or "-")
            row.unit:SetText(data.unit and ns.Market:Money(data.unit) or "-")
            SetColor(row.value, COLOR_TEXT)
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

    -- Best / notes -----------------------------------------------------------
    if analysis.available then
        local route = analysis.bestRoute == "disenchant" and "DISENCHANT" or "SELL"
        local sign = analysis.bestProfit >= 0 and "+" or "-"
        local mark = analysis.bestUncertain and "~" or ""
        bestText:SetText(("CURRENT: %s%s %s%s  (%d%%)"):format(
            mark, route, sign, ns.Market:Money(math.abs(analysis.bestProfit)),
            math.floor((analysis.bestMargin or 0) * 100 + 0.5)))
        local color = analysis.bestProfit >= 0 and COLOR_GREEN or COLOR_RED
        SetColor(bestText, color)
    else
        bestText:SetText("CURRENT: needs prices - press Scan prices")
        SetColor(bestText, COLOR_DIM)
    end

    noteText:SetText(table.concat(analysis.notes or {}, " "))
    if #(analysis.notes or {}) > 0 then
        SetColor(noteText, COLOR_AMBER)
    else
        SetColor(noteText, COLOR_DIM)
    end

    -- Footer -----------------------------------------------------------------
    if ns.Price and ns.Price.scanning then
        scanButton:SetText("Scanning...")
        scanButton:Disable()
    else
        scanButton:SetText("Scan prices")
        if ns.Auction and ns.Auction:IsOpen() then scanButton:Enable() else scanButton:Disable() end
    end
    if ns.MarketUI then marketButton:Enable() else marketButton:Disable() end

    local gold = ns.Profit:PlayerGold()
    statusText:SetText("Assumes sales at current listing prices."
        .. (gold and ("  Gold: " .. ns.Market:Money(gold)) or ""))
    SetColor(statusText, COLOR_DIM)

    frame:SetHeight(HEADER_H + MAX_ROWS * ROW_H + 148 + FOOTER_H)
end

function ProfitUI:Toggle()
    self:Create()
    if frame:IsShown() then
        frame:Hide()
        return
    end
    Place()
    frame:Show()
    self:Refresh()
end

function ProfitUI:Close()
    if frame then frame:Hide() end
end

function ProfitUI:IsShown()
    return frame ~= nil and frame:IsShown()
end
