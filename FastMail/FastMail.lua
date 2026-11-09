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

local fastMailLooting = false
local fastMailPaused = false
local fastMailCurrentIndex = 0

local function UpdateLootingStatus(statusText)
    if FastMailInboxPanel and FastMailInboxPanel.Desc then
        FastMailInboxPanel.Desc:SetText(statusText)
    end
end

local function FastMail_StopLooting()
    fastMailLooting = false
    fastMailPaused = false
    UpdateLootingStatus("Scroll Wheel Here\nTo Loot Items Quickly")
end

local function LootNextItem()
    if not fastMailLooting or fastMailPaused then return end
    if not MailFrame or not MailFrame:IsVisible() then
        FastMail_StopLooting()
        return
    end

    local numItems = GetInboxNumItems()
    if numItems == 0 then
        FastMail_StopLooting()
        return
    end

    if fastMailCurrentIndex > numItems then
        fastMailCurrentIndex = numItems
    end

    if fastMailCurrentIndex <= 0 then
        return
    end

    local _, _, _, _, money, CODAmount, _, itemCount = GetInboxHeaderInfo(fastMailCurrentIndex)
    money = money or 0
    local cod = CODAmount or 0
    -- Forever returns an item count here (older clients used a boolean).
    local hasItem = (itemCount == true) or (type(itemCount) == "number" and itemCount > 0)
    if cod == 0 and (money > 0 or hasItem) then
        if hasItem then
            AutoLootMailItem(fastMailCurrentIndex)
        elseif money > 0 then
            TakeInboxMoney(fastMailCurrentIndex)
        end
    end

    fastMailCurrentIndex = fastMailCurrentIndex - 1
    C_Timer.After(0.015, LootNextItem)
end

local function FastMail_StartLooting()
    if fastMailLooting then return end
    fastMailLooting = true
    fastMailPaused = false
    fastMailCurrentIndex = GetInboxNumItems()
    UpdateLootingStatus("Looting Started...")
    LootNextItem()
end

local FastMailFrame = CreateFrame("Frame", "FastMailFrame", UIParent, "BackdropTemplate")
FastMailFrame:SetSize(250, 400)
FastMailFrame:SetFrameStrata("DIALOG")
FastMailFrame:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 8, right = 8, top = 8, bottom = 8 }
})
FastMailFrame:SetMovable(true)
FastMailFrame:EnableMouse(true)
FastMailFrame:RegisterForDrag("LeftButton")
FastMailFrame:SetScript("OnDragStart", FastMailFrame.StartMoving)
FastMailFrame:SetScript("OnDragStop", FastMailFrame.StopMovingOrSizing)
FastMailFrame:Hide()

-- Default position (will snap to MailFrame when opened)
FastMailFrame:SetPoint("CENTER")

-- Title
FastMailFrame.Title = FastMailFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
FastMailFrame.Title:SetPoint("TOP", 0, -15)
FastMailFrame.Title:SetText("FastMail Items")

-- Close Button
FastMailFrame.CloseButton = CreateFrame("Button", nil, FastMailFrame, "UIPanelCloseButton")
FastMailFrame.CloseButton:SetPoint("TOPRIGHT", FastMailFrame, "TOPRIGHT", -5, -5)
FastMailFrame.CloseButton:SetScript("OnClick", function() FastMailFrame:Hide() end)

-- Open Mail Button
FastMailFrame.OpenMailBtn = CreateFrame("Button", nil, FastMailFrame, "UIPanelButtonTemplate")
FastMailFrame.OpenMailBtn:SetSize(90, 22)
FastMailFrame.OpenMailBtn:SetPoint("TOPLEFT", 15, -35)
FastMailFrame.OpenMailBtn:SetText("Open Mail")
FastMailFrame.OpenMailBtn:SetScript("OnClick", function()
    if MailFrameTab1 then
        MailFrameTab1:Click()
    end
    FastMail_StartLooting()
end)

-- Send Mail Button
FastMailFrame.SendMailBtn = CreateFrame("Button", nil, FastMailFrame, "UIPanelButtonTemplate")
FastMailFrame.SendMailBtn:SetSize(90, 22)
FastMailFrame.SendMailBtn:SetPoint("TOPRIGHT", -15, -35)
FastMailFrame.SendMailBtn:SetText("Send Mail")
FastMailFrame.SendMailBtn:SetScript("OnClick", function()
    if SendMailFrame and SendMailFrame:IsVisible() and SendMailMailButton then
        SendMailMailButton:Click()
    end
end)

