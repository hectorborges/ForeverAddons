--[[--------------------------------------------------------------------------
Salvage Deals - what a disenchant returns.

The table below is the Classic/Forever disenchant matrix by quality, armour vs
weapon and item level.  It is the same table CraftPlan and Forever Disenchant
Guide settled on after comparing Auctionator's measured rows, Disenchant
Buddy's Classic rows and the published Warcraft Wiki tables; the notes record
where those sources disagree.

Known variable drops use their table while observations accumulate. Custom
items with no table can use observations immediately. Each estimate records
its source so the list and the purchase check use the same yields.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Disenchant = {}
ns.Disenchant = Disenchant

local QUALITY_UNCOMMON = 2
local QUALITY_RARE = 3
local QUALITY_EPIC = 4

local CLASS_WEAPON = 2
local CLASS_ARMOR = 4

local STATUS = {
    CORROBORATED = "corroborated",
    MEASURED = "measured",
    CONFLICT = "conflict",
    UNKNOWN = "unknown",
}

Disenchant.STATUS = STATUS

-- The Arcane Salvager's buff tops up dust and essence only.  Shards and
-- crystals are explicitly unaffected, and so are blue and purple items, so this
-- is the whole list of materials it can add to.
local SALVAGER_MATERIALS = {
    [10940] = true, [11083] = true, [11137] = true, [11176] = true, [16204] = true,   -- dust
    [10938] = true, [10939] = true, [10998] = true, [11082] = true, [11134] = true,
    [11135] = true, [11174] = true, [11175] = true, [16202] = true, [16203] = true,   -- essence
}
Disenchant.SalvagerMaterials = SALVAGER_MATERIALS

function Disenchant.IsSalvagerMaterial(itemID)
    return SALVAGER_MATERIALS[tonumber(itemID) or 0] == true
end

--- Apply the Arcane Salvager buff to a green item's table estimate.
--
-- The buff gives the material that dropped a second roll at `salvagerBonus`
-- (0.5 by default, a community estimate): dust gets its extra dust, essence its
-- extra essence, shards nothing.  The addition is therefore the material *type*
-- chance times the bonus - not a flat bonus per row, which would overcount a
-- type that the table splits into several quantities.
--
-- Measured disenchants are left alone: they are what actually happened, buff
-- included or not.
-- @return boosted, bonus
local function ApplySalvager(rows, quality)
    if quality ~= QUALITY_UNCOMMON then return false, nil end

    local settings = ns:Settings()
    if settings.salvager == false then return false, nil end
    local bonus = math.min(1, tonumber(settings.salvagerBonus) or 0.5)
    if bonus <= 0 then return false, nil end

    local boosted = false
    for _, row in ipairs(rows) do
        if SALVAGER_MATERIALS[row.itemID] then
            row.perCast = row.perCast + ((row.chance or 0) / 100) * bonus
            row.salvager = true
            boosted = true
        end
    end

    if boosted then
        table.sort(rows, function(a, b)
            if a.perCast == b.perCast then return a.itemID < b.itemID end
            return a.perCast > b.perCast
        end)
    end
    return boosted, bonus
end

local function B(minLevel, maxLevel, rows, note, status)
    return { min = minLevel, max = maxLevel, rows = rows, note = note,
             status = status or STATUS.CORROBORATED }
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
            }, "Dream Dust 2-5 matches both client-aware addons."),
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
            }, "Sources disagree on the essence here; the table follows the two client-aware addons (Greater Magic Essence).",
                STATUS.CONFLICT),
            B(26, 30, {
                { 11083, 1, 10 }, { 11083, 2, 10 },
                { 10939, 1, 37.5 }, { 10939, 2, 37.5 },
                { 11084, 1, 5 },
            }, "Sources disagree on the essence here; a 2020 Classic report still saw Greater Magic Essence.",
                STATUS.CONFLICT),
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
            }, "Shard chance is disputed: 3% totals 100, Auctionator records 5% and 102%.",
                STATUS.CONFLICT),
            B(56, 60, {
                { 16204, 1, 11 }, { 16204, 2, 11 },
                { 16203, 1, 37.5 }, { 16203, 2, 37.5 },
                { 14344, 1, 3 },
            }, "Shard chance is disputed: 3% is used to total 100; Auctionator records 5%.",
                STATUS.CONFLICT),
            B(61, 65, {
                { 16204, 2, 5.5 }, { 16204, 3, 5.5 },
                { 16204, 4, 5.5 }, { 16204, 5, 5.5 },
                { 16203, 2, 37.5 }, { 16203, 3, 37.5 },
                { 14344, 1, 3 },
            }, "Shard chance is disputed: 3% is used to total 100; Auctionator records 5%.",
                STATUS.CONFLICT),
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
    },
}

