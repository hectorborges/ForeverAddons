local addonName, addonTable = ...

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

local FastTradeFrame = CreateFrame("Frame", "FastTradeFrame", UIParent, "BackdropTemplate")
FastTradeFrame:SetSize(250, 400)
FastTradeFrame:SetFrameStrata("DIALOG")
FastTradeFrame:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 8, right = 8, top = 8, bottom = 8 }
})
FastTradeFrame:SetMovable(true)
FastTradeFrame:EnableMouse(true)
FastTradeFrame:RegisterForDrag("LeftButton")
FastTradeFrame:SetScript("OnDragStart", FastTradeFrame.StartMoving)
FastTradeFrame:SetScript("OnDragStop", FastTradeFrame.StopMovingOrSizing)
FastTradeFrame:Hide()

FastTradeFrame:SetPoint("CENTER")

FastTradeFrame.Title = FastTradeFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
FastTradeFrame.Title:SetPoint("TOP", 0, -15)
FastTradeFrame.Title:SetText("Fast Trade Items")

FastTradeFrame.CloseButton = CreateFrame("Button", nil, FastTradeFrame, "UIPanelCloseButton")
FastTradeFrame.CloseButton:SetPoint("TOPRIGHT", FastTradeFrame, "TOPRIGHT", -5, -5)
FastTradeFrame.CloseButton:SetScript("OnClick", function() FastTradeFrame:Hide() end)

local scrollFrame = CreateFrame("ScrollFrame", "FastTradeScrollFrame", FastTradeFrame, "UIPanelScrollFrameTemplate")
scrollFrame:SetPoint("TOPLEFT", 15, -35)
scrollFrame:SetPoint("BOTTOMRIGHT", -35, 15)

local scrollChild = CreateFrame("Frame")
scrollFrame:SetScrollChild(scrollChild)
scrollChild:SetSize(200, 1)

local itemButtons = {}

local function UpdateInventory()
    local itemCounts = {}
    local itemDetails = {}
    
    for bag = 0, 4 do
        local numSlots = GetBagSlots(bag)
        if numSlots and numSlots > 0 then
            for slot = 1, numSlots do
                local itemID, itemCount, locked, quality, icon, isBound = GetBagItem(bag, slot)
                if itemID and not locked and not isBound then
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
                FastTrade_AddItemsToTrade(self.itemID)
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

function FastTrade_AddItemsToTrade(targetItemID)
    if TradeFrame and not TradeFrame:IsVisible() then return end
    
    local maxTradeItems = MAX_TRADE_ITEMS or 6
    local currentTradeItems = 0
    
    for i = 1, maxTradeItems do
        if GetTradePlayerItemInfo(i) then
            currentTradeItems = currentTradeItems + 1
        end
    end
    
    local freeSlots = maxTradeItems - currentTradeItems
    if freeSlots <= 0 then return end
    
    for bag = 0, 4 do
        local numSlots = GetBagSlots(bag)
        if numSlots and numSlots > 0 then
            for slot = 1, numSlots do
                if freeSlots <= 0 then break end
                
                local itemID, itemCount, locked, quality, icon, isBound = GetBagItem(bag, slot)
                if itemID == targetItemID and not locked and not isBound then
                    UseBagItem(bag, slot)
                    freeSlots = freeSlots - 1
                end
            end
        end
        if freeSlots <= 0 then break end
    end
end

local updatePending = false
local function TriggerUpdateInventory()
    if not updatePending and FastTradeFrame:IsVisible() then
        updatePending = true
        C_Timer.After(0.1, function()
            updatePending = false
            if FastTradeFrame:IsVisible() then
                UpdateInventory()
            end
        end)
    end
end

local updater = CreateFrame("Frame")
updater:RegisterEvent("BAG_UPDATE")
updater:RegisterEvent("ITEM_LOCK_CHANGED")
updater:RegisterEvent("TRADE_SHOW")
updater:RegisterEvent("TRADE_CLOSED")

updater:SetScript("OnEvent", function(self, event, ...)
    if event == "BAG_UPDATE" or event == "ITEM_LOCK_CHANGED" then
        TriggerUpdateInventory()
    elseif event == "TRADE_SHOW" then
        if TradeFrame and not self.anchored then
            FastTradeFrame:ClearAllPoints()
            FastTradeFrame:SetPoint("TOPLEFT", TradeFrame, "TOPRIGHT", 10, 0)
            self.anchored = true
        end
        
        if TradeFrame and not self.hookedHide then
            TradeFrame:HookScript("OnHide", function()
                FastTradeFrame:Hide()
            end)
            self.hookedHide = true
        end
        
        FastTradeFrame:Show()
        UpdateInventory()
    elseif event == "TRADE_CLOSED" then
        FastTradeFrame:Hide()
    end
end)
tinsert(UISpecialFrames, "FastTradeFrame")
