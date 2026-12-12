--[[----------------------------------------------------------------------------
CraftPlan - the bill.

Turns "craft recipe X, N times" into a flat list of reagents with totals, how
many the player already holds, and the shortfall.  All of the data comes from
C_TradeSkillUI.GetRecipeSchematic, which is the same structure the profession
window renders:

    schematic.name
    schematic.outputItemID
    schematic.reagentSlotSchematics[i] = {
        required          -- false for optional reagent slots
        quantityRequired  -- units of this slot for ONE craft
        reagents[j]       -- interchangeable reagents; { itemID = id } or { currencyID = id }
    }
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Bill = {}
ns.Bill = Bill

Bill.cache = {}

function Bill:Clear()
    self.cache = {}
end

Bill.Invalidate = Bill.Clear

--- Reads and normalises one schematic, or nil while the client has not loaded it.
function Bill:Fetch(recipeID)
    recipeID = tonumber(recipeID)
    if not recipeID then return nil end

    local cached = self.cache[recipeID]
    if cached then return cached end

    local state = ns.CharState and ns:CharState()
    local saved = state and state.schematic
    if type(saved) ~= "table" or saved.recipeID ~= recipeID or type(saved.slots) ~= "table" then saved = nil end
    -- A schematic saved by another client build may carry the old reagents.
    -- Drop it rather than bill the patch's new recipe with yesterday's materials.
    local build = ns.ClientBuild and ns:ClientBuild()
    if saved and build and saved.build ~= build then saved = nil end
    if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then
        return saved
    end

    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(schematic) ~= "table" or not schematic.name
        or (schematic.recipeID and schematic.recipeID ~= recipeID) then
        return saved
    end

    local record = {
        recipeID = recipeID,
        name = schematic.name,
        outputItemID = schematic.outputItemID,
        numMade = math.max(1, tonumber(schematic.quantityMin) or 1),
        maxMade = tonumber(schematic.quantityMax) or tonumber(schematic.quantityMin),
        slots = {},
    }
    if not record.outputItemID and C_TradeSkillUI.GetRecipeItemLink then
        local linked, link = pcall(C_TradeSkillUI.GetRecipeItemLink, recipeID)
        if linked and type(link) == "string" then record.outputItemID = tonumber(link:match("item:(%d+)")) end
    end
    if not record.outputItemID and saved then record.outputItemID = saved.outputItemID end

    local complete = type(schematic.reagentSlotSchematics) == "table"
    for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
        -- `required` is false for optional slots; nil is treated as required on
        -- schematics that predate the flag.
        if slot.required ~= false then
            local quantity = tonumber(slot.quantityRequired) or 1
            if quantity > 0 then
                local itemIDs, seen, currencyID = {}, {}, nil
                for _, reagent in ipairs(slot.reagents or {}) do
                    if reagent.itemID and not seen[reagent.itemID] then
                        seen[reagent.itemID] = true
                        itemIDs[#itemIDs + 1] = reagent.itemID
                    elseif reagent.currencyID and not currencyID then
                        currencyID = reagent.currencyID
                    end
                end
                if itemIDs[1] or currencyID then
                    record.slots[#record.slots + 1] = {
                        itemIDs = itemIDs,
                        currencyID = currencyID,
                        quantity = quantity,
                    }
                else
                    complete = false
                end
            end
        end
    end

    -- Items produced per craft (some recipes yield two or more).
    if type(C_TradeSkillUI.GetRecipeNumItemsProduced) == "function" then
        local ok, value, maximum = pcall(C_TradeSkillUI.GetRecipeNumItemsProduced, recipeID)
        if ok and type(value) == "number" and value > 0 then
            record.numMade = value
            record.maxMade = math.max(record.maxMade or 0, tonumber(maximum) or 0)
        end
    end

    record.maxMade = math.max(record.numMade, record.maxMade or 0)
    if not complete or #record.slots == 0 then
        record.reagentsPending = not complete or #(schematic.reagentSlotSchematics or {}) == 0
        return saved or record
    end
    if record.outputItemID then self.cache[recipeID] = record end
    -- Only the current character's selected recipe is needed away from the
    -- profession window. Counts and mail attachments are read again by Build.
    if state and ns:SelectedRecipeID() == recipeID then
        record.build = ns.ClientBuild and ns:ClientBuild()
        state.schematic = record
    end
    return record
end

--- Builds the multiplied bill for `crafts` crafts of `recipeID`.
-- `countOwned` counts everything the player already owns for the "owned
-- materials are free" option: bags, the bank when it is enabled, the mailbox
-- (even if the panel's "Check mail" box is off) and the player's own active
-- auctions.  A sold or expired auction is not stock any more, so it is not
-- counted.
-- @return nil when the recipe is unknown / not loaded, else a bill table.
function Bill:Build(recipeID, crafts, countOwned)
    local record = self:Fetch(recipeID)
    if not record then return nil end

    crafts = math.max(1, math.floor(tonumber(crafts) or 1))
    local includeBank = ns:IncludeBank()
    -- The "Check mail" box in the panel: off means the bags are the only source
    -- of truth, and the mailbox is not even asked for a count.
    local checkMail = countOwned or (ns.CheckMail == nil) or ns:CheckMail()

    local entries, bySlot, byCurrency = {}, {}, {}
    for _, slot in ipairs(record.slots) do
        local key = slot.itemIDs[1]
        if key then
            -- Two identical sets draw from the same stock even when the
            -- client lists their alternatives in a different order.
            local identity = key
            if #slot.itemIDs > 1 then
                local sorted = {}
                for i, id in ipairs(slot.itemIDs) do sorted[i] = id end
                table.sort(sorted)
                identity = table.concat(sorted, ",")
            end
            local entry = bySlot[identity]
            if not entry then
                entry = { itemID = key, itemIDs = slot.itemIDs, quantity = 0, have = 0 }
                bySlot[identity] = entry
                entries[#entries + 1] = entry
            end
            entry.quantity = entry.quantity + slot.quantity * crafts
        elseif slot.currencyID then
            local entry = byCurrency[slot.currencyID]
            if not entry then
                entry = { currencyID = slot.currencyID, quantity = 0, have = 0 }
                byCurrency[slot.currencyID] = entry
                entries[#entries + 1] = entry
            end
            entry.quantity = entry.quantity + slot.quantity * crafts
        end
    end

    local missingCount = 0
    for _, entry in ipairs(entries) do
        if entry.itemID then
            entry.name = ns:ItemName(entry.itemID)
            -- A slot may accept any of several interchangeable items, so every
            -- alternative counts towards what the player already holds.
            local have, seen = 0, {}
            for _, itemID in ipairs(entry.itemIDs) do
                if not seen[itemID] then
                    seen[itemID] = true
                    have = have + ns:CountItem(itemID, includeBank)
                end
            end
            entry.have = have
        elseif entry.currencyID then
            if C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo then
                local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, entry.currencyID)
                if ok and info then
                    entry.have = info.quantity or 0
                    entry.name = info.name
                end
            end
            entry.name = entry.name or "currency"
        end
        entry.have = entry.have or 0

        -- A slot may accept several interchangeable items, so purchases and
        -- mail are summed over all of them.
        local alternatives = entry.itemIDs or { entry.itemID }
        local counted = {}
        local mailCount, incoming = 0, 0

        --[[
        Mail plus everything still on its way.

        These are additive, not alternatives: the post count is what the last
        read saw, and an order placed since then is not in it.  Taking the larger
        of the two - which is what this used to do - meant a stale post figure
        could sit on top of a fresh purchase and hide it completely.

        An order stops counting only when a read actually *shows* the item (the
        mailbox hands it over in Mail:Reconcile) or when the bags gain it.  It
        deliberately does not depend on when the last read happened: a read taken
        after a purchase but before it was delivered would otherwise hide goods
        that exist, which is what made the count snap back a second after a buy.
        ]]--
        if checkMail then
            for _, itemID in ipairs(alternatives) do
                if itemID and not counted[itemID] then
                    counted[itemID] = true
                    if ns.Mail and ns.Mail.Available then
                        mailCount = mailCount + ns.Mail:Available(itemID)
                    end
                end
            end

            counted = {}
            for _, itemID in ipairs(alternatives) do
                if itemID and not counted[itemID] then
                    counted[itemID] = true
                    if ns.Incoming then
                        incoming = incoming + ns.Incoming:Outstanding(itemID)
                    end
                end
            end
        end

        entry.mail = mailCount
        entry.incoming = incoming
        entry.inMail = entry.mail + entry.incoming

        entry.effective = entry.have + entry.inMail
        entry.missing = math.max(0, entry.quantity - entry.effective)

        -- The "owned materials are free" option also counts the player's own
        -- auctions: the stock is theirs, even though it is not in the bags yet.
        if countOwned then
            local listed = 0
            if ns.Proceeds and ns.Proceeds.ListedQuantity then
                for _, itemID in ipairs(alternatives) do
                    listed = listed + (ns.Proceeds:ListedQuantity(itemID) or 0)
                end
            end
            entry.listed = listed
            entry.owned = entry.effective + listed
            -- For this bill the auction stock covers the requirement too, so the
            -- shortfall (and therefore the cash) reflects it.
            entry.effective = entry.owned
            entry.missing = math.max(0, entry.quantity - entry.effective)
        end

        if entry.missing > 0 then
            missingCount = missingCount + 1
        end
    end

    local output = record.outputItemID
    if not output then
        local known = ns.KnownPlan and ns:KnownPlan()
        if known and known.recipeID == recipeID then output = known.outputItemID end
    end
    local result = {
        recipeID = record.recipeID,
        name = record.name,
        crafts = crafts,
        numMade = record.numMade,
        maxMade = record.maxMade,
        outputItemID = output,
        outputName = output and ns:ItemName(output) or nil,
        outputCount = record.numMade * crafts,
        entries = entries,
        missingCount = missingCount,
        reagentsPending = record.reagentsPending,
    }

    -- Keep the plan's output item around for the windows that need it after a
    -- reload, when the schematic may not be reachable yet.
    if ns.RememberPlan then
        ns:RememberPlan(result)
    end

    return result
end
