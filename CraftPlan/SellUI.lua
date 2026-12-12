--[[----------------------------------------------------------------------------
CraftPlan - the sell window.

Rows are the things this plan produced: the crafted item, and whatever it
actually disenchanted into. Pick one, set a price (or take the base price the
auction house is already asking) and post it.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local SellUI = {}
ns.SellUI = SellUI

-- Switched off: the auction-house posting call is not confirmed working on this
-- client, so the window stays out of the way until it is. `/cp sell` explains.
SellUI.enabled = false

local WIDTH = 380
local ROW_HEIGHT = 30
local MAX_ROWS = 6
local ROW_TOP = -58
local CONTROL_HEIGHT = 140

local frame
local planText, ahText
local rows = {}
local goldBox, silverBox, copperBox
local quantityBox, allButton
local postButton, statusText, totalText
local baseButton

local targets = {}
local selectedID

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
    fontString:SetTextColor(color[1], color[2], color[3])
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function CreateRow(index)
    local row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 10, ROW_TOP - (index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", -10, ROW_TOP - (index - 1) * ROW_HEIGHT)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(0.35, 0.33, 0.30, 0)

    row.selected = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    row.selected:SetAllPoints()
    row.selected:SetColorTexture(COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3], 0.10)
    row.selected:SetAlpha(0)

    row.accent = row:CreateTexture(nil, "ARTWORK")
    row.accent:SetPoint("TOPLEFT", 0, 0)
    row.accent:SetPoint("BOTTOMLEFT", 0, 0)
    row.accent:SetWidth(3)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", 9, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.name = Font(row, "GameFontHighlight", "LEFT", 38, 0, 200, "LEFT")
    row.count = Font(row, "GameFontHighlightSmall", "RIGHT", -12, 0, 110, "RIGHT")

    row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local hover = row:GetHighlightTexture()
    if hover then
        hover:SetAllPoints()
        hover:SetVertexColor(1, 0.88, 0.6, 0.08)
    end

    row:SetScript("OnClick", function(self)
        if not self.data then return end
        SellUI:Select(self.data)
    end)

    row:SetScript("OnEnter", function(self)
        local data = self.data
        if not data then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(ns:ItemName(data.itemID), 1, 1, 1)
        GameTooltip:AddDoubleLine("In bags", tostring(data.count), 0.75, 0.75, 0.75, 1, 1, 1)
        local base = ns.Sell:BasePrice(data.itemID)
        GameTooltip:AddDoubleLine("Base price", base and ns:Money(base) or "unknown",
            0.75, 0.75, 0.75, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
        GameTooltip:AddLine(data.kind == "crafted" and "Crafted by this plan"
            or "Disenchanted out of this craft", 0.6, 0.85, 1)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)

    row:Hide()
    rows[index] = row
    return row
end

--------------------------------------------------------------------------------
-- Panel
--------------------------------------------------------------------------------

local function SavePosition()
    local left, top = frame:GetLeft(), frame:GetTop()
    if left and top then
        ns:DB().sellPoint = { x = left, y = top }
    end
end

local function PlaceDefault()
    local main = _G.CraftPlanFrame
    if main and main:IsShown() then
        frame:SetPoint("TOPLEFT", main, "TOPRIGHT", 8, 0)
        return
    end
    local ah = _G.AuctionHouseFrame
    if ah and ah:IsShown() then
        frame:SetPoint("TOPLEFT", ah, "TOPRIGHT", 8, -60)
        return
    end
    frame:SetPoint("CENTER", UIParent, "CENTER", 200, 120)
end

local function CoinLabel(box, text)
    local label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 2, 3)
    label:SetText(text)
    SetColor(label, COLOR_DIM)
end

function SellUI:Create()
    if frame then return frame end

    frame = CreateFrame("Frame", "CraftPlanSellFrame", UIParent, "ButtonFrameTemplate")
    frame:SetSize(WIDTH, 300)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(205)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:Hide()

    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, frame)
    end
    if frame.SetTitle then
        pcall(frame.SetTitle, frame, "Craft Plan - Sell")
    elseif frame.TitleText then
        frame.TitleText:SetText("Craft Plan - Sell")
    end

    local close = ns:AddCloseButton(frame)
    close:SetScript("OnClick", function() SellUI:Close() end)

    local wash = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    wash:SetPoint("TOPLEFT", 7, -26)
    wash:SetPoint("BOTTOMRIGHT", -7, 7)
    wash:SetColorTexture(0.03, 0.03, 0.05, 0.45)

    local dragArea = frame.TitleContainer or frame
    dragArea:EnableMouse(true)
    dragArea:RegisterForDrag("LeftButton")
    dragArea:SetScript("OnDragStart", function() frame:StartMoving() end)
    dragArea:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    planText = Font(frame, "GameFontNormal", "TOPLEFT", 14, -32, 250, "LEFT")
    ahText = Font(frame, "GameFontHighlightSmall", "TOPRIGHT", -14, -32, nil, "RIGHT")

    for index = 1, MAX_ROWS do
        CreateRow(index)
    end

    local divider = frame:CreateTexture(nil, "ARTWORK")
    divider:SetHeight(1)
    divider:SetColorTexture(1, 1, 1, 0.12)
    divider:SetPoint("BOTTOMLEFT", 12, 130)
    divider:SetPoint("BOTTOMRIGHT", -12, 130)

    -- Price row ---------------------------------------------------------
    local priceLabel = Font(frame, "GameFontNormalSmall", "BOTTOMLEFT", 14, 107, nil, "LEFT")
    priceLabel:SetText("PRICE")
    SetColor(priceLabel, COLOR_DIM)

    goldBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    goldBox:SetSize(44, 20)
    goldBox:SetPoint("BOTTOMLEFT", 56, 105)
    CoinLabel(goldBox, "g")

    silverBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    silverBox:SetSize(36, 20)
    silverBox:SetPoint("BOTTOMLEFT", goldBox, "BOTTOMLEFT", 60, 0)
    CoinLabel(silverBox, "s")

    copperBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    copperBox:SetSize(36, 20)
    copperBox:SetPoint("BOTTOMLEFT", silverBox, "BOTTOMLEFT", 52, 0)
    CoinLabel(copperBox, "c")

    for _, box in ipairs({ goldBox, silverBox, copperBox }) do
        box:SetAutoFocus(false)
        box:SetNumeric(true)
        box:SetJustifyH("CENTER")
        box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        box:SetScript("OnTextChanged", function()
            if SellUI.updatingPrice then return end
            SellUI:UpdateTotal()
        end)
    end

    baseButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    baseButton:SetSize(68, 20)
    baseButton:SetPoint("BOTTOMLEFT", 240, 105)
    baseButton:SetText("Use base")
    baseButton:SetScript("OnClick", function()
        local data = SellUI:Selected()
        if not data then return end
        local base = ns.Sell:BasePrice(data.itemID)
        if base then
            SellUI:SetUnitPrice(base)
        else
            SellUI:Status("No base price yet - open the auction house.", COLOR_AMBER)
        end
    end)

    -- Quantity row ------------------------------------------------------
    local qtyLabel = Font(frame, "GameFontNormalSmall", "BOTTOMLEFT", 14, 80, nil, "LEFT")
    qtyLabel:SetText("QTY")
    SetColor(qtyLabel, COLOR_DIM)

    quantityBox = CreateFrame("EditBox", "CraftPlanSellQuantity", frame, "InputBoxTemplate")
    quantityBox:SetSize(52, 20)
    quantityBox:SetPoint("BOTTOMLEFT", 56, 78)
    quantityBox:SetAutoFocus(false)
    quantityBox:SetNumeric(true)
    quantityBox:SetJustifyH("CENTER")
    quantityBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    quantityBox:SetScript("OnTextChanged", function()
        if SellUI.updatingQuantity then return end
        SellUI:UpdateTotal()
    end)

    allButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    allButton:SetSize(44, 20)
    allButton:SetPoint("BOTTOMLEFT", quantityBox, "BOTTOMRIGHT", 8, 0)
    allButton:SetText("All")
    allButton:SetScript("OnClick", function()
        local data = SellUI:Selected()
        if data then
            SellUI.updatingQuantity = true
            quantityBox:SetText(tostring(data.count))
            SellUI.updatingQuantity = false
            SellUI:UpdateTotal()
        end
    end)

    totalText = Font(frame, "GameFontHighlightSmall", "BOTTOMRIGHT", -14, 80, 200, "RIGHT")
    totalText:SetText("")

    -- Post --------------------------------------------------------------
    postButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    postButton:SetSize(200, 24)
    postButton:SetPoint("BOTTOM", 0, 44)
    postButton:SetText("Post auction")
    postButton:SetScript("OnClick", function() SellUI:Post() end)

    statusText = Font(frame, "GameFontHighlightSmall", "BOTTOMLEFT", 14, 24, 352, "LEFT")
    statusText:SetText("")

    local saved = ns:DB().sellPoint
    if saved then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
    else
        PlaceDefault()
    end

    if type(UISpecialFrames) == "table" then
        UISpecialFrames[#UISpecialFrames + 1] = "CraftPlanSellFrame"
    end

    return frame
end

--------------------------------------------------------------------------------
-- Money
--------------------------------------------------------------------------------

function SellUI:ReadUnitPrice()
    local gold = tonumber(goldBox:GetText()) or 0
    local silver = tonumber(silverBox:GetText()) or 0
    local copper = tonumber(copperBox:GetText()) or 0
    return math.floor(gold) * 10000 + math.floor(silver) * 100 + math.floor(copper)
end

function SellUI:SetUnitPrice(unitPrice)
    unitPrice = math.max(0, math.floor(unitPrice or 0))
    self.updatingPrice = true
    goldBox:SetText(tostring(math.floor(unitPrice / 10000)))
    silverBox:SetText(tostring(math.floor(unitPrice % 10000 / 100)))
    copperBox:SetText(tostring(unitPrice % 100))
    self.updatingPrice = false
    self:UpdateTotal()
end

function SellUI:UpdateTotal()
    local data = self:Selected()
    local quantity = tonumber(quantityBox and quantityBox:GetText()) or 0
    local unit = self:ReadUnitPrice()
    if not data or not totalText then return end

    if unit > 0 and quantity > 0 then
        totalText:SetText(("%d x %s = %s"):format(quantity, ns:ItemName(data.itemID), ns:Money(unit * quantity)))
        SetColor(totalText, COLOR_CYAN)
    else
        totalText:SetText("")
    end
end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

function SellUI:Selected()
    for _, data in ipairs(targets) do
        if data.itemID == selectedID then return data end
    end
    return targets[1]
end

function SellUI:Select(data)
    if not data then return end
    selectedID = data.itemID
    self.updatingQuantity = true
    quantityBox:SetText(tostring(data.count))
    self.updatingQuantity = false

    local base = ns.Sell:BasePrice(data.itemID)
    if base then
        self:SetUnitPrice(base)
    else
        self:UpdateTotal()
    end
    self:Refresh()
end

function SellUI:Status(text, color)
    statusText:SetText(text or "")
    SetColor(statusText, color or COLOR_DIM)
end

function SellUI:Refresh()
    if not frame or not frame:IsShown() then return end

    targets = ns.Sell:Targets()

    if #targets == 0 then
        local recipeID = ns:SelectedRecipeID()
        local known = ns.KnownPlan and ns:KnownPlan() or nil

        planText:SetText((known and known.name) or "Nothing to sell yet")
        SetColor(planText, COLOR_DIM)
        ahText:SetText(ns.Auction:IsOpen() and "AH open" or "AH closed")
        SetColor(ahText, ns.Auction:IsOpen() and COLOR_GREEN or COLOR_DIM)
        for index = 1, MAX_ROWS do rows[index]:Hide() end
        postButton:Disable()
        postButton:SetText("Nothing to post")
        frame:SetHeight(-ROW_TOP + CONTROL_HEIGHT)

        -- Say which of the three conditions is actually missing.
        local itemID = ns.Salvage and ns.Salvage:OutputItemID()
        if not recipeID and not (known and known.outputItemID) then
            self:Status("No craft plan yet - open your profession window and pick a recipe.", COLOR_AMBER)
        elseif not itemID then
            self:Status("This recipe does not produce an item, so there is nothing to sell.", COLOR_DIM)
        else
            self:Status(("No %s in your bags right now."):format(ns:ItemName(itemID)), COLOR_DIM)
        end
        return
    end

    local found = false
    for _, data in ipairs(targets) do
        if data.itemID == selectedID then found = true break end
    end
    if not found then selectedID = targets[1].itemID end

    local recipeName
    local recipeID = ns:SelectedRecipeID()
    if recipeID and ns.Bill then
        local bill = ns.Bill:Build(recipeID, 1)
        recipeName = bill and bill.name
    end
    if not recipeName then
        local known = ns.KnownPlan and ns:KnownPlan() or nil
        recipeName = known and known.name
    end
    planText:SetText(recipeName or "Craft plan")
    SetColor(planText, COLOR_TEXT)

    local ahOpen = ns.Auction:IsOpen()
    ahText:SetText(ahOpen and "AH open" or "AH closed")
    SetColor(ahText, ahOpen and COLOR_GREEN or COLOR_DIM)

    local rowsShown = 0
    for index, data in ipairs(targets) do
        if index > MAX_ROWS then break end
        local row = rows[index]
        row.data = data
        row.icon:SetTexture(ns:ItemIcon(data.itemID))
        row.name:SetText(ns:ItemName(data.itemID))
        row.count:SetText(("have %d"):format(data.count))
        SetColor(row.count, COLOR_DIM)

        local isSelected = data.itemID == selectedID
        row.selected:SetAlpha(isSelected and 1 or 0)

        local accent = data.kind == "crafted" and COLOR_AMBER or COLOR_CYAN
        row.accent:SetColorTexture(accent[1], accent[2], accent[3], 0.85)

        row.bg:SetColorTexture(0.35, 0.33, 0.30, index % 2 == 0 and 0.06 or 0)
        row:Show()
        rowsShown = rowsShown + 1
    end

    for index = rowsShown + 1, MAX_ROWS do
        rows[index].data = nil
        rows[index]:Hide()
    end

    frame:SetHeight(-ROW_TOP + math.max(rowsShown, 1) * ROW_HEIGHT + CONTROL_HEIGHT)

    local data = self:Selected()
    if data then
        local base = ns.Sell:BasePrice(data.itemID)
        if base then
            self:Status(("base price %s each - edit it or post as is"):format(ns:Money(base)), COLOR_DIM)
        elseif ahOpen and ns.Price then
            ns.Price:EnsureFor({ data.itemID }, { [data.itemID] = true })
            self:Status("Asking the auction house for a base price...", COLOR_AMBER)
        else
            self:Status("Open the auction house for a base price.", COLOR_DIM)
        end

        local quantity = math.floor(tonumber(quantityBox:GetText()) or 0)
        if quantity > data.count then
            self.updatingQuantity = true
            quantityBox:SetText(tostring(data.count))
            self.updatingQuantity = false
        end

        if ahOpen then
            postButton:Enable()
            postButton:SetText(data.kind == "crafted" and "Post crafted item" or "Post disenchant mat")
        else
            postButton:Disable()
            postButton:SetText("Open the auction house")
        end
    end

    self:UpdateTotal()
end

--------------------------------------------------------------------------------
-- Posting
--------------------------------------------------------------------------------

function SellUI:Post()
    local data = self:Selected()
    if not data then return end

    local quantity = math.floor(tonumber(quantityBox:GetText()) or 0)
    local unit = self:ReadUnitPrice()

    if quantity < 1 then
        self:Status("Set a quantity first.", COLOR_RED)
        return
    end
    if unit < 1 then
        self:Status("Set a price first.", COLOR_RED)
        return
    end

    local ok, errorText = ns.Sell:Post(data.itemID, quantity, unit, unit * quantity)
    if ok then
        self:Status(errorText or ("Posted %d x %s at %s each."):format(
            quantity, ns:ItemName(data.itemID), ns:Money(unit)), COLOR_GREEN)
        if C_Timer and C_Timer.After then
            C_Timer.After(0.6, function()
                if frame and frame:IsShown() then
                    SellUI:Refresh()
                end
            end)
        end
    else
        self:Status(tostring(errorText), COLOR_RED)
    end
end

--------------------------------------------------------------------------------
-- Show / hide
--------------------------------------------------------------------------------

function SellUI:Close()
    if frame then frame:Hide() end
    GameTooltip:Hide()
end

function SellUI:Toggle()
    if not self.enabled then
        ns:Print("The sell window is disabled for now.")
        return
    end
    self:Create()
    if frame:IsShown() then
        self:Close()
    else
        if not ns:DB().sellPoint then PlaceDefault() end
        frame:Show()
        self:Refresh()
    end
end

--- The auction house opened: offer the window when there is something to sell.
function SellUI:OnAuctionShow()
    if not self.enabled then return end
    if not ns.Sell then return end
    if #ns.Sell:Targets() == 0 then return end

    self:Create()
    if not frame then return end
    if not ns:DB().sellPoint then PlaceDefault() end
    if not frame:IsShown() then frame:Show() end
    self:Refresh()
end

function SellUI:OnAuctionClose()
    if frame then frame:Hide() end
end
