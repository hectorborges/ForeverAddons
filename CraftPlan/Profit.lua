--[[----------------------------------------------------------------------------
CraftPlan - profit.

Inputs use matching purchases first, then the cheapest available units. Cash needed
counts only missing inputs, including the full buyout of any indivisible stack.
Both output routes assume that each item sells at the current base posting
price after the auction house cut. Competing listings give prices, not demand.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Profit = {}
ns.Profit = Profit

local COLOR_GREEN = { 0.42, 0.91, 0.55 }
local COLOR_RED = { 0.98, 0.42, 0.38 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_DIM = { 0.58, 0.58, 0.62 }

local bestCache

function Profit:GetCut()
    local percent = tonumber(ns:DB().ahCut)
    if not percent then percent = 5 end
    if percent < 0 then percent = 0 end
    if percent > 50 then percent = 50 end
    return percent / 100
end

--- Copper the character can spend right now.  nil means the client did not
--- expose GetMoney(), in which case the optimizer does not impose a gold cap.
function Profit:PlayerGold()
    if type(GetMoney) == "function" then
        local ok, value = pcall(GetMoney)
        if ok and value ~= nil then return tonumber(value) or 0 end
    end
    return nil
end

function Profit:CutPercent()
    return self:GetCut() * 100
end

-- The unused portion of the last stack remains in inventory. Only the
-- consumed portion is a crafting expense, but buying it needs the full buyout.
local function ReagentCosts(book, quantity, cursor, lot)
    local paidUnits = lot and math.min(quantity, lot.quantity) or 0
    local paid = paidUnits > 0 and paidUnits * lot.unit or 0
    quantity = quantity - paidUnits
    if quantity <= 0 then return paid, paid, false, paidUnits end
    if not book then return nil end
    local cash, covered, complete, last = ns.Market:Fill(book.levels, book.commodity, math.ceil(quantity), cursor)
    if not last then return nil end
    local used = cash + (quantity - covered) * last
    if not complete then cash = used end
    return paid + used, paid + cash, not complete, paidUnits + covered
end

-- Receipts are a weighted cost pool for a single plan. Only units still held
-- can displace a market purchase. Filed visits pass their own receipts instead.
function Profit:ReceiptPool(purchases)
    local pool = {}
    for _, line in ipairs(purchases or {}) do
        if line.itemID and (line.quantity or 0) > 0 and (line.copper or 0) > 0 then
            local lot = pool[line.itemID] or { quantity = 0, copper = 0 }
            lot.quantity = lot.quantity + line.quantity
            lot.copper = lot.copper + line.copper
            lot.estimated = lot.estimated or line.estimate
            pool[line.itemID] = lot
        end
    end
    return pool
end

local function PaidLot(entry, pool, limit)
    if not pool or limit <= 0 then return nil end
    local qty, cost, estimated = 0, 0, false
    for _, id in ipairs(entry.itemIDs or { entry.itemID }) do
        local lot = pool[id]
        if lot then
            qty, cost = qty + lot.quantity, cost + lot.copper
            estimated = estimated or lot.estimated
        end
    end
    if qty > 0 then
        return { quantity = math.min(qty, limit), unit = cost / qty, estimated = estimated }
    end
end

function Profit:Value(itemID, quantity, skipDepth)
    return self:EntryValue({ itemID = itemID, itemIDs = { itemID } }, quantity, skipDepth)
end

--- Value a whole bill entry, including interchangeable reagents.
-- A slot that accepts any of several items is bought from the cheapest mix, so
-- the entry is priced from the merged book rather than from its first item.
function Profit:EntryValue(entry, quantity, skipDepth, lot)
    quantity = tonumber(quantity) or 0
    if type(entry) ~= "table" or quantity <= 0 then return nil end
    local book = ns.Market:BookFor(entry)
    local used, cash, partial, covered = ReagentCosts(book, quantity, nil, lot)
    if not used then return nil end
    if lot and lot.quantity >= quantity then
        return { total = used, unit = lot.unit, cost = cash, covered = covered,
            lowest = lot.unit, partial = false, paid = used }
    end

    local age
    if not book.vendor or book.merged then
        for _, itemID in ipairs(entry.itemIDs or { entry.itemID }) do
            local value = ns.Price.Age and ns.Price:Age(itemID)
            if value and (not age or value > age) then age = value end
        end
    end

    return {
        total = used, unit = used / quantity, cost = cash, partial = partial,
        paid = lot and lot.unit * lot.quantity or 0,
        age = age, covered = covered, lowest = book.levels[1][1],
        depth = not skipDepth and ns.Market:Depth(book.levels) or nil,
        commodity = book.commodity and true or false,
        merged = book.merged and true or false,
        vendor = book.vendor,
        estimated = book.estimated,
    }
end

local function SaleValue(itemID, quantity)
    local price = ns.Price:UnitPrice(itemID)
    if not price or quantity <= 0 then return nil end
    -- The Sell panel's copper field takes whole copper per unit.
    local unit = math.max(1, math.floor(price))
    return { total = unit * quantity, unit = unit, age = ns.Price:Age(itemID) }
end

-- Reprice a plan, or a filed subset with its own receipt pool. Preserve both
-- remaining cash and the acquisition cost of the units consumed.
function Profit:Materials(bill, receipts, crafts, quote)
    local result = {
        available = false,
        crafts = 0,
        outputCount = 0,
        fullCost = 0,
        cashCost = 0,
        fullMissing = 0,
        cashMissing = 0,
        cut = self:GetCut(),
        notes = {},
        inputs = {},
        vendorCost = 0,
        receiptCost = 0,
    }
    if type(bill) ~= "table" or type(bill.entries) ~= "table" then
        return result
    end

    result.bill = bill
    result.crafts = crafts or tonumber(bill.crafts) or 0
    local scale = crafts and crafts / bill.crafts or 1
    result.outputCount = (tonumber(bill.outputCount) or bill.crafts or 0) * scale
    result.outputItemID = bill.outputItemID
    result.reagentsPending = bill.reagentsPending

    local pool = receipts or (ns.Session and ns.Session.Basis and ns.Session:Basis(bill))
    local fullMissing, cashMissing = 0, 0
    local oldest
    for _, entry in ipairs(bill.entries) do
        if entry.itemID and (entry.quantity or 0) > 0 then
            if type(entry.itemIDs) == "table" and #entry.itemIDs > 1 then
                result.alternatives = true
            end
            local need = math.floor(entry.quantity * scale + 0.5)
            local held = receipts and need or entry.effective or entry.have or 0
            local lot = PaidLot(entry, pool, held)
            local missing = receipts and 0 or (entry.missing or 0)
            local cash = missing > 0 and self:EntryValue(entry, missing, true) or nil
            local full = self:EntryValue(entry, need, true, lot)
            local line = { itemID = entry.itemID, need = need, held = held, lot = lot,
                entry = entry, missing = missing, planned = cash and cash.cost }
            result.inputs[#result.inputs + 1] = line
            -- A server quote covers the actual shortfall. Do not add it on
            -- top of a second estimate for those same units.
            if quote and quote.itemID == entry.itemID and missing > 0 and cash and full
                and (quote.totalPrice or 0) > 0 then
                local units = quote.units or quote.quantity
                local take = math.min(units, missing)
                local replaced = self:EntryValue(entry, take, true)
                if replaced then
                    local used = quote.totalPrice * take / units
                    full.total = full.total + used - replaced.total
                    cash.cost = cash.cost + quote.totalPrice - replaced.cost
                    line.quoted, result.quoted = used, true
                end
            end
            if full then
                line.total, line.unit = full.total, full.total / need
                line.vendor = full.vendor and not full.merged
                result.receiptCost = result.receiptCost + (full.paid or 0)
                if line.vendor then
                    result.vendorCost = result.vendorCost + full.total - (full.paid or 0)
                end
                if lot and lot.estimated then result.receiptEstimate = true end
                result.fullCost = result.fullCost + full.total
                if full.partial then result.materialPartial, line.partial = true, true end
                if full.estimated then result.vendorEstimate = true end
                if full.age and (not oldest or full.age > oldest) then oldest = full.age end
            else
                fullMissing = fullMissing + 1
            end

            if missing > 0 then
                if cash then
                    result.cashCost = result.cashCost + cash.cost
                    if cash.partial then result.cashPartial = true end
                else
                    cashMissing = cashMissing + 1
                end
            end
        elseif entry.currencyID then
            result.currencyCost = true
        end
    end
    result.fullMissing = fullMissing
    result.cashMissing = cashMissing
    local valid = not result.currencyCost and not result.reagentsPending
    result.fullCostComplete = valid and fullMissing == 0
    result.cashCostComplete = valid and cashMissing == 0 and not result.cashPartial
    result.oldestAge = oldest
    return result
end

-- Choose by net proceeds. The same inputs are consumed on either route.
function Profit:BestReturn(result)
    local de = result.canDisenchant and (result.deMissing or 0) == 0 and result.deNet
    if result.sellNet and (not de or result.sellNet >= de) then
        return "sell", result.sellNet, result.sellGross
    elseif de then
        return "disenchant", de, result.deGross
    end
end

function Profit:Analyze(bill, useOwned, quote)
    local result = self:Materials(bill, nil, nil, quote)
    if not result.bill then return result end
    local oldest = result.oldestAge
    local fullMissing, cashMissing = result.fullMissing, result.cashMissing

    -- Which cost answers the question this window is asking.  "Owned free" is
    -- cash: the shortfall checkout, with everything already owned costing zero.
    local owned = useOwned and true or false
    local basisCost = owned and result.cashCost or result.fullCost
    local basisComplete = (owned and result.cashCostComplete) or (not owned and result.fullCostComplete)
    result.costKnown = basisComplete
    result.costBasis = owned and "cash" or "full"

    -- Selling the crafted item ------------------------------------------------
    local sell = SaleValue(result.outputItemID, result.outputCount)
    if sell then
        result.sell = sell
        result.sellGross = sell.total
        result.sellNet = sell.total * (1 - result.cut)
        if basisComplete then
            result.sellProfit = result.sellNet - basisCost
            result.sellMargin = basisCost > 0 and (result.sellProfit / basisCost) or nil
        end
        if sell.age and (not oldest or sell.age > oldest) then oldest = sell.age end
    end

    -- Disenchanting ----------------------------------------------------------
    local estimate, reason
    if ns.Disenchant and ns.Disenchant.Estimate then
        estimate, reason = ns.Disenchant:Estimate(result.outputItemID)
    end
    if estimate then
        result.disenchant = estimate
        result.bracketNote = estimate.bracket and estimate.bracket.note or nil
        local gross, missing = 0, 0
        local rows = {}
        for _, row in ipairs(estimate.rows or {}) do
            local totalQty = (row.perItem or 0) * result.outputCount
            local value = totalQty > 0 and SaleValue(row.itemID, totalQty) or nil
            local line = {
                itemID = row.itemID,
                chance = row.chance,
                perItem = row.perItem,
                qtyMin = row.qtyMin,
                qtyMax = row.qtyMax,
                splits = row.splits,
                quantity = totalQty,
                value = value and value.total or nil,
                unit = value and value.unit or nil,
            }
            if value then
                gross = gross + value.total
                if value.age and (not oldest or value.age > oldest) then oldest = value.age end
            elseif totalQty > 0 then
                missing = missing + 1
            end
            rows[#rows + 1] = line
        end
        table.sort(rows, function(a, b)
            if (a.value or -1) == (b.value or -1) then
                return (a.itemID or 0) < (b.itemID or 0)
            end
            return (a.value or -1) > (b.value or -1)
        end)
        result.deRows = rows
        result.deGross = gross
        result.deMissing = missing
        result.deNet = gross * (1 - result.cut)
        if basisComplete and missing == 0 then
            result.deProfit = result.deNet - basisCost
            result.deMargin = basisCost > 0 and (result.deProfit / basisCost) or nil
        end
    else
        result.deReason = reason or "no disenchant data"
    end

    -- Pick the best route -----------------------------------------------------
    result.canDisenchant = not (estimate and ns.Salvage and ns.Salvage.HasEnchanting
        and ns.Salvage:HasEnchanting() == false)
    local bestRoute, bestNet = self:BestReturn(result)
    if not basisComplete then bestRoute = nil end
    local bestProfit = bestRoute and bestNet - basisCost or nil
    result.bestRoute = bestRoute
    result.bestProfit = bestProfit
    result.bestMargin = bestRoute == "sell" and result.sellMargin
        or bestRoute == "disenchant" and result.deMargin or nil

    result.bestUncertain = false
    if bestRoute == "disenchant" and result.disenchant then
        local source = result.disenchant.source
        result.bestUncertain = source ~= "item"
            and (source ~= "measured" or (result.disenchant.samples or 0) < 10)
    end
    if (not owned and result.materialPartial) or result.vendorEstimate then result.bestUncertain = true end

    result.available = bestProfit ~= nil
    result.stale = oldest ~= nil and oldest > (ns.Price and ns.Price.FRESH_FOR or 600)
    result.oldestAge = oldest
    result.gold = self:PlayerGold()

    -- Plain-language warnings ------------------------------------------------
    local notes = result.notes
    if owned then notes[#notes + 1] = "Cash view excludes previous purchases." end
    if result.quoted then notes[#notes + 1] = "Includes the pending quote." end
    if result.receiptEstimate then notes[#notes + 1] = "Some purchase costs are estimates." end
    if result.reagentsPending then notes[#notes + 1] = "Waiting for the full recipe." end
    if result.vendorEstimate then notes[#notes + 1] = "Some vendor prices are estimates. Visit the merchant to confirm." end
    if result.alternatives then
        notes[#notes + 1] = "Interchangeable reagents use the cheapest available mix."
    end
    if fullMissing > 0 then
        notes[#notes + 1] = ("%d reagent%s have no price."):format(fullMissing,
            fullMissing == 1 and "" or "s")
    end
    if cashMissing > 0 then
        notes[#notes + 1] = ("%d shortfall reagent%s have no price."):format(cashMissing,
            cashMissing == 1 and "" or "s")
    end
    if result.currencyCost then
        notes[#notes + 1] = "This recipe also costs currency with no auction price."
    end
    if result.deMissing and result.deMissing > 0 then
        notes[#notes + 1] = ("%d disenchant material%s have no price."):format(result.deMissing,
            result.deMissing == 1 and "" or "s")
    end
    if result.cashPartial then
        notes[#notes + 1] = "Too few reagents are listed to buy this batch's shortfall."
    end
    if result.materialPartial then
        notes[#notes + 1] = "The market cannot show enough of some reagents at one price; the rest is valued at the last listing."
    end
    if result.disenchant then
        if result.disenchant.source == "item" then
            notes[#notes + 1] = "Disenchant value uses the item-specific result table."
        elseif result.disenchant.source == "table" then
            notes[#notes + 1] = "Disenchant value is the bracket-table estimate, not a measured average."
        elseif result.disenchant.source == "legacy" then
            notes[#notes + 1] = "Disenchant value is the old rough table; one watched cast will replace it."
        elseif (result.disenchant.samples or 0) < 10 then
            notes[#notes + 1] = ("Disenchant average is based on only %d watched cast%s."):format(
                result.disenchant.samples or 0,
                (result.disenchant.samples or 0) == 1 and "" or "s")
        end
    end
    if result.bracketNote then
        notes[#notes + 1] = result.bracketNote
    end
    if not result.canDisenchant then
        notes[#notes + 1] = "This character needs Enchanting to use the disenchant route."
    end
    if result.stale and oldest then
        notes[#notes + 1] = ("Prices are %s old; press Prices again."):format(ns:AgeText(oldest))
    end
    if result.gold and result.cashCost > result.gold then
        notes[#notes + 1] = ("Cash needed is %s, but you have %s."):format(
            ns.Market:Money(result.cashCost), ns.Market:Money(result.gold))
    end

    return result
end

local function ColorHex(color)
    return ("ff%02x%02x%02x"):format(
        math.floor(color[1] * 255 + 0.5),
        math.floor(color[2] * 255 + 0.5),
        math.floor(color[3] * 255 + 0.5))
end

function Profit:InvalidateBest()
    bestCache = nil
end

--- Maximize expected total profit for the selected recipe at today's posting
--- prices. Both routes pay a fixed amount per output, so the better route for
--- one craft is also the better route at each quantity. Reagent costs and the
--- cash needed to buy whole stacks can change at every quantity.
---
--- A ceiling (copper) makes it a budget question.  `ceiling` caps the spend on
--- one craft; `totalCeiling` caps the whole batch.  Both are cash caps.  The
--- largest batch that fits is returned as `spend`, so the window can offer "use
--- as much of the ceiling as possible" next to the profit best.
---
--- `useOwned` prices the batch as cash: what the player already owns (bags,
--- bank, mailbox and active auctions) is free up to the amount the batch
--- consumes, and only the shortfall is charged.  The excess stock never enters
--- the sum either way.
function Profit:BestCrafts(bill, maxCrafts, ceiling, useOwned, totalCeiling, adjustment)
    if type(bill) ~= "table" or not bill.recipeID then return nil, "no recipe" end
    local ownFree = useOwned and true or false
    local floor = tonumber(ns:DB().minROI)
    if not floor and tonumber(ns:DB().profitRisk) then floor = 0 end
    -- The owned-free option counts bags, mail, bank and the player's own active
    -- auctions, so the unit bill is built with everything the player has.
    local unitBill = ns.Bill:Build(bill.recipeID, 1, ownFree)
    if not unitBill then return nil, "no recipe data" end
    if not unitBill.outputItemID or (unitBill.outputCount or 0) <= 0 then
        return nil, "no crafted output"
    end

    if unitBill.reagentsPending then return nil, "waiting for the full recipe" end
    local one = self:Analyze(unitBill, ownFree)
    if one.currencyCost then return nil, "currency costs not supported" end
    if ownFree and one.cashPartial then return nil, "not enough reagents listed" end
    if not one.costKnown then return nil, "missing reagent prices" end
    if not one.bestRoute then
        if not one.canDisenchant and one.deProfit then return nil, "requires Enchanting" end
        return nil, "missing sale or disenchant prices"
    end

    local ceilingValue = tonumber(ceiling) or 0
    if ceilingValue < 0 then ceilingValue = 0 end
    local totalCeilingValue = tonumber(totalCeiling) or 0
    if totalCeilingValue < 0 then totalCeilingValue = 0 end

    local panelCap = math.max(1, math.min(999, math.floor(tonumber(maxCrafts) or 999)))
    local materials, materialCap, marketCap = {}, nil, nil
    local scanCapped = false
    local estimate = one.disenchant
    local keyParts = { tostring(ns.Price.version), tostring(bill.recipeID),
        tostring(unitBill.outputItemID), tostring(unitBill.outputCount),
        tostring(panelCap), tostring(one.gold), tostring(one.cut),
        one.bestRoute, tostring(one.sellNet), tostring(one.deNet),
        tostring(estimate and estimate.source), tostring(estimate and estimate.samples),
        tostring(ceilingValue), tostring(totalCeilingValue), tostring(floor),
        tostring(adjustment and adjustment.itemID), tostring(adjustment and adjustment.rate),
        tostring(adjustment and adjustment.units),
        ownFree and "owned" or "full" }
    local pool = ns.Session and ns.Session.Basis and ns.Session:Basis(unitBill)
    for _, entry in ipairs(unitBill.entries) do
        local per = tonumber(entry.quantity) or 0
        if entry.itemID and per > 0 then
            local book = ns.Market.BookFor and ns.Market:BookFor(entry)
            local held = entry.effective or entry.have or 0
            if ownFree and entry.owned then held = entry.owned end
            local lot = PaidLot(entry, pool, held)
            local depth = book and ns.Market:Depth(book.levels) or 0
            if depth < math.huge then
                local covered = held
                if depth == 0 and (not ownFree or floor) then covered = lot and lot.quantity or 0 end
                local cap = math.floor((depth + covered) / per)
                local listed = math.floor(depth / per)
                materialCap = math.min(materialCap or cap, cap)
                marketCap = math.min(marketCap or listed, listed)
            end
            -- Unpriced owned stock supports only the crafts it covers.
            if depth > 0 or lot then
                scanCapped = scanCapped or (book and book.truncated and true or false)
                materials[#materials + 1] = {
                    book = book, per = per, held = held, lot = lot,
                    offer = adjustment and adjustment.itemID == entry.itemID and adjustment,
                    fullCursor = {}, cashCursor = {}, offerCursor = {},
                }
            elseif not ownFree or floor or held < per then
                return nil, "missing reagent prices"
            end
            keyParts[#keyParts + 1] = table.concat(entry.itemIDs or {entry.itemID}, ",")
            keyParts[#keyParts + 1] = table.concat({per, held, depth, lot and lot.quantity or 0,
                lot and lot.unit or 0,
                book and book.levels[1] and book.levels[1][1] or 0}, ":")
        end
    end
    local limit = math.min(panelCap, materialCap or panelCap)
    if limit < 1 then return nil, "not enough reagents listed" end

    local key = table.concat(keyParts, "|")
    if bestCache and bestCache.key == key then
        for _, result in pairs({ bestCache.best, bestCache.spend }) do
            if result then result.oldestAge, result.stale = one.oldestAge, one.stale end
        end
        return bestCache.best, bestCache.reason, true, bestCache.spend,
            bestCache.spendReason
    end

    local gold = one.gold or math.huge
    local perCraftCeiling = ceilingValue > 0 and ceilingValue or nil
    local totalCeilingCap = totalCeilingValue > 0 and totalCeilingValue or nil

    local best, unrestricted, affordableCap, firstCashCost, spend
    local route = one.bestRoute
    local perCraftNet = route == "sell" and one.sellNet or one.deNet

    local function Result(crafts, full, cash, partial, budget)
        -- "Owned free" profits the batch as cash: only the checkout counts, and
        -- the reagents already owned (including auctions) are free.
        local cost = ownFree and cash or full
        local profit = perCraftNet * crafts - cost
        return {
            crafts = crafts, route = route, profit = profit,
            fullCost = one.fullCostComplete and full or nil, cashCost = cash, materialPartial = partial,
            vendorEstimate = one.vendorEstimate,
            outputCount = unitBill.outputCount * crafts,
            margin = cost > 0 and profit / cost or nil,
            sellNet = one.sellNet and one.sellNet * crafts,
            deNet = one.deNet and one.deNet * crafts,
            sellProfit = one.sellProfit and one.sellNet * crafts - cost,
            deProfit = one.deProfit and one.deNet * crafts - cost,
            cut = one.cut, gold = one.gold, budget = budget,
            costBasis = ownFree and "cash" or "full",
            deSource = estimate and estimate.source,
            deSamples = estimate and estimate.samples,
            panelCap = panelCap, materialCap = materialCap, marketCap = marketCap,
            maxCrafts = limit, oldestAge = one.oldestAge, stale = one.stale,
            scanCapped = scanCapped,
        }
    end

    local function BudgetFor(crafts)
        local budget = gold
        if totalCeilingCap and totalCeilingCap < budget then
            budget = totalCeilingCap
        end
        if perCraftCeiling then
            local cap = crafts * perCraftCeiling
            if cap < budget then budget = cap end
        end
        return budget
    end

    local function BudgetReason()
        local needs = ns.Market:Money(firstCashCost)
        local limits = {}
        if perCraftCeiling and firstCashCost > perCraftCeiling then
            limits[#limits + 1] = "per-craft ceiling"
        end
        if totalCeilingCap and firstCashCost > totalCeilingCap then
            limits[#limits + 1] = "total ceiling"
        end
        if firstCashCost > gold then limits[#limits + 1] = "gold" end
        if #limits == 0 then limits[1] = "budget" end
        return ("not enough %s for one craft (needs %s)"):format(
            table.concat(limits, " or "), needs)
    end

    local previous, stopped, belowFloor = 0, false, false
    for crafts = 1, limit do
        local full, cash, partial = 0, 0, false
        for _, material in ipairs(materials) do
            local needed = material.per * crafts
            local used, checkout, beyondDepth =
                ReagentCosts(material.book, needed, material.fullCursor, material.lot)
            -- Cash-only projections can have unpriced stock beyond a receipt.
            full = full + (used or 0)
            local offer = material.offer
            if offer and needed > material.held then
                local quoted = math.min(needed - material.held, offer.units)
                local consumed, paid = ReagentCosts(material.book, quoted, material.offerCursor)
                full = full + consumed * offer.rate
                cash = cash + paid * offer.rate
            end
            partial = partial or beyondDepth
            if material.held == 0 then
                cash = cash + checkout
            elseif needed > material.held then
                local _, shortfall = ReagentCosts(material.book,
                    needed - material.held, material.cashCursor)
                cash = cash + shortfall
            end
        end
        if crafts == 1 then firstCashCost = cash end
        -- Check the incremental craft. Profitable early units must never
        -- subsidise buying into an expensive tail of the order book.
        if floor and cash > 0 and (partial or perCraftNet + 1e-6 < (full - previous) * (1 + floor / 100)) then
            stopped = true
            break
        end
        previous = full
        local budget = BudgetFor(crafts)
        local eligible = not floor or cash == 0 or perCraftNet * crafts + 1e-6 >= full * (1 + floor / 100)
        if not eligible and cash <= budget then belowFloor = true end
        if eligible and cash <= budget then
            -- Cash never falls as the batch grows, so the last batch that fits
            -- is the one that uses the most of the ceiling.
            affordableCap = crafts
            spend = Result(crafts, full, cash, partial, budget)
        end

        local cost = ownFree and cash or full
        local profit = perCraftNet * crafts - cost
        -- Keep the smaller batch on ties, and prefer keeping the materials
        -- when none of the affordable batches has a positive return.
        -- A stack buyout can exceed the per-craft budget at one count and
        -- fit again at a later count. Track both optima independently.
        if eligible and profit > 0.000001 then
            if not unrestricted or profit > unrestricted.profit + 0.000001 then
                unrestricted = Result(crafts, full, cash, partial, budget)
            end
            if cash <= budget and (not best or profit > best.profit + 0.000001) then
                best = spend
            end
        end
    end

    local function CappedBy(result)
        if not result.budget or result.budget >= gold then return "gold" end
        if totalCeilingCap and result.budget == totalCeilingCap then
            return "total"
        end
        if perCraftCeiling and result.budget == result.crafts * perCraftCeiling then
            return "craft"
        end
        return "ceiling"
    end

    local reason
    if best then
        best.affordableCap = affordableCap
        best.cappedBy = CappedBy(best)
        best.limitedByBudget = best.crafts ~= unrestricted.crafts
        if best.limitedByBudget then best.unrestricted = unrestricted end
    elseif (stopped or belowFloor) and not affordableCap then
        reason = ("No purchase meets %g%% minimum ROI"):format(floor)
    elseif affordableCap then
        reason = "no profitable affordable batch"
    else
        reason = BudgetReason()
    end

    if spend then
        spend.affordableCap = affordableCap
        spend.cappedBy = CappedBy(spend)
        if spend ~= best then spend.limitedByBudget = spend.crafts < limit end
    end

    local spendReason
    if not spend then
        spendReason = (stopped or belowFloor) and reason or BudgetReason()
    end

    bestCache = { key = key, best = best, reason = reason, spend = spend,
        spendReason = spendReason }
    return best, reason, false, spend, spendReason
end

-- The order guard always charges for owned inputs. It evaluates the scan at
-- request time and the live total again inside the confirming click.
function Profit:GuardEnabled()
    return tonumber(ns:DB().minROI) ~= nil or tonumber(ns:DB().profitRisk) ~= nil
end

-- Shared with Salvage Deals. Its selected exit is always DE or vendor, so
-- expose the limits without making it switch the active profession recipe.
local function ProtectedProfit(profit, risk)
    return risk and math.max(0, profit * (1 - risk / 100)) or 0
end

_G.CraftPlanPricing = {
    Limits = function()
        local db = ns:DB()
        return tonumber(db.minROI), tonumber(db.profitRisk),
            db.ceilingOn and db.ceilingCopper or 0, db.ceilingOn and db.ceilingTotalCopper or 0
    end,
    VendorPrice = function(id) return ns.Vendor:UnitPrice(id) end,
    ProtectedProfit = ProtectedProfit,
    -- Defer our generic post-hook until the other buyer knows whether the
    -- call succeeded. That way History gets the exact quote once.
    BeginReceipt = function()
        if not ns.Auction or ns.Auction.confirming then return false end
        ns.Auction:Clear()
        ns.Auction.confirming = true
        return true
    end,
    EndReceipt = function(ok, id, amount, total, planned)
        ns.Auction.confirming = nil
        if ok then
            ns.Auction:RememberConfirmation(id, amount)
            ns.Auction:Book(id, amount, total, planned)
        end
    end,
}

function Profit:RememberScan()
    self.references, self.blocked = {}, nil
    if not self:GuardEnabled() or not ns.Bill or not ns.SelectedRecipeID then return end
    local bill = ns.Bill:Build(ns:SelectedRecipeID(), ns:Quantity())
    if not bill then return end
    local scan = self:Analyze(bill)
    if scan.bestProfit and not scan.stale and not scan.materialPartial then
        self:Reference(scan)
    end
end

-- A quote or a purchase changes the working book, never the benchmark.
-- For a newly selected quantity use its first complete plan on this scan.
function Profit:Reference(scan)
    local bill = scan.bill
    self.references = self.references or {}
    local key = tostring(bill.recipeID) .. "/" .. bill.crafts
    local ref = self.references[key]
    if not ref or ref.scan ~= ns.Price.scanID then
        ref = { recipeID = bill.recipeID, crafts = bill.crafts, scan = ns.Price.scanID,
            profit = scan.bestProfit, route = scan.bestRoute }
        self.references[key] = ref
    end
    return ref
end

function Profit:PendingOrder(bill)
    if not bill then return end
    local order = (ns.Vendor and ns.Vendor.Pending and ns.Vendor:Pending())
        or (ns.Auction and ns.Auction.PendingQuote and ns.Auction:PendingQuote())
    if order and order.reference and (order.reference.recipeID ~= bill.recipeID
        or order.reference.crafts ~= bill.crafts or order.reference.scan ~= ns.Price.scanID) then return end
    return order
end

function Profit:CheckOrder(itemID, quantity, quote, manual)
    manual = manual or (quote and quote.manual)
    if not manual and not self:GuardEnabled() then return true end
    local db = ns:DB()
    local bill = ns.Bill:Build(ns:SelectedRecipeID(), ns:Quantity())
    if not bill or bill.reagentsPending then return false, "Select a complete recipe." end
    local scan = manual and self:Materials(bill) or self:Analyze(bill)
    local input
    for _, line in ipairs(scan.inputs) do
        if line.itemID == itemID then input = line break end
    end
    if not input or input.missing <= 0 or quantity <= 0
        or (quote and quote.units and quantity < input.missing)
        or (not (quote and quote.units) and quantity > input.missing)
        or (quote and quote.shortfall and quote.shortfall ~= input.missing) then
        return false, "The shortfall changed. Request a fresh quote."
    end
    -- Right-click requests just one live quote. Keep the shortfall and spending limits.
    if manual then
        local ref = quote and quote.reference
        if ref and (ref.recipeID ~= bill.recipeID or ref.crafts ~= bill.crafts or ref.itemID ~= itemID
            or ref.quantity ~= quantity or ref.scan ~= ns.Price.scanID) then
            return false, "Plan changed. Request a new manual quote."
        end
        ref = ref or {recipeID=bill.recipeID, crafts=bill.crafts, itemID=itemID,
            quantity=quantity, scan=ns.Price.scanID}
        if quote then
            local total = tonumber(quote.totalPrice)
            if not total or total <= 0 then return false, "No valid checkout price." end
            if total > (self:PlayerGold() or math.huge) then return false, "Not enough gold." end
            local per, cap = tonumber(db.ceilingCopper) or 0, tonumber(db.ceilingTotalCopper) or 0
            if db.ceilingOn and (cap > 0 or per > 0) then
                local checkout = total
                for _, other in ipairs(scan.inputs) do
                    if other ~= input and other.missing > 0 then
                        local value = self:EntryValue(other.entry, other.missing, true)
                        if not value or value.partial or (value.age or 0) > (ns.Price.FRESH_FOR or 600) then
                            return false, "Cannot verify ceiling. Price " .. ns:ItemName(other.itemID) .. " first."
                        end
                        checkout = checkout + value.cost
                    end
                end
                if (cap > 0 and checkout > cap) or (per > 0 and checkout > per * bill.crafts) then
                    return false, "Checkout exceeds your ceiling."
                end
            end
        end
        return true, nil, ref, input.planned, input.missing
    end
    if scan.receiptEstimate then
        return false, "An earlier purchase has no confirmed price. Its cost is an estimate."
    end
    if ns.Price.scanning then return false, "Scan in progress. Wait for Prices to finish." end
    for _, line in ipairs(scan.inputs) do
        if not line.total or (line.missing > 0 and not line.planned) then
            return false, "No price for " .. ns:ItemName(line.itemID) .. ". Right-click for manual quote."
        end
        if line.partial then
            return false, "Too few " .. ns:ItemName(line.itemID) .. " listed for full plan. Reduce crafts."
        end
    end
    if scan.cashPartial then return false, "Too few reagents listed. Reduce crafts." end
    if scan.stale then return false, "Prices expired. Click Prices for fresh listings." end
    if not scan.bestRoute then
        if not bill.outputItemID then return false, "No sellable output. Right-click for manual quote." end
        if scan.currencyCost then return false, "Currency costs cannot be valued." end
        if not scan.canDisenchant and scan.deNet then return false, "No sale price and no Enchanting." end
        for _, row in ipairs(scan.deRows or {}) do
            if not row.unit and row.quantity > 0 then
                return false, "No sale price or DE price for " .. ns:ItemName(row.itemID) .. "."
            end
        end
        return false, "No sale or DE value. Right-click for manual quote."
    end
    local baseline = self:Reference(scan)
    local plan, adjustment = scan
    local planned = input.planned
    if quantity < input.missing then
        planned = self:EntryValue(input.entry, quantity, true).cost
    end
    if quote then
        if (quote.totalPrice or 0) <= 0 or (quote.reference and quote.reference ~= baseline) then
            return false, "Plan or scan changed. Request a fresh quote."
        end
        plan = self:Analyze(bill, false, quote)
        if not plan.quoted or not plan.bestProfit then return false, "Could not verify this quote." end
        -- The server gives a total only. Scale the scanned tiers proportionally
        -- for the marginal check. Never apply a new price to past purchases.
        adjustment = { itemID = itemID,
            rate = quote.totalPrice / planned - 1, units = quantity }
    end
    local best, reason, _, spend, spendReason = self:BestCrafts(bill, bill.crafts,
        db.ceilingOn and db.ceilingCopper or 0, false,
        db.ceilingOn and db.ceilingTotalCopper or 0, adjustment)
    if not best or not spend or spend.crafts < bill.crafts or best.crafts < bill.crafts then
        if quote then
            self.blocked = { recipeID = bill.recipeID, crafts = bill.crafts,
                cap = best and best.crafts, reason = "Quote too high. Scan prices again." }
        end
        return false, best and ("Reduce to %d crafts and recheck prices."):format(best.crafts)
            or reason or spendReason or "No profitable purchase."
    end
    -- Check the exact final checkout too. A vendor can require a whole
    -- bundle even when only a few of its units go into the craft.
    local cap = plan.gold or math.huge
    if db.ceilingOn then
        local total, per = tonumber(db.ceilingTotalCopper) or 0, tonumber(db.ceilingCopper) or 0
        if total > 0 then cap = math.min(cap, total) end
        if per > 0 then cap = math.min(cap, bill.crafts * per) end
    end
    if plan.cashCost > cap + 1e-6 then return false, "Checkout exceeds the available budget." end
    if plan.bestProfit + 1e-6 < plan.fullCost * (tonumber(db.minROI) or 0) / 100 then
        return false, "The confirmed cost puts this plan below minimum ROI."
    end
    local risk = tonumber(db.profitRisk)
    local protected = ProtectedProfit(baseline.profit, risk)
    if plan.bestProfit <= 0 or plan.bestProfit + 1e-6 < protected then
        self.blocked = { recipeID = bill.recipeID, crafts = bill.crafts,
            reason = "Quote exceeds the profit limit. Scan prices again." }
        return false, ("Expected profit %s falls below %s. Scan prices again."):format(
            ns:Money(plan.bestProfit), ns:Money(math.ceil(protected - 1e-6)))
    end
    if quote then
        self.blocked = nil
        quote.adjustment = adjustment
        quote.expectedProfit, quote.route = plan.bestProfit, plan.bestRoute
        quote.protectedProfit = protected
    end
    return true, nil, baseline, planned, input.missing
end

function Profit:AllowOrder(itemID, quantity, quote, manual)
    local ok, reason, reference, planned, shortfall = self:CheckOrder(itemID, quantity, quote, manual)
    if not ok then
        ns:Print("Purchase stopped. " .. reason)
        if ns.Auction then
            ns.Auction:SetActivity("error", itemID, reason)
            if ns.Auction.activity and ns.Price.scanning then ns.Auction.activity.scanBlocked = true end
        end
    end
    if quote and planned then quote.planned = quote.planned or planned end
    return ok, reference, planned, shortfall
end

function Profit:RouteText(route, amount, uncertain)
    if type(amount) ~= "number" then return nil end
    local sign = amount >= 0 and "+" or "-"
    local label = (route == "disenchant" and "DE " or "Sell ") .. sign
        .. ns.Market:Money(math.abs(amount))
    if uncertain then label = "~" .. label end
    local color = amount >= 0 and COLOR_GREEN or COLOR_RED
    return ("|cff%s%s|r"):format(ColorHex(color), label)
end

--- Both routes for the one-line recipe header, in green/red.
function Profit:RouteLabels(analysis)
    if not analysis then return nil end
    local parts = {}
    if analysis.sellProfit then
        parts[#parts + 1] = self:RouteText("sell", analysis.sellProfit, analysis.materialPartial)
    end
    if analysis.deProfit then
        local uncertain = false
        if analysis.disenchant then
            uncertain = analysis.disenchant.source ~= "item" and
                (analysis.disenchant.source ~= "measured" or (analysis.disenchant.samples or 0) < 10)
        end
        uncertain = uncertain or analysis.materialPartial
        parts[#parts + 1] = self:RouteText("disenchant", analysis.deProfit, uncertain)
    end
    if #parts == 0 then return nil end
    return table.concat(parts, "  ")
end

function Profit:BestLabel(analysis)
    if not analysis or not analysis.available then
        return nil, COLOR_DIM
    end
    local money = ns.Market:Money(math.abs(analysis.bestProfit))
    local prefix = analysis.bestRoute == "disenchant" and "DE " or "Sell "
    local approximate = analysis.bestUncertain and "~" or ""
    local sign = analysis.bestProfit >= 0 and "+" or "-"
    local text = ("%s%s%s%s"):format(approximate, prefix, sign, money)
    -- The margin on the material cost, so the line answers "worth how much?"
    local margin = analysis.bestMargin
    if margin then
        text = text .. (" (%d%%)"):format(math.floor(margin * 100 + 0.5))
    end
    local color = analysis.bestProfit >= 0 and COLOR_GREEN or COLOR_RED
    return ("|cff%s%s|r"):format(ColorHex(color), text), color
end

function Profit:TooltipLines(analysis)
    local lines = {}
    if not analysis then return lines end

    lines[#lines + 1] = ("Materials for %d: %s"):format(analysis.crafts or 0,
        analysis.fullCostComplete and ns.Market:Money(analysis.fullCost) or "?")
    lines[#lines + 1] = ("Cash to buy the shortfall: %s"):format(
        analysis.cashCostComplete and ns.Market:Money(analysis.cashCost) or "?")

    if analysis.sellNet then
        lines[#lines + 1] = ("Sell: %s after %g%% cut"):format(
            ns.Market:Money(analysis.sellNet), analysis.cut * 100)
        if analysis.sellProfit then
            lines[#lines + 1] = ("Sell profit: %s%s"):format(
                analysis.sellProfit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(analysis.sellProfit)))
        end
    else
        lines[#lines + 1] = "Sell: no price for the crafted item"
    end

    if analysis.deNet then
        lines[#lines + 1] = ("Disenchant: %s after %g%% cut"):format(
            ns.Market:Money(analysis.deNet), analysis.cut * 100)
        if analysis.deProfit then
            lines[#lines + 1] = ("Disenchant profit: %s%s"):format(
                analysis.deProfit >= 0 and "+" or "-",
                ns.Market:Money(math.abs(analysis.deProfit)))
        end
        if analysis.disenchant then
            lines[#lines + 1] = ("  source: %s"):format(
                analysis.disenchant.source == "measured" and
                    ("measured, %d cast%s"):format(analysis.disenchant.samples,
                        analysis.disenchant.samples == 1 and "" or "s")
                or analysis.disenchant.source == "item" and "item-specific"
                or analysis.disenchant.source == "legacy" and "old rough table"
                or "bracket estimate")
        end
    elseif analysis.deReason then
        lines[#lines + 1] = "Disenchant: " .. analysis.deReason
    end

    if analysis.bestRoute then
        lines[#lines + 1] = ("Current best: %s %s%s"):format(
            analysis.bestRoute == "disenchant" and "disenchant" or "sell",
            analysis.bestProfit >= 0 and "+" or "-",
            ns.Market:Money(math.abs(analysis.bestProfit)))
    end

    for _, note in ipairs(analysis.notes or {}) do
        lines[#lines + 1] = note
    end
    lines[#lines + 1] = ("Estimated auction cut %g%%, excluding deposits."):format(analysis.cut * 100)
    return lines
end
