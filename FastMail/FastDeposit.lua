local addonName, addonTable = ...

local currentBankMode = "DEPOSIT"

local function GetBagSlots(bag)
    return (C_Container and C_Container.GetContainerNumSlots) and C_Container.GetContainerNumSlots(bag) or GetContainerNumSlots(bag)
end

local function GetBagItem(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then
            return info.itemID, info.stackCount or info.itemCount, info.isLocked, info.quality, info.iconFileID, info.isBound
        end
        return nil
    else
        local icon, itemCount, locked, quality, _, _, _, _, _, itemID, isBound = GetContainerItemInfo(bag, slot)
        return itemID, itemCount, locked, quality, icon, isBound
    end
end

local function UseBagItem(bag, slot)
    if C_Container and C_Container.UseContainerItem then
        C_Container.UseContainerItem(bag, slot)
    else
        UseContainerItem(bag, slot)
    end
end

local FastDepositFrame = CreateFrame("Frame", "FastDepositFrame", UIParent, "BackdropTemplate")
FastDepositFrame:SetSize(250, 400)
FastDepositFrame:SetFrameStrata("DIALOG")
FastDepositFrame:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 8, right = 8, top = 8, bottom = 8 }
})
FastDepositFrame:SetMovable(true)
FastDepositFrame:EnableMouse(true)
FastDepositFrame:RegisterForDrag("LeftButton")
FastDepositFrame:SetScript("OnDragStart", FastDepositFrame.StartMoving)
FastDepositFrame:SetScript("OnDragStop", FastDepositFrame.StopMovingOrSizing)
FastDepositFrame:Hide()

FastDepositFrame:SetPoint("CENTER")

FastDepositFrame.Title = FastDepositFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
FastDepositFrame.Title:SetPoint("TOP", 0, -15)
FastDepositFrame.Title:SetText("Fast Bank Deposit")

FastDepositFrame.CloseButton = CreateFrame("Button", nil, FastDepositFrame, "UIPanelCloseButton")
FastDepositFrame.CloseButton:SetPoint("TOPRIGHT", FastDepositFrame, "TOPRIGHT", -5, -5)
FastDepositFrame.CloseButton:SetScript("OnClick", function() FastDepositFrame:Hide() end)

-- Forward declaration of UpdateInventory
local UpdateInventory

FastDepositFrame.DepositBtn = CreateFrame("Button", nil, FastDepositFrame, "UIPanelButtonTemplate")
FastDepositFrame.DepositBtn:SetSize(90, 22)
FastDepositFrame.DepositBtn:SetPoint("TOPLEFT", 15, -35)
FastDepositFrame.DepositBtn:SetText("Deposit")
FastDepositFrame.DepositBtn:SetScript("OnClick", function()
    currentBankMode = "DEPOSIT"
    FastDepositFrame.Title:SetText("Fast Bank Deposit")
    UpdateInventory()
end)

FastDepositFrame.WithdrawBtn = CreateFrame("Button", nil, FastDepositFrame, "UIPanelButtonTemplate")
FastDepositFrame.WithdrawBtn:SetSize(90, 22)
FastDepositFrame.WithdrawBtn:SetPoint("TOPRIGHT", -15, -35)
FastDepositFrame.WithdrawBtn:SetText("Withdraw")
FastDepositFrame.WithdrawBtn:SetScript("OnClick", function()
    currentBankMode = "WITHDRAW"
    FastDepositFrame.Title:SetText("Fast Bank Withdraw")
    UpdateInventory()
end)

local scrollFrame = CreateFrame("ScrollFrame", "FastDepositScrollFrame", FastDepositFrame, "UIPanelScrollFrameTemplate")
scrollFrame:SetPoint("TOPLEFT", 15, -65)
scrollFrame:SetPoint("BOTTOMRIGHT", -35, 15)

local scrollChild = CreateFrame("Frame")
scrollFrame:SetScrollChild(scrollChild)
scrollChild:SetSize(200, 1)

local itemButtons = {}

function FastDeposit_AddItemsToBank(targetItemID)
    if BankFrame and not BankFrame:IsVisible() then return end
    
    for bag = 0, 4 do
        local numSlots = GetBagSlots(bag)
        if numSlots and numSlots > 0 then
            for slot = 1, numSlots do
                local itemID, itemCount, locked, quality, icon, isBound = GetBagItem(bag, slot)
                if itemID == targetItemID and not locked then
                    UseBagItem(bag, slot)
                end
            end
        end
    end
end

function FastDeposit_WithdrawItemsFromBank(targetItemID)
    if BankFrame and not BankFrame:IsVisible() then return end
    
    local bagsToScan = {-1, 5, 6, 7, 8, 9, 10, 11}
    for _, bag in ipairs(bagsToScan) do
        local numSlots = GetBagSlots(bag)
        if numSlots and numSlots > 0 then
            for slot = 1, numSlots do
                local itemID, itemCount, locked, quality, icon, isBound = GetBagItem(bag, slot)
                if itemID == targetItemID and not locked then
                    UseBagItem(bag, slot)
                end
            end
        end
    end
end

