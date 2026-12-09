--[[---------------------------------------------------------------------------
    FastMail for World of Warcraft: Forever (Interface 16001)

    This client is Retail-derived, so the mail API is the modern one:
      * looting is a server command (TakeInboxItem / TakeInboxMoney) which is
        throttled; only one command may be pending at a time
        (C_Mail.IsCommandPending), and the inbox only updates afterwards.
      * GetInboxNumItems returns (loaded, total). Loading is incremental, up to
        100 mails at a time, so a big inbox needs CheckInbox refreshes.
      * GetInboxHeaderInfo's eighth return is the number of attachments.
      * mails disappear from the inbox as soon as they are emptied, so every
        index can shift after every single take.

    The looting loop below mirrors Blizzard's own OpenAllMailMixin
    (Blizzard_MailFrame/MailFrame.lua): one command per step, wait for the
    server, restart at index 1 whenever the inbox changes, skip COD and GM mail,
    remember items the server rejected, and stop when the bags are full.
-----------------------------------------------------------------------------]]

local addonName = ...

local PREFIX = "|cff33ff99FastMail|r: "
local MAX_SEND_FALLBACK = 12
local MAX_RECEIVE_FALLBACK = 16
local STEP_DELAY = 0.15          -- matches OPEN_ALL_MAIL_MIN_DELAY
local DRIVE_INTERVAL = 0.1
local ATTACH_TIMEOUT = 5
local MAX_ACTION_REPEATS = 2

local function Print(message)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(message))
    end
end

local function IsMailOpen()
    return MailFrame ~= nil and MailFrame:IsShown()
end

local function IsInboxTabShown()
    return InboxFrame ~= nil and InboxFrame:IsShown()
end

local function IsSendTabShown()
    return SendMailFrame ~= nil and SendMailFrame:IsShown()
end

local function MaxSend()
    return ATTACHMENTS_MAX_SEND or MAX_SEND_FALLBACK
end

local function MaxReceive()
    return ATTACHMENTS_MAX_RECEIVE or ATTACHMENTS_MAX or MAX_RECEIVE_FALLBACK
end

local function MailPending()
    if C_Mail and C_Mail.IsCommandPending then
        local ok, pending = pcall(C_Mail.IsCommandPending)
        if ok then
            return pending and true or false
        end
    end
    return false
end

local function SetOpeningAll(opening)
    if C_Mail and C_Mail.SetOpeningAll then
        return (pcall(C_Mail.SetOpeningAll, opening))
    end
    return false
end

local function InboxCount()
    local loaded, total = GetInboxNumItems()
    loaded = tonumber(loaded) or 0
    total = tonumber(total) or loaded
    return loaded, total
end

local function HeaderInfo(index)
    local ok, _, _, _, _, money, cod, _, itemCount, _, _, _, _, isGM = pcall(GetInboxHeaderInfo, index)
    if not ok then
        return 0, 0, 0, false
    end
    if type(itemCount) ~= "number" then
        -- Older clients returned a boolean here instead of a count.
        itemCount = itemCount and 1 or 0
    end
    return money or 0, cod or 0, itemCount, isGM and true or false
end

local function HasAttachment(index, slot)
    if HasInboxItem then
        local ok, has = pcall(HasInboxItem, index, slot)
        if ok then
            return has and true or false
        end
    end
    local ok, _, itemID = pcall(GetInboxItem, index, slot)
    return ok and itemID ~= nil
end

local function AttachmentItemID(index, slot)
    local ok, _, itemID = pcall(GetInboxItem, index, slot)
    if ok then
        return itemID
    end
    return nil
end

local function FreeBagSlots()
    if C_Container and C_Container.CalculateTotalNumberOfFreeBagSlots then
        local ok, free = pcall(C_Container.CalculateTotalNumberOfFreeBagSlots)
        if ok and type(free) == "number" then
            return free
        end
    end
    local free = 0
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local count, family
        if C_Container and C_Container.GetContainerNumFreeSlots then
            local ok, a, b = pcall(C_Container.GetContainerNumFreeSlots, bag)
            if ok then count, family = a, b end
        elseif GetContainerNumFreeSlots then
            local ok, a, b = pcall(GetContainerNumFreeSlots, bag)
            if ok then count, family = a, b end
        end
        if not family or family == 0 then
            free = free + (count or 0)
        end
    end
    return free
