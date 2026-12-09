--[[---------------------------------------------------------------------------
    FastDeposit - click a bag item to deposit every stack, or a bank item to
    withdraw every stack.

    Forever's bank is tab based: each purchased tab is a container whose ID is
    reported by C_Bank.FetchPurchasedBankTabData. Withdraw scans those
    containers instead of the old fixed 5..11 bank-bag list (bag 5 is the
    reagent bag on this client). Deposits use C_Container.UseContainerItem,
    which routes to whichever bank panel is open.

    Removed globals such as GetItemInfo / GetItemQualityColor are not used.
-----------------------------------------------------------------------------]]

local addonName = ...

local PREFIX = "|cff33ff99FastDeposit|r: "
local STEP_DELAY = 0.2
local MOVE_TIMEOUT = 2.5

local mode = "deposit"

local function Print(message)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(message))
    end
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

local function ReadBankType(frame)
    if frame and frame.GetActiveBankType then
        local ok, bankType = pcall(frame.GetActiveBankType, frame)
        if ok and bankType then
            return bankType
        end
    end
    return nil
end

local function BankType()
    local bankType = ReadBankType(BankFrame)
    if bankType then
        return bankType
    end
    if BankFrame and BankFrame.BankPanel then
        bankType = ReadBankType(BankFrame.BankPanel)
        if bankType then
            return bankType
        end
    end
    if Enum and Enum.BankType then
        return Enum.BankType.Character
    end
    return nil
end

local function UseBagItem(bag, slot)
    if C_Container and C_Container.UseContainerItem then
        -- bankType tells the client which bank panel should receive the item
        -- (character bank or warband bank).
        local ok, result = pcall(C_Container.UseContainerItem, bag, slot, nil, BankType(), false)
        return ok and result ~= false
    end
    return false
end

