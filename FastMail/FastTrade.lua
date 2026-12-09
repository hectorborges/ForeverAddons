--[[---------------------------------------------------------------------------
    FastTrade - click a bag item to add every matching stack to the trade.

    The Forever client uses the modern container APIs (C_Container / C_Item);
    the old global GetItemInfo / GetItemQualityColor helpers were removed in
    12.1.5, so they must not be used here.

    Trade moves are server commands, so they are paced one at a time and
    verified against the number of items in the trade window. MAX_TRADE_ITEMS
    includes the enchant slot on this client; TRADE_ENCHANT_SLOT - 1 is the
    number of real item slots.
-----------------------------------------------------------------------------]]

local addonName = ...

local PREFIX = "|cff33ff99FastTrade|r: "
local STEP_DELAY = 0.2
local MOVE_TIMEOUT = 3

local function Print(message)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(message))
    end
end

local function MaxTradeItems()
    if TRADE_ENCHANT_SLOT then
        return TRADE_ENCHANT_SLOT - 1
    end
    return MAX_TRADE_ITEMS or 6
end

local function GetBagSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
        if ok then return slots or 0 end
        return 0
    end
    return 0
end

local function GetBagItem(bag, slot)
    if not (C_Container and C_Container.GetContainerItemInfo) then
        return nil
    end
    local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
    if ok and info and info.itemID then
        return info
    end
    return nil
end

local function UseBagItem(bag, slot)
    if C_Container and C_Container.UseContainerItem then
        local ok, result = pcall(C_Container.UseContainerItem, bag, slot)
        return ok and result ~= false
    end
    return false
end

local function BagList()
    local bags = {}
    local maxBag = NUM_BAG_SLOTS or 4
    for bag = 0, maxBag do
        bags[#bags + 1] = bag
    end
    for bag = maxBag + 1, 5 do
        if GetBagSlots(bag) > 0 then
            bags[#bags + 1] = bag
        end
    end
    return bags
end

local function ItemName(info)
    if info.itemName and info.itemName ~= "" then
        return info.itemName
    end
    if C_Item and C_Item.GetItemInfo then
        local ok, name = pcall(C_Item.GetItemInfo, info.hyperlink or info.itemID)
        if ok and name then
            return name
        end
    end
    return "Item " .. tostring(info.itemID or "?")
end

local function ItemClassID(info)
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, _id, _type, _subType, _equipLoc, _icon, classID =
            pcall(C_Item.GetItemInfoInstant, info.hyperlink or info.itemID)
        if ok then return classID end
    end
    if C_Item and C_Item.GetItemInfo then
        local ok, _name, _link, _quality, _itemLevel, _minLevel, _itemType, _itemSubType,
            _maxStack, _equipLoc, _texture, _sellPrice, classID =
            pcall(C_Item.GetItemInfo, info.hyperlink or info.itemID)
        if ok then return classID end
    end
    return nil
end

local function QualityColor(quality)
    quality = quality or 1
    if C_Item and C_Item.GetItemQualityColor then
        local ok, r, g, b = pcall(C_Item.GetItemQualityColor, quality)
        if ok and r then return r, g, b end
    end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if color and color.color then
        return color.color.r, color.color.g, color.color.b
    end
    return 1, 1, 1
end

local function IsTradable(info)
    if not info or not info.itemID then return false end
    if info.isLocked or info.isBound then return false end
    if ItemClassID(info) == 12 then return false end
    return true
end

local function TradeItemCount()
    local count = 0
    for slot = 1, MaxTradeItems() do
        if GetTradePlayerItemInfo(slot) then
            count = count + 1
        end
    end
    return count
end

local function IsTradeOpen()
    return TradeFrame ~= nil and TradeFrame:IsShown()
end

-------------------------------------------------------------------------------
-- UI
-------------------------------------------------------------------------------

local FastTradeFrame = CreateFrame("Frame", "FastTradeFrame", UIParent, "BackdropTemplate")
FastTradeFrame:SetSize(250, 400)
FastTradeFrame:SetFrameStrata("DIALOG")
FastTradeFrame:SetToplevel(true)
FastTradeFrame:SetClampedToScreen(true)
FastTradeFrame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 8, right = 8, top = 8, bottom = 8 },
})
FastTradeFrame:SetMovable(true)
FastTradeFrame:EnableMouse(true)
FastTradeFrame:RegisterForDrag("LeftButton")
FastTradeFrame:SetScript("OnDragStart", FastTradeFrame.StartMoving)
FastTradeFrame:SetScript("OnDragStop", FastTradeFrame.StopMovingOrSizing)
FastTradeFrame:Hide()

