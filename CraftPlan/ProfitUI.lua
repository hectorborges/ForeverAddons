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
local HEADER_H = 257
local ROW_H = 20
local MAX_ROWS = 7
local FOOTER_H = 58

local frame
local itemName, subText, costText, cutText
local sellNetText, sellProfitText, sellNoteText
local deNetText, deProfitText, deSourceText
local recBuyText, recSellText, recProfitText
local bestText, noteText, statusText
local ceilingCheck, ceilingGoldBox, ceilingSilverBox
local ceilingTotalGoldBox, ceilingTotalSilverBox
local ownedCheck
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

    -- The recommendation, in plain sentences, one after the other.
    recBuyText = Font(frame, "GameFontNormal", "TOPLEFT", 12, -150, 410, "LEFT")
    recBuyText:SetText("")
    recSellText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -165, 410, "LEFT")
    recSellText:SetText("")
    SetColor(recSellText, COLOR_DIM)
    recProfitText = Font(frame, "GameFontNormal", "TOPLEFT", 12, -179, 410, "LEFT")
    recProfitText:SetText("")
    SetColor(recProfitText, COLOR_GREEN)

    local recHit = CreateFrame("Button", nil, frame)
    recHit:SetPoint("TOPLEFT", 12, -150)
    recHit:SetSize(410, 42)
    recHit:SetScript("OnEnter", function(self)
        local batch = ProfitUI.recommend
        if not batch then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(ProfitUI.recommendReason or "Not enough prices yet.",
                0.7, 0.7, 0.7, true)
            GameTooltip:Show()
            return
        end

        local proceeds = batch.route == "disenchant" and batch.deNet or batch.sellNet
        local routeName = batch.route == "disenchant" and "the disenchant materials"
            or "the crafted items"
        local cost = batch.costBasis == "cash" and batch.cashCost or batch.fullCost
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(ProfitUI.recommendCeiling and "Most for your ceiling"
            or "Best batch at current prices", 1, 1, 1)
        GameTooltip:AddLine(("You buy %d crafts for %s."):format(
            batch.crafts, ns.Market:Money(cost)), 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine(("You sell %s for %s."):format(
            routeName, proceeds and ns.Market:Money(proceeds) or "-"), 0.85, 0.85, 0.85, true)
        if batch.crafts > 0 then
            GameTooltip:AddLine(("That is %s per craft."):format(
                ns.Market:Money(batch.profit / batch.crafts)), 0.85, 0.85, 0.85, true)
        end
        if batch.costBasis == "cash" then
            GameTooltip:AddLine("Owned materials are free: only the purchases count.",
                0.75, 0.85, 0.75, true)
        end
        if batch.materialCap then
            GameTooltip:AddLine(("Listed, held and auctioned reagents support %d crafts."):format(
                batch.materialCap), 0.75, 0.75, 0.75, true)
        end
        if batch.materialPartial then
            GameTooltip:AddLine("Held inputs beyond the visible listings use the last reagent price.",
                0.95, 0.75, 0.35, true)
        end
        if batch.crafts >= (batch.panelCap or 999) then
            GameTooltip:AddLine("The panel caps the plan at 999 crafts.",
                0.85, 0.65, 0.35, true)
        end
        if batch.scanCapped then
            GameTooltip:AddLine("The scan stopped before the end of some listings; the supply cap may be higher.",
                0.85, 0.65, 0.35, true)
        end
        if batch.stale and batch.oldestAge then
            GameTooltip:AddLine(("Prices are %s old; scan again."):format(
                ns:AgeText(batch.oldestAge)), 0.95, 0.65, 0.35, true)
        end
        if batch.gold then
            GameTooltip:AddLine(("You have %s."):format(
                ns.Market:Money(batch.gold)), 0.75, 0.75, 0.75, true)
        end
        if batch.unrestricted then
            local limit = batch.cappedBy == "craft" and "your per-craft ceiling"
                or batch.cappedBy == "total" and "your total ceiling"
                or batch.cappedBy == "ceiling" and "your ceiling"
                or "your gold"
            GameTooltip:AddLine(("Best overall would be %d crafts, but it needs %s; showing the best within %s."):format(
                batch.unrestricted.crafts, ns.Market:Money(batch.unrestricted.cashCost), limit),
                0.95, 0.75, 0.35, true)
        end
        if ProfitUI.recommendCeiling and ProfitUI.bestCrafts
            and ProfitUI.bestCrafts.crafts ~= batch.crafts then
            GameTooltip:AddLine(("Most profit: %d crafts, %s%s."):format(
                ProfitUI.bestCrafts.crafts,
                ProfitUI.bestCrafts.profit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(ProfitUI.bestCrafts.profit))),
                0.75, 0.85, 0.75, true)
        end
        GameTooltip:AddLine("Click to use this craft count.", 0.55, 0.9, 1)
        GameTooltip:Show()
    end)
    recHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    recHit:SetScript("OnClick", function()
        if ProfitUI.recommend then
            ns:SetQuantity(ProfitUI.recommend.crafts)
        end
    end)

    -- Spend ceiling ------------------------------------------------------------
    ceilingCheck = CreateFrame("Button", nil, frame)
    ceilingCheck:SetSize(86, 16)
    ceilingCheck:SetPoint("TOPLEFT", 12, -198)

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
        if db.ceilingOn
            and (tonumber(db.ceilingCopper) or 0) <= 0
            and (tonumber(db.ceilingTotalCopper) or 0) <= 0 then
            db.ceilingCopper = ns.Profit:PlayerGold() or 0
        end
        ProfitUI:Refresh()
    end)
    ceilingCheck:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Spend ceilings", 1, 1, 1)
        GameTooltip:AddLine("Per craft caps the cash spent on one craft;", 0.85, 0.85, 0.85)
        GameTooltip:AddLine("Total caps the cash spent on the whole batch.", 0.85, 0.85, 0.85)
        GameTooltip:AddLine("0 means no cap on that row. Your gold still caps", 0.85, 0.85, 0.85)
        GameTooltip:AddLine("the batch either way.", 0.85, 0.85, 0.85)
        GameTooltip:Show()
    end)
    ceilingCheck:SetScript("OnLeave", function() GameTooltip:Hide() end)

    ceilingGoldBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    ceilingGoldBox:SetSize(52, 20)
    ceilingGoldBox:SetPoint("TOPLEFT", 104, -197)
    ceilingGoldBox:SetAutoFocus(false)
    ceilingGoldBox:SetNumeric(true)
    ceilingGoldBox:SetMaxLetters(7)
    ceilingGoldBox:SetJustifyH("RIGHT")

    local ceilingGoldLabel = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 158, -199, 12, "LEFT")
    ceilingGoldLabel:SetText("g")
    SetColor(ceilingGoldLabel, COLOR_DIM)

    ceilingSilverBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    ceilingSilverBox:SetSize(36, 20)
    ceilingSilverBox:SetPoint("TOPLEFT", 174, -197)
    ceilingSilverBox:SetAutoFocus(false)
    ceilingSilverBox:SetNumeric(true)
    ceilingSilverBox:SetMaxLetters(2)
    ceilingSilverBox:SetJustifyH("RIGHT")

    local ceilingSilverLabel = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 212, -199, 12, "LEFT")
    ceilingSilverLabel:SetText("s")
    SetColor(ceilingSilverLabel, COLOR_DIM)

    local perCraftHint = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 230, -199, 80, "LEFT")
    perCraftHint:SetText("per craft")
    SetColor(perCraftHint, COLOR_DIM)

    -- Total cap row -----------------------------------------------------------
    local totalLabel = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 12, -223, 88, "LEFT")
    totalLabel:SetText("Total cap")
    SetColor(totalLabel, COLOR_DIM)

    ceilingTotalGoldBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    ceilingTotalGoldBox:SetSize(52, 20)
    ceilingTotalGoldBox:SetPoint("TOPLEFT", 104, -221)
    ceilingTotalGoldBox:SetAutoFocus(false)
    ceilingTotalGoldBox:SetNumeric(true)
    ceilingTotalGoldBox:SetMaxLetters(7)
    ceilingTotalGoldBox:SetJustifyH("RIGHT")

    local totalGoldLabel = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 158, -223, 12, "LEFT")
    totalGoldLabel:SetText("g")
    SetColor(totalGoldLabel, COLOR_DIM)

    ceilingTotalSilverBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    ceilingTotalSilverBox:SetSize(36, 20)
    ceilingTotalSilverBox:SetPoint("TOPLEFT", 174, -221)
    ceilingTotalSilverBox:SetAutoFocus(false)
    ceilingTotalSilverBox:SetNumeric(true)
    ceilingTotalSilverBox:SetMaxLetters(2)
    ceilingTotalSilverBox:SetJustifyH("RIGHT")

    local totalSilverLabel = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 212, -223, 12, "LEFT")
    totalSilverLabel:SetText("s")
    SetColor(totalSilverLabel, COLOR_DIM)

    local function CommitBox(goldBox, silverBox, key)
        local gold = math.max(0, math.floor(tonumber(goldBox:GetText()) or 0))
        local silver = math.max(0, math.min(99,
            math.floor(tonumber(silverBox:GetText()) or 0)))
        local copper = gold * 10000 + silver * 100
        if (tonumber(ns:DB()[key]) or 0) ~= copper then
            ns:DB()[key] = copper
            ProfitUI:Refresh()
        end
    end
    local function WireBoxes(goldBox, silverBox, key, title, line)
        for _, box in ipairs({ goldBox, silverBox }) do
            box:SetScript("OnEnterPressed", function(self)
                CommitBox(goldBox, silverBox, key)
                self:ClearFocus()
            end)
            box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
            box:SetScript("OnEditFocusLost", function()
                CommitBox(goldBox, silverBox, key)
            end)
            box:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(title, 1, 1, 1)
                GameTooltip:AddLine(line, 0.85, 0.85, 0.85, true)
                GameTooltip:Show()
            end)
            box:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
    end
    WireBoxes(ceilingGoldBox, ceilingSilverBox, "ceilingCopper",
        "Per-craft ceiling", "Gold and silver allowed on one craft. 0 = no cap.")
    WireBoxes(ceilingTotalGoldBox, ceilingTotalSilverBox, "ceilingTotalCopper",
        "Total ceiling", "Gold and silver allowed for the whole batch. 0 = no cap.")

    -- Owned materials are free -------------------------------------------------
    ownedCheck = CreateFrame("Button", nil, frame)
    ownedCheck:SetSize(180, 16)
    ownedCheck:SetPoint("TOPLEFT", 236, -222)

    local ownedEdge = ownedCheck:CreateTexture(nil, "ARTWORK")
    ownedEdge:SetSize(14, 14)
    ownedEdge:SetPoint("LEFT", 0, 0)
    ownedEdge:SetColorTexture(0.55, 0.51, 0.44, 0.95)
    local ownedFill = ownedCheck:CreateTexture(nil, "ARTWORK", nil, 1)
    ownedFill:SetSize(12, 12)
    ownedFill:SetPoint("CENTER", ownedEdge, "CENTER", 0, 0)
    ownedFill:SetColorTexture(0.05, 0.05, 0.07, 1)
    ownedCheck.tick = ownedCheck:CreateTexture(nil, "OVERLAY")
    ownedCheck.tick:SetSize(14, 14)
    ownedCheck.tick:SetPoint("CENTER", ownedEdge, "CENTER", 0, 0)
    ownedCheck.tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    ownedCheck.label = Font(ownedCheck, "GameFontHighlightSmall", "LEFT", 20, 0, 155, "LEFT")
    ownedCheck.label:SetText("Owned mats free")
    ownedCheck:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local ownedHover = ownedCheck:GetHighlightTexture()
    if ownedHover then
        ownedHover:SetAllPoints()
        ownedHover:SetVertexColor(1, 0.88, 0.6, 0.10)
    end
    ownedCheck:SetScript("OnClick", function()
        local db = ns:DB()
        db.ownedFree = not db.ownedFree
        ProfitUI:Refresh()
    end)
    ownedCheck:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Owned materials are free", 1, 1, 1)
        GameTooltip:AddLine("Charge only the materials you still have to buy.", 0.85, 0.85, 0.85)
        GameTooltip:AddLine("What you own is free up to what the batch uses;", 0.85, 0.85, 0.85)
        GameTooltip:AddLine("extra stock is ignored.", 0.85, 0.85, 0.85)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Applies to the whole window, including the ceiling.", 0.75, 0.75, 0.75)
        GameTooltip:AddLine("Counts bags, bank, mailbox and your active auctions.", 0.75, 0.75, 0.75)
        GameTooltip:Show()
    end)
    ownedCheck:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Disenchant materials table ---------------------------------------------
    local function Label(text, x, width, justify)
        local fs = Font(frame, "GameFontNormalSmall", "TOPLEFT", x, -246, width, justify)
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
        if ProfitUI.recommend then
            ns:SetQuantity(ProfitUI.recommend.crafts)
        end
    end)
    useBestButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Use the suggested craft count", 1, 1, 1)
        if ProfitUI.recommend then
            GameTooltip:AddLine(("Set the plan to %d crafts."):format(
                ProfitUI.recommend.crafts), 0.8, 0.8, 0.8)
        else
            GameTooltip:AddLine(ProfitUI.recommendReason or "Not enough prices yet.",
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

function ProfitUI:Refresh()
    if not frame or not frame:IsShown() then return end

    local ownedFree = ns:DB().ownedFree and true or false
    -- "Owned free" is a view of the whole window: the bill is built with
    -- everything the player owns and the analysis is priced as cash, so the
    -- recommendation and the current profit answer the same question.
    local bill = ns.Bill:Build(ns:SelectedRecipeID(), ns:Quantity(), ownedFree)
    local analysis = ns.Profit:Analyze(bill, ownedFree)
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
        recBuyText:SetText("")
        recSellText:SetText("")
        recProfitText:SetText("")
        bestText:SetText("")
        bestText:Hide()
        noteText:SetText("")
        statusText:SetText("")
        ceilingCheck:Disable()
        ceilingCheck.tick:Hide()
        ceilingGoldBox:Disable()
        ceilingSilverBox:Disable()
        ceilingTotalGoldBox:Disable()
        ceilingTotalSilverBox:Disable()
        ownedCheck:Disable()
        ownedCheck.tick:Hide()
        self.bestCrafts = nil
        self.bestReason = nil
        self.recommend = nil
        self.recommendReason = nil
        self.recommendCeiling = nil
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
    local ceilingEnabled = db.ceilingOn and true or false
    local ceilingCopper = tonumber(db.ceilingCopper) or 0
    local ceilingTotalCopper = tonumber(db.ceilingTotalCopper) or 0
    local ceilingOn = ceilingEnabled and (ceilingCopper > 0 or ceilingTotalCopper > 0)
    local spend, spendReason
    if ns.Price and ns.Price.scanning then
        bestReason = "scanning - best batch will update"
    else
        bestCrafts, bestReason, _, spend, spendReason =
            ns.Profit:BestCrafts(bill, nil,
                ceilingEnabled and ceilingCopper or 0, ownedFree,
                ceilingEnabled and ceilingTotalCopper or 0)
    end
    self.bestCrafts = bestCrafts
    self.bestReason = bestReason

    -- Ceiling controls --------------------------------------------------------
    ceilingCheck:Enable()
    if ceilingEnabled then ceilingCheck.tick:Show() else ceilingCheck.tick:Hide() end
    for _, box in ipairs({ ceilingGoldBox, ceilingSilverBox,
        ceilingTotalGoldBox, ceilingTotalSilverBox }) do
        if ceilingEnabled then box:Enable() else box:Disable() end
    end
    ownedCheck:Enable()
    if ownedFree then ownedCheck.tick:Show() else ownedCheck.tick:Hide() end
    if not ceilingGoldBox:HasFocus() then
        ceilingGoldBox:SetText(tostring(math.floor(ceilingCopper / 10000)))
    end
    if not ceilingSilverBox:HasFocus() then
        ceilingSilverBox:SetText(("%02d"):format(math.floor((ceilingCopper % 10000) / 100)))
    end
    if not ceilingTotalGoldBox:HasFocus() then
        ceilingTotalGoldBox:SetText(tostring(math.floor(ceilingTotalCopper / 10000)))
    end
    if not ceilingTotalSilverBox:HasFocus() then
        ceilingTotalSilverBox:SetText(("%02d"):format(
            math.floor((ceilingTotalCopper % 10000) / 100)))
    end

    -- The recommendation: with a ceiling, the largest batch that fits;
    -- otherwise the most profitable one.  One batch, three plain sentences.
    local recommend, recommendReason, recommendCeiling
    if ceilingOn and spend then
        recommend, recommendReason, recommendCeiling = spend, spendReason, true
    else
        recommend, recommendReason = bestCrafts, bestReason
    end
    self.recommend = recommend
    self.recommendReason = recommendReason
    self.recommendCeiling = recommendCeiling

    if recommend then
        local proceeds = recommend.route == "disenchant" and recommend.deNet
            or recommend.sellNet
        -- Same cost basis as the profit: cash when owned is free, replacement
        -- value otherwise.  That keeps buy - sell - profit adding up.
        local cost = recommend.costBasis == "cash" and recommend.cashCost
            or recommend.fullCost
        recBuyText:SetText(("You buy %d crafts for %s"):format(
            recommend.crafts, ns.Market:Money(cost)))
        SetColor(recBuyText, COLOR_TEXT)
        recSellText:SetText(("You sell %s for %s"):format(
            recommend.route == "disenchant" and "the disenchant materials"
                or "the crafted items",
            proceeds and ns.Market:Money(proceeds) or "-"))
        if recommend.profit >= 0 then
            recProfitText:SetText(("You make %s in profit"):format(
                ns.Market:Money(recommend.profit)))
            SetColor(recProfitText, COLOR_GREEN)
        else
            recProfitText:SetText(("You lose %s"):format(
                ns.Market:Money(-recommend.profit)))
            SetColor(recProfitText, COLOR_RED)
        end
        useBestButton:SetText(("Use %d"):format(recommend.crafts))
        useBestButton:Enable()
    else
        recBuyText:SetText(recommendReason or "not enough prices")
        SetColor(recBuyText, COLOR_AMBER)
        recSellText:SetText("")
        recProfitText:SetText("")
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
    costText:SetText(("CURRENT PLAN (%d crafts):  SPEND %s  -  materials %s (%s each)"):format(
        bill.crafts or 0, ns.Market:Money(analysis.cashCost),
        ns.Market:Money(analysis.fullCost), ns.Market:Money(perCraft)))

    -- Sell -------------------------------------------------------------------
    if analysis.sell then
        sellNetText:SetText(("market %s  -  net %s"):format(
            ns.Market:Money(analysis.sellGross), ns.Market:Money(analysis.sellNet)))
        if analysis.sellProfit then
            local text = ("%s%s"):format(
                analysis.sellProfit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(analysis.sellProfit)))
            if analysis.costBasis ~= "cash" then
                text = text .. ("  (%d%%)"):format(
                    math.floor((analysis.sellMargin or 0) * 100 + 0.5))
            end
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
    end

    -- Disenchant -------------------------------------------------------------
    if analysis.deNet then
        deNetText:SetText(("mats %s  -  net %s"):format(
            ns.Market:Money(analysis.deGross), ns.Market:Money(analysis.deNet)))
        if analysis.deProfit then
            local text = ("%s%s"):format(
                analysis.deProfit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(analysis.deProfit)))
            if analysis.costBasis ~= "cash" then
                text = text .. ("  (%d%%)"):format(
                    math.floor((analysis.deMargin or 0) * 100 + 0.5))
            end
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

    -- The window shrinks to the table it actually has, so it cannot run off
    -- the bottom of the screen just because a recipe has few materials.
    local rowsUsed = math.max(shown, 1)
    local tableBottom = -HEADER_H - rowsUsed * ROW_H

    -- Notes ------------------------------------------------------------------
    bestText:Hide()
    noteText:ClearAllPoints()
    noteText:SetPoint("TOPLEFT", 12, tableBottom - 22)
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

    frame:SetHeight(HEADER_H + rowsUsed * ROW_H + 108 + FOOTER_H)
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