local function PlayerBags()
    local bags = {}
    local maxBag = NUM_BAG_SLOTS or 4
    for bag = 0, maxBag do
        bags[#bags + 1] = bag
    end
    -- Bag 5 is the reagent bag when one is equipped; only include it when the
    -- client reports a real bag there (a bank tab must never be scanned as a
    -- player bag).
    if maxBag < 5 and GetBagSlots(5) > 0 then
        if C_Container and C_Container.GetBagName then
            local ok, name = pcall(C_Container.GetBagName, 5)
            if ok and name and name ~= "" then
                bags[#bags + 1] = 5
            end
        else
            bags[#bags + 1] = 5
        end
    end
    return bags
end

local function BankBags()
    local bags, seen = {}, {}
    local bankType = BankType()

    if C_Bank and C_Bank.FetchPurchasedBankTabData and bankType then
        local ok, tabs = pcall(C_Bank.FetchPurchasedBankTabData, bankType)
        if ok and type(tabs) == "table" then
            for _, tab in ipairs(tabs) do
                local id = tab and tab.ID
                if id and not seen[id] and GetBagSlots(id) > 0 then
                    seen[id] = true
                    bags[#bags + 1] = id
                end
            end
        end
    end

    if #bags == 0 then
        -- Clients without the tab API: the historical bank containers.
        local maxBag = NUM_BAG_SLOTS or 4
        for bag = -1, 11 do
            if GetBagSlots(bag) > 0 and (bag < 0 or bag > maxBag) then
                bags[#bags + 1] = bag
            end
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

local function IsBankOpen()
    return BankFrame ~= nil and BankFrame:IsShown()
end

-------------------------------------------------------------------------------
-- UI
-------------------------------------------------------------------------------

local FastDepositFrame = CreateFrame("Frame", "FastDepositFrame", UIParent, "BackdropTemplate")
FastDepositFrame:SetSize(250, 400)
FastDepositFrame:SetFrameStrata("DIALOG")
FastDepositFrame:SetToplevel(true)
FastDepositFrame:SetClampedToScreen(true)
FastDepositFrame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 8, right = 8, top = 8, bottom = 8 },
})
FastDepositFrame:SetMovable(true)
FastDepositFrame:EnableMouse(true)
FastDepositFrame:RegisterForDrag("LeftButton")
FastDepositFrame:SetScript("OnDragStart", FastDepositFrame.StartMoving)
FastDepositFrame:SetScript("OnDragStop", FastDepositFrame.StopMovingOrSizing)
FastDepositFrame:Hide()

FastDepositFrame.Title = FastDepositFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
FastDepositFrame.Title:SetPoint("TOP", 0, -14)
FastDepositFrame.Title:SetText("Fast Bank Deposit")

FastDepositFrame.CloseButton = CreateFrame("Button", nil, FastDepositFrame, "UIPanelCloseButton")
FastDepositFrame.CloseButton:SetPoint("TOPRIGHT", -4, -4)
FastDepositFrame.CloseButton:SetScript("OnClick", function() FastDepositFrame:Hide() end)

local function SetMode(newMode)
    mode = newMode
    FastDepositFrame.Title:SetText(mode == "deposit" and "Fast Bank Deposit" or "Fast Bank Withdraw")
    if FastDepositFrame:IsShown() then
        FastDeposit_UpdateInventory()
    end
end

FastDepositFrame.DepositBtn = CreateFrame("Button", nil, FastDepositFrame, "UIPanelButtonTemplate")
FastDepositFrame.DepositBtn:SetSize(90, 22)
FastDepositFrame.DepositBtn:SetPoint("TOPLEFT", 14, -32)
FastDepositFrame.DepositBtn:SetText("Deposit")
FastDepositFrame.DepositBtn:SetScript("OnClick", function() SetMode("deposit") end)

FastDepositFrame.WithdrawBtn = CreateFrame("Button", nil, FastDepositFrame, "UIPanelButtonTemplate")
FastDepositFrame.WithdrawBtn:SetSize(90, 22)
FastDepositFrame.WithdrawBtn:SetPoint("TOPRIGHT", -14, -32)
FastDepositFrame.WithdrawBtn:SetText("Withdraw")
FastDepositFrame.WithdrawBtn:SetScript("OnClick", function() SetMode("withdraw") end)

local scrollFrame = CreateFrame("ScrollFrame", "FastDepositScrollFrame", FastDepositFrame, "UIPanelScrollFrameTemplate")
scrollFrame:SetPoint("TOPLEFT", 14, -62)
scrollFrame:SetPoint("BOTTOMRIGHT", -32, 14)

local scrollChild = CreateFrame("Frame")
scrollFrame:SetScrollChild(scrollChild)
scrollChild:SetSize(200, 1)

FastDepositFrame.EmptyText = FastDepositFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
FastDepositFrame.EmptyText:SetPoint("TOP", 0, -100)
FastDepositFrame.EmptyText:SetWidth(200)
FastDepositFrame.EmptyText:SetJustifyH("CENTER")
FastDepositFrame.EmptyText:SetText("Nothing to deposit.")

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
        FastDeposit_MoveAll(self.itemID)
    end)
    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.itemName or "Item", 1, 1, 1)
        GameTooltip:AddLine(mode == "deposit" and "Click to deposit every stack."
            or "Click to withdraw every stack.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    itemButtons[index] = button
    return button
end

local function ScanBags(bags)
    local rows, byID = {}, {}
    for _, bag in ipairs(bags) do
        for slot = 1, GetBagSlots(bag) do
            local info = GetBagItem(bag, slot)
            if info then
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

function FastDeposit_UpdateInventory()
    if not FastDepositFrame:IsShown() then return end

    local bags = (mode == "deposit") and PlayerBags() or BankBags()
    local rows = ScanBags(bags)

    for _, button in ipairs(itemButtons) do
        button:Hide()
    end

    if #rows == 0 then
        FastDepositFrame.EmptyText:SetText(mode == "deposit" and "Nothing to deposit." or "Nothing to withdraw.")
        FastDepositFrame.EmptyText:Show()
        scrollChild:SetHeight(1)
        return
    end
    FastDepositFrame.EmptyText:Hide()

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
            FastDeposit_UpdateInventory()
        end)
    else
        updateQueued = false
        FastDeposit_UpdateInventory()
    end
end

-------------------------------------------------------------------------------
-- Moving stacks
-------------------------------------------------------------------------------

local queue = nil

local function SlotChanged(waiting)
    local info = GetBagItem(waiting.bag, waiting.slot)
    if not info then return true end
    if info.itemID ~= waiting.itemID then return true end
    if (info.stackCount or 1) < waiting.count then return true end
    return false
end

