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

-- Discovery has its own temporary controls. Never write its broad view back
-- to the saved search, profession, buying limits or normal sort order.
function Model:ResetDiscovery()
    self.discovery = {search="", kind="", sort="gph", desc=true}
end
Model:ResetDiscovery()

function Model:ListControls()
    local settings = ns:Settings()
    return settings.view == "discover" and self.discovery or settings
end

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
        local cost, filled, average, thin, vendor, estimated = depth(itemID, slot.count)
        local book = not vendor and ns.Prices:Get(itemID)
        local summary = book and book.summary and slot.count > 1
        -- Use a lower bound only for discovering candidates. The list labels
        -- these for verification and the buyer requires a real ladder.
        if not cost and summary and book.low then
            cost, filled, average, thin = book.low * slot.count, 1, book.low, false
        end
        if cost then
            local missing = math.max(0, slot.count - (filled or 0))
            local meta = { complete = missing == 0, missing = missing, thin = thin or false,
                           short = missing > 0 and (not summary or (book.units and book.units < slot.count)),
                           average = average, vendor = vendor, estimated = estimated,
                           summary = summary }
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

function Model.GoldPerHour(profit, seconds, count)
    if not profit or not seconds or seconds <= 0 or (count and count <= 0) then return end
    return profit * 3600 / (seconds * (count or 1)) / 10000
end

-- Only discovery may show a distinct, optimistic browse estimate. It must
-- never grant a complete cost, usable depth or a verified purchase.
local function Rank(row, view)
    if row.profit and row.margin then
        row.best = row.profit * math.abs(row.margin)
    end
    if not row.profit or (view ~= "vendor" and row.flags.dePartial) then return end
    local settings = ns:Settings()
    if not row.costComplete and (settings.view ~= "discover" or not row.flags.summary or row.flags.short) then return end
    local seconds = row.kind == "buy" and settings.buySeconds or settings.craftSeconds
    if view ~= "vendor" then seconds = seconds + row.made * settings.deSeconds end
    if seconds <= 0 then return end
    row.seconds = seconds
    local rate = Model.GoldPerHour(row.profit, seconds)
    if row.costComplete then row.gph = rate else row.previewGph = rate end
end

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
            local age = not meta.vendor and ns.Prices:Age(chosenID) or 0
            if age > oldest then oldest = age end
            if meta.summary then row.flags.summary = true end
            if meta.short then row.flags.short = true end
            row.reagentLines[#row.reagentLines + 1] = {
                itemID = chosenID,
                vendor = meta.vendor, estimated = meta.estimated,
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
    row.marginFloor = ns.Plan:Limits()
    if row.buyLimit and row.buyLimit > 0 then
        -- The stop price for buying one item: its own value, held to the floor.
        row.stopPrice = row.buyLimit / (1 + math.max(0, row.marginFloor))
        row.affordUnits, row.affordCost = ns.Prices:Affordable(record.itemID, row.stopPrice)
    end
    if row.buyLimit and row.buyLimit > 0 then
        row.buyLimit = math.floor(row.buyLimit + 1e-7)
    end

    Rank(row, view)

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
    -- A minimum is useful for discovering one flip, never for sizing a batch.
    local book = ns.Prices:Get(itemID)
    if book and (book.summary or book.source == "browse" or book.complete == false) then
        row.flags.verifyBuy = true
    end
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
    row.marginFloor = ns.Plan:Limits()
    if row.breakEven and row.breakEven > 0 then
        row.stopPrice = row.value / (1 + math.max(0, row.marginFloor))
        row.affordUnits, row.affordCost = ns.Prices:Affordable(itemID, row.stopPrice)
    end
    Rank(row, view)

    row.confidence = 3
    if row.flags.thin or row.flags.old or row.flags.verifyBuy then row.confidence = 2 end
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
    gph = function(a, b)
        local x, y = a.gph or a.previewGph, b.gph or b.previewGph
        if x == y then return a.key < b.key end
        return (x or -math.huge) > (y or -math.huge)
    end,
    kind = function(a, b)
        local ka, kb = a.kind or "craft", b.kind or "craft"
        if ka == kb then return a.name < b.name end
        return ka < kb
    end,
}

Model.SortKeys = { "profit", "margin", "best", "gph", "value", "cost", "floor", "itemlevel", "name", "kind" }

