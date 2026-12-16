--[[--------------------------------------------------------------------------
Salvage Deals - the recipe catalogue.

Two layers, in order of authority:

  1. the bundled catalogue (Data.lua), generated from the server's public
     crafting feed.  It is the only source that knows every profession without
     the player having to own it, and it includes this server's custom recipes.
  2. whatever the client says.  Opening a profession window re-reads every
     recipe's real schematic and overwrites the bundled row, so a hotfix or a
     recipe the feed never saw wins immediately.

Nothing here guesses: a recipe with no output item is dropped, and a reagent
slot that accepts several items keeps all of them so the cheaper one is priced.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Catalog = {}
ns.Catalog = Catalog

local VERIFY_CHUNK = 25          -- recipes read per timer tick
local VERIFY_SESSION_TTL = 900   -- re-verify a profession at most every 15 min

local records = {}               -- [recipeID] = runtime record
local ordered = {}               -- array of runtime records, stable order
local reagentUse = {}            -- itemID -> how many candidates need it
local reagentList = {}           -- sorted array of itemIDs
local usedItems = {}             -- itemID -> true when a row reads it at all
local built = false

-- The feed files every Season of Discovery recipe under this category, and the
-- client ships those items even though a Forever realm never releases them.
local SOD_CATEGORY = "SEASON OF DISCOVERY"

local verifyQueue = {}
local verifyProfession = nil
local verifiedAt = {}            -- profession name -> GetTime() of last scan

--------------------------------------------------------------------------------
-- Record helpers
--------------------------------------------------------------------------------

local function ProfessionName(index)
    local name = ns.Data.professions[index]
    return name or "Other"
end

local function CategoryName(index)
    return ns.Data.categories[index] or "Misc"
end

--- A record from the bundled table.
local function FromData(recipeID, entry)
    local outputItemID, made, profIndex, catIndex, flat = entry[1], entry[2], entry[3], entry[4], entry[5]
    if not outputItemID or outputItemID == 0 then return nil end

    local reagents = {}
    if type(flat) == "table" then
        for index = 1, #flat - 1, 2 do
            local itemID, count = tonumber(flat[index]), tonumber(flat[index + 1])
            if itemID and count and count > 0 then
                reagents[#reagents + 1] = { ids = { itemID }, count = count }
            end
        end
    end
    if #reagents == 0 then return nil end

    local category = CategoryName(catIndex)
    return {
        recipeID = recipeID,
        itemID = outputItemID,
        made = made or 1,
        profession = ProfessionName(profIndex),
        category = category,
        reagents = reagents,
        source = "data",
        learned = nil,
        -- 0 means the recipe is not in this client build (a Season of Discovery
        -- recipe the server never took, or one a patch removed).
        available = entry[6] ~= 0,
        -- Even a recipe the client ships is not a deal when the realm does not
        -- run the season it belongs to.
        sodOnly = category == SOD_CATEGORY,
    }
end

--- A record the client confirmed (SavedVariables shape).
local function FromClient(recipeID, entry)
    local outputItemID = tonumber(entry.item)
    if not outputItemID or outputItemID == 0 then return nil end

    local reagents, bySlot = {}, {}
    for _, row in ipairs(entry.r or {}) do
        local ids, count = row[1], tonumber(row[2])
        local list, seen = {}, {}
        for _, id in ipairs(type(ids) == "table" and ids or { ids }) do
            local value = tonumber(id)
            if value and value > 0 and not seen[value] then
                list[#list + 1] = value
                seen[value] = true
            end
        end
        if #list == 0 or not count or count <= 0 then return nil end
        -- Price repeated slots together so they cannot reuse a cheap listing.
        table.sort(list)
        local key = table.concat(list, ",")
        local slot = bySlot[key]
        if not slot then
            slot = { ids = list, count = 0 }
            bySlot[key] = slot
            reagents[#reagents + 1] = slot
        end
        slot.count = slot.count + count
    end
    if #reagents == 0 then return nil end

    local category = ns.IsText(entry.cat) and entry.cat or "Misc"
    return {
        recipeID = recipeID,
        itemID = outputItemID,
        made = tonumber(entry.made) or 1,
        profession = ns.IsText(entry.prof) and entry.prof or "Other",
        category = category,
        reagents = reagents,
        source = "client",
        learned = entry.learned,
        verifiedAt = entry.at,
        -- The client just showed us the recipe, so it is in this build, whatever
        -- the bundled catalogue thought.
        available = true,
        -- The client schema has no category, but a read replaces a bundled row
        -- and the a reader keeps the bundled category, so this survives.
        sodOnly = category == SOD_CATEGORY,
    }
end

local function SerializeForDB(record)
    local reagents = {}
    for _, slot in ipairs(record.reagents) do
        if #slot.ids == 1 then
            reagents[#reagents + 1] = { slot.ids[1], slot.count }
        else
            reagents[#reagents + 1] = { slot.ids, slot.count }
        end
    end
    return {
        item = record.itemID,
        made = record.made,
        prof = record.profession,
        cat = record.category,
        r = reagents,
        learned = record.learned,
        at = time(),
        -- The client build and data stamp that answered: a read from before a
        -- patch must not outlive the patch when a recipe's reagents changed.
        build = ns:RecipeStamp(),
    }
end

--------------------------------------------------------------------------------
-- Building the merged catalogue
--------------------------------------------------------------------------------

function Catalog:Build()
    records, ordered, reagentUse, usedItems = {}, {}, {}, {}
    built = true

    local client = ns:ClientRecipes()
    local build = ns:RecipeStamp()
    local settings = ns:Settings()

    -- A client read answers for one build (and one data snapshot).  After a
    -- patch the recipes it stored may carry the old reagents (the December 8
    -- 2026 hotfix changed 191 of them), so everything from another stamp - or
    -- from before stamps were recorded at all - is dropped and re-read the next
    -- time a profession window is opened.
    if build then
        local stale = 0
        for recipeID, entry in pairs(client) do
            if type(entry) ~= "table" or entry.build ~= build then
                client[recipeID] = nil
                stale = stale + 1
            end
        end
        if stale > 0 then
            ns:Print(("dropped %d recipe%s read before the current client/data version - reopen a profession window to re-read them.")
                :format(stale, stale == 1 and "" or "s"))
        end
    end

    -- Bundled recipes first, with client-verified rows winning.
    for recipeID, entry in pairs(ns.Data.recipes) do
        local record
        local verified = client[recipeID]
        if verified then
            record = FromClient(recipeID, verified)
        end
        record = record or FromData(recipeID, entry)
        if record then
            records[recipeID] = record
            ordered[#ordered + 1] = record
        end
    end

    -- Recipes the client knows that the bundled data does not.
    for recipeID, entry in pairs(client) do
        if not records[recipeID] then
            local record = FromClient(recipeID, entry)
            if record then
                records[recipeID] = record
                ordered[#ordered + 1] = record
            end
        end
    end

    table.sort(ordered, function(a, b)
        if a.profession == b.profession then
            return (ns:ItemName(a.itemID)) < (ns:ItemName(b.itemID))
        end
        return a.profession < b.profession
    end)

    -- How many disenchantable recipes need each reagent: the pricing order.
    -- Unreleased recipes are left out while the "released only" filter is on, so
    -- a scan never spends searches on their materials.
    local priceUnavailable = settings.inGameOnly == false
    local sodRealm = ns:IsSoDRealm()
    for _, record in ipairs(ordered) do
        -- Every item a row reads: the output, and every item a reagent slot
        -- accepts.  The client announces any item it caches, group gear and
        -- quest rewards included, and only these can change a row.
        usedItems[record.itemID] = true
        for _, slot in ipairs(record.reagents) do
            for _, id in ipairs(slot.ids) do usedItems[id] = true end
        end

        local item = ns:Item(record.itemID)
        local counts = priceUnavailable
            or (record.available ~= false
                and (not record.sodOnly or sodRealm)
                and (not item or item.clientKnown ~= false))
        -- Vendor flips need their reagents priced as much as salvage does.
        if counts and item and (ns.IsDisenchantable(item) or (item.vendorSell or 0) > 0) then
            for _, slot in ipairs(record.reagents) do
                for _, id in ipairs(slot.ids) do
                    reagentUse[id] = (reagentUse[id] or 0) + 1
                end
            end
        end
    end

    reagentList = {}
    for id in pairs(reagentUse) do reagentList[#reagentList + 1] = id end
    table.sort(reagentList, function(a, b)
        local ua, ub = reagentUse[a] or 0, reagentUse[b] or 0
        if ua == ub then return a < b end
        return ua > ub
    end)

    ns.Events:Fire(ns.EVENT.CATALOG, ordered)
end

function Catalog:Load()
    if not built then self:Build() end
end

function Catalog:Records()
    if not built then self:Build() end
    return ordered
end

function Catalog:Record(recipeID)
    if not built then self:Build() end
    return records[tonumber(recipeID)]
end

function Catalog:ReagentIDs()
    if not built then self:Build() end
    return reagentList
end

--- Is this item part of anything the ranking reads?  Item info arrives for
--- every item the client caches, and a pass over the catalogue is not worth
--- starting for an item no row mentions.
function Catalog:UsesItem(itemID)
    if not built then self:Build() end
    return usedItems[tonumber(itemID) or 0] == true
end

--- Every item the price book wants: reagents first (they decide the cost),
--- then the disenchant materials that no recipe consumes.
function Catalog:PricePlan(onlyMissing, materialsOnly)
    if not built then self:Build() end

    local seen, plan = {}, {}
    for _, id in ipairs(reagentList) do
        if not seen[id] then
            seen[id] = true
            plan[#plan + 1] = id
        end
    end
    for materialID in pairs(ns.Disenchant.Materials) do
        if not seen[materialID] then
            seen[materialID] = true
            plan[#plan + 1] = materialID
        end
    end

    -- The crafted items themselves: a "buy it outright" row cannot price itself,
    -- and a crafted item can also be another recipe's reagent.
    -- records is keyed by recipe ID, so ipairs must use the dense list.
    local settings = ns:Settings()
    if not materialsOnly and (settings.view == "discover" or settings.showBuys ~= false) then
        for _, record in ipairs(ordered) do
            local itemID = record.itemID
            if itemID and not seen[itemID] then
                local item = ns:Item(itemID)
                local eligible = settings.view == "vendor" and item and item.vendorSell > 0
                    or (settings.view ~= "vendor" and ns.IsDisenchantable(item))
                if eligible and item.clientKnown ~= false then
                    seen[itemID] = true
                    plan[#plan + 1] = itemID
                end
            end
        end
    end

    if not onlyMissing then return plan end

    local filtered = {}
    for _, id in ipairs(plan) do
        local age = ns.Prices:Age(id)
        if not age or age > 6 * 3600 then filtered[#filtered + 1] = id end
    end
    return filtered
end

function Catalog:ProfessionCounts()
    local counts = {}
    for _, record in ipairs(self:Records()) do
        counts[record.profession] = (counts[record.profession] or 0) + 1
    end
    return counts
end

--------------------------------------------------------------------------------
-- Client verification
--------------------------------------------------------------------------------

local function CurrentProfession()
    local T = C_TradeSkillUI
    if not T then return nil end
    local info = ns.Safe(T.GetChildProfessionInfo) or ns.Safe(T.GetBaseProfessionInfo)
    if type(info) ~= "table" then return nil end
    local name = info.professionName or info.parentProfessionName or info.name
    if ns.IsText(name) then return name end
    return nil
end

local function ReadSchematic(recipeID)
    local T = C_TradeSkillUI
    if not (T and T.GetRecipeSchematic) then return nil end

    local schematic = ns.Safe(T.GetRecipeSchematic, recipeID, false)
    if type(schematic) ~= "table" then return nil end
    if schematic.recipeID and schematic.recipeID ~= recipeID then return nil end

    local itemID = tonumber(schematic.outputItemID)
    if not itemID or itemID == 0 then return nil end

    local reagents = {}
    for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
        if slot.required ~= false then
            local count = tonumber(slot.quantityRequired) or 1
            if count > 0 then
                local ids = {}
                for _, reagent in ipairs(slot.reagents or {}) do
                    if reagent.itemID then ids[#ids + 1] = reagent.itemID end
                end
                if #ids > 0 then
                    reagents[#reagents + 1] = { ids = ids, count = count }
                else
                    -- An unresolved required slot would silently lower the cost.
                    return nil
                end
            end
        end
    end
    if #reagents == 0 then return nil end

    local made = math.max(1, tonumber(schematic.quantityMin) or 1)
    if T.GetRecipeNumItemsProduced then
        local produced = ns.Safe(T.GetRecipeNumItemsProduced, recipeID)
        if type(produced) == "number" and produced > 0 then made = produced end
    end

    local info = ns.Safe(T.GetRecipeInfo, recipeID)
    local learned = type(info) == "table" and info.learned or nil

    return itemID, made, reagents, learned
end

local function FlushVerify()
    if #verifyQueue == 0 then
        if verifyProfession then
            verifiedAt[verifyProfession] = GetTime()
            local profession = verifyProfession
            verifyProfession = nil

            -- Rebuild the merged table now that the client's answers are in.
            Catalog:Build()
            local count = 0
            for _, record in ipairs(ordered) do
                if record.profession == profession and record.source == "client" then
                    count = count + 1
                end
            end
            if count > 0 then
                ns:Print(("verified %d %s recipes against the client."):format(count, profession))
            end
        end
        if ns.Model then ns.Model:Dirty() end
        return
    end

    local database = ns:ClientRecipes()
    local profession = verifyProfession or "Other"
    local processed = 0

    while #verifyQueue > 0 and processed < VERIFY_CHUNK do
        local recipeID = table.remove(verifyQueue, 1)
        processed = processed + 1

        local itemID, made, reagents, learned = ReadSchematic(recipeID)
        if itemID then
            local previous = records[recipeID]
            local category = (previous and previous.category) or "Misc"
            local record = {
                recipeID = recipeID,
                itemID = itemID,
                made = made,
                profession = (profession ~= "Other" and profession) or (previous and previous.profession) or "Other",
                category = category,
                reagents = reagents,
                source = "client",
                learned = learned,
                -- A recipe the client shows is in this build; whether it is
                -- released still depends on the realm's season.
                available = true,
                sodOnly = category == SOD_CATEGORY,
            }
            database[recipeID] = SerializeForDB(record)
            records[recipeID] = record
        end
    end

    C_Timer.After(0.05, FlushVerify)
end

--- Read every recipe in the open profession window. Chunked so it cannot stutter.
function Catalog:VerifyOpenProfession(force)
    local T = C_TradeSkillUI
    if not (T and T.GetAllRecipeIDs) then return false end

    local profession = CurrentProfession()
    if not profession then return false end
    if not force and verifiedAt[profession] and (GetTime() - verifiedAt[profession]) < VERIFY_SESSION_TTL then
        return false
    end

    local ids = ns.Safe(T.GetAllRecipeIDs)
    if type(ids) ~= "table" or #ids == 0 then return false end

    verifyProfession = profession
    verifyQueue = {}
    for _, id in ipairs(ids) do
        if tonumber(id) then verifyQueue[#verifyQueue + 1] = tonumber(id) end
    end
    C_Timer.After(0, FlushVerify)
    return true, #verifyQueue
end

function Catalog:OnProfessionWindow()
    local ok, count = self:VerifyOpenProfession(false)
    if ok then
        if ns.Model then ns.Model:Dirty() end
        return
    end
    -- The window is sometimes shown before its recipe list exists; retry once.
    local profession = CurrentProfession()
    if not profession or verifiedAt[profession] then return end
    if self.pendingProfession == profession then return end
    self.pendingProfession = profession
    C_Timer.After(1.2, function()
        self.pendingProfession = nil
        if CurrentProfession() == profession then
            Catalog:VerifyOpenProfession(false)
        end
    end)
end

function Catalog:ResetClient()
    ns:DB().client = {}
    verifiedAt = {}
    self:Build()
    if ns.Model then ns.Model:Dirty() end
    ns:Print("client-verified recipes forgotten; bundled data is active again.")
end
