--[[----------------------------------------------------------------------------
CraftPlan - mailbox.

Pulling materials for one batch at a time.

Mail attachments are whole stacks: one message holds, say, 20 Thick Leather and
taking it takes all 20. So "materials for 15 crafts" cannot always be exact -
the addon picks the stack that overshoots least and says so in the panel.

Taking is done one attachment at a time, re-reading the inbox between takes,
because taking an attachment can remove the message and shift every index after
it. The queue waits for both the inbox and bags to reflect each transfer, then
checks the remaining batch against current bag space before taking another.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Mail = {}
ns.Mail = Mail

local TICK = 0.2
local TAKE_GAP = 0.35
local TAKE_TIMEOUT = 8
local MAX_TAKES = 80
local ATTACH_SLOTS = 16
local MAIL_CACHE_TTL = 21600 -- a saved mail read is trusted for six hours

Mail.items = {}     -- [itemID] = { count = n, stacks = { {index, slot, count} } }
Mail.messages = 0
Mail.job = nil
Mail.ticker = nil
Mail.lastScan = 0

--------------------------------------------------------------------------------
-- Reading the inbox
--------------------------------------------------------------------------------

function Mail:IsOpen()
    if self.sessionOpen ~= nil then return self.sessionOpen end
    local inbox = _G.InboxFrame or _G.MailFrame
    if not inbox then return false end
    if inbox.IsVisible then return inbox:IsVisible() end
    return inbox:IsShown()
end

local function FreeInBag(bag)
    local count, family
    if C_Container and C_Container.GetContainerNumFreeSlots then
        local ok, a, b = pcall(C_Container.GetContainerNumFreeSlots, bag)
        if ok then count, family = tonumber(a), tonumber(b) end
    end
    if (not count or count == 0) and GetContainerNumFreeSlots then
        local ok, a, b = pcall(GetContainerNumFreeSlots, bag)
        if ok and tonumber(a) then
            count = tonumber(a)
            if not family or family == 0 then family = tonumber(b) or family end
        end
    end
    return count or 0, family, count ~= nil
end

local function CarriedBags()
    local constants = Constants and Constants.InventoryConstants
    local indices = Enum and Enum.BagIndex
    local equipped = (indices and indices.Bag_4) or (constants and constants.NumBagSlots) or NUM_BAG_SLOTS or 4
    local reagent = indices and indices.ReagentBag
    local reagentSlots = NUM_REAGENTBAG_SLOTS or (constants and constants.NumReagentBagSlots)
    local total = NUM_TOTAL_EQUIPPED_BAG_SLOTS or (constants and constants.NumEquippedBagSlots)
    if not reagent then
        local interface = GetBuildInfo and select(4, GetBuildInfo())
        if interface and math.floor(interface / 100) == 160 then
            equipped, reagent = 4, 5
        elseif total and (total == equipped + 1 or (total >= 5 and reagentSlots == 1)) then reagent = total
        elseif reagentSlots and reagentSlots > 0 then reagent = equipped + 1 end
    end
    if equipped == 0 and reagent and reagent >= 5 then equipped = 4 end
    local bag = -1
    return function()
        bag = bag + 1
        if bag <= equipped then return bag, bag == reagent end
        if bag == equipped + 1 and reagent and reagent > equipped then return reagent, true end
    end
end

--[[----------------------------------------------------------------------------
Bag space.

Mail attachments are whole stacks. Looting one fills the half-empty stack of
the same item already in the bags first, and only the overflow opens a new bag
slot - so the real cost of a batch is not simply the number of attachments.

The items the batch is about to make need room of their own as well. Leaving
that out is what makes "craft all" stop half way through, so the fit below
counts both the material pull and the finished items.
----------------------------------------------------------------------------]]--

local function ContainerSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        local ok, value = pcall(C_Container.GetContainerNumSlots, bag)
        value = ok and tonumber(value)
        if value and (value > 0 or not GetContainerNumSlots) then return value end
    end
    if GetContainerNumSlots then
        local ok, value = pcall(GetContainerNumSlots, bag)
        if ok and tonumber(value) then return tonumber(value) end
    end
    return 0
end

local function ContainerItem(bag, slot)
    local function read(getter)
        if type(getter) ~= "function" then return end
        local ok, info, count, _, _, _, _, link, _, _, id = pcall(getter, bag, slot)
        if not ok then return end
        local size
        local occupied = info ~= nil
        if type(info) == "table" then
            id, link = info.itemID or info.itemId, info.hyperlink or info.itemLink
            count, size = info.stackCount or info.count, info.maxStack
            occupied = id or link or count or info.iconFileID or info.icon
        end
        id = tonumber(id) or (type(link) == "string" and tonumber(link:match("item:(%d+)")))
        if not id and count and C_Container and C_Container.GetContainerItemID then
            local known, itemID = pcall(C_Container.GetContainerItemID, bag, slot)
            if known then id = tonumber(itemID) end
        end
        return id, tonumber(count), tonumber(size), occupied
    end
    local id, count, size, occupied = read(C_Container and C_Container.GetContainerItemInfo)
    if id and count then return id, count, size, true end
    local legacyID, legacyCount, legacySize, legacyOccupied = read(GetContainerItemInfo)
    return legacyID or id, legacyCount or count, legacySize or size, occupied or legacyOccupied
end

-- Stack sizes only cache once the client actually knows the item; a miss is
-- retried, because it usually just means the item data has not arrived yet.
local stackSizes = {}
local stackRequested = {}
local function RequestItemData(itemID)
    local now = GetTime()
    if ns.RequestItem and (not stackRequested[itemID] or now - stackRequested[itemID] >= 5) then
        stackRequested[itemID] = now
        ns:RequestItem(itemID)
    end
end

local function StackSize(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    if stackSizes[itemID] then return stackSizes[itemID] end

    if C_Item and C_Item.GetItemMaxStackSizeByID then
        local ok, size = pcall(C_Item.GetItemMaxStackSizeByID, itemID)
        size = ok and tonumber(size)
        if size and size > 0 then stackSizes[itemID] = size; return size end
    end

    local getters = {}
    if C_Item and type(C_Item.GetItemInfo) == "function" then
        getters[#getters + 1] = C_Item.GetItemInfo
    end
    if type(GetItemInfo) == "function" then
        getters[#getters + 1] = GetItemInfo
    end

    for _, getter in ipairs(getters) do
        local ok, _, _, _, _, _, _, _, maxStack = pcall(getter, itemID)
        maxStack = ok and tonumber(maxStack) or nil
        if maxStack and maxStack > 0 then
            stackSizes[itemID] = maxStack
            return maxStack
        end
    end
    RequestItemData(itemID)
end

local function ItemFamily(id)
    local getter = C_Item and C_Item.GetItemFamily or GetItemFamily
    if getter then
        local ok, family = pcall(getter, id)
        if ok then return tonumber(family) end
    end
end

local function SharesFamily(a, b)
    if not a or not b or a <= 0 or b <= 0 then return false end
    if bit and bit.band then return bit.band(a, b) ~= 0 end
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then return true end
        a, b = math.floor(a / 2), math.floor(b / 2)
    end
    return false
end

local function CraftingReagent(id)
    if C_Item and C_Item.GetItemInfo then
        local result = select(18, pcall(C_Item.GetItemInfo, id))
        if type(result) == "boolean" then return result end
    end
    if GetItemInfo then
        local result = select(18, pcall(GetItemInfo, id))
        if type(result) == "boolean" then return result end
    end
end

-- ItemContainerSubclass -> ItemBagFamily mask, for clients that return zero
-- for an equipped profession bag. The item family still decides each pickup.
local containerFamilies = {
    [1]=4, [2]=32, [3]=64, [4]=128, [5]=512, [6]=1024, [7]=8, [8]=16, [9]=32768, [10]=65536,
}

local function BagType(bag, dedicated, family)
    if bag == 0 then return "ordinary" end
    local inventorySlot = C_Container and C_Container.ContainerIDToInventoryID or ContainerIDToInventoryID
    local itemInfo = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    if inventorySlot and GetInventoryItemID and itemInfo then
        local ok, slot = pcall(inventorySlot, bag)
        if ok and slot then
            local read, id = pcall(GetInventoryItemID, "player", slot)
            if read and id then
                local known, _, _, _, _, _, class, subclass = pcall(itemInfo, id)
                if known and class and subclass then
                    if class == 1 and subclass == 11 then return "reagent" end
                    if class ~= 1 or subclass ~= 0 then
                        if class == 1 and (not family or family == 0) then family = containerFamilies[subclass] end
                        if not family or family == 0 then family = ItemFamily(id) end
                        return "profession", family
                    end
                    if not dedicated and (not family or family == 0) then return "ordinary" end
                end
            end
        end
    end
    if dedicated then return "reagent" end
    if family and family > 0 then return "profession", family end
    if family == 0 then return "ordinary" end
end

--- One walk over the bags: for each item of interest, how many slots hold it
--- and how much room its half-empty stacks still have.
local function BagRoom(itemIDs)
    local room = {}
    for itemID in pairs(itemIDs) do
        room[itemID] = { slots = 0, count = 0, free = 0, stacks = {}, largest = 0, specialSlots = {}, accepts = {} }
    end

    local bags = { free = 0, special = {}, reagentFree = 0, reagentCapacity = 0, incomplete = false, counted = true }
    for bag, reagentBag in CarriedBags() do
        local free, family, known = FreeInBag(bag)
        local slots = ContainerSlots(bag)
        local kind, mask = BagType(bag, reagentBag, family)
        local identified, occupied, occupiedAt = 0, 0, {}
        for slot = 1, slots do
            local itemID, count, size, present = ContainerItem(bag, slot)
            if present then
                occupied = occupied + 1
                occupiedAt[slot] = true
            end
            if itemID and count then identified = identified + 1 end
            local entry = itemID and room[itemID]
            if entry and count and count > 0 then
                entry.stacks[#entry.stacks + 1] = {count = count, ordinary = kind == "ordinary", bag = bag}
                entry.largest = math.max(entry.largest, count)
                if kind == "ordinary" then
                    entry.slots = entry.slots + 1
                elseif kind then
                    entry.specialSlots[bag] = (entry.specialSlots[bag] or 0) + 1
                end
                entry.count = entry.count + count
                if size and size > 0 then stackSizes[itemID] = size else size = StackSize(itemID) end
                if size and size > 1 then
                    local space = math.max(0, size - count)
                    entry.free = entry.free + space
                end
            end
        end
        -- The count and slot list can update on different frames. Only credit
        -- a listed vacancy once, and only if the item scan also found it empty.
        if (not known or free < slots - occupied) and C_Container and C_Container.GetContainerFreeSlots then
            local ok, list = pcall(C_Container.GetContainerFreeSlots, bag)
            if ok and type(list) == "table" then
                local listed = 0
                for _, slot in ipairs(list) do
                    if type(slot) == "number" and slot >= 1 and slot <= slots and not occupiedAt[slot] then
                        occupiedAt[slot] = true
                        listed = listed + 1
                    end
                end
                free, known = math.max(free, listed), true
            end
        end
        if slots > 0 and (not known or not kind) then bags.incomplete = true end
        -- A stale free count can also include occupied slots just after a take.
        local empty = math.min(free, math.max(0, slots - occupied))
        if kind == "ordinary" then
            bags.free = bags.free + empty
        elseif kind and slots > 0 then
            bags.special[#bags.special+1] = {id = bag, kind = kind, mask = mask, free = empty}
            if kind == "reagent" then
                bags.reagentCapacity = bags.reagentCapacity + slots
                bags.reagentFree = bags.reagentFree + empty
            end
        end
        if slots == 0 and free > 0 then bags.incomplete = true end
        if (bag == 0 and slots == 0) or (known and identified < slots - free) then bags.counted = false end
    end

    -- Spend a narrower profession slot before using a universal reagent slot.
    table.sort(bags.special, function(a, b)
        if a.kind ~= b.kind then return a.kind == "profession" end
        return a.id < b.id
    end)
    for id, entry in pairs(room) do
        entry.start = entry.free
        if #bags.special > 0 then
            local reagent, family = CraftingReagent(id), ItemFamily(id)
            local instant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
            if family and family > 0 and instant then
                local ok, _, _, _, equip, _, class = pcall(instant, id)
                -- A crafted bag's family describes its contents. It cannot
                -- itself be stored in another bag of that profession.
                if ok and (class == 1 or class == 11 or equip == "INVTYPE_BAG") then family = 0 end
            end
            for _, bag in ipairs(bags.special) do
                local compatible = entry.specialSlots[bag.id] ~= nil
                if bag.kind == "reagent" then
                    compatible = compatible or reagent == true
                else
                    compatible = compatible or SharesFamily(family, bag.mask)
                end
                local missingData = (bag.kind == "reagent" and reagent == nil)
                    or (bag.kind == "profession" and family == nil)
                if not compatible and missingData and bag.free > 0 then
                    bags.incomplete = true
                    RequestItemData(id)
                end
                entry.accepts[bag.id] = compatible
                if compatible then entry.hasSpecialBag = true end
            end
        end
    end
    return room, bags
end

function Mail:FreeSlots()
    local _, bags = BagRoom({})
    return bags.free
end

local function CarriedCount(id, room, bags)
    if not room then room, bags = BagRoom({ [id] = true }) end
    local count = room[id].count
    if bags.counted then return count end
    return math.max(count, ns:CountItem(id, false))
end

--- New slots a row's chosen attachments need. `room` is spent as it goes, so
--- the second stack of the same item can land in the space the first one left.
local function PullSlots(picks, room, bags, vacancies, outputRoom)
    local ordinary, specialty, byItem = 0, 0, {}
    for _, pick in ipairs(picks) do
        local entry = room[pick.itemID]
        local added = byItem[pick.itemID]
        if not added then
            added = {units = 0, slots = 0, ordinary = 0, compatible = 0}
            byItem[pick.itemID] = added
        end
        added.units = added.units + pick.count
        local incoming = pick.count

        if entry then
            local absorbed = math.min(incoming, entry.free)
            entry.free = entry.free - absorbed
            incoming = incoming - absorbed
        end

        if incoming > 0 then
            local size = StackSize(pick.itemID)
            -- One attachment is one stack, so its overflow opens one slot at
            -- worst; without a known stack size it cannot be packed tighter.
            local opened = size and math.ceil(incoming / size) or 1
            added.slots = added.slots + opened
            if entry and size then
                entry.free = entry.free + (opened * size - incoming)
            end
            for _, bag in ipairs(bags.special) do
                if opened == 0 then break end
                if entry and entry.accepts[bag.id] then
                    local used = math.min(opened, vacancies[bag.id])
                    vacancies[bag.id] = vacancies[bag.id] - used
                    specialty = specialty + used
                    if outputRoom and outputRoom.accepts[bag.id] then added.compatible = added.compatible + used end
                    opened = opened - used
                end
            end
            ordinary = ordinary + opened
            added.ordinary = added.ordinary + opened
        end
    end
    return ordinary, specialty, byItem
end

--- New slots the finished items need, given the room left in the stacks of
--- that item already in the bags.
local function OutputStackSize(itemID)
    local size = StackSize(itemID) or 1
    local info = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    if size > 1 and info then
        local ok, _, _, _, equip, _, class = pcall(info, itemID)
        if ok and equip and equip ~= "" and equip ~= "INVTYPE_THROWN"
            and equip ~= "INVTYPE_AMMO" and (class == 2 or class == 4) then return 1 end
    end
    return size
end

local function OutputSlots(count, size, roomFree)
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end

    local incoming = count - (roomFree or 0)
    if incoming <= 0 then return 0 end

    return math.ceil(incoming / size)
end

--[[----------------------------------------------------------------------------
The mailbox API exists as globals and, on newer builds, under C_Mail. It also
does not always answer the same way: some builds return several values, others a
single table. Rather than trust any particular shape, the scan probes the
attachment slots directly, including gaps left by previously collected stacks.
----------------------------------------------------------------------------]]--

local function InboxCount()
    local candidates = {}
    if C_Mail then
        candidates[#candidates + 1] = C_Mail.GetInboxNumItems
        candidates[#candidates + 1] = C_Mail.GetNumInboxItems
    end
    candidates[#candidates + 1] = GetInboxNumItems

    local visible, total = 0, nil
    for _, getter in ipairs(candidates) do
        if type(getter) == "function" then
            local ok, first, second = pcall(getter)
            if ok then
                if type(first) == "table" then
                    second = first.total
                    first = first.visible or first.numItems or first.count or first.total
                end
                if type(first) == "number" or type(second) == "number" then
                    visible = math.max(visible, tonumber(first) or 0)
                    total = math.max(total or 0, tonumber(second) or 0, visible)
                end
            end
        end
    end
    return visible, total
end

local function ItemID(value)
    local id = tonumber(value) or (type(value) == "string" and tonumber(value:match("item:(%d+)")))
    if id and id > 0 then return id end
end

local function ItemFields(info)
    return ItemID(info.itemID or info.itemId or info.id) or ItemID(info.itemLink or info.hyperlink),
        tonumber(info.quantity or info.stackCount or info.count)
end

local function InboxAttachment(api, index, slot)
    local exists
    if api.HasInboxItem then
        local ok, has = pcall(api.HasInboxItem, index, slot)
        if ok and has == false then return end
        exists = ok and has
    end
    local ok, a, b, c, d, e, _, currency = pcall(api.GetInboxItem, index, slot)
    local id, quantity
    if ok and (a or b) then
        exists = true
        if type(a) == "table" then
            if a.isCurrency then return end
            id, quantity = ItemFields(a)
        elseif currency then
            return
        elseif type(e) == "boolean" or (type(b) == "string" and not ItemID(b)) then
            -- Older tuples put the texture second, count third, and canUse fifth.
            quantity = tonumber(c)
        else
            id, quantity = ItemID(b), tonumber(d)
        end
    end
    if not id and api.GetInboxItemLink then
        local linked, link = pcall(api.GetInboxItemLink, index, slot)
        if linked and link then id, exists = ItemID(link), true end
    end
    if id and quantity and quantity > 0 then
        return {itemID = id, count = quantity, slot = slot, namespaced = api ~= _G}
    end
    return nil, exists
end

local function InboxHeader(index)
    local getters = {}
    if C_Mail and C_Mail.GetInboxHeaderInfo then getters[#getters + 1] = C_Mail.GetInboxHeaderInfo end
    if GetInboxHeaderInfo then getters[#getters + 1] = GetInboxHeaderInfo end

    for _, getter in ipairs(getters) do
        local ok, first, _, sender, subject, money, cod, days, count = pcall(getter, index)
        if ok and type(first) == "table" then
            local reported = first.numAttachments or first.itemCount or first.hasItem
            if reported ~= nil or first.attachments or first.items or first.attachmentItems or first.inboxItems
                or first.sender or first.subject or first.money then
                return first, tonumber(reported) or (reported and 1 or 0),
                    tonumber(first.money), tonumber(first.daysLeft), first.sender, first.subject,
                    tonumber(first.CODAmount or first.codAmount or first.cod), type(reported) ~= "number" and reported ~= false,
                    C_Mail and getter == C_Mail.GetInboxHeaderInfo
            end
        elseif ok and (sender or subject or money or count) then
            return nil, tonumber(count) or (count and 1 or 0), tonumber(money), tonumber(days), sender, subject,
                tonumber(cod), count == true, C_Mail and getter == C_Mail.GetInboxHeaderInfo
        end
    end
    return nil, nil
end

local function HeaderAttachments(header)
    if not header then return nil end
    local list = header.items or header.attachments or header.inboxItems or header.attachmentItems
    if type(list) ~= "table" then return nil end

    local out, expected = {}, 0
    for _, entry in pairs(list) do
        local itemID, count, slot
        if type(entry) == "table" then
            expected = expected + 1
            itemID, count = ItemFields(entry)
            slot = tonumber(entry.slot or entry.attachmentIndex)
            if slot and (slot < 0 or slot > (ATTACHMENTS_MAX_RECEIVE or ATTACH_SLOTS) or slot ~= math.floor(slot)) then
                slot = nil
            end
        end
        if itemID and count and count > 0 then
            out[#out + 1] = { itemID = itemID, count = count, slot = slot }
        end
    end
    return out, expected
end

local function SlotAttachments(api, index, expected, allSlots)
    local rows, incomplete = {}, false
    if not api or not api.GetInboxItem then return rows, false end
    local limit = ATTACHMENTS_MAX_RECEIVE or ATTACH_SLOTS
    -- Prefer the standard one-based range. A compatibility wrapper can alias
    -- zero to one; leading with zero would count the first stack twice.
    for offset = 1, limit + 1 do
        local slot = offset == limit + 1 and 0 or offset
        local entry, unidentified = InboxAttachment(api, index, slot)
        if entry then
            if slot == 0 and rows[1] and rows[1].slot == 1 and rows[1].itemID == entry.itemID
                and rows[1].count == entry.count then
                incomplete = true
            else
                rows[#rows + 1] = entry
                if not allSlots and #rows >= expected then break end
            end
        elseif unidentified then
            incomplete = true
        end
    end
    return rows, incomplete
end

local function MessageAttachments(index, header, expected, allSlots, namespaced)
    local declared, declaredCount = HeaderAttachments(header)
    expected = math.max(expected, declaredCount or 0)
    if expected == 0 and not allSlots then return {}, 0, false end
    local rows, incomplete = SlotAttachments(_G, index, expected, allSlots)
    if C_Mail and C_Mail.GetInboxItem and (allSlots or #rows < expected) then
        local other, missing = SlotAttachments(C_Mail, index, expected, allSlots)
        -- Each accessor is walked in its own index space.
        if #other > #rows then rows, incomplete = other, missing
        elseif #other == 0 and #rows == 0 then incomplete = incomplete or missing end
    end
    if declared then
        local matched = {}
        for _, entry in ipairs(declared) do
            local found
            for i, known in ipairs(rows) do
                if not matched[i] and known.itemID == entry.itemID and known.count == entry.count
                    and (not entry.slot or entry.slot == known.slot) then
                    matched[i], found = true, true
                    break
                end
            end
            if not found then
                entry.namespaced = namespaced
                rows[#rows + 1] = entry
                matched[#rows] = true
            end
        end
    end
    return rows, expected, incomplete or #rows < expected
end

local DAY = 86400

local function LetterTimes(days, now)
    if not days or days < 0 then return nil, now end
    local expires = now + math.floor(days * DAY + 0.5)
    -- A ready payout or a returned item is delivered with a 30-day lifetime.
    -- A whole-day header may be rounded, so allow a day for its upper bound.
    local arrived = expires - 30 * DAY
    return expires, math.min(now, arrived + (days == math.floor(days) and DAY or 0))
end

-- Blizzard exposes an item name and a lot-wide bid in an invoice, but no
-- auction ID. Only a seller invoice establishes that this money is a sale.
local function SellerInvoice(index, money, days, now, sender, senders)
    if not GetInboxInvoiceInfo then return nil, false end
    local ok, kind, name, buyer, bid, _, deposit, cut, _, _, _, count = pcall(GetInboxInvoiceInfo, index)
    if not ok then return nil, false end
    local pending = kind == "seller_temp_invoice"
    if sender and (pending or kind == "seller" or kind == "buyer") then senders[sender] = true end
    if not pending and kind ~= "seller" then return nil, true end
    if type(name) ~= "string" or name == "" then return nil, false end
    bid, deposit, cut = tonumber(bid), tonumber(deposit), tonumber(cut)
    if pending then
        if not bid or bid <= 0 or not deposit or not cut then return nil, false end
        money = bid + deposit - cut
    end
    if not money or money < 0 then return nil, false end
    local expires, saleAt = LetterTimes(days, now)
    local resolve = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    local itemID
    if resolve then
        local known, id = pcall(resolve, name)
        if known then itemID = tonumber(id) end
    end
    return { itemName = name, itemID = itemID, quantity = tonumber(count), gross = bid,
        buyer = buyer, money = money, pending = pending, firstSeen = now,
        saleAt = pending and now or saleAt, expires = expires }, true
end

local function SaleKey(row)
    return table.concat({ row.itemName or row.itemID, tostring(row.quantity), tostring(row.gross) }, "\031")
end

local function MatchesSubject(subject, template)
    if not subject or not template then return false end
    local prefix, suffix = template:match("^(.-)%%s(.-)$")
    return prefix and #subject > #prefix + #suffix and subject:sub(1, #prefix) == prefix
        and subject:sub(#subject - #suffix + 1) == suffix
end

-- A temporary notice normally expires when the payout arrives. During a
-- handoff both can be present. Pair at most one notice with each receipt.
local function RemoveOverlap(seen, candidates)
    local matched, partial = {}, false
    local readyByKey, visible = {}, {}
    for _, row in ipairs(seen) do
        if not row.pending and not row.isReturn then
            local key = SaleKey(row)
            readyByKey[key] = readyByKey[key] or {}
            table.insert(readyByKey[key], row)
            visible[key] = true
        end
    end
    for i = #seen, 1, -1 do
        local pending = seen[i]
        if pending.pending then
            local key = SaleKey(pending)
            for _, ready in ipairs(readyByKey[key] or candidates[key] or {}) do
                if (visible[key] or ready.hadNotice) and not matched[ready] and ready.buyer == pending.buyer then
                    local delivery = ready.expires and ready.expires - 30 * DAY
                    local known = delivery and pending.expires
                    if not known or math.abs(pending.expires - delivery) <= 60 then
                        if not known then partial = true end
                        matched[ready] = true
                        ready.hadNotice = true
                        table.remove(seen, i)
                        break
                    end
                end
            end
        end
    end
    return partial
end

local taking = {}
local indexSales = {}
if hooksecurefunc then
    local function Taking(index)
        local row = indexSales[index]
        if row and not row.pending and row.money > 0 then taking[row] = GetTime() end
    end
    for _, name in ipairs({ "TakeInboxMoney", "AutoLootMailItem" }) do
        if type(_G[name]) == "function" then pcall(hooksecurefunc, name, Taking) end
    end
end

local function SaleSnapshot(seen, now, complete)
    local state = ns:CharState()
    local previous = state.saleMail or {}
    local candidates = {}
    for _, list in ipairs({ previous.rows or {}, previous.cleared or {} }) do
        for _, row in ipairs(list) do
            local key = SaleKey(row)
            candidates[key] = candidates[key] or {}
            table.insert(candidates[key], row)
        end
    end

    local rows, cleared, stillTaking = {}, {}, {}
    local commandPending = C_Mail and C_Mail.IsCommandPending and C_Mail.IsCommandPending()
    local uncertain = RemoveOverlap(seen, candidates)
    for _, row in ipairs(seen) do
        local prior = candidates[SaleKey(row)] or {}
        for i, old in ipairs(prior) do
            -- Cleared letters can remain in the box with zero copper. A new
            -- positive receipt with the same price is a separate sale.
            local handedOver = old.pending and not row.pending and old.expires
                and math.abs(row.saleAt - old.expires) <= 3600
            local sameExpiry = old.expires and row.expires and old.pending == row.pending
                and math.abs(old.expires - row.expires) <= 60
            local knownLetter = row.money == 0 and (not row.isReturn or sameExpiry or not row.expires)
            if (not old.clearedAt or knownLetter or handedOver or (old.money > 0 and sameExpiry))
                and (old.pending or not row.pending) and row.buyer == old.buyer then
                row.firstSeen = old.firstSeen
                row.saleAt = math.min(row.saleAt, old.saleAt)
                row.hadNotice = row.hadNotice or old.hadNotice
                if taking[old] and row.money > 0 then stillTaking[row] = taking[old] end
                table.remove(prior, i)
                break
            end
        end
        if row.money > 0 then
            rows[#rows + 1] = row
        else
            row.clearedAt = now
            cleared[#cleared + 1] = row
        end
    end
    -- Mailbox indices shift on collection. Retain the evidence that these
    -- lots sold, so a cached AH listing cannot put them back in the forecast.
    for _, prior in pairs(candidates) do
        for _, old in ipairs(prior) do
            local took = taking[old] and not commandPending and GetTime() - taking[old] <= TAKE_TIMEOUT
            if old.clearedAt or complete or took then
                old.clearedAt = old.clearedAt or now
                if now - old.clearedAt <= 2 * DAY then cleared[#cleared + 1] = old end
            else
                rows[#rows + 1] = old
                if taking[old] then stillTaking[old] = taking[old] end
            end
        end
    end
    taking = stillTaking
    local partial = not complete or uncertain
    state.saleMail = { rows = rows, cleared = cleared, at = now, partial = partial,
        lastCompleteAt = not partial and now or previous.lastCompleteAt }
end

function Mail:GetSaleProceeds()
    local snapshot = ns:CharState().saleMail
    if not snapshot then return {}, nil, true, {}, {} end
    local now, rows, cleared, returned = time(), {}, {}, {}
    local partial = snapshot.partial or now - snapshot.at > MAIL_CACHE_TTL
    for _, row in ipairs(snapshot.rows) do
        -- A temporary invoice expires when the actual payout letter arrives.
        local deadline = row.expires and (row.expires + (row.pending and 30 * DAY or 0))
            or (row.firstSeen + 30 * DAY)
        if now < deadline then rows[#rows + 1] = row else partial = true end
    end
    for _, row in ipairs(snapshot.cleared) do
        if now - row.clearedAt <= 2 * DAY then
            local list = row.isReturn and returned or cleared
            list[#list + 1] = row
        end
    end
    return rows, snapshot.at, partial, cleared, returned, snapshot.lastCompleteAt
end

function Mail:Scan(inboxUpdate)
    -- Reading a closed mailbox returns nothing on this client, and a scan that
    -- empties the cache would make a fresh purchase appear to vanish a second
    -- after it was booked. Only scan while the mailbox is actually open.
    if not self:IsOpen() then return end

    local items = {}
    local visible, total = InboxCount()
    -- Replacement mail frames can hide Blizzard's inbox throughout a valid
    -- session. A server update confirms an empty inbox there; polling a
    -- hidden frame that temporarily returns no rows does not.
    local inbox = _G.InboxFrame
    if visible == 0 and not inboxUpdate and not self.awaitingInbox and inbox
        and inbox.IsVisible and not inbox:IsVisible() and not (self.job and self.job.pending) then return end
    local attachments = 0
    local expectedAttachments = 0
    local attachmentsLoading = total == nil
    local strategy = "slots"
    local now, sales, returns = time(), {}, {}
    local state = ns:CharState()
    state.auctionMailSenders = state.auctionMailSenders or {}
    indexSales = {}
    if visible > 0 then self.awaitingInbox = nil end
    local salesComplete = not self.awaitingInbox and total ~= nil and visible >= total
        and type(GetInboxInvoiceInfo) == "function"

    for index = 1, visible do
        local header, expected, money, days, sender, subject, cod, allSlots, namespaced = InboxHeader(index)
        local sale, readable = SellerInvoice(index, money, days, now, sender, state.auctionMailSenders)
        indexSales[index] = sale
        if sale then sales[#sales + 1] = sale end
        local missingInvoice = not sale and sender and (sender == AUCTION_HOUSE or state.auctionMailSenders[sender])
            and (MatchesSubject(subject, AUCTION_INVOICE_MAIL_SUBJECT) or MatchesSubject(subject, AUCTION_SOLD_MAIL_SUBJECT))
        if not readable or missingInvoice or (not header and not sender and not subject and money == nil) then
            salesComplete = false
        end
        local returning = MatchesSubject(subject, AUCTION_EXPIRED_MAIL_SUBJECT)
            or MatchesSubject(subject, AUCTION_REMOVED_MAIL_SUBJECT)
        local function Returned(itemID, count)
            local expires, arrived = LetterTimes(days, now)
            returns[#returns + 1] = { isReturn = true, sender = sender, itemID = itemID,
                quantity = count, money = 0, saleAt = arrived, firstSeen = now, expires = expires }
        end
        if expected == nil then
            attachmentsLoading = true
        elseif not cod or cod <= 0 then
            local rows, wanted, missing = MessageAttachments(index, header, expected, allSlots, namespaced)
            expectedAttachments = expectedAttachments + wanted
            attachmentsLoading = attachmentsLoading or missing
            if header then strategy = "header" end
            for _, row in ipairs(rows) do
                if returning then Returned(row.itemID, row.count) end
                local entry = items[row.itemID]
                if not entry then
                    entry = { count = 0, stacks = {} }
                    items[row.itemID] = entry
                end
                entry.count = entry.count + row.count
                if row.slot ~= nil then
                    entry.stacks[#entry.stacks + 1] = {
                        index = index, slot = row.slot, count = row.count, namespaced = row.namespaced,
                    }
                end
                attachments = attachments + 1
            end
        end
    end

    for _, row in ipairs(returns) do
        if row.sender and (row.sender == AUCTION_HOUSE or state.auctionMailSenders[row.sender]) then
            sales[#sales + 1] = row
        end
    end
    self.items = items
    SaleSnapshot(sales, now, salesComplete)
    self.messages = visible
    self.attachments = attachments
    self.attachmentsLoading = attachmentsLoading or self.awaitingInbox == true
    self.expectedAttachments = expectedAttachments
    self.readComplete = total ~= nil and visible >= total and not self.attachmentsLoading
    self.strategy = strategy
    self.itemsAt = now
    self.lastScan = GetTime()

    self:Save()

    -- The read is also the accuracy check: whatever was bought since the last
    -- one is now in the post and can be compared against what was booked.
    if (self.attachments or 0) > 0 then
        self:Reconcile()
    end
end

--- Persist the last read so a reload does not throw away what the panel knows
--- about the postbox.
function Mail:Save()
    local state = ns:CharState()
    state.mail = {
        items = self.items,
        at = self.itemsAt,
        complete = self.readComplete,
    }
end

function Mail:Restore()
    local saved = ns:CharState().mail
    if type(saved) ~= "table" then return end

    if type(saved.items) == "table" then
        self.items = saved.items
        self.itemsAt = tonumber(saved.at) or 0
        self.readComplete = saved.complete == true
    end
end

--- Whether the saved read is recent enough to trust.
function Mail:HasFreshRead()
    local at = tonumber(self.itemsAt) or 0
    return at > 0 and (time() - at) <= MAIL_CACHE_TTL
end

function Mail:HasCompleteRead()
    return self.readComplete == true and self:HasFreshRead()
end

local function JoinList(list, limit)
    limit = limit or 3
    local shown = {}
    for index = 1, math.min(#list, limit) do
        shown[#shown + 1] = list[index]
    end
    local text = table.concat(shown, ", ")
    if #list > limit then
        text = text .. (" and %d more"):format(#list - limit)
    end
    return text
end

--- Compares the orders that were on their way against what the post actually
--- holds, and lets the read hand over what it accounts for.
--
-- What a read explains is the amount *above what the box held when the order was
-- placed*: a box that already had plenty of the item before the purchase must not
-- be read as "the delivery arrived".  That mistake is what made the bar go green
-- on a purchase and fall straight back to the old figure on the next read.
function Mail:Reconcile()
    local stamp = tonumber(self.itemsAt) or 0
    if stamp <= 0 or not (ns.Incoming and ns.Incoming.SeenInMail) then return end
    if self.reconciling then return end
    self.reconciling = true

    local confirmed, adjusted = {}, {}

    -- Snapshot the keys first: handing an order over deletes its entry, and a
    -- table must not be walked while it is being emptied.
    local pending = {}
    for itemID in pairs(ns.Incoming:All()) do
        pending[#pending + 1] = itemID
    end

    for _, itemID in ipairs(pending) do
        -- Settles bag gains and expired bookings before anything is compared.
        ns.Incoming:Outstanding(itemID)

        local held = self.items and self.items[itemID]
        local shown = (type(held) == "table" and tonumber(held.count)) or 0
        local delivered, booked = ns.Incoming:SeenInMail(itemID, shown)
        if delivered >= booked and booked > 0 then
            confirmed[#confirmed + 1] = ("%d x %s"):format(booked, ns:ItemName(itemID))
        elseif delivered > 0 then
            adjusted[#adjusted + 1] = ("%d of %d x %s"):format(
                delivered, booked, ns:ItemName(itemID))
        end
    end
    self.reconciling = false

    if #confirmed == 0 and #adjusted == 0 then return end

    if #adjusted > 0 then
        ns:Print("Mail check: " .. JoinList(adjusted) .. " - the rest is still on the way.")
    end
    if #confirmed > 0 then
        ns:Print("Mail check: " .. JoinList(confirmed) .. " arrived - confirmed.")
    end
    ns:RequestRefresh()
    if ns.MailUI and ns.MailUI.Refresh then ns.MailUI:Refresh() end
end

--- How much of an item is sitting in the mail, as of the last read.
--
-- Purchases still on their way are not part of this: they are added by the bill,
-- which knows whether the read was taken before or after them.
function Mail:Available(itemID)
    if not itemID then return 0 end

    -- While the mailbox is open the inbox is readable, so a stale cache is
    -- refreshed on demand. The events that used to announce that are not
    -- reliable on this client's newer inbox.
    if self:IsOpen() and (GetTime() - (self.lastScan or 0)) > 1 then
        self:Scan()
    end

    if (time() - (self.itemsAt or 0)) > MAIL_CACHE_TTL then
        return 0
    end

    -- Only an inbox read establishes what is still in the post. Loot and
    -- disenchant yields can increase bags while the same item sits in mail.
    return self:Count(itemID)
end

--------------------------------------------------------------------------------
-- Retrying an empty read
--
-- MAIL_SHOW can fire before the inbox has been filled, and if this client does
-- not send MAIL_INBOX_UPDATE the panel would keep an empty scan for ever. So an
-- empty read keeps retrying for a few seconds.
--------------------------------------------------------------------------------

Mail.retryTicker = nil
Mail.retryCount = 0

function Mail:StopRetry()
    if self.retryTicker then
        pcall(function() self.retryTicker:Cancel() end)
    end
    self.retryTicker = nil
    self.retryCount = 0
end

function Mail:StartRetry()
    if self.retryTicker then return end
    if self.readComplete and not self.awaitingInbox and not self.attachmentsLoading then return end
    if not (C_Timer and C_Timer.NewTicker) then return end

    self.retryCount = 0
    self.retryTicker = C_Timer.NewTicker(0.6, function()
        if not Mail:IsOpen() then
            Mail:StopRetry()
            return
        end
        if Mail.readComplete and not Mail.awaitingInbox and not Mail.attachmentsLoading then
            Mail:StopRetry()
            return
        end
        Mail.retryCount = Mail.retryCount + 1
        if Mail.retryCount > 8 then
            Mail:StopRetry()
            return
        end
        Mail:Scan()
        if ns.MailUI then ns.MailUI:Refresh() end
        ns:RequestRefresh()
    end)
end

--- Whether the mailbox contents could actually be identified.
--
-- The functions can exist and still answer with nothing (this client's
-- GetInboxItem does), so what counts is whether a scan produced attachments,
-- not whether the names are there.
function Mail:CanReadAttachments()
    -- A known empty inbox can still be used to size a batch already in bags.
    return (self.attachments or 0) > 0 or (self.expectedAttachments == 0 and not self.attachmentsLoading)
end

--- Number of attachments on one message, straight from the header.
function Mail:AttachmentCount(index)
    local _, count = InboxHeader(index)
    return count or 0
end

-- Existing callers may still try blind mode when the client is loading mail.
-- A whole stack with no known identity or count cannot be sized safely.
function Mail:StartBlind()
    ns:Print("Mail attachment sizes are unavailable. Reopen the inbox to refresh them.")
    return false
end

--- Dump what the mailbox API actually hands back, for when a read fails.
function Mail:Probe()
    ns:Print("---- mailbox probe ----")
    ns:Print(("globals: NumItems=%s Item=%s ItemLink=%s TakeItem=%s HeaderInfo=%s"):format(
        type(GetInboxNumItems), type(GetInboxItem), type(GetInboxItemLink),
        type(TakeInboxItem), type(GetInboxHeaderInfo)))

    local names = {}
    if C_Mail then
        for key, value in pairs(C_Mail) do
            if type(value) == "function" then
                names[#names + 1] = key
            end
        end
        table.sort(names)
    end
    ns:Print("C_Mail: " .. (#names > 0 and table.concat(names, ", ") or "none"))

    local count = InboxCount()
    ns:Print("messages: " .. tostring(count))

    if type(GetInboxHeaderInfo) == "function" then
        for index = 1, math.min(count, 5) do
            local ok, a, b, c, d, e, f, g, h = pcall(GetInboxHeaderInfo, index)
            ns:Print(("header %d: attachments=%s  sender=%s"):format(
                index, tostring(h), tostring(c)))
        end
    end

    if type(GetInboxItem) == "function" then
        for slot = 0, 4 do
            local ok, a, b, c, d = pcall(GetInboxItem, 1, slot)
            ns:Print(("GetInboxItem(1,%d): %s | %s | %s | %s"):format(
                slot, tostring(a), tostring(b), tostring(c), tostring(d)))
        end
        local ok, a = pcall(GetInboxItem, 1)
        ns:Print("GetInboxItem(1): " .. tostring(a))
    else
        ns:Print("GetInboxItem: MISSING")
    end

    local inboxGlobals = {}
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "function" and key:find("Inbox") then
            inboxGlobals[#inboxGlobals + 1] = key
        end
    end
    table.sort(inboxGlobals)
    ns:Print("Inbox globals: " .. (#inboxGlobals > 0 and table.concat(inboxGlobals, ", ") or "none"))

    local row = _G.MailItem1
    if row then
        local fields = {}
        for key in pairs(row) do
            if #fields < 24 then fields[#fields + 1] = tostring(key) end
        end
        table.sort(fields)
        ns:Print("MailItem1 fields: " .. table.concat(fields, ", "))
    end

    -- Does opening the mail make its attachments readable?
    if type(OpenMail) == "function" and C_Timer and C_Timer.After then
        pcall(OpenMail, 1)
        C_Timer.After(1.2, function()
            local ok, a, b, _, qty = pcall(GetInboxItem, 1, 1)
            ns:Print(("after OpenMail: ok=%s name=%s id=%s qty=%s"):format(
                tostring(ok), tostring(a), tostring(b), tostring(qty)))
        end)
    end
end

function Mail:Count(itemID)
    local entry = self.items[itemID]
    return entry and entry.count or 0
end

function Mail:StackCount(itemID)
    local entry = self.items[itemID]
    return entry and #entry.stacks or 0
end

--------------------------------------------------------------------------------
-- Planning
--------------------------------------------------------------------------------

--- The attachments a shortfall would actually take, in order.
local function PlanPicks(pool, need)
    local picks = {}
    local remaining = need
    if remaining <= 0 or #pool == 0 then return picks, remaining end

    -- The pool is sorted largest first. Until one stack covers the remainder,
    -- the choice is its first remaining stack. Only the final pick needs a search.
    for first, largest in ipairs(pool) do
        local pick = largest
        if largest.count >= remaining then
            local low, high = first, #pool
            while low < high do
                local mid = math.ceil((low + high) / 2)
                if pool[mid].count >= remaining then low = mid else high = mid - 1 end
            end
            pick = pool[low]
        end
        picks[#picks + 1] = pick
        remaining = remaining - pick.count
        if remaining <= 0 then break end
    end

    return picks, remaining
end

--- The recipe as the mail window needs it: what one craft costs, what the bags
--- hold, and every mail stack that could cover the shortfall.
local function PlanSource(recipeID)
    local perCraft = ns.Bill:Build(recipeID, 1)
    if not perCraft or perCraft.reagentsPending then return nil end
    perCraft.outputStackSize = OutputStackSize(perCraft.outputItemID)

    local wanted = {}
    for _, entry in ipairs(perCraft.entries) do
        for _, id in ipairs(entry.itemIDs or { entry.itemID }) do wanted[id] = true end
    end
    if perCraft.outputItemID then wanted[perCraft.outputItemID] = true end
    local room, bags = BagRoom(wanted)
    if not perCraft.outputItemID then bags.incomplete = true end
    for id in pairs(wanted) do
        if not StackSize(id) then bags.incomplete = true end
    end

    local source, maxCrafts = {}, nil
    for _, entry in ipairs(perCraft.entries) do
        -- A reagent slot may accept any of several interchangeable items, and
        -- the mail may well hold a different one than the first in the list.
        local ids = entry.itemIDs
        if not ids or #ids == 0 then
            ids = entry.itemID and { entry.itemID } or {}
        end

        if ids[1] then
            local have, available, mailCount, pool = 0, 0, 0, {}
            for _, itemID in ipairs(ids) do
                local carried = CarriedCount(itemID, room, bags)
                have = have + carried
                -- Off-bag units can delay emptying a carried stack. They
                -- never satisfy a material pull in the mailbox plan.
                available = available + math.max(carried, ns:CountItem(itemID, true))
                if not bags.counted then bags.incomplete = true end
                local mailEntry = Mail.items[itemID]
                if mailEntry then
                    local addressed = 0
                    for _, stack in ipairs(mailEntry.stacks) do
                        addressed = addressed + stack.count
                        mailCount = mailCount + stack.count
                        pool[#pool + 1] = {
                            count = stack.count,
                            itemID = itemID,
                            index = stack.index,
                            slot = stack.slot,
                            namespaced = stack.namespaced,
                        }
                    end
                    if addressed < (mailEntry.count or 0) then bags.unaddressable = true end
                end
            end

            table.sort(pool, function(a, b)
                if a.count ~= b.count then return a.count > b.count end
                if a.index ~= b.index then return a.index > b.index end
                return a.slot > b.slot
            end)
            source[#source + 1] = {
                itemID = ids[1],
                itemIDs = ids,
                name = entry.name,
                per = entry.quantity,
                have = have,
                available = available,
                mail = mailCount,
                pool = pool,
            }

            if entry.quantity > 0 then
                local possible = math.floor((have + mailCount) / entry.quantity)
                maxCrafts = maxCrafts and math.min(maxCrafts, possible) or possible
            end
        elseif entry.currencyID and entry.quantity > 0 then
            local possible = math.floor(entry.have / entry.quantity)
            maxCrafts = maxCrafts and math.min(maxCrafts, possible) or possible
        end
    end

    return perCraft, source, maxCrafts or 0, room, bags
end

-- Whole attachments can make a smaller, exact combination fit where the
-- fewest-attachment pull would spill into another slot. Keep the shortest
-- path to each reachable amount, reusing it across the descending fit search.
local function SmallerPull(data, need, upper, maxTakes)
    local pool = data.pool
    if #pool < 2 or pool[1].count == pool[#pool].count then return end
    if not data.reachable or upper > data.reachableLimit then
        local sums = { [0] = { takes = 0 } }
        for _, stack in ipairs(pool) do
            local added = {}
            for amount, path in pairs(sums) do
                local nextAmount = amount + stack.count
                local old = sums[nextAmount]
                if nextAmount < upper and path.takes < MAX_TAKES
                    and (not old or path.takes + 1 < old.takes) then
                    added[nextAmount] = { prev = path, pick = stack, takes = path.takes + 1 }
                end
            end
            for amount, path in pairs(added) do sums[amount] = path end
        end
        data.reachable, data.reachableLimit = sums, upper
    end
    local best
    for amount, path in pairs(data.reachable) do
        if amount >= need and amount < upper and path.takes <= maxTakes
            and (not best or amount < best) then best = amount end
    end
    if not best then return end
    local path, picks = data.reachable[best], {}
    while path.pick do
        picks[#picks + 1] = path.pick
        path = path.prev
    end
    return picks, best
end

local function MakePlan(perCraft, source, maxCrafts, crafts)
    local rows = {}
    for _, data in ipairs(source) do
        local need = math.max(0, data.per * crafts - data.have)
        local picks, remaining = PlanPicks(data.pool, need)

        local taken, stacks = 0, 0
        for _, pick in ipairs(picks) do
            taken = taken + pick.count
            stacks = stacks + 1
        end

        rows[#rows + 1] = {
            itemID = data.itemID,
            itemIDs = data.itemIDs,
            name = data.name,
            perCraft = data.per,
            need = need,
            have = data.have,
            available = data.available,
            mail = data.mail,
            taken = taken,
            stacks = stacks,
            picks = picks,
            short = remaining > 0,
            extra = math.max(0, taken - need),
        }
    end

    return {
        recipeID = perCraft.recipeID,
        recipeName = perCraft.name,
        outputItemID = perCraft.outputItemID,
        numMade = perCraft.numMade,
        maxMade = perCraft.maxMade,
        outputStackSize = perCraft.outputStackSize,
        crafts = crafts,
        rows = rows,
        maxCrafts = maxCrafts,
    }
end

local function RoomFor(rows, outputID)
    local wanted = {}
    for _, row in ipairs(rows) do
        for _, id in ipairs(row.itemIDs) do wanted[id] = true end
    end
    if outputID then wanted[outputID] = true end
    return BagRoom(wanted)
end

-- Forecast sequential consumption without depending on which bag is searched
-- first. Spending outside stock first, then the largest eligible stacks first,
-- gives the latest release milestones for that kind of slot.
local function SpendingLimits(id, entry, added, outputRoom)
    local counts, held = {}, 0
    for _, stack in ipairs(entry.stacks) do
        if (not outputRoom and stack.ordinary) or (outputRoom and outputRoom.accepts[stack.bag]) then
            counts[#counts + 1] = stack.count
            held = held + stack.count
        end
    end
    local opened = added and (outputRoom and added.compatible or added.ordinary) or 0
    for i = 1, opened do counts[#counts + 1] = 1 end
    held = held + opened
    table.sort(counts, function(a, b) return a > b end)

    local stackCount = #entry.stacks + (added and added.slots or 0)
    local packed = entry.count + (added and added.units or 0)
    local size = StackSize(id)
    -- limits[k] is the most units spendable while only k eligible slots
    -- have emptied. All copies outside these slots may be spent first.
    local limits = {[#counts] = packed}
    for released, count in ipairs(counts) do
        held = held - count
        local remaining = #counts - released
        -- Each surviving stack retains at least its original units. After
        -- pickup any units too large to fit in the other stacks are here too.
        local unitsLeft = held
        if size and size >= entry.largest and packed <= stackCount * size then
            unitsLeft = math.max(unitsLeft, packed - (stackCount - remaining) * size)
        end
        limits[released - 1] = packed - unitsLeft - 1
    end
    return limits
end

local function RecordReleases(row, room, added, reservedIDs, events, outputRoom)
    local limits, carried = nil, 0
    for _, id in ipairs(row.itemIDs) do
        if reservedIDs[id] then return end
        local entry = room[id]
        carried = carried + entry.count
        if entry.count > 0 or added[id] then
            local item = SpendingLimits(id, entry, added[id], outputRoom)
            if not limits then
                limits = item
            else
                -- Interchangeable ranks may be spent in any mix. For each
                -- number of emptied slots, keep the latest possible release.
                local combined = {}
                for previous = 0, #limits do
                    for current = 0, #item do
                        local emptied = previous + current
                        combined[emptied] = math.max(combined[emptied] or 0, limits[previous] + item[current])
                    end
                end
                limits = combined
            end
        end
    end
    if not limits then return end
    local outside = math.max(0, (row.available or row.have) - carried)
    for emptied = 0, #limits - 1 do
        local craft = math.ceil((outside + limits[emptied] + 1) / row.perCraft)
        events[craft] = (events[craft] or 0) + 1
    end
end

local function Forecast(plan, room, bags, skipOversize)
    for _, entry in pairs(room) do entry.free = entry.start end
    local free, pull, specialtyPull, takes = bags.free, 0, 0, 0
    local releases, specialtyReleases, vacancies = {}, {}, {}
    for _, bag in ipairs(bags.special) do vacancies[bag.id] = bag.free end
    local outputID = plan.outputItemID
    local outputRoom = room[outputID]
    local seen, reservedIDs = {}, {}
    if outputID then reservedIDs[outputID] = true end
    for _, row in ipairs(plan.rows) do
        for _, id in ipairs(row.itemIDs) do
            if seen[id] then reservedIDs[id] = true end
            seen[id] = true
        end
    end
    for _, row in ipairs(plan.rows) do
        local opened, specialty, added = PullSlots(row.picks, room, bags, vacancies, outputRoom)
        pull, specialtyPull = pull + opened, specialtyPull + specialty
        takes = takes + #row.picks
        if skipOversize and (takes > MAX_TAKES or pull >= free) then return nil end
        if outputID then
            RecordReleases(row, room, added, reservedIDs, releases)
            if outputRoom.hasSpecialBag then
                RecordReleases(row, room, added, reservedIDs, specialtyReleases, outputRoom)
            end
        end
    end
    local specialtySpace = 0
    for _, bag in ipairs(bags.special) do
        if outputRoom and outputRoom.accepts[bag.id] then specialtySpace = specialtySpace + vacancies[bag.id] end
    end
    local size = plan.outputStackSize or OutputStackSize(outputID)
    local headroom = size > 1 and outputID and room[outputID].free or 0
    local yield = plan.maxMade or plan.numMade or 1
    local output = OutputSlots(plan.crafts * yield, size, headroom)
    local peak, needed, released, ordinaryOutputs = pull, pull + 1, 0, 0
    if output > 0 or next(releases) then
        for done = 1, plan.crafts do
            -- An output already placed in an ordinary slot stays there when
            -- a later cast frees space in a compatible profession bag.
            ordinaryOutputs = math.max(ordinaryOutputs, OutputSlots(done * yield, size, headroom) - specialtySpace)
            local beforeRelease = pull + ordinaryOutputs - released
            local emptied = releases[done] or 0
            released = released + emptied
            specialtySpace = specialtySpace + (specialtyReleases[done] or 0)
            peak = math.max(peak, beforeRelease)
            -- The product must fit at cast time. Keep the normal spare after
            -- each completed craft, including the final one.
            needed = math.max(needed, beforeRelease, beforeRelease - emptied + 1)
            if skipOversize and needed > free then return nil end
        end
    end
    if skipOversize and needed > free then return nil end
    return {
        free = free, pull = pull, output = output, total = peak, takes = takes, releasedSlots = released,
        specialtyPull = specialtyPull, reagentFree = bags.reagentFree, reagentCapacity = bags.reagentCapacity,
        ordinaryAfterCraft = free - pull + released - ordinaryOutputs,
        freeAfter = free - pull, fits = pull <= free - 1,
        requiredSlots = needed, outputStackSize = size, allFits = needed <= free, withinTakeLimit = takes <= MAX_TAKES,
    }
end

local function PlanForSpace(perCraft, source, maxCrafts, crafts, room, bags)
    local plan = MakePlan(perCraft, source, maxCrafts, crafts)
    local fit = Forecast(plan, room, bags, true)
    if fit then return plan, fit end

    local takes = 0
    for _, row in ipairs(plan.rows) do takes = takes + row.stacks end
    local changed = false
    for i, row in ipairs(plan.rows) do
        local data = source[i]
        if row.extra > 0 and row.need > 0 then
            -- A smaller quantity of one item always uses at most the same
            -- space. Mixed ranks need a comparison by item, below.
            local single = true
            for _, stack in ipairs(data.pool) do
                if stack.itemID ~= data.pool[1].itemID then single = false break end
            end
            if single then
                local picks, taken = SmallerPull(data, row.need, row.taken, MAX_TAKES - takes + row.stacks)
                if picks then
                    takes = takes + #picks - row.stacks
                    row.picks, row.stacks = picks, #picks
                    row.taken, row.extra = taken, taken - row.need
                    changed = true
                end
            end
        end
        -- Identical quantities of two ranks can have different slot costs:
        -- one may merge into a partial stack already in the bags.
        if row.need > 0 and #row.itemIDs > 1 then
            for _, id in ipairs(row.itemIDs) do
                local pool = {}
                for _, stack in ipairs(data.pool) do
                    if stack.itemID == id then pool[#pool + 1] = stack end
                end
                local picks, remaining = PlanPicks(pool, row.need)
                if remaining <= 0 and takes - row.stacks + #picks <= MAX_TAKES then
                    local oldCost = Forecast(plan, room, bags).requiredSlots
                    local previousPicks, previousTaken = row.picks, row.taken
                    row.picks, row.taken = picks, row.need - remaining
                    local newCost = Forecast(plan, room, bags).requiredSlots
                    if newCost < oldCost or (newCost == oldCost and -remaining < row.extra) then
                        takes = takes + #picks - row.stacks
                        row.stacks, row.extra = #picks, -remaining
                        changed = true
                    else
                        row.picks, row.taken = previousPicks, previousTaken
                    end
                end
            end
        end
    end
    if changed then fit = Forecast(plan, room, bags, true) end
    return plan, fit
end

--- What `crafts` crafts would need and what could be taken from the mail.
function Mail:BuildPlan(crafts)
    local recipeID = ns:SelectedRecipeID()
    if not recipeID then return nil end

    -- The inbox only has to be re-read when it may have changed; typing in the
    -- quantity box should not re-walk the whole mailbox on every keystroke.
    if (GetTime() - (self.lastScan or 0)) > 0.25 then
        self:Scan()
    end

    crafts = math.max(1, math.floor(tonumber(crafts) or 1))

    local perCraft, source, maxCrafts, room, bags = PlanSource(recipeID)
    if not perCraft then return nil end

    local plan = PlanForSpace(perCraft, source, maxCrafts, crafts, room, bags)
    return plan
end

function Mail:SlotForecast(plan)
    if not plan then return nil end
    local room, bags = RoomFor(plan.rows, plan.outputItemID)
    return Forecast(plan, room, bags)
end

function Mail:FitCrafts(limit)
    local recipeID = ns:SelectedRecipeID()
    if not recipeID then return nil end
    if GetTime() - (self.lastScan or 0) > 0.25 then self:Scan() end

    local perCraft, source, maxCrafts, room, bags = PlanSource(recipeID)
    if not perCraft then return nil end
    limit = math.max(1, math.min(999, math.floor(tonumber(limit) or 999)))
    local free = bags.free
    local cap = math.min(limit, maxCrafts)
    local facts = {free = free, cap = cap, maxCrafts = maxCrafts, limit = limit,
        reagentCapacity = bags.reagentCapacity, reagentFree = bags.reagentFree,
        incomplete = bags.incomplete or bags.unaddressable, unaddressable = bags.unaddressable}
    if free < 1 or cap < 1 then return nil, facts end

    local out = perCraft.outputItemID and room[perCraft.outputItemID]
    if out then
        -- Optimistic upper bound: even emptying every carried reagent slot
        -- cannot make a larger batch fit. Pulled slots are at best reclaimed.
        local slots = free - 1
        for _, bag in ipairs(bags.special) do
            if out.accepts[bag.id] then slots = slots + bag.free end
        end
        for id, data in pairs(room) do
            if id ~= perCraft.outputItemID then
                slots = slots + data.slots
                for bag, count in pairs(data.specialSlots) do
                    if out.accepts[bag] then slots = slots + count end
                end
            end
        end
        local size = perCraft.outputStackSize
        local units = slots * size + (size > 1 and out.free or 0)
        cap = math.min(cap, math.floor(units / (perCraft.maxMade or perCraft.numMade)))
    end
    -- Different whole attachments can fit at different counts. Search from
    -- the top so a failed smaller candidate cannot hide a larger valid one.
    for crafts = cap, 1, -1 do
        local _, f = PlanForSpace(perCraft, source, maxCrafts, crafts, room, bags)
        if f then
            f.crafts, f.incomplete = crafts, facts.incomplete
            return f, facts
        end
    end
    return nil, facts
end

--- How many crafts the bags plus the mail could cover at most.
function Mail:MaxCraftsDefault()
    local planned = self:BuildPlan(1)
    return planned and planned.maxCrafts or 1
end

--------------------------------------------------------------------------------
-- Taking
--------------------------------------------------------------------------------

function Mail:IsBusy()
    return self.job ~= nil
end

function Mail:Stop(reason, quiet)
    if self.ticker then
        pcall(function() self.ticker:Cancel() end)
    end
    self.ticker = nil
    if self.job and self.job.pending then
        self.interruptedTransfer = self.job.pending
    end
    self.job = nil
    if reason and not quiet then
        ns:Print(reason)
    end
    ns:RequestRefresh()
    -- The mailbox window paints from the job state, so it has to be told the
    -- job ended; otherwise it sits on "Taking..." until it is reopened.
    if ns.MailUI and ns.MailUI.Refresh then
        ns.MailUI:Refresh()
    end
end

local function TransferConfirmed(transfer)
    -- An identical stack can shift into the same index as the previous one.
    local arrived = CarriedCount(transfer.itemID) - transfer.bags
    local removed = transfer.inbox - Mail:Count(transfer.itemID)
    return arrived >= transfer.count and removed >= transfer.count
end

function Mail:Start(crafts, preview)
    if not self:IsOpen() then
        ns:Print("Open your mailbox first.")
        return false
    end
    if self.job then
        ns:Print("Already taking materials.")
        return false
    end

    self:Scan()
    local interrupted = self.interruptedTransfer
    if interrupted and GetTime() < interrupted.at + TAKE_TIMEOUT and not TransferConfirmed(interrupted) then
        ns:Print("Waiting for the previous mail transfer to finish.")
        return false
    end
    self.interruptedTransfer = nil
    local plan = self:BuildPlan(crafts)
    if not plan then
        ns:Print("Pick a recipe first.")
        return false
    end

    -- The displayed pull is also the maximum authorized for each reagent.
    -- A later inbox update can remove the small stack the player previewed.
    if preview and (preview.recipeID ~= plan.recipeID or preview.crafts ~= plan.crafts) then
        self:Stop("The selected batch changed. Review the materials before taking.")
        return false
    end
    local allowance = {}
    for _, row in ipairs((preview or plan).rows) do
        allowance[row.itemID] = row.taken
    end
    self.job = {
        recipeID = plan.recipeID,
        crafts = plan.crafts,
        allowance = allowance,
        taken = 0,
        stacks = 0,
        started = GetTime(),
    }
    self:Tick(plan)
    if not self.job then return false end
    if not self.ticker and C_Timer and C_Timer.NewTicker then
        self.ticker = C_Timer.NewTicker(TICK, function() Mail:Tick() end)
    end
    ns:RequestRefresh()
    return true
end

function Mail:Tick(initialPlan)
    local job = self.job
    if not job then return end
    if not self:IsOpen() then
        self:Stop("Mailbox closed.")
        return
    end
    if ns:SelectedRecipeID() ~= job.recipeID then
        self:Stop("The selected recipe changed. Mail collection stopped.")
        return
    end

    local now = GetTime()
    local pending = job.pending
    if pending and now < pending.at + TAKE_GAP then return end

    local commandPending = false
    if C_Mail and C_Mail.IsCommandPending then
        local ok, value = pcall(C_Mail.IsCommandPending)
        commandPending = ok and value
    end
    if not initialPlan and not commandPending then self:Scan() end

    if pending then
        if commandPending or not TransferConfirmed(pending) then
            if now >= pending.at + TAKE_TIMEOUT then
                self:Stop("Mail transfer unconfirmed. Check the inbox and bags before taking again.")
            end
            return
        end
        job.allowance[pending.key] = job.allowance[pending.key] - pending.count
        job.taken = job.taken + pending.count
        job.stacks = job.stacks + 1
        job.pending = nil
    elseif commandPending then
        if now >= job.started + TAKE_TIMEOUT then
            self:Stop("The mailbox is busy. Check the inbox before taking again.")
        end
        return
    end

    local plan = initialPlan or self:BuildPlan(job.crafts)
    if not plan then
        self:Stop("Recipe details are unavailable. Mail collection stopped.")
        return
    end
    local nextRow, pick
    for _, row in ipairs(plan.rows) do
        if row.taken > (job.allowance[row.itemID] or 0) then
            self:Stop("The material pull changed. Review the new stack quantities.")
            return
        end
        if not pick and row.picks[1] then
            nextRow, pick = row, row.picks[1]
        end
    end
    if not pick then
        self:Finish(plan)
        return
    end

    local forecast = self:SlotForecast(plan)
    if not forecast or not forecast.allFits then
        self:Stop("This batch exceeds the available bag space. Choose Max that fits.")
        return
    end
    if job.stacks + forecast.takes > MAX_TAKES then
        self:Stop(("This batch exceeds the %d-stack collection limit."):format(MAX_TAKES))
        return
    end

    job.pending = {
        key = nextRow.itemID, itemID = pick.itemID, count = pick.count, at = now,
        bags = CarriedCount(pick.itemID), inbox = self:Count(pick.itemID),
    }
    local api = pick.namespaced and C_Mail or _G
    local take = api and api.TakeInboxItem
    if not take then
        -- A compatibility wrapper may number its slots differently. Check
        -- the target in the other API's own coordinates before using it.
        local other = pick.namespaced and _G or C_Mail
        local item = other and InboxAttachment(other, pick.index, pick.slot)
        if item and item.itemID == pick.itemID and item.count == pick.count then take = other.TakeInboxItem end
    end
    local ok, result = pcall(take, pick.index, pick.slot)
    if not ok or result == false then
        job.pending = nil
        self:Stop("The mailbox refused that item. Check the game's error message.")
    end
end

function Mail:Finish(plan)
    local job = self.job
    if not job then return end

    local short = {}
    for _, row in ipairs(plan.rows) do
        if row.need > 0 then short[#short + 1] = row.name or ns:ItemName(row.itemID) end
    end

    self:Stop(nil, true)
    if job.stacks > 0 then
        local taken = ("Took %d stacks (%d items) from the mail."):format(job.stacks, job.taken)
        if #short > 0 then
            ns:Print(taken)
            ns:Print("Not enough mail for: " .. table.concat(short, ", "))
        elseif not self:SlotForecast(plan).allFits then
            local fit = self:FitCrafts(plan.crafts)
            local count = fit and fit.crafts or 0
            if count > 0 and ns.MailUI and ns.MailUI.SetCrafts then ns.MailUI:SetCrafts(count) end
            ns:Print(("%s Your bags have room to craft %d of the %d planned."):format(taken, count, plan.crafts))
        else
            ns:Print(("%s Your bags have room for the planned %d crafts."):format(taken, plan.crafts))
        end
    elseif #short > 0 then
        ns:Print("No readable mail attachments match this plan.")
    else
        ns:Print("Your bags already hold the materials for that.")
    end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
for _, event in ipairs({ "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "MAIL_FAILED" }) do
    pcall(events.RegisterEvent, events, event)
end

events:SetScript("OnEvent", function(_, event)
    if event == "MAIL_SHOW" then
        Mail.sessionOpen = true
        Mail.awaitingInbox = true
        Mail:Scan()
        Mail:StartRetry()
        ns:RequestRefresh()
        if ns.MailUI then ns.MailUI:OnMailShow() end
        return
    end

    if event == "MAIL_INBOX_UPDATE" then
        Mail.awaitingInbox = nil
        Mail:Scan(true)
        if Mail:IsOpen() then Mail:StartRetry() end
        if ns.MailUI then ns.MailUI:Refresh() end
        ns:RequestRefresh()
        return
    end

    if event == "MAIL_CLOSED" then
        Mail.sessionOpen = false
        Mail.awaitingInbox = nil
        indexSales, taking = {}, {}
        Mail:StopRetry()
        Mail:Stop(nil, true)
        if ns.MailUI then ns.MailUI:OnMailClose() end
        return
    end

    if event == "MAIL_FAILED" then
        taking = {}
        if Mail.job then Mail.job.pending = nil end
        Mail.interruptedTransfer = nil
        Mail:Stop("The mailbox refused the operation.", false)
    end
end)