function Model:SortLabel(key)
    return ({
        profit = "Profit",
        margin = "Margin",
        best = "Best (profit x margin)",
        gph = "Gold per hour",
        value = "DE net",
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

local function DiscoveryIssue(row, controls)
    if not row.deEligible then return "Cannot disenchant this item" end
    if row.kind == "craft" and row.inGame == false then return "Recipe unavailable on this realm" end
    if row.flags.unpriced then return "Missing input prices" end
    if row.flags.noDE then return "No disenchant estimate" end
    if not row.profit or row.profit <= 0 then
        return row.flags.dePartial and "Missing disenchant prices" or "No positive net profit"
    end
    if not controls then return end
    if controls.kind ~= "" and row.kind ~= controls.kind then return "Select All deals to see both routes" end
    if controls.search ~= "" and not Haystack(row):find(lower(controls.search),1,true) then
        return "Clear the Discovery search"
    end
end

local function PassesFilter(row, settings)
    if not row.viewEligible then return false end
    if settings.view == "discover" then return not DiscoveryIssue(row, Model.discovery) end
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
    local minMargin = ns.Plan:Limits(settings)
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
    if settings.view == "discover" then return {DiscoveryIssue(row, Model.discovery)} end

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
    local minMargin = ns.Plan:Limits(settings)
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

--------------------------------------------------------------------------------
-- The pass itself
--
-- One pass asks the client about every recipe's item and reagents, which is
-- hundreds of milliseconds of work and a few thousand fresh tables.  Done in
-- one go - which is what the addon used to do, from a timer callback - that is
-- enough for the client's "script ran too long" watchdog, and a dungeon streams
-- item data in (loot, other players' gear, the item cache filling up), so the
-- pass kept being requested again.  Hence the error, over and over, in combat.
--
-- The pass is sliced now: a few milliseconds of work per frame, with the old
-- tables left in place until the new ones are ready.  Model:Rebuild() is still
-- the synchronous whole pass, for the tests and for anything that needs the
-- answer this instant.
--------------------------------------------------------------------------------

local STEP_SECONDS = 0.005          -- one slice, out of combat
local STEP_SECONDS_COMBAT = 0.002   -- ...and in combat, where frames are dear
local MIN_RECORDS_PER_STEP = 20
-- A cap as well as a budget: if the clock is coarse (or missing) the slice must
-- still be a small, fixed part of the catalogue.
local MAX_RECORDS_PER_STEP = 250

--- Milliseconds on a monotonic clock.  GetTime() only moves between frames on
--- some clients, which would make every slice look like it cost nothing.
local function Clock()
    local profiler = _G.debugprofilestop
    if type(profiler) == "function" then
        local value = profiler()
        if type(value) == "number" then return value end
    end
    local now = _G.GetTime and _G.GetTime()
    return (type(now) == "number") and (now * 1000) or 0
end

local function InCombat()
    local api = _G.InCombatLockdown
    if type(api) ~= "function" then return false end
    local ok, value = pcall(api)
    return ok and value == true
end

local Build = {}
Build.__index = Build

function Build.New()
    local settings = ns:Settings()
    local _, _, per, total = ns.Plan:Limits(settings)
    return setmetatable({
        settings = settings,
        discovery = settings.view == "discover" and {buy=0,craft=0,limited=0,preview=0,missing=0},
        per = per, total = total,
        view = (settings.view == "vendor") and "vendor" or "salvage",
        cut = settings.cut or ns.DEFAULT_CUT,
        records = (ns.Catalog and ns.Catalog:Records()) or {},
        -- Closed over once per pass instead of once per row.
        depth = function(itemID, count) return ns.Prices:Input(itemID, count) end,
        priceOf = function(itemID) return ns.Prices:Unit(itemID) end,
        index = 0,
        rows = {}, visible = {}, allRows = {}, byRecipe = {}, byKey = {}, seenBuy = {},
        priced = 0, unknownDE = 0, noPrice = 0,
        profitable = 0, capital = 0, notInGame = 0,
    }, Build)
end

function Build:Consider(row)
    local d = self.discovery
    if d then
        if row.kind == "craft" and row.inGame == false then return end
        if row.flags.unpriced or row.flags.noDE or row.flags.dePartial then d.missing = d.missing + 1 end
        if DiscoveryIssue(row) then return end
        d[row.kind] = d[row.kind] + 1
        if row.previewGph then d.preview = d.preview + 1 end
        row.limitIssue = ns.Plan:MinimumIssue(row.value, row.cost, row.marginFloor, self.settings.minProfit)
        if (self.per > 0 and row.cost > self.per) or (self.total > 0 and row.cost > self.total) then
            row.limitIssue = "Above spending limit"
        end
        if row.limitIssue then d.limited = d.limited + 1 end
    end
    if PassesFilter(row, self.settings) then
        self.visible[#self.visible + 1] = row
        if row.costComplete and row.profit and row.profit > 0 then self.capital = self.capital + row.cost end
    end
end

--- One recipe.  Never raises: a single broken record must not cost the pass.
function Build:Add(record)
    local view, cut = self.view, self.cut
    local ok, row = pcall(RowFor, record, self.depth, self.priceOf, cut, view)
    if not ok or not row then return end

    self.allRows[#self.allRows + 1] = row
    self.byRecipe[record.recipeID] = row
    self.byKey[row.key] = row
    row.viewEligible = (view == "vendor" and row.vendorEligible)
        or (view == "salvage" and row.deEligible)

    if row.viewEligible then
        self.rows[#self.rows + 1] = row
        if row.inGame == false then self.notInGame = self.notInGame + 1 end
        if row.flags.noDE and view ~= "vendor" then self.unknownDE = self.unknownDE + 1 end
        if row.flags.unpriced then self.noPrice = self.noPrice + 1 else self.priced = self.priced + 1 end
        if row.costComplete and row.profit and row.profit > 0 then self.profitable = self.profitable + 1 end

        self:Consider(row)
    end

    -- The same item, bought instead of made.
    if (self.discovery or self.settings.showBuys ~= false) and row.viewEligible and not self.seenBuy[row.itemID] then
        local buyOk, buyRow = pcall(BuyRow, row, function(id, n) return ns.Prices:Depth(id, n) end,
            self.priceOf, cut, view)
        if buyOk and buyRow then
            self.seenBuy[row.itemID] = true
            buyRow.viewEligible = true
            self.allRows[#self.allRows + 1] = buyRow
            self.byKey[buyRow.key] = buyRow
            self.rows[#self.rows + 1] = buyRow
            self.priced = self.priced + 1
            if buyRow.flags.noDE and view ~= "vendor" then self.unknownDE = self.unknownDE + 1 end
            if buyRow.profit and buyRow.profit > 0 then self.profitable = self.profitable + 1 end
            self:Consider(buyRow)
        end
    end
end

--- Do one slice of the pass.  @return true when the pass is complete
function Build:Step()
    local records, total = self.records, #self.records
    local budget = (InCombat() and STEP_SECONDS_COMBAT or STEP_SECONDS) * 1000
    local started = Clock()
    local done = 0
    while self.index < total do
        self.index = self.index + 1
        self:Add(records[self.index])
        done = done + 1
        if done >= MIN_RECORDS_PER_STEP
            and (done >= MAX_RECORDS_PER_STEP or (Clock() - started) >= budget) then
            break
        end
    end
    return self.index >= total
end

--- Swap the finished tables in and tell everyone.
function Build:Commit()
    local model = ns.Model
    local controls = model:ListControls()
    local comparator = SORTS[controls.sort] or SORTS.profit
    local ascending = controls.desc == false
    table.sort(self.visible, function(a, b)
        if comparator == SORTS.gph then
            local x, y = a.gph or a.previewGph, b.gph or b.previewGph
            if (x == nil) ~= (y == nil) then return x ~= nil end
        elseif a.costComplete ~= b.costComplete then return a.costComplete end
        if ascending then return comparator(b, a) end
        return comparator(a, b)
    end)

    model.rows = self.rows
    model.allRows = self.allRows
    model.visibleRows = self.visible
    model.byRecipe = self.byRecipe
    model.byKey = self.byKey
    model.view = self.view
    model.stats = {
        discovery = self.discovery,
        total = #self.rows,
        visible = #self.visible,
        priced = self.priced,
        unpriced = self.noPrice,
        unknownDE = self.unknownDE,
        profitable = self.profitable,
        notInGame = self.notInGame,
        capital = self.capital,
    }

    ns.Events:Fire(ns.EVENT.MODEL_UPDATED, self.visible)
    if ns.UI and ns.UI.OnModelUpdated then ns.UI:OnModelUpdated() end
end

--------------------------------------------------------------------------------
-- Scheduling
--------------------------------------------------------------------------------

local running                   -- the pass in progress, if any
local restartRequested          -- a pass was asked for while that one ran

--- The whole pass, in this frame.  Tests, and anything that needs the answer
--- right now.  A background pass, if one is running, is abandoned.
function Model:Rebuild()
    running = nil
    restartRequested = false
    local build = Build.New()
    while not build:Step() do end
    build:Commit()
end

--- The whole pass, a few milliseconds per frame.  This is what the addon itself
--- uses: no single frame is ever long enough for the client to time it out.
function Model:RebuildAsync()
    if running then
        -- One pass at a time.  The newer prices and settings win afterwards,
        -- through the scheduler, so a burst of events cannot queue up passes.
        restartRequested = true
        return
    end
    if not (C_Timer and C_Timer.After) then
        Model:Rebuild()
        return
    end

    local build = Build.New()
    running = build
    restartRequested = false

    local function step()
        if running ~= build then return end   -- abandoned by a synchronous pass
        local ok, result = pcall(Build.Step, build)
        if not ok then
            running = nil
            if ns.debug then ns:Print("the ranking pass failed: " .. tostring(result)) end
            return
        end
        if not result then
            C_Timer.After(0, step)
            return
        end
        running = nil
        local committed, commitError = pcall(Build.Commit, build)
        if not committed and ns.debug then
            ns:Print("the ranking pass could not be swapped in: " .. tostring(commitError))
        end
        if restartRequested then
            restartRequested = false
            if ns.QueueRebuild then ns:QueueRebuild(0.1) end
        end
    end
    step()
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
