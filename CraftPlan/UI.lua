--[[----------------------------------------------------------------------------
CraftPlan - the panel.

Layout, top to bottom:

    [icon] Recipe name                    x5
           makes 5
    CRAFT  [-][ 5 ][+]          1  5  10  25
    * Checking the price of 15 x Jade...
    ------------------------------------------
    | Jade                15    have 2 +15
    ------------------------------------------
    [ Buy 15 x Jade - 1g 24s ]
    [ Buy next ] [ Profit ] [ Market ] [ Prices ]

Every state the auction house can be in is visible inside the panel: a status
line while a price or a search is outstanding, a per-row accent for what is
short, a progress line for how much is held, and a Buy bar once a price is
quoted.  Chat gets the same messages, but nothing depends on reading it.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local UI = {}
ns.UI = UI

local WIDTH = 320
local ROW_HEIGHT = 32
local MAX_ROWS = 12
local ROW_TOP = -144
local FOOTER = 62
local QUOTE_EXTRA = 32

local panel, recipeIcon, recipeIconBorder, recipeName, recipeSub, recipeMult, marketLine
local sessionLine
local quantityBox, quantityMinus, quantityPlus
local statusDot, statusText
local rows = {}
local buyNextButton, confirmButton, pricesButton, marketButton, profitButton
local progressBar, progressFill
local mailCheckbox, mailCheckLabel, mailCheckTick, labelHave
local salvagerCheckbox, salvagerCheckLabel, salvagerCheckTick
local labelReagent, labelNeed, labelMarket, marketHeader
local bill
local nextIndex = 1
local presetButtons = {}

local COLOR_RED = { 0.98, 0.42, 0.38 }
local COLOR_GREEN = { 0.42, 0.91, 0.55 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_CYAN = { 0.45, 0.86, 1.0 }
local COLOR_DIM = { 0.58, 0.58, 0.62 }
local COLOR_TEXT = { 1, 0.92, 0.78 }

local ACTIVITY_COLOR = {
    checking = COLOR_AMBER,
    searching = COLOR_AMBER,
    quoted = COLOR_CYAN,
    found = COLOR_CYAN,
    bought = COLOR_GREEN,
    error = COLOR_RED,
    info = COLOR_DIM,
}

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

--- The six RGB digits a "|cff" escape needs.
local function ColorHex(color)
    return ("%02x%02x%02x"):format(
        math.floor(color[1] * 255 + 0.5),
        math.floor(color[2] * 255 + 0.5),
        math.floor(color[3] * 255 + 0.5))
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
    local row = CreateFrame("Button", nil, panel)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 10, ROW_TOP - (index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", -10, ROW_TOP - (index - 1) * ROW_HEIGHT)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(0.35, 0.33, 0.30, 0.0)

    row.hover = nil
    row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local highlight = row:GetHighlightTexture()
    if highlight then
        highlight:SetAllPoints()
        highlight:SetVertexColor(1, 0.88, 0.6, 0.10)
    end

    row.accent = row:CreateTexture(nil, "ARTWORK")
    row.accent:SetPoint("TOPLEFT", 0, 0)
    row.accent:SetPoint("BOTTOMLEFT", 0, 0)
    row.accent:SetWidth(3)

    row.flash = row:CreateTexture(nil, "OVERLAY")
    row.flash:SetAllPoints()
    row.flash:SetColorTexture(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3], 1)
    row.flash:SetAlpha(0)

    row.bar = row:CreateTexture(nil, "ARTWORK")
    row.bar:SetPoint("BOTTOMLEFT", 38, 1)
    row.bar:SetPoint("BOTTOMRIGHT", -10, 1)
    row.bar:SetHeight(2)
    row.bar:SetColorTexture(0.25, 0.25, 0.28, 0.55)

    row.barFill = row:CreateTexture(nil, "ARTWORK")
    row.barFill:SetPoint("TOPLEFT", row.bar, "TOPLEFT", 0, 0)
    row.barFill:SetPoint("BOTTOMLEFT", row.bar, "BOTTOMLEFT", 0, 0)
    row.barFill:SetWidth(1)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", 9, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.iconBorder = row:CreateTexture(nil, "BACKGROUND")
    row.iconBorder:SetSize(22, 22)
    row.iconBorder:SetPoint("CENTER", row.icon, "CENTER", 0, 0)
    row.iconBorder:SetColorTexture(0, 0, 0, 0.6)

    row.name = Font(row, "GameFontHighlightSmall", "LEFT", 38, 8, 98, "LEFT")
    row.price = Font(row, "GameFontHighlightSmall", "LEFT", 38, -6, 98, "LEFT")
    row.market = Font(row, "GameFontHighlightSmall", "LEFT", 136, 8, 48, "LEFT")
    row.need = Font(row, "GameFontNormalSmall", "RIGHT", -84, 8, 32, "RIGHT")
    row.have = Font(row, "GameFontHighlightSmall", "RIGHT", -9, 8, 74, "RIGHT")

    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(self, button)
        local manual = button == "RightButton"
        local entry = self.entry
        if not entry or not entry.itemID then
            ns:Print("That reagent cannot be bought.")
            return
        end
        -- Read the requirement from the current bill, not from the copy this
        -- row was last painted with, so an edited quantity is always the one
        -- that gets bought.
        local live = UI:EntryFor(entry.itemID) or entry
        local quantity = (live.missing and live.missing > 0) and live.missing or live.quantity
        local shift = IsShiftKeyDown()
        -- A vendor standing open that sells this material is the closer shop.
        if ns.Vendor and ns.Vendor:Click(entry.itemID, quantity, shift, manual) then return end
        ns.Auction:Click(entry.itemID, quantity, shift, manual)
    end)

    row:SetScript("OnEnter", function(self)
        local entry = self.entry
        if not entry then return end

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local shown = false
        if entry.itemID and GameTooltip.SetItemByID then
            shown = pcall(GameTooltip.SetItemByID, GameTooltip, entry.itemID)
        end
        if not shown then
            GameTooltip:AddLine(entry.name or "Reagent", 1, 1, 1)
        end

        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Required", tostring(entry.quantity), 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("In bags", tostring(entry.have), 0.8, 0.8, 0.8, 1, 1, 1)
        if (entry.mail or 0) > 0 then
            GameTooltip:AddDoubleLine("In the mail", tostring(entry.mail),
                0.8, 0.8, 0.8, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
        end
        if (entry.incoming or 0) > 0 then
            GameTooltip:AddDoubleLine("On the way", tostring(entry.incoming),
                0.8, 0.8, 0.8, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
        end
        GameTooltip:AddDoubleLine("Still short", tostring(entry.missing),
            0.8, 0.8, 0.8, entry.missing > 0 and COLOR_RED[1] or COLOR_GREEN[1],
            entry.missing > 0 and COLOR_RED[2] or COLOR_GREEN[2],
            entry.missing > 0 and COLOR_RED[3] or COLOR_GREEN[3])

        if entry.itemID and ns.Vendor then
            local vendorIndex = ns.Vendor:Index(entry.itemID)
            local vendorInfo = vendorIndex and ns.Vendor:Info(vendorIndex)
            if vendorInfo then
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine(("This vendor sells %d for"):format(vendorInfo.stack), ns:Money(vendorInfo.price),
                    0.75, 0.75, 0.75, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
                local count = ns.Vendor:OrderSize(vendorInfo, entry.missing > 0 and entry.missing or entry.quantity)
                GameTooltip:AddLine(count > 0 and ("Click the row to buy %d from this vendor."):format(count)
                    or "This vendor is out of stock.", 0.55, 0.9, 1)
            end
        end

        if entry.itemID then
            local full = ns.Profit and ns.Profit.EntryValue and ns.Profit:EntryValue(entry, entry.quantity, true)
            local unit = full and full.lowest or (ns.Price and ns.Price:UnitPrice(entry.itemID))
            if unit then
                GameTooltip:AddLine(" ")
                local fromVendor = full and full.vendor and not full.merged
                local label = fromVendor and (full.estimated and "Estimated vendor unit" or "Vendor unit")
                    or "Cheapest unit"
                GameTooltip:AddDoubleLine(label,
                    ns:Money(unit),
                    0.75, 0.75, 0.75, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
                -- Prices outlive a reload now, so say when the book is old.
                local age = full and full.age or (not fromVendor and ns.Price.Age and ns.Price:Age(entry.itemID))
                if age and age > (ns.Price.FRESH_FOR or 600) then
                    GameTooltip:AddLine(("prices checked %s ago"):format(ns:AgeText(age)),
                        0.62, 0.62, 0.62)
                end
                if entry.missing > 0 then
                    local buyCost, partial
                    if full then
                        local quote = ns.Profit:EntryValue(entry, entry.missing, true)
                        if quote then buyCost, partial = quote.cost, quote.partial or quote.estimated end
                    else
                        buyCost, partial = ns.Price:CostFor(entry.itemID, entry.missing)
                    end
                    if buyCost then
                        GameTooltip:AddDoubleLine(("Buy %d"):format(entry.missing),
                            (partial and "~" or "") .. ns:Money(buyCost),
                            0.75, 0.75, 0.75, 1, 1, 1)
                    end
                end
                local fullCost = full and full.cost or ns.Price:CostFor(entry.itemID, entry.quantity)
                if fullCost then
                    GameTooltip:AddDoubleLine(("Replace %d at current prices"):format(entry.quantity),
                        "~" .. ns:Money(fullCost), 0.75, 0.75, 0.75, 0.75, 0.75, 0.75)
                end
                for _, input in ipairs(UI.profit and UI.profit.inputs or {}) do
                    if input.itemID == entry.itemID and input.unit then
                        GameTooltip:AddDoubleLine("Plan average per unit", ("%.3fs"):format(input.unit / 100))
                        break
                    end
                end
            end

            local marketRow = UI.marketAnalysis and UI.marketAnalysis.byItem[entry.itemID]
            if marketRow and ns.Market then
                pcall(ns.Market.AddTooltipLines, ns.Market, GameTooltip, marketRow)
            end

            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click: buy the shortfall", 0.55, 0.9, 1)
            GameTooltip:AddLine("Click again on the Buy bar to confirm", 0.55, 0.9, 1)
            GameTooltip:AddLine("Right-click: manual quote without profit checks", 1, 0.75, 0.3)
            GameTooltip:AddLine("Shift-click: only list the auctions", 0.55, 0.9, 1)
        end
        GameTooltip:Show()
        UI.tooltipRow = self
    end)

    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
        UI.tooltipRow = nil
    end)

    row:Hide()
    rows[index] = row
    return row
end

--------------------------------------------------------------------------------
-- Panel
--------------------------------------------------------------------------------

local function SavePosition()
    local left, top = panel:GetLeft(), panel:GetTop()
    if left and top then
        ns:DB().point = { x = left, y = top }
    end
end

local function PlaceNear(target)
    panel:ClearAllPoints()
    if not target or not target:IsShown() then
        panel:SetPoint("CENTER", UIParent, "CENTER", -330, 0)
        return
    end
    panel:SetPoint("TOPLEFT", target, "TOPRIGHT", 8, -26)

    local right, screenRight = panel:GetRight(), UIParent:GetRight()
    if right and screenRight and right > screenRight - 4 then
        panel:ClearAllPoints()
        panel:SetPoint("TOPRIGHT", target, "TOPLEFT", -8, -26)
    end
end

local function UpdatePresetHighlight()
    local current = ns:Quantity()
    for value, button in pairs(presetButtons) do
        if value == current then
            button.selected:SetAlpha(1)
        else
            button.selected:SetAlpha(0)
        end
    end
end

--- Paints the "Salvager" box: ticked when the buff is counted, and its label
--- carries the chance in use.
local function UpdateSalvagerCheck()
    if not salvagerCheckbox then return end
    -- Core defines these; the offline UI tests load this file without it.
    local enabled = (not ns.Salvager) or ns:Salvager()
    if enabled then
        salvagerCheckTick:Show()
        SetColor(salvagerCheckLabel, COLOR_TEXT)
    else
        salvagerCheckTick:Hide()
        SetColor(salvagerCheckLabel, COLOR_DIM)
    end
    local bonus = ns.SalvagerBonus and ns:SalvagerBonus() or 0.5
    salvagerCheckLabel:SetText(("Salvager %g%%"):format(bonus * 100))
end

--- Paints the "Check mail" box and the HAVE column heading.
local function UpdateMailCheck()
    if not mailCheckbox then return end
    if ns:CheckMail() then
        mailCheckTick:Show()
        SetColor(mailCheckLabel, COLOR_TEXT)
        if labelHave then labelHave:SetText("HAVE+MAIL") end
    else
        mailCheckTick:Hide()
        SetColor(mailCheckLabel, COLOR_DIM)
        if labelHave then labelHave:SetText("HAVE") end
    end
end

function UI:Create()
    if panel then return panel end

    panel = CreateFrame("Frame", "CraftPlanFrame", UIParent, "ButtonFrameTemplate")
    panel:SetSize(WIDTH, 300)
    -- Sits above both the profession window and the auction house, otherwise
    -- the auction house draws over the panel and swallows clicks on the X.
    panel:SetFrameStrata("FULLSCREEN_DIALOG")
    panel:SetFrameLevel(200)
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:Hide()

    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, panel)
    end
    if panel.SetTitle then
        pcall(panel.SetTitle, panel, "Craft Plan")
    elseif panel.TitleText then
        panel.TitleText:SetText("Craft Plan")
    end

    --[[
    Close button.

    The template's own CloseButton sits just outside the frame's corner art and
    its clickable rect does not line up with what it draws, which makes it look
    present but respond only in a small odd spot (and moving it inside puts it
    under the border art, i.e. invisible).  So it is replaced with a plain button
    drawn above the frame's own textures: a visible glyph, a hit area larger than
    the glyph, and a frame level well above the title bar and the drag area.
    ]]--
    if panel.CloseButton then
        panel.CloseButton:Hide()
    end

    local close = CreateFrame("Button", "CraftPlanCloseButton", panel)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -5, -5)
    -- A child frame may live in a higher strata than its parent, and this one
    -- has to: the panel's own border art is drawn on top of the panel, so a
    -- higher *frame level* alone still leaves the button buried under it.
    close:SetFrameStrata("TOOLTIP")
    close:SetFrameLevel(500)
    close:SetHitRectInsets(-7, -7, -7, -7)

    local closePlate = close:CreateTexture(nil, "BACKGROUND")
    closePlate:SetAllPoints()
    closePlate:SetColorTexture(0.04, 0.04, 0.05, 0.55)

    close:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local closeHover = close:GetHighlightTexture()
    if closeHover then
        closeHover:SetAllPoints()
        closeHover:SetVertexColor(1, 0.32, 0.28, 0.45)
    end

    local closeGlyph = close:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    closeGlyph:SetPoint("CENTER", 0, -1)
    closeGlyph:SetText("x")
    closeGlyph:SetTextColor(0.88, 0.85, 0.80)

    close:SetScript("OnClick", function()
        UI:Close()
    end)
    close:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Close", 1, 1, 1)
        GameTooltip:AddLine("Escape also closes it", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    close:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    panel.CloseButton = close

    -- Soft wash so the panel content reads as one surface.
    local wash = panel:CreateTexture(nil, "BACKGROUND", nil, 1)
    wash:SetPoint("TOPLEFT", 7, -26)
    wash:SetPoint("BOTTOMRIGHT", -7, 7)
    wash:SetColorTexture(0.03, 0.03, 0.05, 0.45)

    local dragArea = panel.TitleContainer or panel
    dragArea:EnableMouse(true)
    dragArea:RegisterForDrag("LeftButton")
    dragArea:SetScript("OnDragStart", function() panel:StartMoving() end)
    dragArea:SetScript("OnDragStop", function()
        panel:StopMovingOrSizing()
        SavePosition()
    end)

    -- Header ------------------------------------------------------------------
    recipeIconBorder = panel:CreateTexture(nil, "ARTWORK")
    recipeIconBorder:SetSize(38, 38)
    recipeIconBorder:SetPoint("TOPLEFT", 11, -27)
    recipeIconBorder:SetColorTexture(1, 1, 1, 0.85)

    recipeIcon = panel:CreateTexture(nil, "ARTWORK")
    recipeIcon:SetSize(34, 34)
    recipeIcon:SetPoint("CENTER", recipeIconBorder, "CENTER", 0, 0)
    recipeIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    recipeName = Font(panel, "GameFontNormal", "TOPLEFT", 56, -31, 186, "LEFT")
    recipeMult = Font(panel, "GameFontNormalLarge", "TOPRIGHT", -12, -29, nil, "RIGHT")
    recipeSub = Font(panel, "GameFontHighlightSmall", "TOPLEFT", 56, -49, 252, "LEFT")

    -- One line of market context under the recipe: which reagent is driving the
    -- price, how far today is from normal, and whether a cheap listing is a
    -- teaser.  The full table lives in the Market window.
    marketLine = Font(panel, "GameFontHighlightSmall", "TOPLEFT", 56, -63, 252, "LEFT")
    marketLine:SetText("")

    --[[
    The auction house session line.

    While buying, the two numbers that matter are what has been paid at the
    auction house and what the plan those materials feed is expected to pay
    back.  They sit here, above the craft count, because they answer the
    question the purchase was made for; the detail and the previous visits are
    one click away.
    ]]--
    sessionLine = Font(panel, "GameFontHighlightSmall", "TOPLEFT", 56, -76, 252, "LEFT")
    sessionLine:SetText("")

    local sessionHit = CreateFrame("Button", nil, panel)
    sessionHit:SetPoint("TOPLEFT", 56, -75)
    sessionHit:SetSize(252, 13)
    sessionHit:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("This auction house visit", 1, 1, 1)
        local current = ns.Session and ns.Session:Current()
        if current then
            for _, line in ipairs(ns.Session:TooltipLines(current)) do
                GameTooltip:AddLine(line, 0.85, 0.85, 0.85, true)
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click for every purchase and previous visits.", 0.55, 0.9, 1)
        else
            GameTooltip:AddLine("Nothing bought at the auction house yet.", 0.62, 0.62, 0.62)
            GameTooltip:AddLine("The visit starts with your first purchase.", 0.62, 0.62, 0.62)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click for previous visits.", 0.55, 0.9, 1)
        end
        GameTooltip:Show()
    end)
    sessionHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    sessionHit:SetScript("OnClick", function()
        if ns.SessionUI then ns.SessionUI:Toggle() end
    end)

    -- The recipe line also carries the best profit route; make it clickable so
    -- the full sell/disenchant breakdown is one click away.
    local profitHit = CreateFrame("Button", nil, panel)
    profitHit:SetPoint("TOPLEFT", 56, -49)
    profitHit:SetSize(252, 12)
    profitHit:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Profit", 1, 1, 1)
        if UI.profit then
            for _, line in ipairs(ns.Profit:TooltipLines(UI.profit)) do
                GameTooltip:AddLine(line, 0.85, 0.85, 0.85, true)
            end
        else
            GameTooltip:AddLine("No profit estimate yet - press Prices.", 0.62, 0.62, 0.62)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click for the full sell / disenchant breakdown.", 0.55, 0.9, 1)
        GameTooltip:Show()
    end)
    profitHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    profitHit:SetScript("OnClick", function()
        if ns.ProfitUI then ns.ProfitUI:Toggle() end
    end)

    -- Quantity ---------------------------------------------------------------
    local qtyLabel = Font(panel, "GameFontNormalSmall", "TOPLEFT", 14, -93, nil, "LEFT")
    qtyLabel:SetText("CRAFT")
    SetColor(qtyLabel, COLOR_DIM)

    quantityMinus = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    quantityMinus:SetSize(18, 18)
    quantityMinus:SetPoint("TOPLEFT", 62, -90)
    quantityMinus:SetText("-")
    quantityMinus:SetScript("OnClick", function() ns:SetQuantity(ns:Quantity() - 1) end)

    quantityBox = CreateFrame("EditBox", "CraftPlanQuantityBox", panel, "InputBoxTemplate")
    quantityBox:SetSize(42, 18)
    quantityBox:SetPoint("LEFT", quantityMinus, "RIGHT", 4, 0)
    quantityBox:SetAutoFocus(false)
    quantityBox:SetNumeric(true)
    quantityBox:SetJustifyH("CENTER")

    -- The value is committed as it is typed, not only on Enter. Otherwise
    -- typing 40 and clicking a reagent straight away would leave the plan on
    -- whatever preset was clicked last, and that is what would be bought.
    local function CommitQuantity(box, silent)
        local value = tonumber(box:GetText())
        if value and value >= 1 then
            ns:SetQuantity(value)
        elseif not silent then
            box:SetText(tostring(ns:Quantity()))
        end
    end

    quantityBox:SetScript("OnTextChanged", function(self)
        if not self:HasFocus() then return end
        CommitQuantity(self, true)
    end)
    quantityBox:SetScript("OnEnterPressed", function(self)
        CommitQuantity(self)
        self:ClearFocus()
    end)
    quantityBox:SetScript("OnEditFocusGained", function(self)
        self:HighlightText()
    end)
    quantityBox:SetScript("OnEditFocusLost", function(self)
        CommitQuantity(self)
        self:SetText(tostring(ns:Quantity()))
    end)
    quantityBox:SetScript("OnEscapePressed", function(self)
        self:SetText(tostring(ns:Quantity()))
        self:ClearFocus()
    end)
    quantityBox:EnableMouseWheel(true)
    quantityBox:SetScript("OnMouseWheel", function(self, delta)
        ns:SetQuantity(ns:Quantity() + (delta > 0 and 1 or -1))
    end)

    quantityPlus = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    quantityPlus:SetSize(18, 18)
    quantityPlus:SetPoint("LEFT", quantityBox, "RIGHT", 4, 0)
    quantityPlus:SetText("+")
    quantityPlus:SetScript("OnClick", function() ns:SetQuantity(ns:Quantity() + 1) end)

    local previous
    for _, preset in ipairs({ 1, 5, 10, 25 }) do
        local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        button:SetSize(24, 18)
        if previous then
            button:SetPoint("LEFT", previous, "RIGHT", 3, 0)
        else
            button:SetPoint("LEFT", quantityPlus, "RIGHT", 12, 0)
        end
        button:SetText(tostring(preset))
        button:SetScript("OnClick", function() ns:SetQuantity(preset) end)

        local selected = button:CreateTexture(nil, "OVERLAY")
        selected:SetAllPoints()
        selected:SetColorTexture(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3], 0.22)
        selected:SetAlpha(0)

        presetButtons[preset] = button
        button.selected = selected
        previous = button
    end

    -- Status -----------------------------------------------------------------
    statusDot = panel:CreateTexture(nil, "ARTWORK")
    statusDot:SetSize(6, 6)
    statusDot:SetPoint("TOPLEFT", 15, -115)
    statusDot:SetColorTexture(1, 1, 1, 1)

    statusText = Font(panel, "GameFontHighlightSmall", "TOPLEFT", 26, -118, 280, "LEFT")
    statusText:SetText("Ready")

    -- Column labels, so the two numbers on each row mean something.
    labelReagent = Font(panel, "GameFontNormalSmall", "TOPLEFT", 38, -130, 98, "LEFT")
    labelReagent:SetText("REAGENT")
    SetColor(labelReagent, COLOR_DIM)

    labelNeed = Font(panel, "GameFontNormalSmall", "TOPRIGHT", -84, -130, 32, "RIGHT")
    labelNeed:SetText("NEED")
    SetColor(labelNeed, COLOR_DIM)

    labelHave = Font(panel, "GameFontNormalSmall", "TOPRIGHT", -9, -130, 74, "RIGHT")
    labelHave:SetText("HAVE+MAIL")
    SetColor(labelHave, COLOR_DIM)

    -- The badge beside each reagent is a column, so it needs a heading too.
    -- Hovering or clicking the heading explains every value it can contain.
    labelMarket = Font(panel, "GameFontNormalSmall", "TOPLEFT", 136, -130, 48, "LEFT")
    labelMarket:SetText("MARKET")
    SetColor(labelMarket, COLOR_DIM)

    marketHeader = CreateFrame("Button", nil, panel)
    marketHeader:SetPoint("TOPLEFT", 136, -130)
    marketHeader:SetSize(48, 14)
    marketHeader:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("MARKET column", 1, 1, 1)
        if ns.Market and ns.Market.LegendLines then
            for _, line in ipairs(ns.Market:LegendLines()) do
                GameTooltip:AddLine(line, 0.82, 0.82, 0.82, true)
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click to print this list to chat.", 0.55, 0.9, 1)
        GameTooltip:Show()
    end)
    marketHeader:SetScript("OnLeave", function() GameTooltip:Hide() end)
    marketHeader:SetScript("OnClick", function()
        if ns.Market and ns.Market.Legend then ns.Market:Legend() end
    end)

    for index = 1, MAX_ROWS do
        CreateRow(index)
    end

    -- Footer -----------------------------------------------------------------
    buyNextButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    buyNextButton:SetSize(100, 22)
    buyNextButton:Hide()
    buyNextButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    buyNextButton:SetScript("OnClick", function(_, button) UI:BuyNextMissing(button == "RightButton") end)
    buyNextButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Left-click to request or confirm a purchase.")
        GameTooltip:AddLine("Right-click for one manual quote without ROI or profit checks.", 1, .75, .3)
        GameTooltip:AddLine("Review the total and left-click to confirm. Spending ceilings still apply.")
        GameTooltip:Show()
    end)
    buyNextButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    profitButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    profitButton:SetSize(50, 22)
    profitButton:SetText("Profit")
    profitButton:Hide()
    profitButton:SetScript("OnClick", function()
        if ns.ProfitUI then ns.ProfitUI:Toggle() end
    end)
    profitButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Sell / disenchant profit", 1, 1, 1)
        GameTooltip:AddLine("Full material cost, sale value and expected",
            0.8, 0.8, 0.8)
        GameTooltip:AddLine("disenchant value for the whole batch.",
            0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    profitButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    pricesButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    pricesButton:SetSize(74, 22)
    pricesButton:SetText("Prices")
    pricesButton:Hide()
    pricesButton:SetScript("OnClick", function() UI:ScanPrices(true) end)
    pricesButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Scan reagent prices", 1, 1, 1)
        GameTooltip:AddLine("Prices the reagents, the crafted item, and its", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("disenchant materials at the auction house.", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("With Auctionator installed, also opens its Shopping",
            0.8, 0.8, 0.8)
        GameTooltip:AddLine("search for all of them once the scan finishes.",
            0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    pricesButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    marketButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    marketButton:SetSize(60, 22)
    marketButton:SetText("Market")
    marketButton:Hide()
    marketButton:SetScript("OnClick", function()
        if ns.MarketUI then ns.MarketUI:Toggle() end
    end)
    marketButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Market breakdown", 1, 1, 1)
        GameTooltip:AddLine("Which reagent is driving the price, how far it is",
            0.8, 0.8, 0.8)
        GameTooltip:AddLine("from normal, and what the cheap listings really cost.",
            0.8, 0.8, 0.8)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Also shows when the plan is usually cheapest,", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("with a trend of the prices collected so far.", 0.8, 0.8, 0.8)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Prices also searches every reagent in Auctionator.",
            0.55, 0.9, 1)
        GameTooltip:Show()
    end)
    marketButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    confirmButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    confirmButton:SetHeight(24)
    confirmButton:SetPoint("BOTTOMLEFT", 12, 62)
    confirmButton:SetPoint("BOTTOMRIGHT", -12, 62)
    confirmButton:Hide()
    confirmButton:SetScript("OnClick", function()
        if ns.Vendor and ns.Vendor:Pending() then
            ns.Vendor:Confirm()
        else
            ns.Auction:Confirm()
        end
    end)

    --[[
    "Check mail" - whether the mailbox is part of the answer.

    On, the panel counts what the last mailbox read saw plus anything bought
    since that is still on its way.  Off, it answers with the bags alone.
    ]]--
    mailCheckbox = CreateFrame("Button", "CraftPlanMailCheck", panel)
    mailCheckbox:SetSize(150, 16)
    mailCheckbox:SetPoint("BOTTOMLEFT", 14, 38)

    local boxEdge = mailCheckbox:CreateTexture(nil, "ARTWORK")
    boxEdge:SetSize(14, 14)
    boxEdge:SetPoint("LEFT", 0, 0)
    boxEdge:SetColorTexture(0.55, 0.51, 0.44, 0.95)

    local boxFill = mailCheckbox:CreateTexture(nil, "ARTWORK", nil, 1)
    boxFill:SetSize(12, 12)
    boxFill:SetPoint("CENTER", boxEdge, "CENTER", 0, 0)
    boxFill:SetColorTexture(0.05, 0.05, 0.07, 1)

    mailCheckTick = mailCheckbox:CreateTexture(nil, "OVERLAY")
    mailCheckTick:SetSize(14, 14)
    mailCheckTick:SetPoint("CENTER", boxEdge, "CENTER", 0, 0)
    mailCheckTick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")

    mailCheckLabel = Font(mailCheckbox, "GameFontHighlightSmall", "LEFT", 20, 0, 128, "LEFT")
    mailCheckLabel:SetText("Check mail")

    mailCheckbox:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local boxHover = mailCheckbox:GetHighlightTexture()
    if boxHover then
        boxHover:SetAllPoints()
        boxHover:SetVertexColor(1, 0.88, 0.6, 0.10)
    end

    mailCheckbox:SetScript("OnClick", function()
        ns:SetCheckMail(not ns:CheckMail())
    end)
    mailCheckbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Check mail", 1, 1, 1)
        GameTooltip:AddLine("Count the materials in your mailbox, and the ones you",
            0.85, 0.85, 0.85)
        GameTooltip:AddLine("have just bought that are still on their way to it.",
            0.85, 0.85, 0.85)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Unticked: only what is in your bags counts.", 0.6, 0.85, 0.9)
        GameTooltip:Show()
    end)
    mailCheckbox:SetScript("OnLeave", function() GameTooltip:Hide() end)

    --[[
    "Salvager" - whether the Arcane Salvager buff is part of the disenchant
    answer.  On, a green item's dust and essence get the buff's extra roll; off,
    the plain table is used.
    ]]--
    salvagerCheckbox = CreateFrame("Button", "CraftPlanSalvagerCheck", panel)
    salvagerCheckbox:SetSize(130, 16)
    -- Beside "Check mail", on the same line.
    salvagerCheckbox:SetPoint("LEFT", mailCheckbox, "RIGHT", 6, 0)

    local salvagerEdge = salvagerCheckbox:CreateTexture(nil, "ARTWORK")
    salvagerEdge:SetSize(14, 14)
    salvagerEdge:SetPoint("LEFT", 0, 0)
    salvagerEdge:SetColorTexture(0.55, 0.51, 0.44, 0.95)

    local salvagerFill = salvagerCheckbox:CreateTexture(nil, "ARTWORK", nil, 1)
    salvagerFill:SetSize(12, 12)
    salvagerFill:SetPoint("CENTER", salvagerEdge, "CENTER", 0, 0)
    salvagerFill:SetColorTexture(0.05, 0.05, 0.07, 1)

    salvagerCheckTick = salvagerCheckbox:CreateTexture(nil, "OVERLAY")
    salvagerCheckTick:SetSize(14, 14)
    salvagerCheckTick:SetPoint("CENTER", salvagerEdge, "CENTER", 0, 0)
    salvagerCheckTick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")

    salvagerCheckLabel = Font(salvagerCheckbox, "GameFontHighlightSmall", "LEFT", 20, 0, 108, "LEFT")
    salvagerCheckLabel:SetText("Salvager")

    salvagerCheckbox:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local salvagerHover = salvagerCheckbox:GetHighlightTexture()
    if salvagerHover then
        salvagerHover:SetAllPoints()
        salvagerHover:SetVertexColor(1, 0.88, 0.6, 0.10)
    end

    salvagerCheckbox:SetScript("OnClick", function()
        ns:SetSalvager(not ns:Salvager())
    end)
    salvagerCheckbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Arcane Salvager", 1, 1, 1)
        GameTooltip:AddLine("Greens only: when dust or essence drops, the buff",
            0.85, 0.85, 0.85)
        GameTooltip:AddLine("gives it a chance to drop one more, and the",
            0.85, 0.85, 0.85)
        GameTooltip:AddLine("profit counts that as extra material.", 0.85, 0.85, 0.85)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(("Chance used: %g%%. /cp salvager bonus <pct> changes it."):format(
            (ns.SalvagerBonus and ns:SalvagerBonus() or 0.5) * 100),
            0.7, 0.85, 0.95)
        GameTooltip:AddLine("Unticked: the plain table, no buff.", 0.6, 0.85, 0.9)
        GameTooltip:Show()
    end)
    salvagerCheckbox:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- A thin line at the very bottom fills as the bill is satisfied.
    progressBar = panel:CreateTexture(nil, "ARTWORK")
    progressBar:SetPoint("BOTTOMLEFT", 9, 6)
    progressBar:SetPoint("BOTTOMRIGHT", -9, 6)
    progressBar:SetHeight(3)
    progressBar:SetColorTexture(0.2, 0.2, 0.22, 0.7)

    progressFill = panel:CreateTexture(nil, "ARTWORK")
    progressFill:SetPoint("TOPLEFT", progressBar, "TOPLEFT", 0, 0)
    progressFill:SetPoint("BOTTOMLEFT", progressBar, "BOTTOMLEFT", 0, 0)
    progressFill:SetWidth(1)
    progressFill:SetColorTexture(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3], 0.75)

    -- One OnUpdate for fade-in, the animated status dots, the quote pulse and
    -- row flashes: every animated thing in the panel.
    local fadeAt
    panel:HookScript("OnShow", function(self)
        fadeAt = GetTime()
        self:SetAlpha(0)
        if self.CloseButton then
            self.CloseButton:Show()
        end
        -- Fail-safe: even if OnUpdate is replaced by another addon, the panel
        -- must not stay invisible.
        if C_Timer and C_Timer.After then
            C_Timer.After(0.2, function()
                if panel then panel:SetAlpha(1) end
            end)
        end
    end)
    panel:SetScript("OnUpdate", function(self)
        if fadeAt then
            local progress = (GetTime() - fadeAt) / 0.12
            if progress >= 1 then
                self:SetAlpha(1)
                fadeAt = nil
            else
                self:SetAlpha(progress)
            end
        end

        local activity = ns.Auction:GetActivity()
        if activity and (activity.kind == "checking" or activity.kind == "searching") then
            local dots = string.rep(".", (math.floor(GetTime() * 3) % 3) + 1)
            statusText:SetText(activity.text .. dots)
        elseif not activity and ns.Price and ns.Price.scanning then
            local dots = string.rep(".", (math.floor(GetTime() * 3) % 3) + 1)
            statusText:SetText("Pricing reagents" .. dots)
            SetColor(statusText, COLOR_AMBER)
            statusDot:SetColorTexture(COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3], 1)
        end

        -- A finished message should not sit there for the rest of the session:
        -- after a while the line goes back to being an idle hint.
        local stale = activity and (GetTime() - (activity.at or 0)) > 25
        if stale and not UI.staleShown and not (ns.Auction.quote and ns.Auction.quote.manual) then
            UI.staleShown = true
            statusText:SetText(ns.Auction:IsOpen() and "Ready - click a reagent"
                or ((ns.Vendor and ns.Vendor:Available()) and "Vendor open - click a reagent to buy it here"
                    or "Open the auction house to buy"))
            SetColor(statusText, COLOR_DIM)
            statusDot:SetColorTexture(COLOR_DIM[1], COLOR_DIM[2], COLOR_DIM[3], 0.8)
        elseif not stale then
            UI.staleShown = false
        end

        if confirmButton:IsShown() and ns.Auction:PendingQuote() then
            confirmButton:SetAlpha(0.82 + 0.18 * math.sin(GetTime() * 5))
        else
            confirmButton:SetAlpha(1)
        end

        local now = GetTime()
        for index = 1, MAX_ROWS do
            local row = rows[index]
            if row.flashUntil then
                local left = (row.flashUntil - now) / 0.9
                if left <= 0 then
                    row.flashUntil = nil
                    row.flash:SetAlpha(0)
                else
                    row.flash:SetAlpha(math.min(0.45, left * 0.45))
                end
            end
        end
    end)

    local saved = ns:DB().point
    if saved then
        panel:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
    else
        PlaceNear(_G.ProfessionsFrame)
    end

    -- Escape closes the panel like any Blizzard window.
    if type(UISpecialFrames) == "table" then
        local listed = false
        for _, name in ipairs(UISpecialFrames) do
            if name == "CraftPlanFrame" then
                listed = true
                break
            end
        end
        if not listed then
            UISpecialFrames[#UISpecialFrames + 1] = "CraftPlanFrame"
        end
    end

    return panel
end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

local function SetRowVisible(row, visible)
    if visible then row:Show() else row:Hide() end
end

--- The current bill's entry for an item.
function UI:EntryFor(itemID)
    if not bill or not itemID then return nil end
    for _, entry in ipairs(bill.entries) do
        if entry.itemID == itemID then return entry end
    end
    return nil
end

--- The column headings belong to the reagent rows; without a plan they would
--- sit on top of the footer, so they are hidden with the rows.
local function ShowColumnHeadings(shown)
    for _, heading in ipairs({ labelReagent, labelNeed, labelHave, labelMarket,
        marketHeader }) do
        if heading then
            if shown then heading:Show() else heading:Hide() end
        end
    end
end

--- The session line: what this visit has cost, and what the plan returns.
-- Kept out of Refresh's painting body because the line is also shown when no
-- recipe is selected - money spent is still money spent.
local function SessionText()
    if not (ns.Session and ns.Session.Current) then return nil end
    local current = ns.Session:Current()
    if not current then return nil end

    local spent = current.spent > 0 and ns.Session.Money(current.spent) or "?"
    local parts = { ("|cff%sSPENT %s|r"):format(ColorHex(COLOR_TEXT), spent) }

    if current.receive then
        local color = not current.profit and COLOR_AMBER or current.profit >= 0 and COLOR_GREEN or COLOR_RED
        local mark = (current.projection and current.projection.uncertain) and "~" or ""
        parts[#parts + 1] = ("|cff%sRETURNS %s%s|r"):format(
            ColorHex(color), mark, ns.Session.Money(current.receive))
    elseif current.bill then
        parts[#parts + 1] = ("|cff%sRETURNS --|r"):format(ColorHex(COLOR_DIM))
    else
        parts[#parts + 1] = ("|cff%sno plan|r"):format(ColorHex(COLOR_DIM))
    end
    return table.concat(parts, "  -  ")
end

function UI:Refresh()
    if not panel or not panel:IsShown() then
        -- The market window can be open while the plan is closed; it still
        -- needs to repaint when a scan finishes.
        if ns.MarketUI and ns.MarketUI.Refresh then
            pcall(ns.MarketUI.Refresh, ns.MarketUI)
        end
        if ns.ProfitUI and ns.ProfitUI.Refresh then
            pcall(ns.ProfitUI.Refresh, ns.ProfitUI)
        end
        if ns.SessionUI and ns.SessionUI.Refresh then
            pcall(ns.SessionUI.Refresh, ns.SessionUI)
        end
        return
    end

    if quantityBox and not quantityBox:HasFocus() then
        quantityBox:SetText(tostring(ns:Quantity()))
    end
    UpdatePresetHighlight()
    UpdateMailCheck()
    UpdateSalvagerCheck()

    local recipeID = ns:SelectedRecipeID()
    bill = ns.Bill:Build(recipeID, ns:Quantity())
    local analysis
    if ns.Market and ns.Market.Analyze then
        local ok, value = pcall(ns.Market.Analyze, ns.Market, bill)
        if ok then analysis = value end
    end
    UI.marketAnalysis = analysis

    local profit
    if ns.Profit and ns.Profit.Analyze then
        -- The plan header shows the profit used for purchase decisions. The
        -- optional cash-only comparison is labelled separately in Profit.
        local owned = ns:DB().ownedFree and not ns.Profit:GuardEnabled()
        local profitBill = owned and ns.Bill:Build(recipeID, ns:Quantity(), true) or bill
        local order = ns.Profit.PendingOrder and ns.Profit:PendingOrder(profitBill)
        local ok, value = pcall(ns.Profit.Analyze, ns.Profit, profitBill, owned, order)
        if ok then profit = value end
    end
    UI.profit = profit

    -- Status line ------------------------------------------------------------
    local activity = ns.Auction:GetActivity()
    if activity and (GetTime() - (activity.at or 0)) > 25 then
        activity = nil
    end

    if activity then
        local color = ACTIVITY_COLOR[activity.kind] or COLOR_DIM
        statusDot:SetColorTexture(color[1], color[2], color[3], 1)
        statusText:SetText(activity.text)
        SetColor(statusText, color)
    elseif ns.Price and ns.Price.scanning then
        local remaining = #ns.Price.queue + (ns.Price.waiting and 1 or 0)
        statusDot:SetColorTexture(COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3], 1)
        statusText:SetText(("Pricing reagents (%d left)"):format(remaining))
        SetColor(statusText, COLOR_AMBER)
    else
        statusDot:SetColorTexture(COLOR_DIM[1], COLOR_DIM[2], COLOR_DIM[3], 0.8)
        statusText:SetText(ns.Auction:IsOpen() and "Ready - click a reagent"
            or ((ns.Vendor and ns.Vendor:Available()) and "Vendor open - click a reagent to buy it here"
                or "Open the auction house to buy"))
        SetColor(statusText, COLOR_DIM)
    end

    if not bill then
        recipeName:SetText("No recipe selected")
        SetColor(recipeName, COLOR_DIM)
        recipeMult:SetText("")
        recipeSub:SetText("Open your profession window and pick a recipe")
        SetColor(recipeSub, COLOR_DIM)
        recipeIcon:SetTexture(134400)
        recipeIconBorder:SetColorTexture(0.3, 0.3, 0.32, 0.6)
        for index = 1, MAX_ROWS do SetRowVisible(rows[index], false) end
        buyNextButton:Hide()
        pricesButton:Hide()
        if marketButton then marketButton:Hide() end
        if profitButton then profitButton:Hide() end
        if marketLine then marketLine:SetText("") end
        if sessionLine then sessionLine:SetText(SessionText() or "") end
        ShowColumnHeadings(false)
        confirmButton:Hide()
        progressFill:SetWidth(1)
        panel:SetHeight(176)
        return
    end

    -- Prices ---------------------------------------------------------------
    -- Costs are for what is still missing, which is what the player will
    -- actually spend; the tooltip shows the cost of the whole requirement.
    if ns.Price then
        local ids, saleIDs = {}, {}
        for _, entry in ipairs(bill.entries) do
            for _, id in ipairs(entry.itemIDs or {entry.itemID}) do ids[#ids + 1] = id end
        end
        if bill.outputItemID then
            ids[#ids + 1] = bill.outputItemID
            saleIDs[bill.outputItemID] = true
        end
        if profit and profit.disenchant and profit.disenchant.rows then
            for _, row in ipairs(profit.disenchant.rows) do
                if row.itemID then
                    ids[#ids + 1] = row.itemID
                    saleIDs[row.itemID] = true
                end
            end
        end
        if #ids > 0 then ns.Price:EnsureFor(ids, saleIDs) end
    end

    local costs, totalCost, pricedCount = {}, 0, 0
    for index, entry in ipairs(bill.entries) do
        if entry.itemID and entry.missing > 0 and ns.Price then
            local row = analysis and analysis.byItem[entry.itemID]
            local cost = row and row.cost or ns.Price:CostFor(entry.itemID, entry.missing)
            costs[index] = cost
            if cost then
                totalCost = totalCost + cost
                pricedCount = pricedCount + 1
            end
        end
    end

    -- Header -----------------------------------------------------------------
    local red, green, blue = QualityFor(bill.outputItemID)
    recipeName:SetText(bill.name)
    recipeName:SetTextColor(red, green, blue)
    recipeMult:SetText("x" .. bill.crafts)
    SetColor(recipeMult, COLOR_TEXT)
    recipeIcon:SetTexture(ns:ItemIcon(bill.outputItemID or bill.entries[1] and bill.entries[1].itemID))
    recipeIconBorder:SetColorTexture(red, green, blue, 0.55)

    local sub = ("makes %d"):format(bill.outputCount)
    if bill.reagentsPending then
        sub = sub .. "   |cffffd100Waiting for reagents|r"
    elseif bill.missingCount > 0 then
        sub = sub .. ("   |cffff6b61%d short|r"):format(bill.missingCount)
    else
        local inPost = false
        for _, entry in ipairs(bill.entries) do
            if (entry.inMail or 0) > 0 then
                inPost = true
                break
            end
        end
        if inPost then
            sub = sub .. "   |cff6be88cAll covered - some by post|r"
        else
            sub = sub .. "   |cff6be88cAll reagents held|r"
        end
    end
    if analysis and analysis.priced > 0 then
        local partial = analysis.priced < bill.missingCount or (analysis.partialCount or 0) > 0
            or (analysis.cappedCount or 0) > 0 or bill.reagentsPending
        sub = sub .. ("   |cffffd100~%s%s|r"):format(ns:Money(analysis.cost), partial and " partial" or "")
    elseif pricedCount > 0 then
        sub = sub .. ("   |cffffd100~%s|r"):format(ns:Money(totalCost))
    end
    if profit then
        local profitText = ns.Profit:BestLabel(profit)
        if profitText then sub = sub .. "   " .. profitText end
    end
    recipeSub:SetText(sub)
    SetColor(recipeSub, COLOR_DIM)

    if marketLine then
        if analysis and analysis.missingCount > 0 then
            local text, color = ns.Market:Insight(analysis)
            marketLine:SetText(text or "")
            SetColor(marketLine, color or COLOR_DIM)
        elseif analysis then
            marketLine:SetText("all reagents held")
            SetColor(marketLine, COLOR_GREEN)
        else
            marketLine:SetText("")
        end
    end

    if sessionLine then
        sessionLine:SetText(SessionText() or "")
    end

    -- Rows -------------------------------------------------------------------
    ShowColumnHeadings(true)
    local rowsShown = 0
    local held, wanted = 0, 0

    for index, entry in ipairs(bill.entries) do
        if index > MAX_ROWS then break end
        local row = rows[index]
        row.entry = entry

        row.icon:SetTexture(ns:ItemIcon(entry.itemID))
        row.name:SetText(entry.name or ns:ItemName(entry.itemID))

        local qr, qg, qb = QualityFor(entry.itemID)
        if entry.missing > 0 then
            row.name:SetTextColor(0.92, 0.86, 0.80)
        else
            row.name:SetTextColor(qr, qg, qb)
        end

        row.need:SetText(tostring(entry.quantity))
        if entry.missing > 0 then
            SetColor(row.need, COLOR_RED)
        else
            SetColor(row.need, COLOR_GREEN)
        end

        if (entry.inMail or 0) > 0 then
            row.have:SetText(("%d |cff73dcff+%d|r"):format(entry.have, entry.inMail))
        else
            row.have:SetText(("have %d"):format(entry.have))
        end
        SetColor(row.have, entry.missing > 0 and COLOR_RED or COLOR_DIM)

        -- Price line: the cost of the shortfall, in copper.  When the Market
        -- module has a depth-aware figure for this exact quantity, use it so
        -- the row and the header cannot disagree.
        local marketRow = analysis and analysis.byItem[entry.itemID]
        if not entry.itemID then
            row.price:SetText("")
        elseif entry.missing <= 0 then
            if (entry.incoming or 0) > 0 and (entry.mail or 0) == 0 then
                row.price:SetText(("bought - by post (%d)"):format(entry.incoming))
                SetColor(row.price, COLOR_GREEN)
            elseif (entry.inMail or 0) > 0 then
                row.price:SetText(("covered by post (%d)"):format(entry.inMail))
                SetColor(row.price, COLOR_GREEN)
            else
                row.price:SetText("held")
                SetColor(row.price, COLOR_DIM)
            end
        elseif costs[index] then
            local shownCost = (marketRow and marketRow.cost) or costs[index]
            local covered = marketRow and marketRow.covered
            if covered and covered < entry.missing then
                row.price:SetText(("~%s for %d/%d"):format(ns:Money(shownCost), covered, entry.missing))
            else
                row.price:SetText(("~%s for %d"):format(ns:Money(shownCost), covered or entry.missing))
            end
            SetColor(row.price, COLOR_CYAN)
        elseif ns.Price and ns.Price.scanning then
            row.price:SetText("pricing...")
            SetColor(row.price, COLOR_AMBER)
        else
            row.price:SetText(ns.Auction:IsOpen() and "no listings" or "")
            SetColor(row.price, COLOR_DIM)
        end

        -- A compact market badge next to the price: how far this reagent is
        -- from normal, or a warning that the cheap price is a thin listing.
        if marketRow and marketRow.cost then
            local text
            if marketRow.capped then
                text = "capped"
            elseif marketRow.partial then
                text = "short"
            elseif marketRow.lowball then
                text = "thin"
            elseif marketRow.delta then
                text = ns.Market:DeltaText(marketRow.delta,
                    marketRow.refSource ~= "history")
                if marketRow.thin then text = text .. " !" end
            else
                text = ""
            end
            row.market:SetText(text)
            if marketRow.capped then
                SetColor(row.market, COLOR_AMBER)
            elseif marketRow.partial then
                SetColor(row.market, COLOR_RED)
            elseif marketRow.lowball then
                SetColor(row.market, COLOR_AMBER)
            elseif marketRow.delta then
                SetColor(row.market, ns.Market:DeltaColor(marketRow.delta))
            else
                SetColor(row.market, COLOR_DIM)
            end
        else
            row.market:SetText("")
        end

        -- Filled portion of the requirement.
        local fraction = entry.quantity > 0 and math.min(1, entry.effective / entry.quantity) or 1
        local width = row.bar:GetWidth()
        if not width or width < 1 then width = 230 end
        row.barFill:SetWidth(math.max(1, width * fraction))
        if fraction >= 1 then
            -- Bought stock that is still in the post is fully counted, so the
            -- bar goes green the moment the requirement is met.
            local alpha = (entry.inMail or 0) > 0 and 1 or 0.85
            row.barFill:SetColorTexture(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3], alpha)
        elseif fraction > 0 then
            row.barFill:SetColorTexture(COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3], 0.8)
        else
            row.barFill:SetColorTexture(COLOR_RED[1], COLOR_RED[2], COLOR_RED[3], 0.6)
        end

        -- Accent: amber while this exact reagent is being looked up.
        local accent = entry.missing > 0 and COLOR_RED or COLOR_GREEN
        if activity and activity.itemID == entry.itemID
            and (activity.kind == "checking" or activity.kind == "searching" or activity.kind == "quoted") then
            accent = COLOR_AMBER
        end
        row.accent:SetColorTexture(accent[1], accent[2], accent[3], 0.9)

        if index % 2 == 0 then
            row.bg:SetColorTexture(0.35, 0.33, 0.30, 0.06)
        else
            row.bg:SetColorTexture(0.35, 0.33, 0.30, 0.0)
        end

        SetRowVisible(row, true)
        rowsShown = rowsShown + 1

        held = held + math.min(entry.quantity, entry.effective)
        wanted = wanted + entry.quantity
    end

    for index = rowsShown + 1, MAX_ROWS do
        local row = rows[index]
        row.entry = nil
        SetRowVisible(row, false)
    end

    -- The bottom line tracks the whole bill.
    local total = wanted > 0 and held / wanted or 0
    local barWidth = progressBar:GetWidth() or 280
    progressFill:SetWidth(math.max(1, barWidth * total))
    if total >= 1 then
        progressFill:SetColorTexture(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3], 0.8)
    else
        progressFill:SetColorTexture(COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3], 0.55)
    end

    -- Quote bar --------------------------------------------------------------
    local extra = 0
    local quote = ns.Auction:PendingQuote()
    local vendorQuote = ns.Vendor and ns.Vendor:Pending()
    if vendorQuote then
        confirmButton:SetText(("Buy %d x %s from vendor  -  %s"):format(
            vendorQuote.units, ns:ItemName(vendorQuote.itemID), ns:Money(vendorQuote.totalPrice)))
        confirmButton:Enable()
        confirmButton:Show()
        extra = QUOTE_EXTRA
    elseif quote then
        confirmButton:SetText(("Buy %d x %s  -  %s"):format(
            quote.quantity, ns:ItemName(quote.itemID), ns:Money(quote.totalPrice)))
        confirmButton:Enable()
        confirmButton:Show()
        extra = QUOTE_EXTRA
    elseif ns.Auction.pending then
        confirmButton:SetText("Checking price...")
        confirmButton:Disable()
        confirmButton:Show()
        extra = QUOTE_EXTRA
    else
        confirmButton:Hide()
    end

    panel:SetHeight(-ROW_TOP + math.max(rowsShown, 1) * ROW_HEIGHT + FOOTER + extra)

    -- Footer -----------------------------------------------------------------
    local offer = vendorQuote or quote
    if offer and offer.manual then
        statusText:SetText("Manual quote - no profit check")
        SetColor(statusText, COLOR_AMBER)
    end
    buyNextButton:ClearAllPoints()
    buyNextButton:SetPoint("BOTTOMLEFT", 12, 12)
    if quote or vendorQuote then
        buyNextButton:SetText(offer.manual and "|cffffaa33Manual buy|r" or "Confirm buy")
        buyNextButton:Enable()
    elseif bill.missingCount > 0 then
        buyNextButton:SetText("Buy next")
        buyNextButton:Enable()
    else
        buyNextButton:SetText("Nothing to buy")
        buyNextButton:Disable()
    end
    buyNextButton:Show()

    profitButton:ClearAllPoints()
    profitButton:SetPoint("BOTTOMLEFT", 116, 12)
    profitButton:Show()

    pricesButton:ClearAllPoints()
    pricesButton:SetPoint("BOTTOMRIGHT", -12, 12)
    pricesButton:SetText(ns.Price and ns.Price.scanning and "..." or "Prices")
    if ns.Auction:IsOpen() then
        pricesButton:Enable()
    else
        pricesButton:Disable()
    end
    pricesButton:Show()

    marketButton:ClearAllPoints()
    marketButton:SetPoint("BOTTOMLEFT", 170, 12)
    marketButton:Show()

    if ns.MarketUI and ns.MarketUI.Refresh then
        pcall(ns.MarketUI.Refresh, ns.MarketUI)
    end
    if ns.ProfitUI and ns.ProfitUI.Refresh then
        pcall(ns.ProfitUI.Refresh, ns.ProfitUI)
    end
    if ns.SessionUI and ns.SessionUI.Refresh then
        pcall(ns.SessionUI.Refresh, ns.SessionUI)
    end
end

function UI:RefreshTooltip()
    if panel and panel:IsShown() then
        self:Refresh()
    end
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

function UI:FlashRow(itemID)
    for index = 1, MAX_ROWS do
        local row = rows[index]
        -- A purchase can be booked before the panel has ever been built (the
        -- auction house's own Buy button needs no plan window).
        if row and row.entry and row.entry.itemID == itemID then
            row.flashUntil = GetTime() + 0.9
        end
    end
end

function UI:BuyNextMissing(manual)
    if not bill then return end
    local entries = bill.entries
    if #entries == 0 then return end

    -- Right-click can only request a price, never spend gold.
    if manual and ((ns.Vendor and ns.Vendor:Pending()) or ns.Auction:PendingQuote()) then return end
    -- A quoted price is waiting: this click is the confirmation.
    if ns.Vendor and ns.Vendor:Pending() then
        ns.Vendor:Confirm()
        return
    end
    local quote = ns.Auction:PendingQuote()
    if quote then
        ns.Auction:Confirm(quote)
        return
    end

    local firstMissing
    for offset = 0, #entries - 1 do
        local index = ((nextIndex - 1 + offset) % #entries) + 1
        local entry = entries[index]
        if entry and entry.itemID and entry.missing and entry.missing > 0 then
            firstMissing = index
            break
        end
    end

    if not firstMissing then
        ns:Print(("You already have everything for %dx %s."):format(bill.crafts, bill.name))
        return
    end

    local entry = entries[firstMissing]
    if ns.Vendor and ns.Vendor:Click(entry.itemID, entry.missing, false, manual) then
        if ns.Vendor:Pending() then nextIndex = (firstMissing % #entries) + 1 end
        return
    end
    if ns.Auction:Click(entry.itemID, entry.missing, false, manual) then
        nextIndex = (firstMissing % #entries) + 1
    end
end

function UI:CopyList()
    if not bill then return end
    ns:Print(("|cffffd100%dx %s|r"):format(bill.crafts, bill.name))
    for _, entry in ipairs(bill.entries) do
        local suffix = (entry.inMail or 0) > 0 and (" (+%d in mail)"):format(entry.inMail) or ""
        ns:Print(("  %d x %s%s"):format(entry.quantity, entry.name or ns:ItemName(entry.itemID), suffix))
    end
end

--- Ask the auction house for fresh prices on every reagent in the bill.
-- When the Market module is loaded, the same click also queues Auctionator's
-- multi-search, but only after the price scan has finished: the auction house
-- answers one query at a time.
function UI:ScanPrices(force, searchAuctionator)
    if not bill then
        ns:Print("Pick a recipe first.")
        return
    end
    if not ns.Auction:IsOpen() then
        ns:Print("Open the auction house first - prices come from it.")
        return
    end

    if ns.Market and ns.Market.ScanBill then
        ns.Market:ScanBill(bill, force, searchAuctionator ~= false)
        return
    end

    local ids = {}
    for _, entry in ipairs(bill.entries) do
        if entry.itemID then ids[#ids + 1] = entry.itemID end
    end
    if bill.outputItemID then ids[#ids + 1] = bill.outputItemID end
    if ns.Disenchant and ns.Disenchant.Estimate and bill.outputItemID then
        local estimate = ns.Disenchant:Estimate(bill.outputItemID)
        for _, row in ipairs(estimate and estimate.rows or {}) do
            if row.itemID then ids[#ids + 1] = row.itemID end
        end
    end
    if #ids == 0 then return end

    if force then
        for _, itemID in ipairs(ids) do
            ns.Price.books[itemID] = nil
        end
        ns.Price.lastScanAt = 0
    end
    ns.Price:Scan(ids)
end

--------------------------------------------------------------------------------
-- Show / hide
--------------------------------------------------------------------------------

function UI:Close()
    if panel then
        panel:Hide()
    end
    if GameTooltip then
        GameTooltip:Hide()
    end
    UI.tooltipRow = nil
end

function UI:Toggle()
    self:Create()
    if panel:IsShown() then
        self:Close()
    else
        if not ns:DB().point then
            PlaceNear(_G.ProfessionsFrame)
        end
        panel:Show()
        self:Refresh()
    end
end

function UI:OnProfessionsShown()
    if ns:DB().autoShow then
        self:Create()
    end
    if not panel then return end
    if not panel:IsShown() then
        panel:Show()
    end
    if not ns:DB().point then
        PlaceNear(_G.ProfessionsFrame)
    end
    self:Refresh()

    -- The mailbox window may already be open; a plan that exists now is enough
    -- for the mail popup to appear.
    if ns.MailUI and ns.MailUI.OnRecipeChanged then
        ns.MailUI:OnRecipeChanged()
    end
end

function UI:OnProfessionsHidden()
    -- Stays open on purpose: the trip is craft window -> auction house.
    self:Refresh()
end

function UI:IsShown()
    return panel ~= nil and panel:IsShown()
end