-- Epic gear at 61+ is the one bracket this server does not share with the
-- published Classic tables.  In game it always returns a single Nexus Crystal;
-- Auctionator's classic data (and the wiki) split it 50/50 between one and two,
-- and stop at item level 80 anyway.  The single-crystal row is the default and
-- the published split stays available as an option for anyone who sees two.
local EPIC_CRYSTAL_SINGLE = B(61, 88, {
    { 20725, 1, 100 },
}, "Forever estimate: one Nexus Crystal. /sd epics classic for the published split.",
    STATUS.CORROBORATED)

local EPIC_CRYSTAL_CLASSIC = B(61, 88, {
    { 20725, 1, 50 }, { 20725, 2, 50 },
}, "Published Classic table: 1-2 Nexus Crystals (Auctionator stops at iLvl 80). /sd epics classic to use it.",
    STATUS.CONFLICT)

DATA[QUALITY_EPIC][#DATA[QUALITY_EPIC] + 1] = EPIC_CRYSTAL_SINGLE

-- Rare gear at 56-65 is the same story: one Large Brilliant Shard, always.  The
-- published table gives 0.5% of that roll to a Nexus Crystal instead, which this
-- server does not do (and which is what made blues look like they could roll two
-- different shard outcomes).
local RARE_SHARD_SINGLE = B(56, 65, {
    { 14344, 1, 100 },
}, "Always one Large Brilliant Shard on Forever. /sd rares classic for the published Nexus chance.",
    STATUS.CORROBORATED)

local RARE_SHARD_CLASSIC = B(56, 65, {
    { 14344, 1, 99.5 },
    { 20725, 1, 0.5 },
}, "Published Classic table: a 0.5% Nexus Crystal roll replaces the shard. /sd rares classic keeps this on.",
    STATUS.CONFLICT)

DATA[QUALITY_RARE][#DATA[QUALITY_RARE] + 1] = RARE_SHARD_SINGLE

--- The rare shard bracket the player asked for.
function Disenchant:RareShardBracket()
    local settings = ns.Settings and ns:Settings()
    if settings and settings.rareClassic then return RARE_SHARD_CLASSIC end
    return RARE_SHARD_SINGLE
end

--- The epic crystal bracket the player asked for.
function Disenchant:EpicCrystalBracket()
    local settings = ns.Settings and ns:Settings()
    if settings and settings.epicClassic then return EPIC_CRYSTAL_CLASSIC end
    return EPIC_CRYSTAL_SINGLE
end

-- Items whose real result is not the generic bracket.  Green Lens is the one
-- that matters here: a level 49 rare armour item whose only outcome is a
-- Large Radiant Shard, which is also what the 46-50 rare bracket says - the
-- override exists so a wrong item quality in any data source cannot silently
-- change the answer.
local ITEM_OVERRIDES = {
    [10504] = {
        rows = { { 11178, 1, 100 } },
        note = "Green Lens always disenchants into one Large Radiant Shard.",
        status = STATUS.CORROBORATED,
    },
}

--- Every item that can legitimately roll out of a disenchant.
local MATERIALS = {}
local function AddMaterials(list)
    for _, bracket in ipairs(list) do
        for _, row in ipairs(bracket.rows) do
            MATERIALS[tonumber(row[1])] = true
        end
    end
end
AddMaterials(DATA[QUALITY_UNCOMMON].armor)
AddMaterials(DATA[QUALITY_UNCOMMON].weapon)
AddMaterials(DATA[QUALITY_RARE])
AddMaterials(DATA[QUALITY_EPIC])
for _, override in pairs(ITEM_OVERRIDES) do
    for _, row in ipairs(override.rows) do MATERIALS[tonumber(row[1])] = true end
end

Disenchant.Materials = MATERIALS

function Disenchant:Override(itemID)
    return ITEM_OVERRIDES[tonumber(itemID)]
end

function Disenchant:Find(quality, classID, itemLevel)
    quality, itemLevel = tonumber(quality), tonumber(itemLevel)
    if not quality or not itemLevel then return nil end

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
            if bracket == EPIC_CRYSTAL_SINGLE and self:EpicCrystalBracket() == EPIC_CRYSTAL_CLASSIC then
                return EPIC_CRYSTAL_CLASSIC
            end
            if bracket == RARE_SHARD_SINGLE and self:RareShardBracket() == RARE_SHARD_CLASSIC then
                return RARE_SHARD_CLASSIC
            end
            return bracket
        end
    end
    return nil
end

local function Aggregate(bracket)
    local total = 0
    for _, row in ipairs(bracket.rows) do total = total + (tonumber(row[3]) or 0) end
    if total <= 0 then return nil end

    local byItem, order = {}, {}
    for _, row in ipairs(bracket.rows) do
        local itemID, qty, chance = tonumber(row[1]), tonumber(row[2]) or 0, tonumber(row[3]) or 0
        if itemID and qty > 0 and chance > 0 then
            local weight = chance / total
            local entry = byItem[itemID]
            if not entry then
                entry = { itemID = itemID, perCast = 0, chance = 0,
                          qtyMin = qty, qtyMax = qty, splits = {} }
                byItem[itemID] = entry
                order[#order + 1] = entry
            end
            entry.perCast = entry.perCast + qty * weight
            entry.chance = entry.chance + weight * 100
            entry.qtyMin = math.min(entry.qtyMin, qty)
            entry.qtyMax = math.max(entry.qtyMax, qty)
            entry.splits[#entry.splits + 1] = { qty = qty, chance = weight * 100 }
        end
    end
    for _, entry in ipairs(order) do
        table.sort(entry.splits, function(a, b) return a.qty < b.qty end)
    end
    table.sort(order, function(a, b)
        if a.perCast == b.perCast then return a.itemID < b.itemID end
        return a.perCast > b.perCast
    end)
    return order
end

-- A practical noise guard, not a confidence bound. A 5% outcome has only
-- five expected hits even after 100 casts. Never pool green casts across
-- Salvager settings or guess which setting old untagged casts used.
local MIN_VARIABLE_CASTS = 100
local function SalvagerMode()
    return ns:Settings().salvager ~= false and "salvager" or "plain"
end

--- Expected materials for one disenchant of `itemID`, or nil plus a reason.
function Disenchant:Estimate(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil, "no item" end

    local item = ns:Item(itemID)
    if not ns.IsDisenchantable(item) then
        return nil, "this item cannot be disenchanted"
    end
    local override = self:Override(itemID)

    local quality = item and item.quality or nil
    local classID = item and item.classID or nil
    local itemLevel = item and item.itemLevel or nil

    local bracket = override or self:Find(quality, classID, itemLevel)

    -- A bracket with one outcome at 100% is deterministic: the item always
    -- returns exactly that quantity.  A measured average that disagrees with it
    -- is a counting error (batched loot, a missed cast), never a discovery, so
    -- the table wins there.
    local deterministic
    if bracket and #bracket.rows == 1 then
        local row = bracket.rows[1]
        if (tonumber(row[3]) or 0) >= 99.5 then
            deterministic = tonumber(row[2])
        end
    end

    local measuredRejected, sampleNote = false, nil
    local measured = ns:Measured()[itemID]
    if measured and bracket and not deterministic then
        local total = measured.casts or 0
        if quality == QUALITY_UNCOMMON then
            measured = measured.byMode and measured.byMode[SalvagerMode()]
        end
        local matching = measured and measured.casts or 0
        if matching < MIN_VARIABLE_CASTS then
            sampleNote = ("%d saved casts. %d/%d match current settings."):format(
                total, matching, MIN_VARIABLE_CASTS)
            measured = nil
        end
    end
    if measured and (measured.casts or 0) > 0 and measured.mats then
        local rows, totalMats = {}, 0
        for matID, amount in pairs(measured.mats) do
            local perCast = amount / measured.casts
            if perCast > 0 then
                rows[#rows + 1] = { itemID = matID, perCast = perCast,
                                    qtyMin = 0, qtyMax = 0, splits = {}, measured = true }
                totalMats = totalMats + perCast
            end
        end
        if deterministic and (#rows ~= 1 or rows[1].itemID ~= bracket.rows[1][1]
            or measured.mats[rows[1].itemID] ~= deterministic * measured.casts) then
            -- 75 shards over 49 casts on an item that always gives one cannot be
            -- a real distribution; drop the measurement and use the table.
            measured = nil
            measuredRejected = true
            rows = {}
        end

        if #rows > 0 then
            table.sort(rows, function(a, b)
                if a.perCast == b.perCast then return a.itemID < b.itemID end
                return a.perCast > b.perCast
            end)
            return {
                itemID = itemID,
                quality = quality,
                classID = classID,
                itemLevel = itemLevel,
                rows = rows,
                source = "measured",
                status = STATUS.MEASURED,
                samples = measured.casts,
                note = quality == QUALITY_UNCOMMON and bracket
                    and ("Recorded with Salvager setting %s."):format(
                        SalvagerMode() == "salvager" and "on" or "off")
                    or ("measured from %d disenchant%s of this item"):format(
                        measured.casts, measured.casts == 1 and "" or "s"),
                perCastTotal = totalMats,
            }
        end
    end

    if not bracket then
        return nil, ("no disenchant table for %s item level %s"):format(
            ns.QualityName(quality):lower(), tostring(itemLevel or "?"))
    end

    local rows = Aggregate(bracket)
    if not rows then return nil, "empty disenchant bracket" end

    local salvager, bonus = ApplySalvager(rows, quality)

    local total = 0
    for _, row in ipairs(rows) do total = total + row.perCast end

    return {
        itemID = itemID,
        quality = quality,
        classID = classID,
        itemLevel = itemLevel,
        rows = rows,
        salvager = salvager,
        salvagerBonus = salvager and bonus or nil,
        source = "table",
        status = bracket.status or STATUS.CORROBORATED,
        samples = 0,
        sampleNote = sampleNote,
        note = measuredRejected
            and ("measured results contradicted this item's fixed outcome and were ignored")
            or bracket.note,
        range = (bracket.min and bracket.max) and ("%d-%d"):format(bracket.min, bracket.max) or "item",
        perCastTotal = total,
    }
end

--- Value of one disenchant, given a price lookup.
-- @param priceOf function(itemID) -> unit copper price or nil
-- @return table { gross, net, complete, missing = {itemID...}, rows }
function Disenchant:Value(estimate, priceOf, cut)
    if not estimate then return nil end
    cut = cut or ns.DEFAULT_CUT

    local gross, complete = 0, true
    local missing = {}
    local rows = {}

    for _, row in ipairs(estimate.rows) do
        local unit = priceOf and priceOf(row.itemID) or nil
        local value = unit and (unit * row.perCast) or 0
        rows[#rows + 1] = {
            itemID = row.itemID,
            perCast = row.perCast,
            chance = row.chance,
            qtyMin = row.qtyMin,
            qtyMax = row.qtyMax,
            splits = row.splits,
            unit = unit,
            value = value,
            measured = row.measured,
        }
        if not unit then
            complete = false
            missing[#missing + 1] = row.itemID
        else
            gross = gross + value
        end
    end

    return {
        gross = gross,
        net = gross * (1 - cut),
        complete = complete,
        missing = missing,
        rows = rows,
        source = estimate.source,
        status = estimate.status,
        samples = estimate.samples,
        note = estimate.note,
    }
end

--------------------------------------------------------------------------------
-- Learning from real casts
--
-- A disenchant is a cast on a bag item, so the source item is identified by
-- diffing the bags around the cast: exactly one disenchantable stack loses one
-- item.  The result is read from the client's own loot line, never guessed.
--------------------------------------------------------------------------------

local Learn = {}
ns.Learn = Learn

local pendingCast = nil   -- { at, counts = { [itemID] = count } }
local LOOT_WINDOW = 12

function Learn:Enabled()
    local settings = ns:Settings()
    return settings.learn ~= false
end

--- Snapshot every disenchantable item the player is carrying.
local function CountDisenchantables()
    local counts = {}
    if not (C_Container and C_Container.GetContainerNumSlots) then return counts end
    for bag = 0, 5 do
        local slots = ns.Safe(C_Container.GetContainerNumSlots, bag) or 0
        for slot = 1, slots do
            local info = ns.Safe(C_Container.GetContainerItemInfo, bag, slot)
            if info and info.itemID and (info.stackCount or 0) > 0 then
                local item = ns:Item(info.itemID)
                if item and ns.ClassIsDisenchantable(item.classID, item.quality) then
                    counts[info.itemID] = (counts[info.itemID] or 0) + info.stackCount
                end
            end
        end
    end
    return counts
end

local function SpellName(spellID)
    if C_Spell and type(C_Spell.GetSpellName) == "function" then
        local name = ns.Safe(C_Spell.GetSpellName, spellID)
        if ns.IsText(name) then return name end
    end
    if type(_G.GetSpellInfo) == "function" then
        local name = ns.Safe(_G.GetSpellInfo, spellID)
        if ns.IsText(name) then return name end
    end
    return nil
end

function Learn:OnCastStart(spellID)
    if not self:Enabled() then return end
    local name = SpellName(spellID)
    if name ~= "Disenchant" then return end
    pendingCast = { at = GetTime(), counts = CountDisenchantables(), mode = SalvagerMode() }
end

--- Parse "You receive loot: … [Large Radiant Shard]|h|r x2."
-- Works from the item link boundaries rather than assuming one exact layout.
local function ParseLoot(text)
    local results = {}
    if not ns.IsText(text) then return results end

    local position = 1
    while true do
        local start, stop, itemID = text:find("item:(%d+)", position)
        if not start then break end

        local bracketStart = text:find("[", stop, true)
        local bracketEnd = bracketStart and text:find("]", bracketStart, true)
        if not bracketStart or not bracketEnd then
            position = stop + 1
        else
            local name = text:sub(bracketStart + 1, bracketEnd - 1)
            -- Quantity follows the name, e.g. "]|h|r x2" or "…] x3".
            local tail = text:sub(bracketEnd + 1, bracketEnd + 14)
            local amount = tonumber(tail:match("x%s*(%d+)")) or 1
            results[#results + 1] = { itemID = tonumber(itemID), name = name, qty = amount }
            position = bracketEnd + 1
        end
    end

    local clean = {}
    for _, entry in ipairs(results) do
        if entry.itemID and Disenchant.Materials[entry.itemID] then
            clean[#clean + 1] = entry
        end
    end
    return clean
end

local function AddCast(entry, results)
    entry.casts = (entry.casts or 0) + 1
    entry.mats = entry.mats or {}
    for _, result in ipairs(results) do
        entry.mats[result.itemID] = (entry.mats[result.itemID] or 0) + (result.qty or 1)
    end
end

function Learn:OnLoot(text)
    if not self:Enabled() then return end
    if not pendingCast then return end
    if (GetTime() - pendingCast.at) > LOOT_WINDOW then
        pendingCast = nil
        return
    end
    if not ns.IsText(text) then return end

    local results = ParseLoot(text)
    if #results == 0 then return end

    -- Which item lost one unit since the cast started?
    local after = CountDisenchantables()
    local source, sourceCount = nil, 0
    for itemID, before in pairs(pendingCast.counts) do
        local now = after[itemID] or 0
        if now == before - 1 then
            source = itemID
            sourceCount = sourceCount + 1
        end
    end
    if sourceCount ~= 1 or not source then
        -- Ambiguous (or the item was not in the bags): keep the window open for
        -- the rest of the cast, but do not write an attribution we cannot prove.
        return
    end

    local measured = ns:Measured()
    local entry = measured[source]
    if not entry then
        entry = { casts = 0, mats = {} }
        measured[source] = entry
    end
    AddCast(entry, results)
    local item = ns:Item(source)
    if item and item.quality == QUALITY_UNCOMMON then
        local mode = pendingCast.mode
        entry.byMode = entry.byMode or {}
        entry.byMode[mode] = entry.byMode[mode] or {}
        AddCast(entry.byMode[mode], results)
    end

    pendingCast = nil
    ns:DB().meta.learned = (ns:DB().meta.learned or 0) + 1

    if ns.Model then ns.Model:Dirty() end
    ns.Events:Fire(ns.EVENT.PRICES_UPDATED, source)
end

local learnFrame = CreateFrame("Frame")
pcall(learnFrame.RegisterEvent, learnFrame, "UNIT_SPELLCAST_START")
pcall(learnFrame.RegisterEvent, learnFrame, "UNIT_SPELLCAST_CHANNEL_START")
pcall(learnFrame.RegisterEvent, learnFrame, "CHAT_MSG_LOOT")

learnFrame:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_LOOT" then
        local text = ...
        ns.Learn:OnLoot(text)
        return
    end
    -- UNIT_SPELLCAST_START: unit, castGUID, spellID
    -- UNIT_SPELLCAST_CHANNEL_START: unit, castGUID, spellID
    local unit, _, spellID = ...
    if unit and unit ~= "player" then return end
    spellID = tonumber(spellID)
    if not spellID then return end
    ns.Learn:OnCastStart(spellID)
end)

--- Forget the measured results for one item only.
function Learn:Forget(itemID)
    itemID = tonumber(itemID)
    if not itemID then return false end
    local measured = ns:Measured()
    if not measured[itemID] then return false end
    local casts = tonumber(measured[itemID].casts) or 0
    measured[itemID] = nil
    ns:DB().meta.learned = math.max(0, (ns:DB().meta.learned or 0) - casts)
    if ns.Model then ns.Model:Dirty() end
    return true
end

function Learn:Reset()
    ns:DB().measured = {}
    ns:DB().meta.learned = 0
    if ns.Model then ns.Model:Dirty() end
    ns:Print("measured disenchant results cleared.")
end

-- Exposed for the offline tests (and for /sd debug if it is ever needed).
Learn.ParseLoot = ParseLoot