FastTradeFrame.Title = FastTradeFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
FastTradeFrame.Title:SetPoint("TOP", 0, -14)
FastTradeFrame.Title:SetText("Fast Trade Items")

FastTradeFrame.CloseButton = CreateFrame("Button", nil, FastTradeFrame, "UIPanelCloseButton")
FastTradeFrame.CloseButton:SetPoint("TOPRIGHT", -4, -4)
FastTradeFrame.CloseButton:SetScript("OnClick", function() FastTradeFrame:Hide() end)

local scrollFrame = CreateFrame("ScrollFrame", "FastTradeScrollFrame", FastTradeFrame, "UIPanelScrollFrameTemplate")
scrollFrame:SetPoint("TOPLEFT", 14, -36)
scrollFrame:SetPoint("BOTTOMRIGHT", -32, 14)

local scrollChild = CreateFrame("Frame")
scrollFrame:SetScrollChild(scrollChild)
scrollChild:SetSize(200, 1)

FastTradeFrame.EmptyText = FastTradeFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
FastTradeFrame.EmptyText:SetPoint("TOP", 0, -80)
FastTradeFrame.EmptyText:SetWidth(200)
FastTradeFrame.EmptyText:SetJustifyH("CENTER")
FastTradeFrame.EmptyText:SetText("No tradable items in your bags.")

local itemButtons = {}