local function TickMove()
    if not queue then return end
    if not IsBankOpen() then
        queue = nil
        return
    end
    if GetTime() < queue.nextAt then return end

    if queue.waiting then
        if SlotChanged(queue.waiting) then
            queue.waiting = nil
            queue.moved = queue.moved + 1
            table.remove(queue.slots, 1)
            queue.nextAt = GetTime() + STEP_DELAY
        elseif GetTime() - queue.waiting.started > MOVE_TIMEOUT then
            queue = nil
            Print("The bank did not accept that item. Check your bag and bank space.")
        end
        return
    end

    local slotInfo = queue.slots[1]
    if not slotInfo then
        local moved = queue.moved
        queue = nil
        if moved > 0 then
            Print(("Moved %d stack%s."):format(moved, moved == 1 and "" or "s"))
        end
        return
    end

    local info = GetBagItem(slotInfo.bag, slotInfo.slot)
    if not info or info.itemID ~= queue.itemID then
        table.remove(queue.slots, 1)
        return
    end

    queue.waiting = {
        bag = slotInfo.bag,
        slot = slotInfo.slot,
        itemID = info.itemID,
        count = info.stackCount or 1,
        started = GetTime(),
    }
    if not UseBagItem(slotInfo.bag, slotInfo.slot) then
        queue = nil
        Print("The bank refused that item.")
    end
end

function FastDeposit_MoveAll(itemID)
    if not itemID then return end
    if not IsBankOpen() then
        Print("Open the bank first.")
        return
    end
    if queue then
        Print("Finish the current move first.")
        return
    end

    local bags = (mode == "deposit") and PlayerBags() or BankBags()
    local slots = {}
    for _, bag in ipairs(bags) do
        for slot = 1, GetBagSlots(bag) do
            local info = GetBagItem(bag, slot)
            if info and info.itemID == itemID then
                slots[#slots + 1] = { bag = bag, slot = slot }
            end
        end
    end

    if #slots == 0 then return end
    queue = { itemID = itemID, slots = slots, nextAt = 0, moved = 0, waiting = nil }
end

-- Legacy names used by the previous version.
function FastDeposit_AddItemsToBank(itemID)
    SetMode("deposit")
    FastDeposit_MoveAll(itemID)
end

function FastDeposit_WithdrawItemsFromBank(itemID)
    SetMode("withdraw")
    FastDeposit_MoveAll(itemID)
end

-------------------------------------------------------------------------------
-- Driver and events
-------------------------------------------------------------------------------

local anchored = false

local function Anchor()
    if anchored or not BankFrame then return end
    local screenWidth = UIParent:GetWidth() or 1920
    local point, relativePoint, x = "TOPLEFT", "TOPRIGHT", 8
    if (BankFrame:GetRight() or 0) + 270 > screenWidth then
        point, relativePoint, x = "TOPRIGHT", "TOPLEFT", -8
    end
    FastDepositFrame:ClearAllPoints()
    FastDepositFrame:SetPoint(point, BankFrame, relativePoint, x, 4)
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
    TickMove()

    local open = IsBankOpen()
    if open and not wasOpen then
        suppressed = false
    end
    wasOpen = open

    if not open or suppressed then
        if FastDepositFrame:IsShown() then FastDepositFrame:Hide() end
        if not open then queue = nil end
        return
    end
    Anchor()
    if not FastDepositFrame:IsShown() then
        FastDepositFrame:Show()
        FastDeposit_UpdateInventory()
    end
end)
Driver:Show()

FastDepositFrame.CloseButton:SetScript("OnClick", function()
    suppressed = true
    FastDepositFrame:Hide()
end)

local Events = CreateFrame("Frame")
Events:RegisterEvent("BAG_UPDATE")
Events:RegisterEvent("ITEM_LOCK_CHANGED")
Events:RegisterEvent("BANKFRAME_OPENED")
Events:RegisterEvent("BANKFRAME_CLOSED")
Events:RegisterEvent("BANK_TABS_CHANGED")
Events:RegisterEvent("BANK_TAB_SETTINGS_UPDATED")
Events:RegisterEvent("PLAYER_ENTERING_WORLD")

Events:SetScript("OnEvent", function(self, event)
    if event == "BANKFRAME_OPENED" then
        suppressed = false
        Anchor()
        FastDepositFrame:Show()
        FastDeposit_UpdateInventory()
    elseif event == "BANKFRAME_CLOSED" or event == "PLAYER_ENTERING_WORLD" then
        queue = nil
        FastDepositFrame:Hide()
    elseif event == "BAG_UPDATE" or event == "ITEM_LOCK_CHANGED"
        or event == "BANK_TABS_CHANGED" or event == "BANK_TAB_SETTINGS_UPDATED" then
        if FastDepositFrame:IsShown() then
            QueueInventoryUpdate()
        end
    end
end)





