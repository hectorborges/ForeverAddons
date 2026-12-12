--[[--------------------------------------------------------------------------
Salvage Deals - the valuation model.

One row per craftable item that can be disenchanted.  The row answers three
questions with the prices currently in the book:

  cost      what the reagents cost at the auction house, cheapest listing first
  value     what the average disenchant is worth, minus the auction house cut
  profit    value - cost, plus the margin that number represents

Reagent slots that accept several items are priced at the cheaper of them, and
a market that cannot cover the recipe is labelled instead of quietly priced as
if the cheap listings repeated for ever.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Model = {}
ns.Model = Model

local FRESH = 2 * 3600       -- a price younger than this is "fresh"
local STALE = 24 * 3600      -- older than this is "old"

Model.rows = {}
Model.visibleRows = {}
Model.stats = {}

local function lower(text)
    if not ns.IsText(text) then return "" end
    return text:lower()
end

--------------------------------------------------------------------------------
-- Cost of one reagent slot
--------------------------------------------------------------------------------

--- Cheapest way to obtain `count` units of a slot that accepts several items.
-- @return cost, chosenItemID, meta { complete, missing, thin }
local function SlotCost(slot, depth)
    local bestCost, bestID, bestMeta
    for _, itemID in ipairs(slot.ids) do
        local cost, filled, average, thin = depth(itemID, slot.count)
        if cost then
            local missing = math.max(0, slot.count - (filled or 0))
            local meta = { complete = missing == 0, missing = missing, thin = thin or false,
                           average = average }
            -- A cheap extrapolation cannot beat a quote we can actually fill.
            if not bestCost or (meta.complete and not bestMeta.complete)
                or (meta.complete == bestMeta.complete and cost < bestCost) then
                bestCost, bestID, bestMeta = cost, itemID, meta
            end
        end
    end
    return bestCost, bestID, bestMeta
end

--------------------------------------------------------------------------------
-- One row
--------------------------------------------------------------------------------

--- One recipe, scored both ways.  `view` decides which profit becomes the
--- row's headline number so filters and sorting never mix the two.
local function RowFor(record, depth, priceOf, cut, view)
    local item = ns:Item(record.itemID)
    if not item then return nil end

    local row = {
        kind = "craft",
        key = "craft:" .. tostring(record.recipeID),
        recipe = record,
        item = item,
        itemID = record.itemID,
        name = item.name,
        quality = item.quality,
        classID = item.classID,
        itemLevel = item.itemLevel,
        made = math.max(1, tonumber(record.made) or 1),
        profession = record.profession,
        category = record.category,
        flags = {},
        reagentLines = {},
        -- Is this craft real in this client build?  The bundled catalogue knows
        -- which recipes the build has; the client's item database is the second
        -- opinion, in case the catalogue is older than the running client.
        available = record.available ~= false,
        clientKnown = item.clientKnown,
        -- A Season of Discovery recipe can be in the client and still not be
        -- released: the realm decides.
        sodOnly = record.sodOnly == true,
    }
    row.inGame = row.available
        and item.clientKnown ~= false
        and (not row.sodOnly or ns:IsSoDRealm())

    local deEligible = ns.IsDisenchantable(item)
    local vendorValue = (item.vendorSell or 0) * row.made
    if not deEligible and vendorValue <= 0 then
        return nil
    end
    row.deEligible = deEligible
    row.vendorEligible = vendorValue > 0

    -- Cost ---------------------------------------------------------------
    local cost, missingUnits, unpricedSlots, thin = 0, 0, 0, false
    local oldest, pricedSlots, slotCount = 0, 0, 0
    for _, slot in ipairs(record.reagents) do
        slotCount = slotCount + 1
        local slotCost, chosenID, meta = SlotCost(slot, depth)
        if slotCost then
            pricedSlots = pricedSlots + 1
            cost = cost + slotCost
            missingUnits = missingUnits + (meta and meta.missing or 0)
            thin = thin or (meta and meta.thin) or false
            local age = ns.Prices:Age(chosenID) or 0
            if age > oldest then oldest = age end
            local book = ns.Prices:Get(chosenID)
            if slot.count > 1 and book and book.summary then row.flags.summary = true end
            row.reagentLines[#row.reagentLines + 1] = {
                itemID = chosenID,
                count = slot.count,
                cost = slotCost,
                unit = slotCost / math.max(1, slot.count),
                missing = meta and meta.missing or 0,
            }
        else
            unpricedSlots = unpricedSlots + 1
            row.reagentLines[#row.reagentLines + 1] = {
                itemIDs = slot.ids,
                itemID = slot.ids[1],
                count = slot.count,
                cost = nil,
            }
        end
    end

    row.cost = cost
    row.costComplete = unpricedSlots == 0 and missingUnits == 0
    row.costMissingSlots = unpricedSlots
    row.costMissingUnits = missingUnits
    row.priceAge = oldest
    row.thin = thin
    row.pricedSlots = pricedSlots
    row.slotCount = slotCount
    if unpricedSlots > 0 then row.flags.unpriced = true end
    if thin or missingUnits > 0 then row.flags.thin = true end
    if oldest > STALE then row.flags.old = true end

    -- Disenchant value ---------------------------------------------------
    local estimate, reason
    if deEligible then
        estimate, reason = ns.Disenchant:Estimate(record.itemID)
    end
    if estimate then
        local value = ns.Disenchant:Value(estimate, priceOf, cut)
        row.de = value
        row.deEstimate = estimate
        -- The breakdown and buy row are per item. A craft earns all outputs.
        row.dePerItem = value.net
        row.deNet = value.net * row.made
        row.deGross = value.gross * row.made
        if view ~= "vendor" then
            row.deAge = 0
            for _, line in ipairs(value.rows) do
                row.deAge = math.max(row.deAge, ns.Prices:Age(line.itemID) or 0)
            end
            row.priceAge = math.max(row.priceAge, row.deAge)
            if row.priceAge > STALE then row.flags.old = true end
        end
        -- The value is the expected return with the Arcane Salvager's buff
        -- applied, when it is on; the tooltip says so.
        row.salvager = estimate.salvager or false
        row.salvagerBonus = estimate.salvagerBonus
        if not value.complete then
            row.flags.dePartial = true
            -- An unpriced disenchant material must not make the profit look
            -- better than it is: count it as zero and say so.
        end
    else
        row.deMissing = reason
        row.flags.noDE = true
    end

    -- Selling the item itself, when the price book happens to know it (a scan of
    -- the output, or a search the player ran, fills that in).
    local sellUnit = priceOf(record.itemID)
    if sellUnit then
        row.sellUnit = sellUnit
        row.sellNet = sellUnit * row.made * (1 - cut)
        if not row.flags.unpriced then
            row.sellProfit = row.sellNet - cost
        end
    end

    -- Vendor floor: selling the crafted item to a vendor pays this much and is
    -- always available.  No cut and no deposit, so it is exact.
    row.vendorValue = vendorValue
    row.vendorProfit = (vendorValue > 0 and not row.flags.unpriced) and (vendorValue - cost) or nil

    -- Both profits, then the one for this view ---------------------------
    if row.deNet and not row.flags.unpriced then
        row.profitDe = row.deNet - cost
        row.marginDe = (cost > 0) and (row.profitDe / cost) or nil
    end
    row.profitVendor = row.vendorProfit
    row.marginVendor = (row.profitVendor and cost > 0) and (row.profitVendor / cost) or nil

    if view == "vendor" then
        row.profit, row.margin, row.value = row.profitVendor, row.marginVendor, row.vendorValue
    else
        row.profit, row.margin, row.value = row.profitDe, row.marginDe, row.deNet
    end
    row.roi = row.margin

    -- Break-even: the most the materials may cost (or the item may be bought
    -- for) before the row stops earning.  That is the value, net of the cut.
    row.breakEven = row.value and math.floor(row.value + 1e-7)
    row.buyLimit = view == "vendor" and item.vendorSell or row.dePerItem

    -- A craft row cannot answer "how many can I buy", but its own item can:
    -- how much of it is on the auction house at or below break-even, which is
    -- how much of it is safe to buy instead of making.
    --
    -- Stop price: the same ceiling held to the margin floor the player set, so
    -- buying at it still earns that floor and buying over it does not.
    -- margin = value / cost - 1, so cost = value / (1 + floor).
    row.marginFloor = tonumber(ns:Settings().minMargin) or 0
    if row.buyLimit and row.buyLimit > 0 then
        -- The stop price for buying one item: its own value, held to the floor.
        row.stopPrice = row.buyLimit / (1 + math.max(0, row.marginFloor))
        row.affordUnits, row.affordCost = ns.Prices:Affordable(record.itemID, row.stopPrice)
    end
    if row.buyLimit and row.buyLimit > 0 then
        row.buyLimit = math.floor(row.buyLimit + 1e-7)
    end

    -- Both at once: gold earned times the return on the gold it ties up.  The
    -- score is only meaningful relative to the other rows; the window scales it.
    if row.profit and row.margin then
        row.best = row.profit * math.abs(row.margin)
    end

    -- Confidence dot ------------------------------------------------------
    if row.flags.unpriced then
        row.confidence = 1
    elseif row.flags.thin or row.flags.summary then
        row.confidence = 2
    elseif row.flags.old or (row.priceAge or 0) > STALE then
        row.confidence = 2
    elseif view ~= "vendor" and (row.flags.dePartial or row.flags.noDE) then
        row.confidence = 2
    else
        row.confidence = 3
    end
    if view ~= "vendor" and row.deEstimate and row.deEstimate.status == "conflict" and row.confidence > 2 then
        row.confidence = 2
    end
    if (row.priceAge or 0) > FRESH and row.confidence > 2 then
        row.confidence = 2
    end

    return row
end

--- The other way to get the same item: buy it and break it down.
--
-- Same disenchant estimate, same values, but the cost is what the auction
-- house asks for one of them - so the two rows answer "make it or buy it?" side
-- by side.  Returns nil when the item has no price, because then there is
-- nothing to compare.
local function BuyRow(craft, depth, priceOf, cut, view)
    local itemID = craft.itemID
    local item = craft.item
    if not item then return nil end

    local cost, filled, _, thin = depth(itemID, 1)
    if not cost or (filled or 0) < 1 or cost <= 0 then return nil end

    local row = {
        kind = "buy",
        key = "buy:" .. tostring(itemID),
        recipe = craft.recipe,
        item = item,
        itemID = itemID,
        name = craft.name,
        quality = craft.quality,
        classID = craft.classID,
        itemLevel = craft.itemLevel,
        made = 1,
        profession = craft.profession,
        category = craft.category,
        flags = {},
        -- One line: the thing itself, at what it costs to buy.
        reagentLines = {
            { itemID = itemID, count = 1, cost = cost, unit = cost, missing = 0 },
        },
        available = craft.available,
        clientKnown = craft.clientKnown,
        sodOnly = craft.sodOnly,
        inGame = craft.inGame,
        deEligible = craft.deEligible,
        vendorEligible = craft.vendorEligible,
        de = craft.de,
        deEstimate = craft.deEstimate,
        deNet = craft.dePerItem,
        deGross = craft.de and craft.de.gross,
        dePerItem = craft.dePerItem,
        deMissing = craft.deMissing,
        salvager = craft.salvager,
        salvagerBonus = craft.salvagerBonus,
        cost = cost,
        costComplete = not thin,
        costMissingSlots = 0,
        costMissingUnits = 0,
        pricedSlots = 1,
        slotCount = 1,
        priceAge = math.max(ns.Prices:Age(itemID) or 0, craft.deAge or 0),
        thin = thin and true or false,
        vendorValue = item.vendorSell or 0,
    }
    if craft.flags.noDE then row.flags.noDE = true end
    if craft.flags.dePartial then row.flags.dePartial = true end
    if row.thin then row.flags.thin = true end
    if (row.priceAge or 0) > STALE then row.flags.old = true end

    if row.deNet then
        row.profitDe = row.deNet - cost
        row.marginDe = (cost > 0) and (row.profitDe / cost) or nil
    end
    if row.vendorValue > 0 then
        row.profitVendor = row.vendorValue - cost
        row.vendorProfit = row.profitVendor
        row.marginVendor = (cost > 0) and (row.profitVendor / cost) or nil
    end
    if view == "vendor" then
        row.profit, row.margin, row.value = row.profitVendor, row.marginVendor, row.vendorValue
    else
        row.profit, row.margin, row.value = row.profitDe, row.marginDe, row.deNet
    end
    row.roi = row.margin

    -- The most the item may cost before the flip stops earning, and the stop
    -- price that still leaves the margin floor the player asked for.
    row.breakEven = row.value and math.floor(row.value + 1e-7)
    row.buyLimit = row.breakEven
    row.marginFloor = tonumber(ns:Settings().minMargin) or 0
    if row.breakEven and row.breakEven > 0 then
        row.stopPrice = row.breakEven / (1 + math.max(0, row.marginFloor))
        row.affordUnits, row.affordCost = ns.Prices:Affordable(itemID, row.stopPrice)
    end
    if row.profit and row.margin then
        row.best = row.profit * math.abs(row.margin)
    end

    row.confidence = 3
    if row.flags.thin or row.flags.old then row.confidence = 2 end
    if view ~= "vendor" and (row.flags.dePartial or row.flags.noDE) then row.confidence = 2 end
    if view ~= "vendor" and row.deEstimate and row.deEstimate.status == "conflict" then row.confidence = 2 end
    if (row.priceAge or 0) > FRESH and row.confidence > 2 then row.confidence = 2 end

    return row
end

--------------------------------------------------------------------------------
-- Sorting
--------------------------------------------------------------------------------

local SORTS = {
    profit = function(a, b)
        local pa, pb = a.profit or -math.huge, b.profit or -math.huge
        if pa == pb then return a.name < b.name end
        return pa > pb
    end,
    margin = function(a, b)
        local ma, mb = a.margin or -math.huge, b.margin or -math.huge
        if ma == mb then return (a.profit or 0) > (b.profit or 0) end
        return ma > mb
    end,
    cost = function(a, b)
        if a.cost == b.cost then return a.name < b.name end
        return a.cost < b.cost
    end,
    value = function(a, b)
        local va, vb = a.value or -math.huge, b.value or -math.huge
        if va == vb then return a.name < b.name end
        return va > vb
    end,
    floor = function(a, b)
        local fa, fb = a.vendorProfit or -math.huge, b.vendorProfit or -math.huge
        if fa == fb then return a.name < b.name end
        return fa > fb
    end,
    itemlevel = function(a, b)
        if a.itemLevel == b.itemLevel then return a.name < b.name end
        return a.itemLevel > b.itemLevel
    end,
    name = function(a, b)
        return a.name < b.name
    end,
    best = function(a, b)
        local ba, bb = a.best or -math.huge, b.best or -math.huge
        if ba == bb then return (a.profit or 0) > (b.profit or 0) end
        return ba > bb
    end,
    kind = function(a, b)
        local ka, kb = a.kind or "craft", b.kind or "craft"
        if ka == kb then return a.name < b.name end
        return ka < kb
    end,
}

Model.SortKeys = { "profit", "margin", "best", "value", "cost", "floor", "itemlevel", "name", "kind" }

function Model:SortLabel(key)
    return ({
        profit = "Profit",
        margin = "Margin",
        best = "Best (profit x margin)",
        value = "DE value",
        cost = "Cost",
        floor = "Vendor floor",
        itemlevel = "iLvl",
        name = "Name",
        kind = "Craft or buy",
    })[key] or "Profit"
end

--------------------------------------------------------------------------------
-- Rebuild
--------------------------------------------------------------------------------

--- Built only when a search is actually typed: 2,300 rows do not need their
--- search text concatenated on every price update.
local function Haystack(row)
    if row.haystack then return row.haystack end
    local parts = { row.name or "", row.profession or "", row.category or "" }
    for _, line in ipairs(row.reagentLines) do
        parts[#parts + 1] = ns:ItemName(line.itemID)
    end
    row.haystack = lower(table.concat(parts, " "))
    return row.haystack
end

local function PassesFilter(row, settings)
    if not row.viewEligible then return false end
    -- A craft the client cannot make is not a deal, whatever it would be worth.
    -- Buying the item is not a craft at all: the item either exists on the
    -- auction house or it does not.
    local buying = row.kind == "buy"
    if not buying and settings.inGameOnly ~= false and row.inGame == false then return false end
    if settings.profession ~= "" and row.profession ~= settings.profession then return false end
    if (settings.quality or 0) > 0 and row.quality ~= settings.quality then return false end
    -- You do not need to know a recipe to flip what it makes.
    if settings.knownOnly and not buying and row.recipe.learned ~= true then return false end
    if settings.hideThin and row.flags.thin then return false end

    local search = lower(settings.search)
    if search ~= "" and not Haystack(row):find(search, 1, true) then return false end

    if settings.onlyProfitable then
        if not row.profit or row.profit <= 0 then return false end
    end

    -- The margin floor: a craft that earns 2% on its materials is not a deal,
    -- it is a rounding error with deposit risk.
    local minMargin = tonumber(settings.minMargin) or 0
    if minMargin > 0 then
        if not row.margin or row.margin < minMargin then return false end
    end
    if (settings.minProfit or 0) > 0 and (not row.profit or row.profit < settings.minProfit) then
        return false
    end
    if (settings.maxCost or 0) > 0 and row.cost > settings.maxCost then return false end
    if row.flags.unpriced then return false end

    return true
end

-- Exposed for the offline tests: the filter is the one place that decides what
-- "released here" means, so it is worth exercising directly.
Model.PassesFilter = PassesFilter

--- Why a row is not in the list, in the order the filter asks the questions.
-- @return list of strings, empty when the row would be shown
function Model.WhyExcluded(row, settings)
    local reasons = {}
    if not row then
        return { "the row was not built at all" }
    end

    local buying = row.kind == "buy"
    if not row.viewEligible then
        reasons[#reasons + 1] = "the item cannot be disenchanted, and no vendor buys it"
    end
    if not buying and settings.inGameOnly ~= false and row.inGame == false then
        reasons[#reasons + 1] = row.sodOnly
            and "the recipe is a Season of Discovery recipe and this realm does not run it"
            or "the recipe is not in this client build"
    end
    if settings.profession ~= "" and row.profession ~= settings.profession then
        reasons[#reasons + 1] = ("profession filter is %s, this is %s"):format(
            tostring(settings.profession), tostring(row.profession))
    end
    if (settings.quality or 0) > 0 and row.quality ~= settings.quality then
        reasons[#reasons + 1] = "quality filter"
    end
    if settings.knownOnly and not buying and row.recipe.learned ~= true then
        reasons[#reasons + 1] = "you have not learned this recipe (Recipes I know is ticked)"
    end
    if settings.hideThin and row.flags.thin then
        reasons[#reasons + 1] = "the market for a material is thin (Hide thin markets is ticked)"
    end
    local search = lower(settings.search)
    if search ~= "" and not Haystack(row):find(search, 1, true) then
        reasons[#reasons + 1] = ("the search box (%s) does not match"):format(tostring(settings.search))
    end
    if row.flags.unpriced then
        local missing = {}
        for _, line in ipairs(row.reagentLines or {}) do
            if not line.cost then
                missing[#missing + 1] = ns:ItemName(line.itemID)
            end
        end
        reasons[#reasons + 1] = (#missing > 0)
            and ("no price yet for: " .. table.concat(missing, ", "))
            or "part of the material cost has no price"
    end
    if settings.onlyProfitable and (not row.profit or row.profit <= 0) then
        reasons[#reasons + 1] = ("not profitable at these prices (%s)"):format(
            row.profit and ns.MoneySigned(row.profit) or "no profit")
    end
    local minMargin = tonumber(settings.minMargin) or 0
    if minMargin > 0 and (not row.margin or row.margin < minMargin) then
        reasons[#reasons + 1] = ("margin %s is under the %s floor"):format(
            row.margin and ns.Percent(row.margin) or "?", ns.Percent(minMargin))
    end
    if (settings.minProfit or 0) > 0 and (not row.profit or row.profit < settings.minProfit) then
        reasons[#reasons + 1] = ("profit %s is under the %s floor"):format(
            row.profit and ns.Money(row.profit) or "?", ns.Money(settings.minProfit))
    end
    if (settings.maxCost or 0) > 0 and row.cost > settings.maxCost then
        reasons[#reasons + 1] = ("cost %s is over the %s ceiling"):format(
            ns.Money(row.cost), ns.Money(settings.maxCost))
    end
    return reasons
end

function Model:Rebuild()
    local settings = ns:Settings()
    local view = (settings.view == "vendor") and "vendor" or "salvage"
    local cut = settings.cut or ns.DEFAULT_CUT
    local depth = function(itemID, count) return ns.Prices:Depth(itemID, count) end
    local priceOf = function(itemID) return ns.Prices:Unit(itemID) end

    local rows, visible, allRows, byRecipe, byKey = {}, {}, {}, {}, {}
    local seenBuy = {}
    local priced, unknownDE, noPrice = 0, 0, 0
    local profitable, capital, notInGame = 0, 0, 0

    for _, record in ipairs(ns.Catalog:Records()) do
        local ok, row = pcall(RowFor, record, depth, priceOf, cut, view)
        if ok and row then
            allRows[#allRows + 1] = row
            byRecipe[record.recipeID] = row
            byKey[row.key] = row
            row.viewEligible = (view == "vendor" and row.vendorEligible)
                or (view == "salvage" and row.deEligible)

            if row.viewEligible then
                rows[#rows + 1] = row
                if row.inGame == false then notInGame = notInGame + 1 end
                if row.flags.noDE and view ~= "vendor" then unknownDE = unknownDE + 1 end
                if row.flags.unpriced then noPrice = noPrice + 1 else priced = priced + 1 end
                if row.profit and row.profit > 0 then profitable = profitable + 1 end

                if PassesFilter(row, settings) then
                    visible[#visible + 1] = row
                    if row.profit and row.profit > 0 then capital = capital + row.cost end
                end
            end

            -- The same item, bought instead of made.
            if settings.showBuys ~= false and row.viewEligible and not seenBuy[row.itemID] then
                local buyOk, buyRow = pcall(BuyRow, row, depth, priceOf, cut, view)
                if buyOk and buyRow then
                    seenBuy[row.itemID] = true
                    buyRow.viewEligible = true
                    allRows[#allRows + 1] = buyRow
                    byKey[buyRow.key] = buyRow
                    rows[#rows + 1] = buyRow
                    priced = priced + 1
                    if buyRow.flags.noDE and view ~= "vendor" then unknownDE = unknownDE + 1 end
                    if buyRow.profit and buyRow.profit > 0 then profitable = profitable + 1 end
                    if PassesFilter(buyRow, settings) then
                        visible[#visible + 1] = buyRow
                        if buyRow.profit and buyRow.profit > 0 then capital = capital + buyRow.cost end
                    end
                end
            end
        end
    end

    local comparator = SORTS[settings.sort] or SORTS.profit
    if settings.desc == false then
        table.sort(visible, function(a, b) return comparator(b, a) end)
    else
        table.sort(visible, comparator)
    end

    self.rows = rows
    self.allRows = allRows
    self.visibleRows = visible
    self.byRecipe = byRecipe
    self.byKey = byKey
    self.view = view
    self.stats = {
        total = #rows,
        visible = #visible,
        priced = priced,
        unpriced = noPrice,
        unknownDE = unknownDE,
        profitable = profitable,
        notInGame = notInGame,
        capital = capital,
    }

    ns.Events:Fire(ns.EVENT.MODEL_UPDATED, visible)
    if ns.UI and ns.UI.OnModelUpdated then ns.UI:OnModelUpdated() end
end

function Model:Visible()
    return self.visibleRows
end

--- Every row that can be disenchanted, whichever view is active.  Undercut
--- Lab's material valuation is about salvage crafts, so it must not start
--- reading vendor profits when the other tab is open - and it must not value a
--- material against a craft this build cannot make.
function Model:DeRows()
    local rows = {}
    for _, row in ipairs(self.allRows or {}) do
        -- Crafts only: the undercut list is about what a craft needs, and a buy
        -- row's only "material" is the item itself.
        if row.deEligible and row.inGame ~= false and (row.kind or "craft") ~= "buy" then
            rows[#rows + 1] = row
        end
    end
    return rows
end

function Model:View()
    return self.view or "salvage"
end

--- The current row for a recipe, after any rebuild.
function Model:Row(recipeID)
    return self.byRecipe and self.byRecipe[recipeID] or nil
end

--- The current row for a row key ("craft:<recipe>" or "buy:<item>").
function Model:RowByKey(key)
    return self.byKey and self.byKey[key] or nil
end

function Model:Dirty()
    ns:QueueRebuild(0.05)
end

function Model:Counts()
    return self.stats
end