-- Scroll Frame
local scrollFrame = CreateFrame("ScrollFrame", "FastMailScrollFrame", FastMailFrame, "UIPanelScrollFrameTemplate")
scrollFrame:SetPoint("TOPLEFT", 15, -65)
scrollFrame:SetPoint("BOTTOMRIGHT", -35, 15)

local scrollChild = CreateFrame("Frame")
scrollFrame:SetScrollChild(scrollChild)
scrollChild:SetSize(200, 1)

local itemButtons = {}

local function UpdateInventory()
    local itemCounts = {}
    local itemDetails = {}
    
    for bag = 0, 4 do
        -- Support for C_Container API alongside classic API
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
                FastMail_AddItemsToMail(self.itemID)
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

function FastMail_AddItemsToMail(targetItemID)
    if SendMailFrame and not SendMailFrame:IsVisible() then return end
    
    local maxAttachments = ATTACHMENTS_MAX_SEND or 12
    local currentAttachments = 0
    
    for i = 1, maxAttachments do
        if GetSendMailItem(i) then
            currentAttachments = currentAttachments + 1
        end
    end
    
    local freeSlots = maxAttachments - currentAttachments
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

local FastMailInboxPanel = CreateFrame("Frame", "FastMailInboxPanel", UIParent, "BackdropTemplate")
FastMailInboxPanel:SetSize(250, 150)
FastMailInboxPanel:SetFrameStrata("DIALOG")
FastMailInboxPanel:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 8, right = 8, top = 8, bottom = 8 }
})
FastMailInboxPanel:SetMovable(true)
FastMailInboxPanel:EnableMouse(true)
FastMailInboxPanel:RegisterForDrag("LeftButton")
FastMailInboxPanel:SetScript("OnDragStart", FastMailInboxPanel.StartMoving)
FastMailInboxPanel:SetScript("OnDragStop", FastMailInboxPanel.StopMovingOrSizing)
FastMailInboxPanel:Hide()

FastMailInboxPanel:SetPoint("CENTER")

FastMailInboxPanel.Title = FastMailInboxPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
FastMailInboxPanel.Title:SetPoint("TOP", 0, -15)
FastMailInboxPanel.Title:SetText("FastMail Quick Loot")

FastMailInboxPanel.CloseButton = CreateFrame("Button", nil, FastMailInboxPanel, "UIPanelCloseButton")
FastMailInboxPanel.CloseButton:SetPoint("TOPRIGHT", FastMailInboxPanel, "TOPRIGHT", -5, -5)
FastMailInboxPanel.CloseButton:SetScript("OnClick", function() FastMailInboxPanel:Hide() end)

FastMailInboxPanel.Desc = FastMailInboxPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
FastMailInboxPanel.Desc:SetPoint("CENTER", 0, 10)
FastMailInboxPanel.Desc:SetText("Scroll Wheel Here\nTo Loot Items Quickly")
FastMailInboxPanel.Desc:SetJustifyH("CENTER")

FastMailInboxPanel.OpenMailBtn = CreateFrame("Button", nil, FastMailInboxPanel, "UIPanelButtonTemplate")
FastMailInboxPanel.OpenMailBtn:SetSize(120, 22)
FastMailInboxPanel.OpenMailBtn:SetPoint("BOTTOM", 0, 15)
FastMailInboxPanel.OpenMailBtn:SetText("Open All Mail")
FastMailInboxPanel.OpenMailBtn:SetScript("OnClick", function()
    FastMail_StartLooting()
end)

FastMailInboxPanel:EnableMouseWheel(true)
FastMailInboxPanel:SetScript("OnMouseWheel", function(self, delta)
    FastMail_StartLooting()
end)

-- Hook updates
local updatePending = false
local function TriggerUpdateInventory()
    if not updatePending and FastMailFrame:IsVisible() then
        updatePending = true
        C_Timer.After(0.1, function()
            updatePending = false
            if FastMailFrame:IsVisible() then
                UpdateInventory()
            end
        end)
    end
end

local updater = CreateFrame("Frame")
updater:RegisterEvent("BAG_UPDATE")
updater:RegisterEvent("MAIL_SEND_SUCCESS")
updater:RegisterEvent("MAIL_SEND_INFO_UPDATE")
updater:RegisterEvent("ITEM_LOCK_CHANGED")
updater:RegisterEvent("MAIL_SHOW")
updater:RegisterEvent("MAIL_CLOSED")
updater:RegisterEvent("MAIL_INBOX_UPDATE")
updater:RegisterEvent("UI_ERROR_MESSAGE")