UpdateInventory = function()
    local itemCounts = {}
    local itemDetails = {}
    
    local bagsToScan = {}
    if currentBankMode == "DEPOSIT" then
        bagsToScan = {0, 1, 2, 3, 4}
    else
        bagsToScan = {-1, 5, 6, 7, 8, 9, 10, 11}
    end
    
    for _, bag in ipairs(bagsToScan) do
        local numSlots = GetBagSlots(bag)
        if numSlots and numSlots > 0 then
            for slot = 1, numSlots do
                local itemID, itemCount, locked, quality, icon, isBound = GetBagItem(bag, slot)
                if itemID and not locked then
                    local itemName, _, itemRarity, itemLevel, itemMinLevel, itemType, itemSubType, itemStackCount, itemEquipLoc, itemIcon = GetItemInfo(itemID)
                    if itemName then
                        if not itemCounts[itemID] then
                            itemCounts[itemID] = 0
                            itemDetails[itemID] = {
                                name = itemName,
                                icon = itemIcon or icon,
                                itemID = itemID,
                                quality = quality or itemRarity or 1,
                            }
                        end
                        itemCounts[itemID] = itemCounts[itemID] + (itemCount or 1)
                    end
                end
            end
        end
    end
    
    local sortedItems = {}
    for itemID, count in pairs(itemCounts) do
        local details = itemDetails[itemID]
        details.count = count
        table.insert(sortedItems, details)
    end
    
    table.sort(sortedItems, function(a, b)
        if a.count == b.count then
            return a.name < b.name
        end
        return a.count > b.count
    end)
    
    for _, btn in ipairs(itemButtons) do
        btn:Hide()
    end
    
    local yOffset = 0
    for i, item in ipairs(sortedItems) do
        local btn = itemButtons[i]
        if not btn then
            btn = CreateFrame("Button", nil, scrollChild)
            btn:SetSize(200, 30)
            
            local icon = btn:CreateTexture(nil, "ARTWORK")
            icon:SetSize(24, 24)
            icon:SetPoint("LEFT", 5, 0)
            btn.icon = icon
            
            local text = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            text:SetPoint("LEFT", icon, "RIGHT", 8, 0)
            text:SetPoint("RIGHT", btn, "RIGHT", -30, 0)
            text:SetWordWrap(false)
            text:SetJustifyH("LEFT")
            btn.text = text
            
            local count = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            count:SetPoint("RIGHT", btn, "RIGHT", -5, 0)
            btn.countText = count
            
            local highlight = btn:CreateTexture(nil, "HIGHLIGHT")
            highlight:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
            highlight:SetBlendMode("ADD")
            highlight:SetAllPoints(btn)
            highlight:SetAlpha(0.6)
            
            btn:SetScript("OnClick", function(self)
                if currentBankMode == "DEPOSIT" then
                    FastDeposit_AddItemsToBank(self.itemID)
                else
                    FastDeposit_WithdrawItemsFromBank(self.itemID)
                end
            end)
            
            itemButtons[i] = btn
        end
        
        btn.itemID = item.itemID
        btn.icon:SetTexture(item.icon)
        local r, g, b = GetItemQualityColor(item.quality)
        btn.text:SetText(item.name)
        btn.text:SetTextColor(r or 1, g or 1, b or 1)
        btn.countText:SetText(item.count)
        
        btn:SetPoint("TOPLEFT", 0, yOffset)
        btn:Show()
        yOffset = yOffset - 30
    end
    
    scrollChild:SetHeight(math.max(1, -yOffset))
end

local updatePending = false
local function TriggerUpdateInventory()
    if not updatePending and FastDepositFrame:IsVisible() then
        updatePending = true
        C_Timer.After(0.1, function()
            updatePending = false
            if FastDepositFrame:IsVisible() then
                UpdateInventory()
            end
        end)
    end
end

local updater = CreateFrame("Frame")
updater:RegisterEvent("BAG_UPDATE")
updater:RegisterEvent("ITEM_LOCK_CHANGED")
updater:RegisterEvent("BANKFRAME_OPENED")
updater:RegisterEvent("BANKFRAME_CLOSED")

updater:SetScript("OnEvent", function(self, event, ...)
    if event == "BAG_UPDATE" or event == "ITEM_LOCK_CHANGED" then
        TriggerUpdateInventory()
    elseif event == "BANKFRAME_OPENED" then
        if BankFrame and not self.anchored then
            FastDepositFrame:ClearAllPoints()
            FastDepositFrame:SetPoint("TOPLEFT", BankFrame, "TOPRIGHT", 10, 0)
            self.anchored = true
        end
        
        if BankFrame and not self.hookedHide then
            BankFrame:HookScript("OnHide", function()
                FastDepositFrame:Hide()
            end)
            self.hookedHide = true
        end
        
        currentBankMode = "DEPOSIT"
        FastDepositFrame.Title:SetText("Fast Bank Deposit")
        FastDepositFrame:Show()
        UpdateInventory()
    elseif event == "BANKFRAME_CLOSED" then
        FastDepositFrame:Hide()
    end
end)

tinsert(UISpecialFrames, "FastDepositFrame")