local function CreateItemButton(index)
    local button = CreateFrame("Button", nil, scrollChild)
    button:SetSize(200, 30)

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(24, 24)
    icon:SetPoint("LEFT", 5, 0)
    button.icon = icon

    local text = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT", icon, "RIGHT", 8, 0)
    text:SetPoint("RIGHT", button, "RIGHT", -34, 0)
    text:SetWordWrap(false)
    text:SetJustifyH("LEFT")
    button.text = text

    local count = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    count:SetPoint("RIGHT", button, "RIGHT", -5, 0)
    button.countText = count

    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    highlight:SetBlendMode("ADD")
    highlight:SetAllPoints(button)
    highlight:SetAlpha(0.6)

    button:SetScript("OnClick", function(self)
        FastTrade_AddItemsToTrade(self.itemID)
    end)
    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.itemName or "Item", 1, 1, 1)
        GameTooltip:AddLine("Click to add up to " .. MaxTradeItems() .. " stack(s) to the trade.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    itemButtons[index] = button
    return button
end

local function BuildItemRows()
    local rows, byID = {}, {}
    for _, bag in ipairs(BagList()) do
        for slot = 1, GetBagSlots(bag) do
            local info = GetBagItem(bag, slot)
            if info and IsTradable(info) then
                local entry = byID[info.itemID]
                if not entry then
                    entry = {
                        itemID = info.itemID,
                        name = ItemName(info),
                        quality = info.quality or 0,
                        icon = info.iconFileID,
                        count = 0,
                    }
                    byID[info.itemID] = entry
                    rows[#rows + 1] = entry
                end
                entry.count = entry.count + (info.stackCount or 1)
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.count == b.count then return a.name < b.name end
        return a.count > b.count
    end)
    return rows
end

local function UpdateInventory()
    if not FastTradeFrame:IsShown() then return end
    local rows = BuildItemRows()

    for _, button in ipairs(itemButtons) do
        button:Hide()
    end

    if #rows == 0 then
        FastTradeFrame.EmptyText:Show()
        scrollChild:SetHeight(1)
        return
    end
    FastTradeFrame.EmptyText:Hide()

    for index, item in ipairs(rows) do
        local button = itemButtons[index] or CreateItemButton(index)
        button.itemID = item.itemID
        button.itemName = item.name
        button.icon:SetTexture(item.icon)
        local r, g, b = QualityColor(item.quality)
        button.text:SetText(item.name)
        button.text:SetTextColor(r or 1, g or 1, b or 1)
        button.countText:SetText(tostring(item.count))
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", 0, -(index - 1) * 30)
        button:Show()
    end

    scrollChild:SetHeight(math.max(1, #rows * 30))
end

local updateQueued = false
local function QueueInventoryUpdate()
    if updateQueued then return end
    updateQueued = true
    if C_Timer and C_Timer.After then
        C_Timer.After(0.05, function()
            updateQueued = false
            UpdateInventory()
        end)
    else
        updateQueued = false
        UpdateInventory()
    end
end

-------------------------------------------------------------------------------
-- Adding items
-------------------------------------------------------------------------------

local queue = nil

local function TickAttach()
    if not queue then return end
    if not IsTradeOpen() then
        queue = nil
        return
    end
    if GetTime() < queue.nextAt then return end

    if queue.waiting then
        if TradeItemCount() > queue.waiting.count then
            queue.waiting = nil
            queue.attached = queue.attached + 1
            table.remove(queue.slots, 1)
            queue.nextAt = GetTime() + STEP_DELAY
        elseif GetTime() - queue.waiting.started > MOVE_TIMEOUT then
            queue = nil
            Print("The trade did not accept that item. Check the trade window.")
        end
        return
    end

    if TradeItemCount() >= MaxTradeItems() then
        queue = nil
        Print("All trade slots are full.")
        return
    end

    local slotInfo = queue.slots[1]
    if not slotInfo then
        local attached = queue.attached
        queue = nil
        if attached > 0 then
            Print(("Added %d stack%s to the trade."):format(attached, attached == 1 and "" or "s"))
        end
        return
    end

    local info = GetBagItem(slotInfo.bag, slotInfo.slot)
    if not info or info.itemID ~= queue.itemID or info.isLocked or info.isBound then
        table.remove(queue.slots, 1)
        return
    end

    queue.waiting = { count = TradeItemCount(), started = GetTime() }
    if not UseBagItem(slotInfo.bag, slotInfo.slot) then
        queue = nil
        Print("The trade refused that item.")
    end
end

function FastTrade_AddItemsToTrade(itemID)
    if not itemID then return end
    if not IsTradeOpen() then
        Print("Open a trade first.")
        return
    end
    if queue then
        Print("Finish the current trade addition first.")
        return
    end

    local free = MaxTradeItems() - TradeItemCount()
    if free <= 0 then
        Print("All trade slots are already full.")
        return
    end

    local slots = {}
    for _, bag in ipairs(BagList()) do
        for slot = 1, GetBagSlots(bag) do
            local info = GetBagItem(bag, slot)
            if info and info.itemID == itemID and IsTradable(info) then
                slots[#slots + 1] = { bag = bag, slot = slot }
            end
        end
    end

    if #slots == 0 then return end
    if #slots > free then
        for i = #slots, free + 1, -1 do
            table.remove(slots, i)
        end
    end

    queue = { itemID = itemID, slots = slots, nextAt = 0, attached = 0, waiting = nil }
end

-------------------------------------------------------------------------------
-- Driver and events
-------------------------------------------------------------------------------

local anchored = false

local function Anchor()
    if anchored or not TradeFrame then return end
    local screenWidth = UIParent:GetWidth() or 1920
    local point, relativePoint, x = "TOPLEFT", "TOPRIGHT", 8
    if (TradeFrame:GetRight() or 0) + 270 > screenWidth then
        point, relativePoint, x = "TOPRIGHT", "TOPLEFT", -8
    end
    FastTradeFrame:ClearAllPoints()
    FastTradeFrame:SetPoint(point, TradeFrame, relativePoint, x, 4)
    anchored = true
end

local suppressed = false
local wasOpen = false

local Driver = CreateFrame("Frame")
Driver.elapsed = 0
Driver:SetScript("OnUpdate", function(self, elapsed)
    self.elapsed = self.elapsed + elapsed
    if self.elapsed < 0.2 then return end
    self.elapsed = 0
    TickAttach()

    local open = IsTradeOpen()
    if open and not wasOpen then
        suppressed = false
    end
    wasOpen = open

    if not open or suppressed then
        if FastTradeFrame:IsShown() then FastTradeFrame:Hide() end
        if not open then queue = nil end
        return
    end
    Anchor()
    if not FastTradeFrame:IsShown() then
        FastTradeFrame:Show()
        UpdateInventory()
    end
end)
Driver:Show()

FastTradeFrame.CloseButton:SetScript("OnClick", function()
    suppressed = true
    FastTradeFrame:Hide()
end)

local Events = CreateFrame("Frame")
Events:RegisterEvent("BAG_UPDATE")
Events:RegisterEvent("ITEM_LOCK_CHANGED")
Events:RegisterEvent("TRADE_SHOW")
Events:RegisterEvent("TRADE_CLOSED")
Events:RegisterEvent("TRADE_UPDATE")
Events:RegisterEvent("PLAYER_ENTERING_WORLD")

Events:SetScript("OnEvent", function(self, event)
    if event == "TRADE_SHOW" then
        suppressed = false
        Anchor()
        FastTradeFrame:Show()
        UpdateInventory()
    elseif event == "TRADE_CLOSED" or event == "PLAYER_ENTERING_WORLD" then
        queue = nil
        FastTradeFrame:Hide()
    elseif event == "BAG_UPDATE" or event == "ITEM_LOCK_CHANGED" or event == "TRADE_UPDATE" then
        if FastTradeFrame:IsShown() then
            QueueInventoryUpdate()
        end
    end
end)





