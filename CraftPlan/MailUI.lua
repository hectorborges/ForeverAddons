--[[----------------------------------------------------------------------------
CraftPlan - the mailbox popup.

Shows what the current plan needs, what the mail holds, and lets one batch worth
of materials be pulled out - "give me the materials for 15 crafts" - without
emptying the whole mailbox into full bags.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local MailUI = {}
ns.MailUI = MailUI

local WIDTH = 360
local ROW_HEIGHT = 34
local MAX_ROWS = 8
local ROW_TOP = -130
local LABEL_Y = 118
local FOOTER = 46

local frame
local recipeName, recipeSub, recipeMult, recipeIcon, recipeIconBorder
local quantityBox, quantityMinus, quantityPlus
local statusDot, statusText
local rows = {}
local takeButton, fitButton, closeButton
local crafts = 1
local plan
local fitCrafts -- last computed "max that fits"; nil until known
local fitIncomplete = false
local fitToken = 0

local COLOR_RED = { 0.98, 0.42, 0.38 }
local COLOR_GREEN = { 0.42, 0.91, 0.55 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_CYAN = { 0.45, 0.86, 1.0 }
local COLOR_DIM = { 0.58, 0.58, 0.62 }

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

local function FitLabel()
    if fitCrafts == nil then return "Max that fits" end
    if fitIncomplete and fitCrafts == 0 then return "Checking fit..." end
    return ("Max that fits (%d%s)"):format(fitCrafts, fitIncomplete and "+" or "")
end

local function QualityFor(itemID)
    if not itemID then return 1, 0.92, 0.78 end
    local quality
    if C_Item and C_Item.GetItemQualityByID then
        local ok, value = pcall(C_Item.GetItemQualityByID, itemID)
        if ok then quality = value end
    end
    if not quality then
        local ok, _, _, value = pcall(GetItemInfo, itemID)
        if ok then quality = value end
    end
    local entry = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if entry then return entry.r, entry.g, entry.b end
    return 1, 0.92, 0.78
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

    row.accent = row:CreateTexture(nil, "ARTWORK")
    row.accent:SetPoint("TOPLEFT", 0, 0)
    row.accent:SetPoint("BOTTOMLEFT", 0, 0)
    row.accent:SetWidth(3)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", 9, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.name = Font(row, "GameFontHighlightSmall", "LEFT", 36, 8, 180, "LEFT")
    row.need = Font(row, "GameFontNormalSmall", "RIGHT", -10, 8, 130, "RIGHT")
    row.detail = Font(row, "GameFontHighlightSmall", "LEFT", 36, -7, 300, "LEFT")

    row:SetScript("OnEnter", function(self)
        local data = self.data
        if not data then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(data.name or ns:ItemName(data.itemID), 1, 1, 1)
        GameTooltip:AddDoubleLine("Need for " .. crafts .. " crafts", tostring(data.need), 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("In bags", tostring(data.have), 0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
        GameTooltip:AddDoubleLine("In the mail", tostring(data.mail), 0.8, 0.8, 0.8,
            COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
        GameTooltip:AddLine(" ")
        if data.need <= 0 then
            GameTooltip:AddLine("Your bags already cover this.", 0.6, 0.9, 0.6)
        elseif data.short then
            GameTooltip:AddLine("The mail does not hold enough.", COLOR_RED[1], COLOR_RED[2], COLOR_RED[3])
        else
            GameTooltip:AddLine(("Takes %d in %d stack%s"):format(data.taken, data.stacks,
                data.stacks == 1 and "" or "s"), 0.6, 0.9, 1)
            if data.extra > 0 then
                GameTooltip:AddLine(("%d more than needed (whole stacks)"):format(data.extra), COLOR_AMBER[1],
                    COLOR_AMBER[2], COLOR_AMBER[3])
            end
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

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
        ns:DB().mailPoint = { x = left, y = top }
    end
end

local function PlaceNear(target)
    frame:ClearAllPoints()
    if not target or not target:IsShown() then
        frame:SetPoint("CENTER", UIParent, "CENTER", -360, 0)
        return
    end
    frame:SetPoint("TOPLEFT", target, "TOPRIGHT", 8, -60)
    local right, screenRight = frame:GetRight(), UIParent:GetRight()
    if right and screenRight and right > screenRight - 4 then
        frame:ClearAllPoints()
        frame:SetPoint("TOPRIGHT", target, "TOPLEFT", -8, -60)
    end
end

function MailUI:Create()
    if frame then return frame end

    frame = CreateFrame("Frame", "CraftPlanMailFrame", UIParent, "ButtonFrameTemplate")
    frame:SetSize(WIDTH, 340)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(200)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:Hide()

    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, frame)
    end
    if frame.SetTitle then
        pcall(frame.SetTitle, frame, "Craft Plan - Mail")
    elseif frame.TitleText then
        frame.TitleText:SetText("Craft Plan - Mail")
    end

    closeButton = ns:AddCloseButton(frame)
    closeButton:SetScript("OnClick", function() MailUI:Close() end)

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

    recipeIconBorder = frame:CreateTexture(nil, "ARTWORK")
    recipeIconBorder:SetSize(34, 34)
    recipeIconBorder:SetPoint("TOPLEFT", 11, -28)
    recipeIconBorder:SetColorTexture(1, 1, 1, 0.85)

    recipeIcon = frame:CreateTexture(nil, "ARTWORK")
    recipeIcon:SetSize(30, 30)
    recipeIcon:SetPoint("CENTER", recipeIconBorder, "CENTER", 0, 0)
    recipeIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    recipeName = Font(frame, "GameFontNormal", "TOPLEFT", 54, -30, 200, "LEFT")
    recipeMult = Font(frame, "GameFontNormalLarge", "TOPRIGHT", -12, -28, nil, "RIGHT")
    recipeSub = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 54, -48, 292, "LEFT")

    local qtyLabel = Font(frame, "GameFontNormalSmall", "TOPLEFT", 14, -77, nil, "LEFT")
    qtyLabel:SetText("CRAFT")
    SetColor(qtyLabel, COLOR_DIM)

    quantityMinus = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    quantityMinus:SetSize(18, 18)
    quantityMinus:SetPoint("TOPLEFT", 62, -74)
    quantityMinus:SetText("-")
    quantityMinus:SetScript("OnClick", function()
        MailUI:SetCrafts(crafts - 1)
    end)

    quantityBox = CreateFrame("EditBox", "CraftPlanMailQuantity", frame, "InputBoxTemplate")
    quantityBox:SetSize(42, 18)
    quantityBox:SetPoint("LEFT", quantityMinus, "RIGHT", 4, 0)
    quantityBox:SetAutoFocus(false)
    quantityBox:SetNumeric(true)
    quantityBox:SetJustifyH("CENTER")
    quantityBox:SetScript("OnEnterPressed", function(self)
        MailUI:SetCrafts(self:GetText())
        self:ClearFocus()
    end)
    quantityBox:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    quantityBox:SetScript("OnEditFocusLost", function(self)
        self:SetText(tostring(crafts))
    end)
    quantityBox:SetScript("OnTextChanged", function(self)
        if self:HasFocus() then
            local value = tonumber(self:GetText())
            if value and value >= 1 then MailUI:SetCrafts(value, true) end
        end
    end)
    quantityBox:SetScript("OnEscapePressed", function(self)
        self:SetText(tostring(crafts))
        self:ClearFocus()
    end)

    quantityPlus = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    quantityPlus:SetSize(18, 18)
    quantityPlus:SetPoint("LEFT", quantityBox, "RIGHT", 4, 0)
    quantityPlus:SetText("+")
    quantityPlus:SetScript("OnClick", function()
        MailUI:SetCrafts(crafts + 1)
    end)

    local previous
    for _, preset in ipairs({ 5, 10, 25, 50 }) do
        local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        button:SetSize(26, 18)
        if previous then
            button:SetPoint("LEFT", previous, "RIGHT", 3, 0)
        else
            button:SetPoint("LEFT", quantityPlus, "RIGHT", 12, 0)
        end
        button:SetText(tostring(preset))
        button:SetScript("OnClick", function() MailUI:SetCrafts(preset) end)
        previous = button
    end

    statusDot = frame:CreateTexture(nil, "ARTWORK")
    statusDot:SetSize(6, 6)
    statusDot:SetPoint("TOPLEFT", 15, -103)
    statusDot:SetColorTexture(1, 1, 1, 1)

    statusText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 26, -106, 320, "LEFT")
    statusText:SetText("Ready")

    for index = 1, MAX_ROWS do
        CreateRow(index)
    end

    takeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    takeButton:SetSize(112, 22)
    takeButton:SetText("Take materials")
    takeButton:SetScript("OnClick", function()
        ns.Mail:Start(crafts, plan)
    end)

    fitButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    fitButton:SetSize(130, 22)
    fitButton:SetText("Max that fits")
    if fitButton.SetNormalFontObject then
        -- Three-digit counts still have to fit inside the label.
        fitButton:SetNormalFontObject(GameFontNormalSmall)
    end
    fitButton:SetScript("OnClick", function() MailUI:TakeMax() end)
    fitButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Max that fits")
        if self.fitCount then
            GameTooltip:AddDoubleLine("Crafts that fit", tostring(self.fitCount),
                0.8, 0.8, 0.8, 1, 1, 1)
        end
        local fit = self.forecast
        local space = fit or self.bagFacts
        if space then
            GameTooltip:AddDoubleLine("Ordinary slots free now", tostring(space.free),
                0.8, 0.8, 0.8, 1, 1, 1)
            if space.reagentCapacity > 0 then
                GameTooltip:AddDoubleLine("Reagent bag slots free now", ("%d / %d"):format(space.reagentFree, space.reagentCapacity),
                    0.8, 0.8, 0.8, 1, 1, 1)
            end
        end
        if fit then
            GameTooltip:AddDoubleLine("Mail stacks to take", tostring(fit.takes),
                0.8, 0.8, 0.8, 1, 1, 1)
            GameTooltip:AddDoubleLine("New ordinary / specialty stacks", ("%d / %d"):format(fit.pull, fit.specialtyPull),
                0.8, 0.8, 0.8, 1, 1, 1)
            GameTooltip:AddDoubleLine("Ordinary slots free after pickup", tostring(fit.freeAfter),
                0.8, 0.8, 0.8, 1, 1, 1)
            GameTooltip:AddDoubleLine("Crafted items per stack", tostring(fit.outputStackSize),
                0.8, 0.8, 0.8, 1, 1, 1)
            GameTooltip:AddDoubleLine("Peak ordinary slot use", tostring(fit.total),
                0.8, 0.8, 0.8, 1, 0.8, 0.3)
            GameTooltip:AddDoubleLine("Ordinary slots freed by crafting (estimate)", tostring(fit.releasedSlots),
                0.8, 0.8, 0.8, 1, 1, 1)
            GameTooltip:AddDoubleLine("Ordinary slots free after crafting (estimate)", tostring(fit.ordinaryAfterCraft),
                0.8, 0.8, 0.8, 1, 1, 1)
        end
        if self.coverCount then
            GameTooltip:AddDoubleLine("Bags and visible mail cover", tostring(self.coverCount),
                0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
        end
        if self.unaddressable then
            GameTooltip:AddLine("Some matching mail has a known quantity but no readable attachment slot yet.", 1, 0.78, 0.28, true)
        elseif fitIncomplete then
            GameTooltip:AddLine("More mail or item data may increase the number shown.", 1, 0.78, 0.28, true)
        elseif fit and fit.crafts == self.coverCount then
            GameTooltip:AddLine("All complete reagent sets fit.", 0.7, 0.9, 0.7)
        end
        GameTooltip:AddLine("Includes crafting the batch and keeps one slot free.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    fitButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local dismiss = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    dismiss:SetSize(74, 22)
    dismiss:SetText("Close")
    dismiss:SetScript("OnClick", function() MailUI:Close() end)

    -- Column labels, matching the row columns below.
    local labelReagent = Font(frame, "GameFontNormalSmall", "TOPLEFT", 36, -LABEL_Y, 160, "LEFT")
    labelReagent:SetText("REAGENT")
    SetColor(labelReagent, COLOR_DIM)

    local labelNeed = Font(frame, "GameFontNormalSmall", "TOPRIGHT", -10, -LABEL_Y, 130, "RIGHT")
    labelNeed:SetText("NEED")
    SetColor(labelNeed, COLOR_DIM)

    local saved = ns:DB().mailPoint
    if saved then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
    else
        PlaceNear(_G.InboxFrame)
    end

    if type(UISpecialFrames) == "table" then
        UISpecialFrames[#UISpecialFrames + 1] = "CraftPlanMailFrame"
    end

    MailUI.dismissButton = dismiss
    return frame
end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

function MailUI:SetCrafts(value, fromBox)
    value = math.floor(tonumber(value) or 0)
    if value < 1 then value = 1 end
    if value > 999 then value = 999 end
    crafts = value
    if not fromBox and quantityBox then
        if quantityBox:HasFocus() then quantityBox:ClearFocus() end
        quantityBox:SetText(tostring(crafts))
    end
    -- The fit does not depend on the craft count, so repaint without redoing it.
    self:Refresh(true)
end

--------------------------------------------------------------------------------
-- The "max that fits" number
--
-- Computing it walks the bags and every craft count, so it is not done on each
-- keystroke in the craft box. The label keeps the last answer and a short
-- debounce recomputes it once the state has settled.
--------------------------------------------------------------------------------

function MailUI:ScheduleFit()
    fitToken = fitToken + 1
    local token = fitToken

    if not (C_Timer and C_Timer.After) then
        -- No timer to defer with: compute, but never while the player is
        -- typing a craft count.
        if not (quantityBox and quantityBox:HasFocus()) then self:ComputeFit() end
        return
    end

    C_Timer.After(0.12, function()
        if token ~= fitToken then return end
        self:ComputeFit()
    end)
end

function MailUI:ComputeFit()
    if not frame or not frame:IsShown() then return end
    if ns.Mail:IsBusy() or not ns.Mail:IsOpen() or not ns.Mail:CanReadAttachments() then
        fitCrafts = nil
        fitIncomplete = false
        if fitButton then
            fitButton.fitCount = nil
            fitButton.unaddressable = nil
            fitButton.forecast = nil
            fitButton.bagFacts = nil
            fitButton:SetText("Max that fits")
        end
        return
    end

    local fit, facts = ns.Mail:FitCrafts(999)
    fitCrafts = fit and fit.crafts or (facts and 0)
    fitIncomplete = (facts and facts.incomplete) or ns.Mail.attachmentsLoading or not ns.Mail:HasCompleteRead()
    if fitButton then
        fitButton.fitCount = fitCrafts
        fitButton.unaddressable = facts and facts.unaddressable
        if fitIncomplete and fitCrafts == 0 then fitButton.fitCount = nil end
        fitButton.forecast = fit
        fitButton.bagFacts = facts
        fitButton:SetText(FitLabel())
    end
end

function MailUI:Refresh(skipFit)
    if not frame or not frame:IsShown() then return end

    plan = ns.Mail:BuildPlan(crafts)

    if not plan then
        local selected = ns:SelectedRecipeID()
        local known = selected and ns.KnownPlan and ns:KnownPlan()
        local name = known and known.recipeID == selected and known.name
        recipeName:SetText(name or (selected and "Waiting for recipe" or "No plan selected"))
        SetColor(recipeName, COLOR_DIM)
        recipeMult:SetText("")
        recipeSub:SetText(selected and "Open the recipe once to read its reagents"
            or "Pick a recipe in your profession window first")
        SetColor(recipeSub, COLOR_DIM)
        recipeIcon:SetTexture(134400)
        recipeIconBorder:SetColorTexture(0.3, 0.3, 0.32, 0.6)
        for index = 1, MAX_ROWS do rows[index]:Hide() end
        takeButton:Hide()
        fitCrafts = nil
        fitButton:SetText("Max that fits")
        fitButton:Hide()
        if MailUI.dismissButton then MailUI.dismissButton:Hide() end
        statusText:SetText(selected and "Recipe details needed" or "Nothing to plan")
        SetColor(statusText, COLOR_DIM)
        statusDot:SetColorTexture(COLOR_DIM[1], COLOR_DIM[2], COLOR_DIM[3], 0.8)
        frame:SetHeight(180)
        return
    end

    if quantityBox and not quantityBox:HasFocus() then
        quantityBox:SetText(tostring(crafts))
    end

    local red, green, blue = QualityFor(plan.outputItemID)
    recipeName:SetText(plan.recipeName)
    recipeName:SetTextColor(1, 0.92, 0.78)
    recipeMult:SetText("x" .. crafts)
    SetColor(recipeMult, COLOR_AMBER)
    recipeIcon:SetTexture(ns:ItemIcon(plan.outputItemID))
    recipeIconBorder:SetColorTexture(red, green, blue, 0.55)

    local open = ns.Mail:IsOpen()
    local readable = open and ns.Mail:CanReadAttachments()
    local forecast = ns.Mail:SlotForecast(plan)
    local free = forecast and forecast.free or 0
    local peak = forecast and forecast.total or 0
    local allFits = forecast and forecast.allFits

    local slotText
    if not readable then
        slotText = "slot use unknown"
    elseif not allFits then
        slotText = ("|cffff6b61needs %d slots, %d free|r"):format(forecast.requiredSlots, free)
    else
        slotText = ("peak %d slot%s, %d free"):format(peak, peak == 1 and "" or "s", free)
    end

    recipeSub:SetText(("bags + mail cover %d   %s"):format(plan.maxCrafts, slotText))
    SetColor(recipeSub, COLOR_DIM)

    local rowsShown, shortfall = 0, 0
    for _, row in ipairs(plan.rows) do
        if row.short then shortfall = shortfall + 1 end
    end
    for index, data in ipairs(plan.rows) do
        if index > MAX_ROWS then break end
        local row = rows[index]
        row.data = data

        row.icon:SetTexture(ns:ItemIcon(data.itemID))
        row.name:SetText(data.name or ns:ItemName(data.itemID))
        row.need:SetText(("need %d"):format(data.need))

        local accent = COLOR_GREEN
        if not readable then
            SetColor(row.need, COLOR_AMBER)
            row.detail:SetText("attachment sizes unavailable")
            SetColor(row.detail, COLOR_DIM)
        elseif data.need <= 0 then
            SetColor(row.need, COLOR_GREEN)
            row.detail:SetText("bags already cover it")
            SetColor(row.detail, COLOR_DIM)
        elseif data.short then
            accent = COLOR_RED
            SetColor(row.need, COLOR_RED)
            row.detail:SetText(("mail has %d - not enough"):format(data.mail))
            SetColor(row.detail, COLOR_RED)
        else
            SetColor(row.need, COLOR_AMBER)
            local detail = ("mail %d   take %d in %d stack%s"):format(
                data.mail, data.taken, data.stacks, data.stacks == 1 and "" or "s")
            if data.extra > 0 then
                detail = detail .. ("   +%d"):format(data.extra)
            end
            row.detail:SetText(detail)
            SetColor(row.detail, COLOR_CYAN)
        end

        row.accent:SetColorTexture(accent[1], accent[2], accent[3], 0.9)
        row.bg:SetColorTexture(0.35, 0.33, 0.30, index % 2 == 0 and 0.06 or 0)
        row:Show()
        rowsShown = rowsShown + 1
    end

    for index = rowsShown + 1, MAX_ROWS do
        rows[index].data = nil
        rows[index]:Hide()
    end

    frame:SetHeight(-ROW_TOP + math.max(rowsShown, 1) * ROW_HEIGHT + FOOTER)

    takeButton:ClearAllPoints()
    takeButton:SetPoint("BOTTOMLEFT", 12, 14)
    takeButton:Show()

    fitButton:ClearAllPoints()
    fitButton:SetPoint("LEFT", takeButton, "RIGHT", 5, 0)
    fitButton:Show()

    local dismiss = MailUI.dismissButton
    if dismiss then
        dismiss:ClearAllPoints()
        dismiss:SetPoint("BOTTOMRIGHT", -12, 14)
        dismiss:Show()
    end

    if ns.Mail:IsBusy() or not readable then
        -- The old number is meaningless while the mailbox is being emptied or
        -- its contents are hidden.
        fitCrafts = nil
        fitButton.fitCount = nil
        fitButton.forecast = nil
        fitButton.bagFacts = nil
        fitButton:SetText("Max that fits")
        fitButton:Disable()
    else
        fitButton.fitCount = fitCrafts
        fitButton.coverCount = plan.maxCrafts
        fitButton:SetText(FitLabel())
        fitButton:Enable()
    end

    if ns.Mail:IsBusy() then
        takeButton:SetText("Taking...")
        takeButton:Disable()
        statusDot:SetColorTexture(COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3], 1)
        statusText:SetText("Taking materials from the mail")
        SetColor(statusText, COLOR_AMBER)
    elseif not readable then
        takeButton:SetText("Awaiting mail")
        takeButton:Disable()
        statusDot:SetColorTexture(COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3], 1)
        statusText:SetText(open and "Waiting for readable mail attachment sizes" or "Open your mailbox to check this batch")
        SetColor(statusText, COLOR_AMBER)
    elseif forecast and (not allFits or forecast.withinTakeLimit == false) then
        takeButton:SetText("Batch too large")
        takeButton:Disable()
        statusDot:SetColorTexture(COLOR_RED[1], COLOR_RED[2], COLOR_RED[3], 1)
        statusText:SetText("Choose Max that fits or reduce the craft count")
        SetColor(statusText, COLOR_RED)
    elseif not forecast or forecast.takes == 0 then
        takeButton:SetText("Nothing to take")
        takeButton:Disable()
        statusDot:SetColorTexture(COLOR_DIM[1], COLOR_DIM[2], COLOR_DIM[3], 0.8)
        local anyMailItems = false
        for _ in pairs(ns.Mail.items or {}) do anyMailItems = true break end
        if shortfall == 0 then
            statusText:SetText("Your bags already cover this")
        elseif (ns.Mail.messages or 0) == 0 then
            statusText:SetText("The mailbox reported no messages - try closing and reopening it")
        elseif (ns.Mail.attachments or 0) == 0 and not ns.Mail:CanReadAttachments() then
            statusText:SetText("This client does not expose mail attachments to addons")
        elseif shortfall > 0 and not anyMailItems then
            statusText:SetText("The mailbox has mail but no readable attachments")
        elseif shortfall > 0 and anyMailItems then
            -- Naming what the mail does hold makes a mismatched plan obvious.
            local names = {}
            for itemID in pairs(ns.Mail.items or {}) do
                if #names < 3 then names[#names + 1] = ns:ItemName(itemID) end
            end
            statusText:SetText("Mail holds " .. table.concat(names, ", ") .. " - none match this plan")
        elseif shortfall > 0 then
            statusText:SetText("No matching attachments in the mail")
        else
            statusText:SetText("Your bags already cover this")
        end
        SetColor(statusText, COLOR_DIM)
    elseif shortfall > 0 then
        takeButton:SetText("Take what is there")
        takeButton:Enable()
        statusDot:SetColorTexture(COLOR_RED[1], COLOR_RED[2], COLOR_RED[3], 1)
        statusText:SetText(("%d reagent%s short in the mail"):format(shortfall, shortfall == 1 and "" or "s"))
        SetColor(statusText, COLOR_RED)
    else
        takeButton:SetText("Take materials")
        takeButton:Enable()
        statusDot:SetColorTexture(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3], 1)
        statusText:SetText(("Ready - %d crafts' worth from the mail"):format(crafts))
        SetColor(statusText, COLOR_GREEN)
    end

    if not skipFit and not ns.Mail:IsBusy() and readable then
        self:ScheduleFit()
    end
end

--------------------------------------------------------------------------------
-- "Max that fits"
--
-- Work backwards from free slots to the largest collectable, craftable batch.
--------------------------------------------------------------------------------

function MailUI:TakeMax()
    if not (ns.Mail and ns.Mail:IsOpen()) then
        ns:Print("Open your mailbox first.")
        return
    end
    if ns.Mail:IsBusy() then return end
    if not ns.Mail:CanReadAttachments() then
        ns:Print("This client hides mail contents, so the batch cannot be measured.")
        return
    end

    local fit, facts = ns.Mail:FitCrafts(999)
    if not fit then
        if not facts then
            ns:Print("Pick a recipe first.")
        elseif facts.unaddressable then
            ns:Print("Matching mail is visible, but its attachment slots are still unavailable.")
        elseif facts.incomplete or ns.Mail.attachmentsLoading or not ns.Mail:HasCompleteRead() then
            ns:Print("Still waiting for the full inbox or item data to check this batch.")
        elseif (facts.cap or 0) < 1 then
            ns:Print("The mail and bags do not hold enough for even one craft.")
        else
            local one = ns.Mail:SlotForecast(ns.Mail:BuildPlan(1))
            if one and one.withinTakeLimit == false then
                ns:Print("Even one craft exceeds the mail collection limit.")
            elseif one then
                ns:Print(("One craft needs %d ordinary slots, including the spare after crafting. You have %d free.")
                    :format(one.requiredSlots, one.free))
            else
                ns:Print("No free bag space for that batch.")
            end
        end
        return
    end

    if fit.crafts ~= crafts then
        ns:Print(("Fitting %d crafts into %d free slots (peak use %d).")
            :format(fit.crafts, fit.free, fit.total))
    end
    if facts and fit.crafts >= (facts.maxCrafts or 0) then
        -- A low number with plenty of bag space usually means the mail, not
        -- the slots, is the limit.
        ns:Print(("The bags and mail cover %d crafts.")
            :format(facts.maxCrafts))
    end

    fitCrafts = fit.crafts
    if fitButton then
        fitButton.fitCount = fitCrafts
        fitButton.forecast = fit
    end
    self:SetCrafts(fit.crafts)
    if (fit.takes or 0) <= 0 then
        ns:Print(("Your bags already hold the materials. This batch fits %d crafts."):format(fit.crafts))
        return
    end

    ns.Mail:Start(fit.crafts, plan)
end

--------------------------------------------------------------------------------
-- Show / hide
--------------------------------------------------------------------------------

function MailUI:Close()
    if ns.Mail and ns.Mail:IsBusy() then
        ns.Mail:Stop("Stopped taking materials.")
    end
    fitCrafts = nil
    fitToken = fitToken + 1 -- cancel any queued count
    if frame then frame:Hide() end
    GameTooltip:Hide()
end

function MailUI:OnMailShow()
    -- A fresh mailbox session may show the window once, whichever of the two
    -- windows the player opened first.
    self.shownThisSession = false
    self:TryShow()
end

function MailUI:TryShow()
    if self.shownThisSession then return end
    if not (ns.Mail and ns.Mail:IsOpen()) then return end
    if not ns:SelectedRecipeID() then return end

    self:Create()
    self.shownThisSession = true

    if not ns:DB().mailPoint then
        PlaceNear(_G.InboxFrame)
    end
    crafts = math.max(1, math.min(ns:Quantity(), math.max(1, ns.Mail:MaxCraftsDefault())))
    frame:Show()
    self:Refresh(true)
    -- The number is the point of the button, so work it out before the window
    -- is painted rather than after a debounce.
    self:ComputeFit()
end

--- The selected recipe changed: show the window if it is still waiting to
--- appear, otherwise just repaint what is already on screen.
function MailUI:OnRecipeChanged()
    if self.shownThisSession and frame and frame:IsShown() then
        self:Refresh(true)
        self:ComputeFit()
    else
        self:TryShow()
    end
end

function MailUI:OnMailClose()
    self.shownThisSession = false
    fitCrafts = nil
    if frame then frame:Hide() end
end

function MailUI:Toggle()
    self:Create()
    if frame:IsShown() then
        self:Close()
    else
        if not ns:DB().mailPoint then
            PlaceNear(_G.InboxFrame)
        end
        frame:Show()
        self:Refresh(true)
        self:ComputeFit()
    end
end