updater:SetScript("OnEvent", function(self, event, ...)
    if event == "BAG_UPDATE" or event == "MAIL_SEND_SUCCESS" or event == "MAIL_SEND_INFO_UPDATE" or event == "ITEM_LOCK_CHANGED" then
        TriggerUpdateInventory()
    elseif event == "MAIL_SHOW" then
        if MailFrame and not self.anchored then
            FastMailFrame:ClearAllPoints()
            FastMailFrame:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 10, 0)
            if FastMailInboxPanel then
                FastMailInboxPanel:ClearAllPoints()
                FastMailInboxPanel:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 10, 0)
            end
            self.anchored = true
        end
        
        if MailFrame and not self.hookedHide then
            MailFrame:HookScript("OnHide", function()
                FastMailFrame:Hide()
                if FastMailInboxPanel then FastMailInboxPanel:Hide() end
                FastMail_StopLooting()
            end)
            self.hookedHide = true
        end
        
        -- Hook tabs ONCE when mail UI confirms to be open.
        if MailFrameTab1 and not self.hooked1 then
            MailFrameTab1:HookScript("OnClick", function() 
                FastMailFrame:Hide()
                if FastMailInboxPanel then FastMailInboxPanel:Show() end
            end)
            self.hooked1 = true
        end
        if MailFrameTab2 and not self.hooked2 then
            MailFrameTab2:HookScript("OnClick", function() 
                if FastMailInboxPanel then FastMailInboxPanel:Hide() end
                FastMailFrame:Show()
                UpdateInventory()
            end)
            self.hooked2 = true
        end
        
        -- Show if we're on the send mail frame default
        if SendMailFrame and SendMailFrame:IsVisible() then
            if FastMailInboxPanel then FastMailInboxPanel:Hide() end
            FastMailFrame:Show()
            UpdateInventory()
        else
            FastMailFrame:Hide()
            if FastMailInboxPanel then FastMailInboxPanel:Show() end
        end
    elseif event == "MAIL_CLOSED" then
        FastMailFrame:Hide()
        if FastMailInboxPanel then FastMailInboxPanel:Hide() end
        FastMail_StopLooting()
    elseif event == "MAIL_INBOX_UPDATE" then
        if fastMailLooting and not fastMailPaused then
            local numItems = GetInboxNumItems()
            if numItems == 0 then
                FastMail_StopLooting()
            else
                if FastMailInboxPanel and FastMailInboxPanel.Desc then
                    local currentText = FastMailInboxPanel.Desc:GetText()
                    if not (currentText and currentText:find("API Throttled")) then
                        UpdateLootingStatus("Looting... (" .. numItems .. " left)")
                    end
                end
                
                if fastMailCurrentIndex <= 0 then
                    fastMailCurrentIndex = numItems
                    LootNextItem()
                end
            end
        end
    elseif event == "UI_ERROR_MESSAGE" then
        local _, msg = ...
        if msg == ERR_INV_FULL or msg == ERR_ITEM_MAX_COUNT then
            FastMail_StopLooting()
            if FastMailInboxPanel and FastMailInboxPanel.Desc then
                FastMailInboxPanel.Desc:SetText("Inventory Full")
            end
        elseif msg == ERR_MAIL_DATABASE_ERROR or msg == "Internal mail database error." then
            if fastMailLooting and not fastMailPaused then
                fastMailPaused = true
                if FastMailInboxPanel and FastMailInboxPanel.Desc then
                    FastMailInboxPanel.Desc:SetText("API Throttled. Waiting...")
                end
                C_Timer.After(0.4, function()
                    fastMailPaused = false
                    if fastMailLooting then
                        fastMailCurrentIndex = GetInboxNumItems()
                        LootNextItem()
                    end
                end)
            end
        end
    end
end)

-- Slash Command configuration
SLASH_FASTMAIL1 = "/fastmail"
SLASH_FASTMAIL2 = "/send"
SlashCmdList["FASTMAIL"] = function(msg)
    if FastMailFrame:IsVisible() or (FastMailInboxPanel and FastMailInboxPanel:IsVisible()) then
        FastMailFrame:Hide()
        if FastMailInboxPanel then FastMailInboxPanel:Hide() end
    else
        if SendMailFrame and SendMailFrame:IsVisible() then
            FastMailFrame:Show()
            UpdateInventory()
        else
            if FastMailInboxPanel then FastMailInboxPanel:Show() end
        end
    end
end

tinsert(UISpecialFrames, "FastMailFrame")
tinsert(UISpecialFrames, "FastMailInboxPanel")