end

local function GetBagSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
        if ok then return slots or 0 end
        return 0
    end
    if GetContainerNumSlots then
        local ok, slots = pcall(GetContainerNumSlots, bag)
        if ok then return slots or 0 end
    end
    return 0
end

-- Returns a C_Container-ish table for one bag slot, or nil.
local function GetBagItem(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if ok and info and info.itemID then
            return info
        end
        return nil
    end

    if GetContainerItemInfo then
        local ok, texture, count, locked, quality, _, _, link = pcall(GetContainerItemInfo, bag, slot)
        if not ok or not texture then
            return nil
        end
        local itemID = link and tonumber(string.match(link, "item:(%d+)")) or nil
        if not itemID then
            return nil
        end
        return {
            iconFileID = texture,
            stackCount = count or 1,
            isLocked = locked,
            quality = quality,
            hyperlink = link,
            itemID = itemID,
            isBound = false,
        }
    end
    return nil
end

local function UseBagItem(bag, slot)
    if C_Container and C_Container.UseContainerItem then
        local ok, result = pcall(C_Container.UseContainerItem, bag, slot)
        return ok and result ~= false
    end
    if UseContainerItem then
        local ok, result = pcall(UseContainerItem, bag, slot)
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
    -- Mainline clients add a reagent/extra bag beyond NUM_BAG_SLOTS (bag 5).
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
    local getter = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getter then
        local ok, name = pcall(getter, info.hyperlink or info.itemID)
        if ok and name then
            return name
        end
    end
    return "Item " .. tostring(info.itemID or "?")
end

local function ItemClassID(info)
    -- GetItemInfoInstant works even when the item is not in the cache yet.
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, _id, _type, _subType, _equipLoc, _icon, classID =
            pcall(C_Item.GetItemInfoInstant, info.hyperlink or info.itemID)
        if ok then
            return classID
        end
    end
    if C_Item and C_Item.GetItemInfo then
        local ok, _name, _link, _quality, _itemLevel, _minLevel, _itemType, _itemSubType,
            _maxStack, _equipLoc, _texture, _sellPrice, classID =
            pcall(C_Item.GetItemInfo, info.hyperlink or info.itemID)
        if ok then
            return classID
        end
    end
    return nil
end

local function QualityColor(quality)
    quality = quality or 1
    if C_Item and C_Item.GetItemQualityColor then
        local ok, r, g, b = pcall(C_Item.GetItemQualityColor, quality)
        if ok and r then return r, g, b end
    end
    if GetItemQualityColor then
        local ok, r, g, b = pcall(GetItemQualityColor, quality)
        if ok and r then return r, g, b end
    end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if color and color.color then
        return color.color.r, color.color.g, color.color.b
    end
    return 1, 1, 1
end

local function IsMailable(info)
    if not info or not info.itemID then
        return false
    end
    if info.isLocked or info.isBound then
        return false
    end
    if ItemClassID(info) == 12 then
        -- Quest items cannot be attached to mail.
        return false
    end
    return true
end

local function SendCount()
    local count = 0
    for slot = 1, MaxSend() do
        if GetSendMailItem(slot) then
            count = count + 1
        end
    end
    return count
end

-- Filled in when the UI is created.
local UpdateStatus, RefreshStatus, UpdateOpenButton, UpdateInventory, QueueInventoryUpdate

-------------------------------------------------------------------------------
-- Quick loot (Open All Mail)
-------------------------------------------------------------------------------

local Loot = {
    active = false,
    index = 1,
    attach = 1,
    nextAt = 0,
    failed = {},
    loaded = -1,
    actions = 0,
    opened = 0,
    loads = 0,
    startMoney = 0,
    startedAt = 0,
    lastActionKey = nil,
    repeats = 0,
    openingAll = false,
}

local function ResetLoot()
    Loot.active = true
    Loot.index = 1
    Loot.attach = MaxReceive()
    Loot.nextAt = 0
    Loot.failed = {}
    Loot.loaded = -1
    Loot.actions = 0
    Loot.opened = 0
    Loot.loads = 0
    Loot.startMoney = GetMoney and GetMoney() or 0
    Loot.startedAt = GetTime()
    Loot.lastActionKey = nil
    Loot.repeats = 0
end

local function StopLooting(message, quiet)
    if not Loot.active then
        if message and not quiet then Print(message) end
        return
    end
    Loot.active = false
    Loot.lastActionKey = nil
    if Loot.openingAll then
        SetOpeningAll(false)
        Loot.openingAll = false
    end
    if UpdateOpenButton then UpdateOpenButton() end
    if message then
        if UpdateStatus then UpdateStatus(message, 4) end
        if not quiet then Print(message) end
    elseif RefreshStatus then
        RefreshStatus()
    end
end

local function FinishLooting()
    if Loot.actions == 0 then
        StopLooting("No mail to loot.", false)
        return
    end
    local earned = 0
    if GetMoney then
        earned = (GetMoney() or 0) - (Loot.startMoney or 0)
    end
    local opened = Loot.opened
    StopLooting(nil, true)
    if UpdateStatus then
        UpdateStatus(("Done.\n%d mail%s opened."):format(opened, opened == 1 and "" or "s"), 6)
    end
    if earned > 0 and GetMoneyString then
        Print(("Quick loot finished: %d mail%s opened, collected %s.")
            :format(opened, opened == 1 and "" or "s", GetMoneyString(earned)))
    else
        Print(("Quick loot finished: %d mail%s opened.")
            :format(opened, opened == 1 and "" or "s"))
    end
end

local function TryLoadMore()
    if Loot.loads >= 8 then
        StopLooting("Could not load more mail. Try again.", false)
        return
    end
    Loot.loads = Loot.loads + 1
    Loot.nextAt = GetTime() + 0.8
    if MailFrame and MailFrame.RefreshInbox then
        pcall(MailFrame.RefreshInbox, MailFrame)
    elseif CheckInbox then
        pcall(CheckInbox)
    end
end

-- Highest occupied attachment slot not yet rejected by the server.
local function FindAttachment(index, from)
    for slot = from, 1, -1 do
        if HasAttachment(index, slot) then
            local itemID = AttachmentItemID(index, slot)
            if not (itemID and Loot.failed[itemID]) then
                return slot
            end
        end
    end
    return nil
end

-- The same action being chosen repeatedly without the inbox changing means
-- the server silently ignored it; stop instead of hammering it forever.
local function TrackAction(key)
    if key == Loot.lastActionKey then
        Loot.repeats = Loot.repeats + 1
    else
        Loot.repeats = 0
    end
    Loot.lastActionKey = key
    if Loot.repeats > MAX_ACTION_REPEATS then
        StopLooting("The mailbox did not respond. Try again.", false)
        return false
    end
    return true
end

local function LootTick()
    if not Loot.active then return end

    if not IsMailOpen() then
        StopLooting("Mailbox closed.", true)
        return
    end
    if GetTime() < Loot.nextAt then return end
    if MailPending() then return end

    local loaded, total = InboxCount()

    if Loot.loaded >= 0 and loaded < Loot.loaded and (Loot.loaded - loaded) == 1 then
        Loot.opened = Loot.opened + 1
    end
    if loaded ~= Loot.loaded then
        Loot.loaded = loaded
        Loot.index = 1
        Loot.attach = MaxReceive()
        Loot.lastActionKey = nil
        Loot.repeats = 0
    end

    if loaded == 0 then
        if total > 0 then
            TryLoadMore()
            return
        end
        -- Give the inbox a moment to arrive before declaring it empty.
        if Loot.actions == 0 and (GetTime() - Loot.startedAt) < 2 then
            Loot.nextAt = GetTime() + 0.15
            return
        end
        FinishLooting()
        return
    end

    if Loot.index > loaded then
        if total > loaded then
            TryLoadMore()
            return
        end
        FinishLooting()
        return
    end

    local money, cod, itemCount, isGM = HeaderInfo(Loot.index)

    -- GM and COD mail must be opened by hand.
    if isGM or cod > 0 then
        Loot.index = Loot.index + 1
        Loot.attach = MaxReceive()
        return
    end

    if money > 0 then
        if not TrackAction("money:" .. Loot.index) then return end
        Loot.actions = Loot.actions + 1
        local ok = pcall(TakeInboxMoney, Loot.index)
        if not ok then
            StopLooting("The mailbox refused that action.", false)
            return
        end
        Loot.nextAt = GetTime() + STEP_DELAY
        return
    end

    if itemCount > 0 then
        local slot = FindAttachment(Loot.index, Loot.attach)
        if slot then
            if FreeBagSlots() <= 0 then
                StopLooting("Bags are full.", false)
                return
            end
            local itemID = AttachmentItemID(Loot.index, slot)
            if not TrackAction("item:" .. Loot.index .. ":" .. slot .. ":" .. tostring(itemID)) then
                return
            end
            Loot.attach = slot
            Loot.actions = Loot.actions + 1
            local ok = pcall(TakeInboxItem, Loot.index, slot)
            if not ok then
                StopLooting("The mailbox refused that action.", false)
                return
            end
            Loot.nextAt = GetTime() + STEP_DELAY
            return
        end
    end

    -- Nothing left to take from this mail (text only, or only rejected items).
    Loot.index = Loot.index + 1
    Loot.attach = MaxReceive()
end

function FastMail_StartLooting()
    if not IsMailOpen() then
        Print("Open your mailbox first.")
        return false
    end
    if Loot.active then
        return true
    end

    -- The quick loot panel lives on the inbox tab; make sure it is visible.
    if not IsInboxTabShown() and MailFrameTab_OnClick then
        pcall(MailFrameTab_OnClick, nil, 1)
    end

    ResetLoot()
    Loot.openingAll = SetOpeningAll(true)
    if UpdateOpenButton then UpdateOpenButton() end
    if UpdateStatus then UpdateStatus("Looting...", 0) end
    Print("Opening all mail. COD and GM mail will be left alone.")
    return true
end

function FastMail_StopLooting()
    StopLooting("Stopped.", true)
end

-------------------------------------------------------------------------------
-- Send mail: attach every stack of a chosen item, one at a time
-------------------------------------------------------------------------------

local Attach = {
    queue = nil,
}

local function AttachTick()
    local queue = Attach.queue
    if not queue then return end

    if not IsMailOpen() or not IsSendTabShown() then
        Attach.queue = nil
        return
    end
    if GetTime() < queue.nextAt then return end

    if queue.waiting then
        if SendCount() > queue.waiting.count then
            queue.waiting = nil
            queue.attached = queue.attached + 1
            table.remove(queue.slots, 1)
            queue.nextAt = GetTime() + STEP_DELAY
        elseif GetTime() - queue.waiting.started > ATTACH_TIMEOUT then
            Attach.queue = nil
            Print("The mailbox did not accept that attachment. Check the draft.")
        end
        return
    end

    if SendCount() >= MaxSend() then
        Attach.queue = nil
        Print(("Mail has %d attachment slots; the rest were left in your bags."):format(MaxSend()))
        return
    end

    local slotInfo = queue.slots[1]
    if not slotInfo then
        Attach.queue = nil
        if queue.attached > 0 then
            Print(("Attached %d stack%s."):format(queue.attached, queue.attached == 1 and "" or "s"))
        end
        return
    end

    local info = GetBagItem(slotInfo.bag, slotInfo.slot)
    if not info or info.itemID ~= queue.itemID or info.isLocked or info.isBound then
        table.remove(queue.slots, 1)
        return
    end

    queue.waiting = { count = SendCount(), started = GetTime() }
    local ok = UseBagItem(slotInfo.bag, slotInfo.slot)
    if not ok then
        Attach.queue = nil
        Print("The mailbox refused that attachment.")
    end
end

function FastMail_AddItemsToMail(itemID)
    if not itemID then return end
    if not IsMailOpen() then
        Print("Open your mailbox first.")
        return
    end

    if not IsSendTabShown() then
        if MailFrameTab_OnClick then
            pcall(MailFrameTab_OnClick, nil, 2)
        end
        if not IsSendTabShown() then
            Print("Switch to the Send Mail tab first.")
            return
        end
    end

    if Attach.queue then
        Print("Finish the current attachment first.")
        return
    end

    local free = MaxSend() - SendCount()
    if free <= 0 then
        Print("All attachment slots are already full.")
        return
    end

    local slots = {}
    for _, bag in ipairs(BagList()) do
        local bagSlots = GetBagSlots(bag)
        for slot = 1, bagSlots do
            local info = GetBagItem(bag, slot)
            if info and info.itemID == itemID and IsMailable(info) then
                slots[#slots + 1] = { bag = bag, slot = slot }
            end
        end
    end

    if #slots == 0 then
        return
    end
    if #slots > free then
        for i = #slots, free + 1, -1 do
            table.remove(slots, i)
        end
    end

    Attach.queue = { itemID = itemID, slots = slots, nextAt = 0, attached = 0, waiting = nil }
end

-------------------------------------------------------------------------------
-- UI
-------------------------------------------------------------------------------

local panelsSuppressed = false
local FastMailFrame, FastMailInboxPanel

local function CreatePanel(name, width, height)
    local panel = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    panel:SetSize(width, height)
    panel:SetFrameStrata("DIALOG")
    panel:SetToplevel(true)
    panel:SetClampedToScreen(true)
    panel:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:Hide()

    panel.Title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    panel.Title:SetPoint("TOP", 0, -14)

    panel.CloseButton = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    panel.CloseButton:SetPoint("TOPRIGHT", -4, -4)
    panel.CloseButton:SetScript("OnClick", function()
        panelsSuppressed = true
        if FastMailFrame then FastMailFrame:Hide() end
        if FastMailInboxPanel then FastMailInboxPanel:Hide() end
    end)
    return panel
end

-- Send-mail panel ------------------------------------------------------------

FastMailFrame = CreatePanel("FastMailFrame", 250, 400)
FastMailFrame.Title:SetText("FastMail Items")

FastMailFrame.SendMailBtn = CreateFrame("Button", nil, FastMailFrame, "UIPanelButtonTemplate")
FastMailFrame.SendMailBtn:SetSize(100, 22)
FastMailFrame.SendMailBtn:SetPoint("TOPLEFT", 14, -32)
FastMailFrame.SendMailBtn:SetText("Send Mail")
FastMailFrame.SendMailBtn:SetScript("OnClick", function()
    if SendMailMailButton and SendMailMailButton:IsEnabled() then
        SendMailMailButton:Click()
    else
        Print("Enter a recipient and a subject first.")
    end
end)

local scrollFrame = CreateFrame("ScrollFrame", "FastMailScrollFrame", FastMailFrame, "UIPanelScrollFrameTemplate")
scrollFrame:SetPoint("TOPLEFT", 14, -62)
scrollFrame:SetPoint("BOTTOMRIGHT", -32, 14)

local scrollChild = CreateFrame("Frame")
scrollFrame:SetScrollChild(scrollChild)
scrollChild:SetSize(200, 1)

FastMailFrame.EmptyText = FastMailFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
FastMailFrame.EmptyText:SetPoint("TOP", 0, -90)
FastMailFrame.EmptyText:SetWidth(200)
FastMailFrame.EmptyText:SetJustifyH("CENTER")
FastMailFrame.EmptyText:SetText("No items in your bags\nthat can be mailed.")

local itemButtons = {}

local function HideItemButtons()
    for _, button in ipairs(itemButtons) do
        button:Hide()
    end
end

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
        FastMail_AddItemsToMail(self.itemID)
    end)
    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.itemName or "Item", 1, 1, 1)
        GameTooltip:AddLine(("Click to attach up to %d stack(s)."):format(MaxSend()), 0.8, 0.8, 0.8, true)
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
        local bagSlots = GetBagSlots(bag)
        for slot = 1, bagSlots do
            local info = GetBagItem(bag, slot)
            if info and IsMailable(info) then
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
        if a.count == b.count then
            return a.name < b.name
        end
        return a.count > b.count
    end)
    return rows
