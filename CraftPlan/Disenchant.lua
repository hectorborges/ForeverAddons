--[[----------------------------------------------------------------------------
CraftPlan - what a disenchant can produce.

CraftPlan already *watches* real disenchants (Salvage.lua) and averages what
came out.  That is the most accurate answer available on this client, but it
only exists after the player has disenchanted that item a few times.

This module adds the missing prior: the Classic/Forever disenchant table by
quality, armour/weapon and item level.  The table gives the possible materials
and the recorded chance of each quantity, so the profit estimate can start
before the first cast and then be replaced by the measured average once one
exists.

Chances are recorded measurements, not a server dump.  Rows whose sources
disagree are marked so the UI can say "estimate" instead of "exact".  The
normaliser treats a bracket whose raw chances do not total 100 as a rounded
measurement rather than pretending the missing percent is a real outcome.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Disenchant = {}
ns.Disenchant = Disenchant

local QUALITY_UNCOMMON = 2
local QUALITY_RARE = 3
local QUALITY_EPIC = 4

local CLASS_WEAPON = 2
local CLASS_ARMOR = 4

local cache = {}

local function B(minLevel, maxLevel, rows, note)
    return { min = minLevel, max = maxLevel, rows = rows, note = note }
end

-- { itemID, quantity, chancePercent }
local DATA = {
    [QUALITY_UNCOMMON] = {
        armor = {
            B(5, 15, {
                { 10940, 1, 40 }, { 10940, 2, 40 },
                { 10938, 1, 10 }, { 10938, 2, 10 },
            }),
            B(16, 20, {
                { 10940, 2, 37.5 }, { 10940, 3, 37.5 },
                { 10939, 1, 10 }, { 10939, 2, 10 },
                { 10978, 1, 5 },
            }),
            B(21, 25, {
                { 10940, 4, 25 }, { 10940, 5, 25 }, { 10940, 6, 25 },
                { 10998, 1, 7.5 }, { 10998, 2, 7.5 },
                { 10978, 1, 10 },
            }),
            B(26, 30, {
                { 11083, 1, 37.5 }, { 11083, 2, 37.5 },
                { 11082, 1, 10 }, { 11082, 2, 10 },
                { 11084, 1, 5 },
            }),
            B(31, 35, {
                { 11083, 2, 18.75 }, { 11083, 3, 18.75 },
                { 11083, 4, 18.75 }, { 11083, 5, 18.75 },
                { 11134, 1, 10 }, { 11134, 2, 10 },
                { 11138, 1, 5 },
            }),
            B(36, 40, {
                { 11137, 1, 37.5 }, { 11137, 2, 37.5 },
                { 11135, 1, 10 }, { 11135, 2, 10 },
                { 11139, 1, 5 },
            }),
            B(41, 45, {
                { 11137, 2, 18.75 }, { 11137, 3, 18.75 },
                { 11137, 4, 18.75 }, { 11137, 5, 18.75 },
                { 11174, 1, 10 }, { 11174, 2, 10 },
                { 11177, 1, 5 },
            }),
            B(46, 50, {
                { 11176, 1, 37.5 }, { 11176, 2, 37.5 },
                { 11175, 1, 10 }, { 11175, 2, 10 },
                { 11178, 1, 5 },
            }),
            B(51, 55, {
                { 11176, 2, 18.75 }, { 11176, 3, 18.75 },
                { 11176, 4, 18.75 }, { 11176, 5, 18.75 },
                { 16202, 1, 10 }, { 16202, 2, 10 },
                { 14343, 1, 5 },
            }, "Auctionator and Disenchant Buddy agree; the Dream Dust 2-5 range is the one both client-aware sources use."),
            B(56, 60, {
                { 16204, 1, 37.5 }, { 16204, 2, 37.5 },
                { 16203, 1, 10 }, { 16203, 2, 10 },
                { 14344, 1, 5 },
            }),
            B(61, 65, {
                { 16204, 2, 18.75 }, { 16204, 3, 18.75 },
                { 16204, 4, 18.75 }, { 16204, 5, 18.75 },
                { 16203, 2, 10 }, { 16203, 3, 10 },
                { 14344, 1, 5 },
            }),
        },
        weapon = {
            B(6, 15, {
                { 10940, 1, 10 }, { 10940, 2, 10 },
                { 10938, 1, 40 }, { 10938, 2, 40 },
            }),
            B(16, 20, {
                { 10940, 2, 10 }, { 10940, 3, 10 },
                { 10939, 1, 37.5 }, { 10939, 2, 37.5 },
                { 10978, 1, 5 },
            }),
            B(21, 25, {
                { 10940, 4, 5 }, { 10940, 5, 5 }, { 10940, 6, 5 },
                { 10939, 1, 37.5 }, { 10939, 2, 37.5 },
                { 10978, 1, 10 },
            }, "Sources disagree on the essence for this bracket; the table follows the two client-aware addons (Greater Magic Essence)."),
            B(26, 30, {
                { 11083, 1, 10 }, { 11083, 2, 10 },
                { 10939, 1, 37.5 }, { 10939, 2, 37.5 },
                { 11084, 1, 5 },
            }, "Sources disagree on the essence for this bracket; a 2020 Classic report still saw Greater Magic Essence here."),
            B(31, 35, {
                { 11083, 2, 5 }, { 11083, 3, 5 },
                { 11083, 4, 5 }, { 11083, 5, 5 },
                { 11134, 1, 37.5 }, { 11134, 2, 37.5 },
                { 11138, 1, 5 },
            }),
            B(36, 40, {
                { 11137, 1, 10 }, { 11137, 2, 10 },
                { 11135, 1, 37.5 }, { 11135, 2, 37.5 },
                { 11139, 1, 5 },
            }),
            B(41, 45, {
                { 11137, 2, 5 }, { 11137, 3, 5 },
                { 11137, 4, 5 }, { 11137, 5, 5 },
                { 11174, 1, 37.5 }, { 11174, 2, 37.5 },
                { 11177, 1, 5 },
            }),
            B(46, 50, {
                { 11176, 1, 10 }, { 11176, 2, 10 },
                { 11175, 1, 37.5 }, { 11175, 2, 37.5 },
                { 11178, 1, 5 },
            }),
            B(51, 55, {
                { 11176, 2, 5.5 }, { 11176, 3, 5.5 },
                { 11176, 4, 5.5 }, { 11176, 5, 5.5 },
                { 16202, 1, 37.5 }, { 16202, 2, 37.5 },
                { 14343, 1, 3 },
            }, "Shard chance is disputed: 3% (totals 100) is used, while Auctionator/Disenchant Buddy record 5% and 102% total."),
            B(56, 60, {
                { 16204, 1, 11 }, { 16204, 2, 11 },
                { 16203, 1, 37.5 }, { 16203, 2, 37.5 },
                { 14344, 1, 3 },
            }, "Shard chance is disputed: 3% is used to total 100; Auctionator records 5%."),
            B(61, 65, {
                { 16204, 2, 5.5 }, { 16204, 3, 5.5 },
                { 16204, 4, 5.5 }, { 16204, 5, 5.5 },
                { 16203, 2, 37.5 }, { 16203, 3, 37.5 },
                { 14344, 1, 3 },
            }, "Shard chance is disputed: 3% is used to total 100; Auctionator records 5%."),
        },
    },
    [QUALITY_RARE] = {
        B(1, 25, { { 10978, 1, 100 } }),
        B(26, 30, { { 11084, 1, 100 } }),
        B(31, 35, { { 11138, 1, 100 } }),
        B(36, 40, { { 11139, 1, 100 } }),
        B(41, 45, { { 11177, 1, 100 } }),
        B(46, 50, { { 11178, 1, 100 } }),
        B(51, 55, { { 14343, 1, 100 } }),
        B(56, 65, {
            { 14344, 1, 99.5 },
            { 20725, 1, 0.5 },
        }, "The 0.5% Nexus Crystal chance is the value both client-aware addons and the wiki use."),
    },
    [QUALITY_EPIC] = {
        B(1, 45, {
            { 11177, 2, 33.33 }, { 11177, 3, 33.33 }, { 11177, 4, 33.33 },
        }),
        B(46, 50, {
            { 11178, 2, 33.33 }, { 11178, 3, 33.33 }, { 11178, 4, 33.33 },
        }),
        B(51, 55, {
            { 14343, 2, 33.33 }, { 14343, 3, 33.33 }, { 14343, 4, 33.33 },
        }),
        B(56, 60, { { 20725, 1, 100 } }),
        B(61, 88, {
            { 20725, 1, 50 }, { 20725, 2, 50 },
        }, "The 1-2 Nexus Crystal split is measured; some 76-80 weapons may differ."),
    },
}

-- Items whose disenchant result is not the generic quality/level table.  Green
-- Lens is the important one for this client: it is a level-49 green armour
-- item, but it always breaks into one Large Radiant Shard, while the generic
-- 46-50 armour bracket is dust/essence with only a 5% shard chance.
local ITEM_OVERRIDES = {
    [10504] = {
        min = 49,
        max = 49,
        rows = { { 11178, 1, 100 } },
        note = "Green Lens always disenchants into one Large Radiant Shard.",
    },
}

-- Every item that can legitimately appear as disenchant loot in the tables
-- above.  Used to reject unrelated self-loot (armour, gems, leather) that can
-- land in the same chat/bag window as a disenchant.
local MATERIALS = {}
local function AddMaterialRows(list)
    for _, bracket in ipairs(list) do
        for _, row in ipairs(bracket.rows) do
            MATERIALS[tonumber(row[1])] = true
        end
    end
end
AddMaterialRows(DATA[QUALITY_UNCOMMON].armor)
AddMaterialRows(DATA[QUALITY_UNCOMMON].weapon)
AddMaterialRows(DATA[QUALITY_RARE])
AddMaterialRows(DATA[QUALITY_EPIC])
for _, override in pairs(ITEM_OVERRIDES) do
    for _, row in ipairs(override.rows) do
        MATERIALS[tonumber(row[1])] = true
    end
end
Disenchant.Materials = MATERIALS

function Disenchant:Override(itemID)
    return ITEM_OVERRIDES[tonumber(itemID)]
end

function Disenchant:AllowedMaterials(itemID)
    local override = self:Override(itemID)
    if not override then return nil end
    local allowed = {}
    for _, row in ipairs(override.rows) do
        allowed[tonumber(row[1])] = true
    end
    return allowed
end

function Disenchant:IsMaterial(itemID)
    itemID = tonumber(itemID)
    if not itemID then return false end
    if MATERIALS[itemID] then return true end
    local info = self:ItemInfo(itemID)
    return info ~= nil and info.classID == 7 and info.subclassID == 9
end

local function GetItemInfoTable(itemID)
    if C_Item and type(C_Item.GetItemInfo) == "function" then
        local ok, info = pcall(function()
            return { C_Item.GetItemInfo(itemID) }
        end)
        if ok and info and info[1] then return info end
    end
    if type(GetItemInfo) == "function" then
        local ok, info = pcall(function()
            return { GetItemInfo(itemID) }
        end)
        if ok and info and info[1] then return info end
    end
    return nil
end

function Disenchant:ItemInfo(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    if cache[itemID] then return cache[itemID] end

    local info = GetItemInfoTable(itemID)
    local name, quality, itemLevel, classID, subclassID
    if info then
        name, quality, itemLevel, classID, subclassID =
            info[1], info[3], info[4], info[12], info[13]
    end

    if C_Item and type(C_Item.GetItemInfoInstant) == "function" then
        local ok, _, itemType, itemSubType, equipLoc, icon, instantClassID, instantSubclassID =
            pcall(C_Item.GetItemInfoInstant, itemID)
        if ok then
            if classID ~= CLASS_WEAPON and classID ~= CLASS_ARMOR then
                classID = instantClassID or classID
            end
            subclassID = subclassID or instantSubclassID
        end
    end

    if (not quality or quality == 0) and C_Item
        and type(C_Item.GetItemQualityByID) == "function" then
        local ok, value = pcall(C_Item.GetItemQualityByID, itemID)
        if ok then quality = value end
    end

    if (not name or not itemLevel or itemLevel <= 0) and C_Item
        and type(C_Item.RequestLoadItemDataByID) == "function" then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    if not name or not itemLevel or itemLevel <= 0 then
        return nil -- not loaded yet; do not cache the miss
    end

    local record = {
        itemID = itemID,
        name = name,
        quality = tonumber(quality) or quality,
        itemLevel = tonumber(itemLevel) or itemLevel,
        classID = tonumber(classID) or classID,
        subclassID = tonumber(subclassID) or subclassID,
    }
    cache[itemID] = record
    return record
end

function Disenchant:Invalidate()
    cache = {}
end

--- The bracket for one item, or nil.
function Disenchant:Find(quality, classID, itemLevel)
    quality, itemLevel = tonumber(quality), tonumber(itemLevel)
    if not quality or not itemLevel then return nil end
    if classID ~= CLASS_WEAPON and classID ~= CLASS_ARMOR then return nil end

    local list
    if quality == QUALITY_UNCOMMON then
        if classID == CLASS_WEAPON then
            list = DATA[QUALITY_UNCOMMON].weapon
        elseif classID == CLASS_ARMOR then
            list = DATA[QUALITY_UNCOMMON].armor
        else
            return nil
        end
    elseif quality == QUALITY_RARE then
        list = DATA[QUALITY_RARE]
    elseif quality == QUALITY_EPIC then
        list = DATA[QUALITY_EPIC]
    else
        return nil
    end

    for _, bracket in ipairs(list) do
        if itemLevel >= bracket.min and itemLevel <= bracket.max then
            return bracket
        end
    end
    return nil
end

local function AggregateTable(bracket)
    if not bracket then return nil, nil, 0 end

    local total = 0
    for _, row in ipairs(bracket.rows) do
        total = total + (tonumber(row[3]) or 0)
    end
    if total <= 0 then return nil, nil, 0 end

    local perItem, byItem = {}, {}
    for _, row in ipairs(bracket.rows) do
        local itemID = tonumber(row[1])
        local qty = tonumber(row[2]) or 0
        local chance = tonumber(row[3]) or 0
        if itemID and qty > 0 and chance > 0 then
            local weight = chance / total
            perItem[itemID] = (perItem[itemID] or 0) + qty * weight
            local entry = byItem[itemID]
            if not entry then
                entry = {
                    itemID = itemID,
                    chance = 0,
                    qtyMin = qty,
                    qtyMax = qty,
                    perItem = 0,
                    splits = {},
                }
                byItem[itemID] = entry
            end
            entry.chance = entry.chance + (chance / total) * 100
            entry.qtyMin = math.min(entry.qtyMin, qty)
            entry.qtyMax = math.max(entry.qtyMax, qty)
            entry.perItem = entry.perItem + qty * weight
            entry.splits[#entry.splits + 1] = {
                qty = qty,
                chance = (chance / total) * 100,
            }
        end
    end

    local rows = {}
    for _, entry in pairs(byItem) do
        table.sort(entry.splits, function(a, b) return a.qty < b.qty end)
        rows[#rows + 1] = entry
    end
    table.sort(rows, function(a, b)
        if a.perItem == b.perItem then return a.itemID < b.itemID end
        return a.perItem > b.perItem
    end)

    return perItem, rows, total
end

--- What one disenchant of this item is expected to produce.
-- @return estimate table, or nil plus a reason.
function Disenchant:Estimate(itemID)
    local override = self:Override(itemID)
    local info = self:ItemInfo(itemID)
    if not info and not override then return nil, "item data not loaded" end

    local bracket = override or self:Find(info.quality, info.classID, info.itemLevel)
    local tablePer, tableRows, rawTotal = AggregateTable(bracket)

    local measured, samples, provisional
    if not override and ns.Salvage and ns.Salvage.AverageYield then
        measured, samples, provisional = ns.Salvage:AverageYield(itemID)
    end
    if measured and next(measured) == nil then measured = nil end

    local perItem, rows, source
    if override then
        if not tablePer then return nil, "bad item override" end
        perItem = tablePer
        rows = tableRows
        source = "item"
    elseif measured then
        perItem = {}
        for id, amount in pairs(measured) do
            if type(id) == "number" and type(amount) == "number" and amount > 0 then
                perItem[id] = amount
            end
        end
        source = provisional and "legacy" or "measured"
        rows = {}
        local seen = {}
        -- Prefer the table's chance/range when it exists, but the quantity is
        -- the measured average; this shows what actually dropped beside the
        -- published odds rather than replacing one with the other.
        if tableRows then
            for _, tableRow in ipairs(tableRows) do
                seen[tableRow.itemID] = true
                rows[#rows + 1] = {
                    itemID = tableRow.itemID,
                    perItem = perItem[tableRow.itemID] or 0,
                    measured = perItem[tableRow.itemID],
                    chance = tableRow.chance,
                    qtyMin = tableRow.qtyMin,
                    qtyMax = tableRow.qtyMax,
                    splits = tableRow.splits,
                }
            end
        end
        for id, amount in pairs(perItem) do
            if not seen[id] then
                rows[#rows + 1] = {
                    itemID = id,
                    perItem = amount,
                    measured = amount,
                }
            end
        end
        table.sort(rows, function(a, b)
            if a.perItem == b.perItem then return a.itemID < b.itemID end
            return a.perItem > b.perItem
        end)
    elseif tablePer then
        perItem = tablePer
        source = "table"
        rows = tableRows
    else
        return nil, "no disenchant table for this item level/quality"
    end

    return {
        info = info,
        bracket = bracket,
        source = source,
        samples = samples or 0,
        provisional = provisional and true or false,
        perItem = perItem,
        rows = rows,
        rawTotal = rawTotal or 0,
    }
end