end

UpdateInventory = function()
    if not FastMailFrame:IsShown() then return end

    local rows = BuildItemRows()

    if #rows == 0 then
        HideItemButtons()
        FastMailFrame.EmptyText:Show()
        scrollChild:SetHeight(1)
        return
    end
    FastMailFrame.EmptyText:Hide()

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
    for index = #rows + 1, #itemButtons do
        itemButtons[index]:Hide()
    end

    scrollChild:SetHeight(math.max(1, #rows * 30))
end

local updateQueued = false
QueueInventoryUpdate = function()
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

-- Quick loot panel -----------------------------------------------------------

FastMailInboxPanel = CreatePanel("FastMailInboxPanel", 250, 190)
FastMailInboxPanel.Title:SetText("FastMail Quick Loot")

FastMailInboxPanel.Status = FastMailInboxPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
FastMailInboxPanel.Status:SetPoint("TOP", 0, -42)
FastMailInboxPanel.Status:SetWidth(210)
FastMailInboxPanel.Status:SetJustifyH("CENTER")
FastMailInboxPanel.Status:SetText("Scroll the mouse wheel here\nto loot all mail.")

FastMailInboxPanel.OpenBtn = CreateFrame("Button", nil, FastMailInboxPanel, "UIPanelButtonTemplate")
FastMailInboxPanel.OpenBtn:SetSize(140, 24)
FastMailInboxPanel.OpenBtn:SetPoint("BOTTOM", 0, 38)
FastMailInboxPanel.OpenBtn:SetText("Open All Mail")
FastMailInboxPanel.OpenBtn:SetScript("OnClick", function()
    if Loot.active then
        StopLooting("Stopped.", true)
    else
        FastMail_StartLooting()
    end
end)

FastMailInboxPanel.Hint = FastMailInboxPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
FastMailInboxPanel.Hint:SetPoint("BOTTOM", 0, 16)
FastMailInboxPanel.Hint:SetText("COD and GM mail are left alone")

FastMailInboxPanel:EnableMouseWheel(true)
FastMailInboxPanel:SetScript("OnMouseWheel", function()
    if not Loot.active then
        FastMail_StartLooting()
    end
end)

local statusMessage, statusUntil = nil, nil

local function ShowStatusText(text)
    local status = FastMailInboxPanel and FastMailInboxPanel.Status
    if status and status:GetText() ~= text then
        status:SetText(text)
    end
end

UpdateStatus = function(text, seconds)
    statusMessage = text
    statusUntil = seconds and (GetTime() + seconds) or nil
    ShowStatusText(text or "")
end

UpdateOpenButton = function()
    if not FastMailInboxPanel or not FastMailInboxPanel.OpenBtn then return end
    FastMailInboxPanel.OpenBtn:SetText(Loot.active and "Stop Looting" or "Open All Mail")
end

local function DefaultStatus()
    local loaded = 0
    if IsMailOpen() then
        loaded = InboxCount()
    end
    if loaded > 0 then
        return ("%d mail%s in your inbox.\nScroll the mouse wheel here to loot."):format(
            loaded, loaded == 1 and "" or "s")
    end
    return "Scroll the mouse wheel here\nto loot all mail."
end

RefreshStatus = function()
    if not FastMailInboxPanel then return end
    if Loot.active then
        local loaded = InboxCount()
        local remaining = math.max(1, loaded - Loot.index + 1)
        UpdateStatus(("Looting...\n%d mail%s left"):format(remaining, remaining == 1 and "" or "s"))
        return
    end
    if statusMessage and statusUntil and GetTime() < statusUntil then
        ShowStatusText(statusMessage)
        return
    end
    statusMessage = nil
    UpdateStatus(DefaultStatus())
end

-- Panel visibility -----------------------------------------------------------

local anchored = false

local function AnchorPanels()
    if anchored or not MailFrame then return end
    local screenWidth = UIParent:GetWidth() or 1920
    local fitsRight = (MailFrame:GetRight() or 0) + 270 <= screenWidth
    local point, relativePoint, x = "TOPLEFT", "TOPRIGHT", 8
    if not fitsRight then
        point, relativePoint, x = "TOPRIGHT", "TOPLEFT", -8
    end
    FastMailFrame:ClearAllPoints()
    FastMailFrame:SetPoint(point, MailFrame, relativePoint, x, 4)
    FastMailInboxPanel:ClearAllPoints()
    FastMailInboxPanel:SetPoint(point, MailFrame, relativePoint, x, 4)
    anchored = true
end

local function SyncPanels()
    if not IsMailOpen() or panelsSuppressed then
        if FastMailFrame:IsShown() then FastMailFrame:Hide() end
        if FastMailInboxPanel:IsShown() then FastMailInboxPanel:Hide() end
        return
    end

    AnchorPanels()

    if IsInboxTabShown() then
        if not FastMailInboxPanel:IsShown() then
            FastMailInboxPanel:Show()
            RefreshStatus()
        end
        if FastMailFrame:IsShown() then FastMailFrame:Hide() end
    elseif IsSendTabShown() then
        if not FastMailFrame:IsShown() then
            FastMailFrame:Show()
            UpdateInventory()
        end
        if FastMailInboxPanel:IsShown() then FastMailInboxPanel:Hide() end
    end
end

-------------------------------------------------------------------------------
-- Driver and events
-------------------------------------------------------------------------------

local Driver = CreateFrame("Frame")
Driver.elapsed = 0
Driver.statusElapsed = 0
Driver:SetScript("OnUpdate", function(self, elapsed)
    self.elapsed = self.elapsed + elapsed
    if self.elapsed >= DRIVE_INTERVAL then
        self.elapsed = 0
        LootTick()
        AttachTick()
        SyncPanels()
    end
    self.statusElapsed = self.statusElapsed + elapsed
    if self.statusElapsed >= 0.25 then
        self.statusElapsed = 0
        if FastMailInboxPanel and FastMailInboxPanel:IsShown() then
            RefreshStatus()
        end
    end
end)
Driver:Show()

local Events = CreateFrame("Frame")
Events:RegisterEvent("MAIL_SHOW")
Events:RegisterEvent("MAIL_CLOSED")
Events:RegisterEvent("MAIL_INBOX_UPDATE")
Events:RegisterEvent("MAIL_FAILED")
Events:RegisterEvent("MAIL_OPEN_ALL_CANCELED")
Events:RegisterEvent("UI_ERROR_MESSAGE")
Events:RegisterEvent("BAG_UPDATE")
Events:RegisterEvent("ITEM_LOCK_CHANGED")
Events:RegisterEvent("MAIL_SEND_SUCCESS")
Events:RegisterEvent("MAIL_SEND_INFO_UPDATE")
Events:RegisterEvent("MAIL_LOCK_SEND_ITEMS")
Events:RegisterEvent("PLAYER_ENTERING_WORLD")

Events:SetScript("OnEvent", function(self, event, ...)
    if event == "MAIL_SHOW" then
        panelsSuppressed = false
        AnchorPanels()
        SyncPanels()
        RefreshStatus()

    elseif event == "MAIL_CLOSED" or event == "PLAYER_ENTERING_WORLD" then
        StopLooting(nil, true)
        Attach.queue = nil
        FastMailFrame:Hide()
        FastMailInboxPanel:Hide()

    elseif event == "MAIL_INBOX_UPDATE" then
        if Loot.active then
            RefreshStatus()
        end

    elseif event == "MAIL_FAILED" then
        if Loot.active then
            local itemID = ...
            if itemID then
                -- Never retry an item the server rejected.
                Loot.failed[itemID] = true
                Loot.nextAt = 0
            else
                StopLooting("The mailbox refused an action.", false)
            end
        end
        if Attach.queue then
            Attach.queue = nil
        end

    elseif event == "MAIL_OPEN_ALL_CANCELED" then
        StopLooting("Opening canceled.", true)

    elseif event == "UI_ERROR_MESSAGE" then
        local _, message = ...
        if message == ERR_INV_FULL or message == ERR_ITEM_MAX_COUNT then
            if Loot.active then
                StopLooting("Bags are full.", false)
            end
        elseif ERR_MAIL_DATABASE_ERROR and message == ERR_MAIL_DATABASE_ERROR then
            Loot.nextAt = GetTime() + 0.5
        end

    elseif event == "MAIL_LOCK_SEND_ITEMS" then
        if Attach.queue then
            Attach.queue = nil
            Print("That item needs confirmation before it can be mailed.")
        end

    elseif event == "MAIL_SEND_SUCCESS" then
        Attach.queue = nil
        if FastMailFrame:IsShown() then
            QueueInventoryUpdate()
        end

    elseif event == "BAG_UPDATE" or event == "ITEM_LOCK_CHANGED" or event == "MAIL_SEND_INFO_UPDATE" then
        if FastMailFrame:IsShown() then
            QueueInventoryUpdate()
        end
    end
end)

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------

SLASH_FASTMAIL1 = "/fastmail"
SLASH_FASTMAIL2 = "/send"
SlashCmdList["FASTMAIL"] = function()
    panelsSuppressed = false
    if not IsMailOpen() then
        Print("Open your mailbox first. Then use /fastmail to show the panels.")
        return
    end
    AnchorPanels()
    SyncPanels()
    UpdateStatus(DefaultStatus())
end





